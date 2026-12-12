// Moodify iOS — Prompt playlist (mirrors Android moodify/PromptPlaylist.kt)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Free-text vibe prompt → AI provider returns 12 "Artist - Title" lines
// (temp 0.7, 30s timeout, tolerant parser, cap 20) resolved via the catalog
// resolver. Fallback (no AI / nothing playable): direct YTM song search.

import Foundation

@MainActor
public final class PromptPlaylistService {
    public let settings: AppSettings
    public let innerTube: InnerTubeClient
    public let ai: AIProviderService
    public let catalogs: CatalogClients

    public init(settings: AppSettings, innerTube: InnerTubeClient, ai: AIProviderService, catalogs: CatalogClients) {
        self.settings = settings
        self.innerTube = innerTube
        self.ai = ai
        self.catalogs = catalogs
    }

    public func build(prompt: String) async throws -> [MediaSong] {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        if ai.isConfigured {
            let systemPrompt = """
            You are a music curator. Reply with exactly 12 lines, each formatted "Artist - Title". No numbering, no bullets, no extra text.
            """
            if let reply = try? await ai.complete(system: systemPrompt, user: trimmed, temperature: 0.7, maxTokens: 800, timeoutSec: 30) {
                let picks = Self.parse(reply)
                if !picks.isEmpty {
                    var resolved: [MediaSong] = []
                    for pick in picks.prefix(12) {
                        let track = CatalogTrack(id: pick.id, title: pick.title, artist: pick.artist, source: .musicBrainz)
                        let song = await catalogs.resolveToSong(track)
                        if song.source != .musicBrainz || song.id != track.id {
                            resolved.append(song)
                        } else {
                            // resolveToSong returns YTM match or preview-less metadata song; search fallback
                            if let songs = try? await innerTube.search(query: "\(pick.artist) \(pick.title)", filter: .song).songs, let first = songs.first {
                                resolved.append(first)
                            }
                        }
                    }
                    if !resolved.isEmpty { return resolved }
                }
            }
        }
        // Fallback: plain YouTube Music song search for the prompt text
        let songs = try await innerTube.search(query: trimmed, filter: .song).songs
        return Array(songs.prefix(12))
    }

    public struct Pick: Sendable {
        public var artist: String
        public var title: String
        public var id: String { "\(artist)|\(title)" }
    }

    /// Strips numbering/bullets/markdown, dedupes case-insensitively, cap 20.
    public static func parse(_ text: String) -> [Pick] {
        var seen = Set<String>()
        var out: [Pick] = []
        for raw in text.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            // strip leading numbering/bullets/markdown
            while let first = line.first, "-*•0123456789.)# ".contains(first) {
                line.removeFirst()
                line = line.trimmingCharacters(in: .whitespaces)
                if line.contains(" - ") { break }
                if first.isLetter { break }
            }
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            guard let sep = line.range(of: " - ") else { continue }
            let artist = String(line[..<sep.lowerBound]).trimmingCharacters(in: .whitespaces)
            let title = String(line[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !artist.isEmpty, !title.isEmpty else { continue }
            let key = "\(artist)|\(title)".lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            out.append(Pick(artist: artist, title: title))
            if out.count >= 20 { break }
        }
        return out
    }
}
