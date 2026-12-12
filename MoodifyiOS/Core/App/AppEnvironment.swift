// Moodify iOS — app environment (dependency assembly, mirrors Android Hilt AppModule)
// GPL-3.0 — see LICENSE / NOTICE.md

import Foundation
import SwiftUI
import Combine
import UIKit

public extension ObservableObject where Self: AnyObject {
    /// Binding to a published property of a nested ObservableObject
    /// (e.g. `Binding(get: { env.settings.darkMode }, set: { env.settings.darkMode = $0 })`), since `$env.settings.x`
    /// does not project through a `let` reference.
    func bind<T>(_ keyPath: WritableKeyPath<Self, T>) -> Binding<T> {
        Binding(get: { self[keyPath: keyPath] },
                set: { newValue in
                    self[keyPath: keyPath] = newValue
                    self.objectWillChange.send()
                })
    }
}

@MainActor
public final class AppEnvironment: ObservableObject {
    public static let shared: AppEnvironment = AppEnvironment()

    public let settings: AppSettings
    public let library: LibraryStore
    public let innerTube: InnerTubeClient
    public let audio: AudioEngine
    public let downloads: DownloadManager
    public let lyrics: LyricsService
    public let catalogs: CatalogClients
    public let ai: AIProviderService
    public let dj: DJService
    public let prompt: PromptPlaylistService
    public let rss: RSSPodcastService
    public let localMedia: LocalMediaService
    public let modules: ModuleManager
    public let backup: BackupManager
    public let recognition: MusicRecognitionService
    public let spotify: SpotifyService
    public let discord: DiscordPresenceService
    public let together: TogetherService
    public let scrobbling: ScrobblingService
    public let scrobbleTimer: ScrobbleTimer
    public let themeState: MoodifyThemeState

    /// Global song bottom-sheet menu (Android global overlays).
    @Published public var songMenuRequest: MediaSong?

    private var cancellables = Set<AnyCancellable>()
    private var lastDiscordSongID: String?

    public init() {
        let settings = AppSettings.shared
        self.settings = settings
        let library = LibraryStore()
        self.library = library
        let innerTube = InnerTubeClient(settings: settings, poTokenProvider: BotGuardPoTokenProvider())
        self.innerTube = innerTube
        let audio = AudioEngine(settings: settings, library: library, innerTube: innerTube)
        self.audio = audio
        self.downloads = DownloadManager(settings: settings, library: library, innerTube: innerTube)
        self.lyrics = LyricsService(settings: settings, library: library, innerTube: innerTube)
        self.catalogs = CatalogClients(settings: settings, innerTube: innerTube)
        let ai = AIProviderService(settings: settings)
        self.ai = ai
        self.dj = DJService(settings: settings, library: library, innerTube: innerTube, ai: ai)
        self.prompt = PromptPlaylistService(settings: settings, innerTube: innerTube, ai: ai, catalogs: catalogs)
        self.rss = RSSPodcastService(settings: settings, library: library)
        self.localMedia = LocalMediaService(library: library)
        let modules = ModuleManager()
        self.modules = modules
        let backup = BackupManager(settings: settings, library: library)
        self.backup = backup
        self.recognition = MusicRecognitionService()
        self.spotify = SpotifyService(settings: settings, catalogs: catalogs)
        let discord = DiscordPresenceService(settings: settings)
        self.discord = discord
        self.together = TogetherService(settings: settings, audio: audio)
        let scrobbling = ScrobblingService(settings: settings)
        self.scrobbling = scrobbling
        self.scrobbleTimer = ScrobbleTimer(service: scrobbling)
        self.themeState = MoodifyThemeState()

        wireCallbacks()
        observeAudioForSideEffects()
        audio.restorePersistedQueueIfNeeded()
    }

