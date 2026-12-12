// Moodify iOS — music recognition (mirrors Android musicrecognition/ + shazamkit/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: custom Kotlin fingerprint (PCM16 mono FFT peak pairs → base64
// signature → POST amp.shazam.com). iOS: ShazamKit (SHSession) is the native
// equivalent — same user flow (Listening → Processing → result/details,
// history), no custom DSP needed. History persisted as JSON (Android
// musicRecognitionHistoryJson parity).

import Combine
import Foundation
import AVFoundation
#if canImport(ShazamKit)
import ShazamKit
#endif

public struct RecognitionResult: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(title)|\(artist)" }
    public var title: String
    public var artist: String
    public var album: String?
    public var artworkURL: URL?
    public var appleMusicID: String?
    public var recognizedAt: Date = Date()
    public var durationSec: Int?
    public var explicit: Bool = false

    public func asSong() -> MediaSong {
        MediaSong(id: "shazam:\(id)", title: title,
                  artists: [ArtistRef(id: artist, name: artist)],
                  album: album.map { AlbumRef(id: $0, title: $0) },
                  durationSec: durationSec, thumbnailURL: artworkURL, explicit: explicit,
                  source: .youtube)
    }
}

public enum RecognitionState: Sendable {
    case idle
    case listening
    case processing
    case matched(RecognitionResult)
    case noMatch
    case failed(String)
    case permissionDenied
}

@MainActor
public final class MusicRecognitionService: ObservableObject {
    @Published public private(set) var state: RecognitionState = .idle
    @Published public private(set) var history: [RecognitionResult] = []

    #if canImport(ShazamKit)
    private var session: SHSession?
    private var audioEngine: AVAudioEngine?
    private var delegateBox: RecognitionDelegate?
    #endif

    public init() {
        if let d = UserDefaults.standard.data(forKey: "musicRecognitionHistoryJson"),
           let saved = try? JSONDecoder().decode([RecognitionResult].self, from: d) {
            history = saved
        }
    }

    private func persistHistory() {
        if let d = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(d, forKey: "musicRecognitionHistoryJson")
        }
    }

    public func deleteHistoryItem(_ item: RecognitionResult) {
        history.removeAll { $0.id == item.id }
        persistHistory()
    }
    public func clearHistory() { history.removeAll(); persistHistory() }

    public func requestPermission() async -> Bool {
        await withCheckedContinuation { cont in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                cont.resume(returning: granted)
            }
        }
    }

    public func startListening() async {
        state = .listening
        guard await requestPermission() else { state = .permissionDenied; return }
        #if canImport(ShazamKit)
        do {
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.inputFormat(forBus: 0)
            let delegate = RecognitionDelegate { [weak self] result in
                Task { @MainActor in self?.handle(result: result) }
            }
            delegateBox = delegate
            let session = SHSession()
            self.session = session
            session.delegate = delegate
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak session] buffer, _ in
                session?.matchStreamingBuffer(buffer, at: AVAudioTime(sampleTime: buffer.audioTimeStamp.mSampleTime, atRate: buffer.format.sampleRate))
            }
            audioEngine = engine
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
            engine.prepare()
            try engine.start()
            state = .processing // Android: Listening → Processing once capture starts
            // Safety timeout: stop after 15s without match
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                await MainActor.run {
                    guard let self, case .processing = self.state else { return }
                    self.stop()
                    self.state = .noMatch
                }
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
        #else
        state = .failed("ShazamKit unavailable")
        #endif
    }

    #if canImport(ShazamKit)
    private func handle(result: RecognitionResult?) {
        stop()
        if let result {
            state = .matched(result)
            history.insert(result, at: 0)
            persistHistory()
        } else {
            state = .noMatch
        }
    }
    #endif

    public func stop() {
        #if canImport(ShazamKit)
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil
        session = nil
        #endif
        if case .listening = state { state = .idle }
        if case .processing = state { state = .idle }
    }

    public func reset() {
        stop()
        state = .idle
    }
}

#if canImport(ShazamKit)
final class RecognitionDelegate: NSObject, SHSessionDelegate, @unchecked Sendable {
    let onResult: (RecognitionResult?) -> Void
    init(onResult: @escaping (RecognitionResult?) -> Void) { self.onResult = onResult }

    func session(_ session: SHSession, didFind match: SHMatch) {
        guard let mediaItem = match.mediaItems.first else { onResult(nil); return }
        let result = RecognitionResult(
            title: mediaItem.title ?? "Unknown",
            artist: mediaItem.artist ?? "Unknown",
            album: mediaItem.subtitle,
            artworkURL: mediaItem.artworkURL,
            appleMusicID: mediaItem.appleMusicURL?.absoluteString,
            recognizedAt: Date(),
            explicit: false)
        onResult(result)
    }
    func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature) {
        onResult(nil)
    }
    func session(_ session: SHSession, didFailWithError error: Error) {
        onResult(nil)
    }
}
#endif
