// Moodify iOS — playback engine (mirrors Android MusicService / PlayerConnection)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: Media3 ExoPlayer foreground service; loudnorm factor per track
// clamp [0.25,1.414]; tempo/pitch via Sonic; crossfade with a second player;
// SponsorBlock polling; persistent queue; history after threshold (30s).
// iOS: AVPlayer (+ second player for crossfade) with AVAudioSession,
// MPNowPlayingInfoCenter + MPRemoteCommandCenter for lock screen / CarPlay /
// AirPlay. Tempo uses AVPlayer rate (speed+pitch together — independent
// pitch needs AVAudioUnitTimePitch in an engine graph; see PORTING_MAP).

import Foundation
import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

@MainActor
public final class AudioEngine: ObservableObject {
    public let settings: AppSettings
    public let library: LibraryStore
    public let innerTube: InnerTubeClient

    /// Injection points wired by AppEnvironment.
    public var moduleResolver: (@MainActor (MediaSong) async -> ResolvedStream?)?
    public var onTrackPlayedAtThreshold: (@MainActor (MediaSong) -> Void)?
    public var onTrackStarted: (@MainActor (MediaSong) -> Void)?
    public var onQueueChanged: (@MainActor () -> Void)?
    public var onPlaybackError: (@MainActor (MediaSong, Error) -> Void)?

    @Published public private(set) var currentSong: MediaSong?
    @Published public private(set) var queue: [MediaSong] = []
    @Published public var queueTitle: String?
    @Published public private(set) var currentIndex: Int = -1
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var isBuffering: Bool = false
    @Published public private(set) var positionSec: Double = 0
    @Published public private(set) var durationSec: Double = 0
    @Published public var playbackRate: Float = 1.0 { didSet { applyRate() } }
    @Published public var volume: Float = 1.0 { didSet { applyVolume() } }
    @Published public var shuffleEnabled: Bool = false
    @Published public var repeatMode: RepeatMode = .off
    @Published public var isRadioQueue: Bool = false
    @Published public var errorMessage: String?
    @Published public private(set) var artworkImage: UIImage?
    @Published public private(set) var sponsorSegments: [SponsorSegment] = []
    @Published public private(set) var sleepTimerEndsAt: Date?
    @Published public private(set) var consecutiveErrors: Int = 0

    private let player = AVPlayer()
    private var crossfadePlayer: AVPlayer?
    private var timeObserver: Any?
    private var statusObserver: NSKeyValueObservation?
    private var itemEndObserver: NSObjectProtocol?
    private(set) var currentStream: ResolvedStream?
    private var currentLoudnessFactor: Double = 1.0
    private var playStartedAt: Date?
    private var countedCurrentPlay = false
    private var crossfadeStartedForIndex = -1
    private var sponsorCache: [String: [SponsorSegment]] = [:]
    private var sleepTimerTask: Task<Void, Never>?
    private var generation: Int = 0
    private var shuffledOrder: [Int] = []
    private var task: Task<Void, Never>?