    private func wireCallbacks() {
        let modules = self.modules
        audio.moduleResolver = { song in
            await modules.resolveStream(song: song, manager: modules)
        }
        audio.onTrackPlayedAtThreshold = { [weak self] song in
            guard let self else { return }
            if !settings.pauseListeningHistory {
                library.recordPlay(song)
            }
        }
        audio.onTrackStarted = { [weak self] song in
            guard let self else { return }
            Task { await self.scrobbleTimer.trackChanged(to: song) }
            if settings.autoDownloadOnLike && library.isLiked(songID: song.id) {
                downloads.enqueue(song)
            }
            lastDiscordSongID = song.id
            updateDiscordPresence()
        }
        audio.onPlaybackError = { [weak self] song, error in
            guard let self else { return }
            Task {
                for module in modules.enabledModules where module.manifest.supportsPlayback {
                    let action = await modules.playbackErrorAction(module: module, song: song, error: error)
                    if action == "fallback" { break }
                    if action == "retry" {
                        await self.audio.playAt(index: self.audio.currentIndex)
                        break
                    }
                    if action == "fail" { break }
                }
            }
        }
        downloads.moduleResolver = { song in
            await modules.resolveStream(song: song, manager: modules)
        }
        lyrics.moduleLyrics = { [weak self] song in
            guard let self else { return nil }
            for module in modules.enabledModules where module.manifest.supportsLyrics {
                if let r = await modules.lyrics(module: module, song: song) { return r }
            }
            return nil
        }
        lyrics.embeddedLyrics = { [weak self] song in
            guard let self, song.source == .local,
                  let path = library.song(id: song.id)?.localFilePath,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
            return EmbeddedLyricsExtractor.extract(from: data)
        }
        backup.modulesExport = { [weak self] in self?.modules.portableExport() }
        backup.modulesImport = { [weak self] data in
            guard let self else { return }
            struct Portable: Decodable { var id: String; var manifestJSON: String; var providerB64: String; var enabled: Bool }
            guard let list = try? JSONDecoder().decode([Portable].self, from: data) else { return }
            for p in list {
                guard let providerData = Data(base64Encoded: p.providerB64) else { continue }
                let zip = ZipArchive.write(entries: [
                    ZipArchive.Entry(name: "manifest.json", data: Data(p.manifestJSON.utf8)),
                    ZipArchive.Entry(name: "provider.js", data: providerData),
                ])
                try? modules.install(zipData: zip)
            }
        }
    }

    private func observeAudioForSideEffects() {
        // Discord presence follows playback state
        audio.$isPlaying
            .sink { [weak self] _ in self?.updateDiscordPresence() }
            .store(in: &cancellables)
        audio.$currentSong
            .sink { [weak self] _ in self?.updateDiscordPresence() }
            .store(in: &cancellables)
        // Scrobble timer ticks off the periodic position updates
        audio.$positionSec
            .sink { [weak self] pos in
                guard let self else { return }
                Task { await self.scrobbleTimer.tick(positionSec: pos, isPlaying: self.audio.isPlaying, durationSec: self.audio.durationSec) }
            }
            .store(in: &cancellables)
        // Theme follows playing artwork (dynamic color, default ON)
        audio.$artworkImage
            .sink { [weak self] image in
                guard let self else { return }
                if settings.dynamicTheme {
                    themeState.updateArtwork(image)
                } else {
                    themeState.update(settings: settings, artwork: nil)
                }
            }
            .store(in: &cancellables)
        settings.$dynamicTheme
            .sink { [weak self] _ in
                guard let self else { return }
                themeState.update(settings: settings, artwork: settings.dynamicTheme ? audio.artworkImage : nil)
            }
            .store(in: &cancellables)
    }

    private func updateDiscordPresence() {
        guard discord.isEnabled else { return }
        guard let song = audio.currentSong else {
            Task { await discord.setPresence(nil) }
            return
        }
        let activity = discord.activity(for: song, isPlaying: audio.isPlaying,
                                        durationSec: audio.durationSec, positionSec: audio.positionSec,
                                        togetherPartyID: together.roomCode,
                                        togetherJoinURL: together.listenAlongURL)
        Task { await discord.setPresence(activity) }
    }

    public func connectDiscordIfEnabled() {
        if discord.isEnabled { discord.connect() }
    }
    public func disconnectDiscord() { discord.disconnect() }

    /// Handle moodify:// deep links (Android manifest: together/join/login, YouTube links).
    public func handleOpenURL(_ url: URL) {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let host = comps?.host ?? ""
        switch host {
        case "join":
            if let code = comps?.queryItems?.first(where: { $0.name == "code" })?.value {
                Task { try? await together.joinOnline(code: code) }
            }
        case "together":
            // moodify://together/join?host=&port=&sid=&key=
            if let code = comps?.queryItems?.first(where: { $0.name == "code" })?.value {
                Task { try? await together.joinOnline(code: code) }
            } else if let hostIP = comps?.queryItems?.first(where: { $0.name == "host" })?.value,
                      let portStr = comps?.queryItems?.first(where: { $0.name == "port" })?.value,
                      let port = UInt16(portStr) {
                Task { await together.joinLAN(host: hostIP, port: port) }
            }
        case "login":
            // Login is presented from Settings/Account (WebView cookie extraction).
            break
        default:
            // YouTube watch/playlist links (Android VIEW intent filters)
            if let vid = Self.youtubeVideoID(from: url) {
                Task {
                    if let songs = try? await innerTube.getQueue(videoIds: [vid]), let song = songs.first {
                        await audio.playQueue(songs: [song], title: "Shared link")
                    }
                }
            }
        }
    }

    public static func youtubeVideoID(from url: URL) -> String? {
        if let host = url.host(), host.contains("youtu.be") {
            return url.pathComponents.dropFirst().first
        }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if let v = comps?.queryItems?.first(where: { $0.name == "v" })?.value { return v }
        if url.path.hasPrefix("/v/") || url.path.hasPrefix("/embed/") {
            return url.pathComponents.dropFirst(2).first
        }
        return nil
    }
}
