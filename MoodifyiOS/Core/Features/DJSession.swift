// Moodify iOS — DJ Session (mirrors Android dj/DjSession.kt + DjViewModel)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Six rotating themes built from on-device stats + discovery searches.
// Intro via AI provider if configured, else local template; spoken with
// AVSpeechSynthesizer (Android TTS). A set abandoned <45s counts a skip;
// 3 skips drop the theme (pool resets if all dropped).

import Combine
import Foundation
import AVFoundation

public enum DJTheme: String, CaseIterable, Sendable {
    case onRepeat = "On repeat"
    case throwbacks = "Throwbacks"
    case artistDeepDive = "Artist deep dive"
    case newDiscoveries = "New discoveries"
    case likedRewind = "Liked rewind"
    case timeOfDayVibe = "Time-of-day vibe"

    public var emoji: String {
        switch self {
        case .onRepeat: return "🔁"
        case .throwbacks: return "⏪"
        case .artistDeepDive: return "🎤"
        case .newDiscoveries: return "✨"
        case .likedRewind: return "❤️"
        case .timeOfDayVibe: return "🌆"
        }
    }
}

public struct DJSet: Sendable {
    public var theme: DJTheme
    public var title: String
    public var songs: [MediaSong]
    public var intro: String
}

@MainActor
public final class DJService: ObservableObject {
    public let settings: AppSettings
    public let library: LibraryStore
    public let innerTube: InnerTubeClient
    public let ai: AIProviderService

    @Published public private(set) var isLoading = false
    @Published public var lastIntroToast: String?