    public init(settings: AppSettings, library: LibraryStore, innerTube: InnerTubeClient) {
        self.settings = settings
        self.library = library
        self.innerTube = innerTube
        configureAudioSession()
        installPeriodicObserver()
        installRemoteCommands()
        NotificationCenter.default.addObserver(self, selector: #selector(handleInterruption),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleRouteChange),
                                               name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleItemEnded),
                                               name: AVPlayerItem.didPlayToEndTimeNotification, object: nil)
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let itemEndObserver { NotificationCenter.default.removeObserver(itemEndObserver) }
    }

    // MARK: - Session / observers

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            print("[MoodifyAudio] session error: \(error)")
        }
    }

    private func installPeriodicObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let item = player.currentItem else { return }
        let pos = CMTimeGetSeconds(item.currentTime())
        if pos.isFinite { positionSec = pos }
        let dur = CMTimeGetSeconds(item.duration)
        if dur.isFinite, dur > 0 { durationSec = dur }
        isBuffering = item.isPlaybackBufferEmpty && player.rate == 0 && isPlaying

        // History threshold (Android: historyDuration, default 30s)
        if let song = currentSong, isPlaying, !countedCurrentPlay {
            let elapsed = positionSec
            let threshold = Double(max(5, min(60, settings.historyDurationSeconds)))
            if elapsed >= threshold {
                countedCurrentPlay = true
                onTrackPlayedAtThreshold?(song)
            }
        }
        // Crossfade
        if settings.crossfadeEnabled, durationSec > 0, currentIndex >= 0,
           crossfadeStartedForIndex != currentIndex {
            let remaining = durationSec - positionSec
            if remaining <= max(1.0, settings.crossfadeSeconds), remaining > 0, hasNext {
                crossfadeStartedForIndex = currentIndex
                startCrossfade()
            }
        }
        // SponsorBlock
        if settings.sponsorBlockEnabled, let song = currentSong, song.source == .youtube {
            for seg in sponsorSegments where positionSec >= seg.start && positionSec < seg.end - 0.15 {
                seek(to: seg.end)
                break
            }
        }
        updateNowPlayingIfNeeded()
    }

    @objc private func handleItemEnded(_ note: Notification) {
        Task { @MainActor in await advanceAfterEnd() }
    }

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        if type == .began { player.pause(); isPlaying = false }
        else if type == .ended {
            let shouldResume = (info[AVAudioSessionInterruptionOptionKey] as? UInt).map {
                AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume)
            } ?? false
            if shouldResume { play() }
        }
    }

    @objc private func handleRouteChange(_ note: Notification) {
        guard let info = note.userInfo,
              let reasonRaw = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: reasonRaw) == .oldDeviceUnavailable else { return }
        // Headphones unplugged → pause (Android handleAudioBecomingNoisy)
        player.pause(); isPlaying = false
    }

    // MARK: - Queue control

    public var hasNext: Bool { nextIndex() != nil }
    public var hasPrevious: Bool { currentIndex > 0 || positionSec > 3 }

    public func nextIndex() -> Int? {
        guard currentIndex >= 0, !queue.isEmpty else { return nil }
        if shuffleEnabled {
            if let pos = shuffledOrder.firstIndex(of: currentIndex), pos + 1 < shuffledOrder.count {
                return shuffledOrder[pos + 1]
            }
            return nil
        }
        if currentIndex + 1 < queue.count { return currentIndex + 1 }
        if repeatMode == .all { return 0 }
        return nil
    }

    public func playQueue(songs: [MediaSong], startIndex: Int = 0, title: String? = nil,
                          isRadio: Bool = false, startPositionSec: Double = 0,
                          autoplay: Bool = true) async {
        generation &+= 1
        let gen = generation
        queue = songs
        queueTitle = title
        isRadioQueue = isRadio
        currentIndex = max(0, min(startIndex, max(0, songs.count - 1)))
        shuffledOrder = queue.indices.shuffled()
        errorMessage = nil
        consecutiveErrors = 0
        persistQueue()
        onQueueChanged?()
        guard !songs.isEmpty else { currentSong = nil; return }
        await loadCurrent(autoplay: autoplay, startPositionSec: startPositionSec, gen: gen)
    }

    public func playAt(index: Int, autoplay: Bool = true) async {
        guard queue.indices.contains(index) else { return }
        generation &+= 1
        let gen = generation
        currentIndex = index
        persistQueue()
        await loadCurrent(autoplay: autoplay, gen: gen)
    }

    public func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    public func play() {
        guard player.currentItem != nil else { return }
        configureAudioSession()
        applyRate()
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    public func pause() {
        player.pause()
        isPlaying = false
        persistQueue()
        updateNowPlaying()
    }

    public func next() async {
        if let idx = nextIndex() { await playAt(index: idx) }
        else if repeatMode == .one { seek(to: 0) }
    }

    public func previous() async {
        if positionSec > 3 { seek(to: 0); return }
        if currentIndex > 0 { await playAt(index: currentIndex - 1) }
        else { seek(to: 0) }
    }

    public func seek(to sec: Double) {
        let clamped = max(0, min(sec, durationSec > 0 ? durationSec : sec))
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        positionSec = clamped
        updateNowPlaying()
    }
    public func seekBy(_ delta: Double) { seek(to: positionSec + delta) }

    public func setShuffle(_ on: Bool) {
        shuffleEnabled = on
        if on { shuffledOrder = queue.indices.shuffled() }
        persistQueue(); updateNowPlaying()
    }
    public func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        persistQueue(); updateNowPlaying()
    }
    public func setRepeat(_ mode: RepeatMode) { repeatMode = mode; persistQueue() }

    public func moveQueueItem(fromOffsets: IndexSet, toOffset: Int) {
        queue.move(fromOffsets: fromOffsets, toOffset: toOffset)
        _ = remapCurrentAfterEdit()
        persistQueue(); onQueueChanged?()
    }
    public func removeQueueItems(at offsets: IndexSet) {
        let currentID = currentSong?.id
        queue.remove(atOffsets: offsets)
        if let currentID, let idx = queue.firstIndex(where: { $0.id == currentID }) {
            currentIndex = idx
        } else if currentIndex >= queue.count, !queue.isEmpty {
            currentIndex = queue.count - 1
        }
        shuffledOrder = queue.indices.shuffled()
        persistQueue(); onQueueChanged?()
    }
    public func insertNext(_ song: MediaSong) {
        let at = min(currentIndex + 1, queue.count)
        queue.insert(song, at: at)
        shuffledOrder = queue.indices.shuffled()
        persistQueue(); onQueueChanged?()
    }
    public func appendToQueue(_ songs: [MediaSong]) {
        queue.append(contentsOf: songs)
        shuffledOrder = queue.indices.shuffled()
        persistQueue(); onQueueChanged?()
    }
    public func clearQueue(keepCurrent: Bool = false) {
        if keepCurrent, let cur = currentSong {
            queue = [cur]; currentIndex = 0
        } else {
            queue = []; currentIndex = -1; currentSong = nil
            player.pause(); player.replaceCurrentItem(with: nil)
        }
        persistQueue(); onQueueChanged?(); updateNowPlaying()
    }

    private func remapCurrentAfterEdit() -> Int {
        if let id = currentSong?.id, let idx = queue.firstIndex(where: { $0.id == id }) {
            currentIndex = idx
        }
        return currentIndex
    }

    // MARK: - Loading / resolution chain

    private func loadCurrent(autoplay: Bool, startPositionSec: Double = 0, gen: Int) async {
        guard queue.indices.contains(currentIndex) else { return }
        let song = queue[currentIndex]
        currentSong = song
        countedCurrentPlay = false
        playStartedAt = Date()
        crossfadeStartedForIndex = -1
        isBuffering = true
        errorMessage = nil
        onTrackStarted?(song)
        artworkImage = nil
        if let thumb = song.thumbnailURL {
            Task { [weak self] in
                if let (data, _) = try? await URLSession.shared.data(from: thumb),
                   let img = UIImage(data: data) {
                    await MainActor.run { self?.artworkImage = img; self?.updateNowPlaying() }
                }
            }
        }
        if settings.sponsorBlockEnabled, song.source == .youtube {
            sponsorSegments = sponsorCache[song.id] ?? []
            Task { [weak self] in await self?.fetchSponsorSegments(videoId: song.id) }
        } else {
            sponsorSegments = []
        }

        do {
            let stream = try await resolve(song)
            guard gen == generation else { return }
            currentStream = stream
            currentLoudnessFactor = settings.normalizeAudio ? stream.loudnessFactor : 1.0
            if let resume = song.podcastResumeSec, resume > 5, startPositionSec == 0 {
                // handled below via seek after item set
            }
            let asset: AVURLAsset
            if let headers = streamHeaders(stream) {
                asset = AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            } else {
                asset = AVURLAsset(url: stream.url)
            }
            let item = AVPlayerItem(asset: asset)
            item.audioTimePitchAlgorithm = .spectral
            if let pos = song.podcastResumeSec, pos > 5 {
                _ = pos // seek after observer attaches (duration may be unknown) — seek scheduled below
            }
            statusObserver = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                guard item.status == .failed else { return }
                let error = item.error ?? InnerTubeError.noStream("the stream could not be opened")
                Task { @MainActor [weak self] in
                    guard let self, gen == self.generation else { return }
                    self.isBuffering = false
                    self.handlePlaybackFailure(song: song, error: error, gen: gen)
                }
            }
            player.replaceCurrentItem(with: item)
            applyVolume()
            if autoplay { play() } else { isPlaying = false }
            if startPositionSec > 0 { seek(to: startPositionSec) }
            else if let pos = song.podcastResumeSec, pos > 5 {
                // Delay seek until item ready (best effort, duration from song)
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    guard let self, self.currentSong?.id == song.id else { return }
                    self.seek(to: pos)
                }
            }
            isBuffering = false
            consecutiveErrors = 0
            updateNowPlaying()
            persistQueue()
            if settings.preloadNext, let idx = nextIndex(), queue.indices.contains(idx) {
                let next = queue[idx]
                Task { [weak self] in _ = try? await self?.resolve(next, useCacheOnly: true) }
            }
        } catch {
            guard gen == generation else { return }
            isBuffering = false
            handlePlaybackFailure(song: song, error: error, gen: gen)
        }
    }

    private func streamHeaders(_ stream: ResolvedStream) -> [String: String]? {
        stream.headers
    }

    public func resolve(_ song: MediaSong, useCacheOnly: Bool = false) async throws -> ResolvedStream {
        // 1) Downloaded / local file on disk
        if let file = song.downloadedFileName {
            let url = DownloadManager.downloadsDirectory().appendingPathComponent(file)
            if FileManager.default.fileExists(atPath: url.path) {
                let ext = (file as NSString).pathExtension
                return ResolvedStream(url: url, mimeType: ext.isEmpty ? nil : "audio/\(ext)")
            }
        }
        // 2) .arch modules (enabled modules tried before YouTube — Android parity)
        if let resolver = moduleResolver, let s = await resolver(song) {
            return s
        }
        // 3) Direct stream (Jamendo full file, iTunes preview, RadioBrowser, RSS enclosure)
        if let direct = song.directStreamURL {
            return ResolvedStream(url: direct, isVideo: song.source == .radio)
        }
        // 4) InnerTube player endpoint (YouTube tracks)
        return try await innerTube.resolveStream(videoId: song.id, isVideoPost: song.source == .youtube && song.isVideo)
    }

    private func handlePlaybackFailure(song: MediaSong, error: Error, gen: Int) {
        consecutiveErrors += 1
        errorMessage = error.localizedDescription
        onPlaybackError?(song, error)
        if consecutiveErrors >= 5 {
            errorMessage = "Playback stopped after repeated errors."
            return
        }
        if settings.autoSkipOnError, let idx = nextIndex(), idx != currentIndex {
            Task { @MainActor [weak self] in
                guard let self, gen == self.generation else { return }
                await self.playAt(index: idx)
            }
        }
    }

    private func advanceAfterEnd() async {
        // Sleep timer: finish-song mode
        if sleepTimerEndsAt != nil, TimerPrefs.finishSong {
            stopSleepTimer(); pause(); return
        }
        if repeatMode == .one {
            seek(to: 0); play(); return
        }
        if let idx = nextIndex() {
            await playAt(index: idx)
            return
        }
        if isRadioQueue, let cur = currentSong {
            // Radio continuation fetch
            do {
                let page = try await innerTube.radio(videoId: cur.id)
                if !page.songs.isEmpty {
                    let fresh = page.songs.filter { s in !queue.contains { $0.id == s.id } }
                    queue.append(contentsOf: fresh.isEmpty ? page.songs : fresh)
                    persistQueue()
                    if let n = nextIndex() { await playAt(index: n); return }
                }
            } catch { errorMessage = error.localizedDescription }
        }
        pause()
        _ = await player.seek(to: .zero)
    }

    // MARK: - Crossfade (second AVPlayer)

    private func startCrossfade() {
        guard settings.crossfadeEnabled, let idx = nextIndex(), queue.indices.contains(idx) else { return }
        let nextSong = queue[idx]
        // Suppress for podcasts & radio (Android rules)
        if nextSong.source == .rssPodcast || nextSong.podcastID != nil || nextSong.source == .radio { return }
        let fadeSec = max(1.0, settings.crossfadeSeconds)
        Task { [weak self] in
            guard let self else { return }
            let stream: ResolvedStream
            do { stream = try await resolve(nextSong) } catch { return }
            guard self.currentSong != nil else { return }
            let p2 = AVPlayer(url: stream.url)
            p2.volume = 0
            self.crossfadePlayer = p2
            p2.play()
            let steps = 20
            for i in 1...steps {
                let t = Double(i) / Double(steps)
                self.player.volume = Float(max(0, 1 - t)) * self.effectiveVolumeFactorForCurrent()
                p2.volume = Float(t) * Float(self.settings.normalizeAudio ? stream.loudnessFactor : 1.0) * self.volume
                try? await Task.sleep(nanoseconds: UInt64(fadeSec * 1_000_000_000 / Double(steps)))
                if p2.currentItem?.status == .failed { break }
            }
            // Swap: move next item onto main player at its current position, release other.
            let pos = CMTimeGetSeconds(p2.currentTime())
            let fadeItem = AVPlayerItem(url: stream.url)
            fadeItem.audioTimePitchAlgorithm = .spectral
            self.player.replaceCurrentItem(with: fadeItem)
            self.player.volume = self.volume
            await self.playAt(index: idx)
            if pos.isFinite, pos > 0 { self.seek(to: pos) }
            p2.pause()
            self.crossfadePlayer = nil
        }
    }

    private func effectiveVolumeFactorForCurrent() -> Float {
        Float(min(1.0, max(0.0, currentLoudnessFactor))) * volume
    }

    private func applyVolume() {
        let factor = settings.normalizeAudio ? currentLoudnessFactor : 1.0
        player.volume = min(1.0, max(0.0, Float(factor) * volume))
    }
    private func applyRate() {
        if isPlaying { player.rate = playbackRate } else { player.rate = 0 }
    }

    // MARK: - SponsorBlock

    public struct SponsorSegment: Sendable, Hashable {
        public var start: Double
        public var end: Double
        public var category: String
    }
    private enum TimerPrefs { static var finishSong = false }

    private func fetchSponsorSegments(videoId: String) async {
        let cats = settings.sponsorBlockCategories
        let catParam = cats.split(separator: ",").map { "\"\($0)\"" }.joined(separator: ",")
        guard let url = URL(string: "https://sponsor.ajay.app/api/skipSegments?videoID=\(videoId)&categories=[\(catParam.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")]") else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
            var segs: [SponsorSegment] = []
            for o in arr {
                guard let range = o["segment"] as? [NSNumber], range.count == 2 else { continue }
                segs.append(SponsorSegment(start: range[0].doubleValue, end: range[1].doubleValue,
                                           category: o["category"] as? String ?? "sponsor"))
            }
            sponsorCache[videoId] = segs
            if currentSong?.id == videoId { sponsorSegments = segs }
        } catch { /* offline etc. — silent */ }
    }

    // MARK: - Sleep timer

    public var sleepTimerFinishSong: Bool {
        get { TimerPrefs.finishSong }
        set { TimerPrefs.finishSong = newValue }
    }

    public func setSleepTimer(minutes: Int, finishSong: Bool = false, fadeOut: Bool = true) {
        sleepTimerTask?.cancel()
        TimerPrefs.finishSong = finishSong
        guard minutes > 0 else { sleepTimerEndsAt = nil; return }
        sleepTimerEndsAt = Date().addingTimeInterval(TimeInterval(minutes) * 60)
        sleepTimerTask = Task { [weak self] in
            while let self, let end = self.sleepTimerEndsAt, Date() < end {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
            }
            guard let self, self.sleepTimerEndsAt != nil else { return }
            if fadeOut, self.settings.crossfadeEnabled == false {
                // Simple fade of master volume over ~3s
                let start = self.volume
                for i in 1...10 {
                    self.player.volume = start * Float(10 - i) / 10.0
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
            self.pause()
            self.player.volume = self.volume
            self.sleepTimerEndsAt = nil
        }
    }
    public func stopSleepTimer() {
        sleepTimerTask?.cancel(); sleepTimerTask = nil; sleepTimerEndsAt = nil
        TimerPrefs.finishSong = false
    }
    public var sleepTimerRemainingSec: Double {
        guard let end = sleepTimerEndsAt else { return 0 }
        return max(0, end.timeIntervalSinceNow)
    }

    // MARK: - Now Playing / remote commands

    private var lastNowPlayingPositionSec: Double = -1
    private func updateNowPlayingIfNeeded() {
        if abs(positionSec - lastNowPlayingPositionSec) >= 1 { updateNowPlaying() }
    }

    public func updateNowPlaying() {
        guard let song = currentSong else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        lastNowPlayingPositionSec = positionSec
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artistNamesJoined,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: positionSec,
            MPMediaItemPropertyPlaybackDuration: durationSec > 0 ? durationSec : Double(song.durationSec ?? 0),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(player.rate) : 0.0,
            MPNowPlayingInfoPropertyIsLiveStream: song.source == .radio,
            MPMediaItemPropertyMediaType: song.isVideo ? MPMediaType.musicVideo.rawValue : MPMediaType.music.rawValue,
        ]
        if let album = song.album?.title, !album.isEmpty { info[MPMediaItemPropertyAlbumTitle] = album }
        if let img = artworkImage {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    public func setArtwork(_ image: UIImage?) {
        artworkImage = image
        updateNowPlaying()
    }

    private func installRemoteCommands() {
        let cc = MPRemoteCommandCenter.shared()
        cc.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.play() }; return .success
        }
        cc.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }; return .success
        }
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }; return .success
        }
        cc.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in await self?.next() }; return .success
        }
        cc.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in await self?.previous() }; return .success
        }
        cc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let self, let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self.seek(to: e.positionTime) }; return .success
        }
        cc.skipForwardCommand.preferredIntervals = [10]
        cc.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.seekBy(10) }; return .success
        }
        cc.skipBackwardCommand.preferredIntervals = [10]
        cc.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.seekBy(-10) }; return .success
        }
        cc.likeCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, let cur = self.currentSong else { return }
                let liked = !self.library.isLiked(songID: cur.id)
                self.library.setLiked(songID: cur.id, liked: liked, media: cur)
            }
            return .success
        }
        cc.dislikeCommand.isEnabled = false
        cc.changeRepeatModeCommand.addTarget { [weak self] event in
            guard let self, let e = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            Task { @MainActor in
                switch e.repeatType {
                case .all: self.repeatMode = .all
                case .one: self.repeatMode = .one
                default: self.repeatMode = .off
                }
                self.persistQueue()
            }
            return .success
        }
        cc.changeShuffleModeCommand.addTarget { [weak self] event in
            guard let self, let e = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            Task { @MainActor in self.setShuffle(e.shuffleType != .off) }
            return .success
        }
        cc.ratingCommand.isEnabled = false
        cc.seekForwardCommand.isEnabled = false
        cc.seekBackwardCommand.isEnabled = false
    }

    // MARK: - Persistent queue (Android PersistQueue/PersistPlayerState)

    public struct PersistedQueue: Codable {
        public var title: String?
        public var items: [MediaSong]
        public var index: Int
        public var positionSec: Double
        public var isRadio: Bool
        public var repeatModeRaw: String
        public var shuffle: Bool
        public var volume: Float
        public var savedAt: Date
    }

    public func persistQueue() {
        guard settings.persistentQueue else { return }
        let p = PersistedQueue(title: queueTitle, items: queue, index: currentIndex,
                               positionSec: positionSec, isRadio: isRadioQueue,
                               repeatModeRaw: repeatMode.rawValue, shuffle: shuffleEnabled,
                               volume: volume, savedAt: Date())
        if let data = try? JSONEncoder().encode(p) {
            try? data.write(to: Self.persistURL(), options: .atomic)
        }
        onQueueChanged?()
    }

    public static func persistURL() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("persistent_queue.json")
    }

    public func restorePersistedQueueIfNeeded() {
        guard settings.persistentQueue, queue.isEmpty else { return }
        guard let data = try? Data(contentsOf: Self.persistURL()),
              let p = try? JSONDecoder().decode(PersistedQueue.self, from: data),
              !p.items.isEmpty else { return }
        queue = p.items
        queueTitle = p.title
        isRadioQueue = p.isRadio
        currentIndex = max(0, min(p.index, p.items.count - 1))
        repeatMode = RepeatMode(rawValue: p.repeatModeRaw) ?? .off
        shuffleEnabled = p.shuffle
        volume = p.volume
        shuffledOrder = queue.indices.shuffled()
        // Android suppresses auto-playback on restore (suppressAutoPlayback).
        Task { await loadCurrent(autoplay: false, startPositionSec: p.positionSec, gen: generation) }
    }

    // MARK: - Together sync surface

    public struct SyncState: Sendable {
        public var songIDs: [String]
        public var index: Int
        public var positionSec: Double
        public var isPlaying: Bool
        public var repeatMode: String
        public var shuffle: Bool
    }
    public var syncState: SyncState {
        SyncState(songIDs: queue.map(\.id), index: currentIndex, positionSec: positionSec,
                  isPlaying: isPlaying, repeatMode: repeatMode.rawValue, shuffle: shuffleEnabled)
    }
    public func applyRemoteSync(_ state: SyncState, driftSec: Double) async {
        if state.songIDs != queue.map(\.id) {
            // Resolve IDs to songs best-effort via library / get_queue
            var resolved: [MediaSong] = []
            for id in state.songIDs {
                if let db = library.song(id: id) { resolved.append(db.toMediaSong()) }
            }
            if resolved.isEmpty, !state.songIDs.isEmpty {
                resolved = (try? await innerTube.getQueue(videoIds: state.songIDs)) ?? []
            }
            if !resolved.isEmpty {
                await playQueue(songs: resolved, startIndex: state.index, autoplay: state.isPlaying)
                return
            }
        }
        if abs(driftSec) > 1.5 { seek(to: state.positionSec) }
        if state.isPlaying != isPlaying { state.isPlaying ? play() : pause() }
    }
}