    private let speech = AVSpeechSynthesizer()
    private var skippedThemes: [String: Int] {
        get {
            guard let d = UserDefaults.standard.data(forKey: "djSkippedThemes"),
                  let m = try? JSONDecoder().decode([String: Int].self, from: d) else { return [:] }
            return m
        }
        set {
            if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: "djSkippedThemes") }
        }
    }
    private var lastThemeRaw: String {
        get { UserDefaults.standard.string(forKey: "djLastTheme") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "djLastTheme") }
    }
    private var activeThemeRaw: String {
        get { UserDefaults.standard.string(forKey: "djActiveTheme") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "djActiveTheme") }
    }
    private var activeSince: Date? {
        get { UserDefaults.standard.object(forKey: "djActiveSince") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "djActiveSince") }
    }

    public init(settings: AppSettings, library: LibraryStore, innerTube: InnerTubeClient, ai: AIProviderService) {
        self.settings = settings
        self.library = library
        self.innerTube = innerTube
        self.ai = ai
    }

    /// Call when a DJ set is abandoned/switched quickly.
    public func noteSetAbandoned() {
        guard let since = activeSince, !activeThemeRaw.isEmpty else { return }
        let raw = activeThemeRaw
        if Date().timeIntervalSince(since) < 45 {
            var counts = skippedThemes
            counts[raw, default: 0] += 1
            skippedThemes = counts
            if counts[raw, default: 0] >= 3 {
                // theme dropped; if all dropped, reset pool
                if DJTheme.allCases.allSatisfy({ (counts[$0.rawValue] ?? 0) >= 3 }) {
                    skippedThemes = [:]
                }
            }
        }
        activeThemeRaw = ""; activeSince = nil
    }

    public func clearDJHistory() {
        skippedThemes = [:]
        lastThemeRaw = ""; activeThemeRaw = ""; activeSince = nil
    }

    private func nextTheme() -> DJTheme {
        let counts = skippedThemes
        let available = DJTheme.allCases.filter { (counts[$0.rawValue] ?? 0) < 3 }
        let pool = available.isEmpty ? DJTheme.allCases : available
        let last = DJTheme(rawValue: lastThemeRaw)
        let ordered = pool.sorted { a, _ in a != last }
        // Cyclic rotation: first pool theme != last
        if let next = ordered.first(where: { $0 != last }) { return next }
        return pool.first ?? .onRepeat
    }

    /// Build the next set (≤12 tracks) and spoken intro.
    public func buildNextSet() async -> DJSet? {
        isLoading = true
        defer { isLoading = false }
        noteSetAbandoned()
        let theme = nextTheme()
        let songs = await buildSongs(for: theme)
        guard !songs.isEmpty else { return nil }
        let intro = await introLine(for: theme, songs: songs)
        lastThemeRaw = theme.rawValue
        activeThemeRaw = theme.rawValue
        activeSince = Date()
        lastIntroToast = intro
        speak(intro)
        return DJSet(theme: theme, title: "DJ · \(theme.rawValue)", songs: Array(songs.prefix(12)), intro: intro)
    }

    private func buildSongs(for theme: DJTheme) async -> [MediaSong] {
        switch theme {
        case .onRepeat:
            return library.mostPlayedSongs(limit: 12).map { $0.toMediaSong() }
        case .throwbacks:
            let liked = library.likedSongs().sorted { ($0.likedDate ?? .distantPast) < ($1.likedDate ?? .distantPast) }
            if !liked.isEmpty { return liked.prefix(12).map { $0.toMediaSong() } }
            return library.quickPicksLocal(limit: 12)
        case .artistDeepDive:
            let top = library.stats().topArtists.first
            let q = top?.name ?? "popular songs"
            let songs = (try? await innerTube.search(query: q, filter: .song).songs) ?? []
            return Array(songs.prefix(12))
        case .newDiscoveries:
            // Search a top artist for songs not in library
            let knownIDs = Set(library.allSongs().map(\.id))
            let top = library.stats().topArtists.first?.name ?? "trending music"
            let songs = (try? await innerTube.search(query: "\(top) songs", filter: .song).songs) ?? []
            let fresh = songs.filter { !knownIDs.contains($0.id) }
            return Array((fresh.isEmpty ? songs : fresh).prefix(12))
        case .likedRewind:
            return Array(library.likedSongs().shuffled().prefix(12).map { $0.toMediaSong() })
        case .timeOfDayVibe:
            let h = Calendar.current.component(.hour, from: Date())
            let query: String
            switch h {
            case 5..<12: query = "morning chill vibes"
            case 12..<17: query = "upbeat afternoon drive"
            case 17..<22: query = "evening vibes"
            default: query = "late night lofi chill"
            }
            let songs = (try? await innerTube.search(query: query, filter: .song).songs) ?? []
            return Array(songs.prefix(12))
        }
    }

    private func introLine(for theme: DJTheme, songs: [MediaSong]) async -> String {
        if ai.isConfigured, let first = songs.first {
            let prompt = """
            Write a short, warm DJ intro (2 sentences max, spoken aloud) for a '\(theme.rawValue)' set starting with "\(first.title)" by \(first.artistNamesJoined). No quotation marks.
            """
            if let line = try? await ai.complete(user: prompt, temperature: 0.7, maxTokens: 120), !line.isEmpty {
                return line
            }
        }
        let first = songs.first
        let trackBit = first.map { "\"\($0.title)\" by \($0.artistNamesJoined)" } ?? "some favorites"
        switch theme {
        case .onRepeat: return "Welcome back. Kicking off with \(trackBit) — your most-played, on repeat."
        case .throwbacks: return "Time travel, Moodify style. Starting with \(trackBit) from way back when."
        case .artistDeepDive: return "Deep dive time. We're going all in on the artist behind \(trackBit)."
        case .newDiscoveries: return "Something new for your ears — discoveries around \(trackBit)."
        case .likedRewind: return "A rewind of the songs you loved most, starting with \(trackBit)."
        case .timeOfDayVibe: return "Setting the vibe, starting with \(trackBit). Sit back and enjoy."
        }
    }

    public func speak(_ text: String) {
        guard settings.djTTSEnabled else { return }
        speech.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: Locale.current.identifier)
        speech.speak(u)
    }
    public func stopSpeaking() { speech.stopSpeaking(at: .immediate) }
}
