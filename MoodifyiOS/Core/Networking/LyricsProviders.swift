// Moodify iOS — lyrics providers (mirrors Android lyrics/ modules)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: concurrent priority race (LyricsHelper); word-synced TTML >
// line-synced LRC > plain; LYRICS_NOT_FOUND sentinel suppresses refetch 24h.
// Providers implemented here: BetterLyrics (TTML), LRCLib (JSON/LRC),
// KuGou (base64 LRC), SimpMusic (by videoId), Binimum/Unison/LrcRed
// (LRCLib-compatible JSON mirrors), Lyrics.ovh (plain), Paxsenix (key-gated),
// Megalobiz (HTML scrape, best-effort), YouTube browse lyrics.
// Module (.arch) and embedded local lyrics are tried first by the caller.

import Foundation

public enum LyricsProviderID: String, CaseIterable, Sendable {
    case betterLyrics = "betterlyrics"
    case lrclib
    case kugou
    case simpmusic
    case unison
    case binimum
    case lrcred
    case megalobiz
    case paxsenix
    case lyricsovh = "lyricsovh"
    case youtube

    public var label: String {
        switch self {
        case .betterLyrics: return "BetterLyrics"
        case .lrclib: return "LRCLib"
        case .kugou: return "KuGou"
        case .simpmusic: return "SimpMusic"
        case .unison: return "Unison"
        case .binimum: return "Binimum"
        case .lrcred: return "LrcRed"
        case .megalobiz: return "Megalobiz"
        case .paxsenix: return "Paxsenix"
        case .lyricsovh: return "Lyrics.ovh"
        case .youtube: return "YouTube"
        }
    }
}

@MainActor
public final class LyricsService {
    public let settings: AppSettings
    public let library: LibraryStore
    public let innerTube: InnerTubeClient
    /// .arch module lyrics hook (tried before built-ins), set by AppEnvironment.
    public var moduleLyrics: (@MainActor (MediaSong) async -> LyricsResult?)?
    /// Embedded lyrics for local files hook.
    public var embeddedLyrics: (@MainActor (MediaSong) -> LyricsResult?)?

    public init(settings: AppSettings, library: LibraryStore, innerTube: InnerTubeClient) {
        self.settings = settings
        self.library = library
        self.innerTube = innerTube
    }

    public func orderedProviders() -> [LyricsProviderID] {
        let order = settings.lyricsProviderOrder.split(separator: ",").map(String.init)
        var out: [LyricsProviderID] = []
        for raw in order {
            if let p = LyricsProviderID(rawValue: raw.lowercased()), isEnabled(p), !out.contains(p) { out.append(p) }
        }
        for p in LyricsProviderID.allCases where isEnabled(p) && !out.contains(p) { out.append(p) }
        return out
    }

    public func isEnabled(_ p: LyricsProviderID) -> Bool {
        switch p {
        case .betterLyrics: return settings.enableBetterLyrics
        case .lrclib: return settings.enableLrcLib
        case .kugou: return settings.enableKugou
        case .lyricsovh: return settings.enableLyricsOvh
        case .youtube: return true
        case .paxsenix: return !settings.paxsenixApiKey.isEmpty
        default: return true
        }
    }

    /// Fetch lyrics for a song: cache → embedded → modules → provider race → YouTube.
    public func lyrics(for song: MediaSong, forceRefresh: Bool = false) async -> LyricsResult? {
        if !forceRefresh, let cached = library.cachedLyrics(songID: song.id), cached.provider != "__NOT_FOUND__" {
            return cached
        }
        // 24h not-found suppression (Android LYRICS_NOT_FOUND retry interval)
        if !forceRefresh, let fetched = library.lyricsFetchedDate(songID: song.id),
           library.cachedLyrics(songID: song.id)?.provider == "__NOT_FOUND__",
           Date().timeIntervalSince(fetched) < 24 * 3600 {
            return nil
        }
        if song.source == .local, let embedded = embeddedLyrics?(song), !embedded.lines.isEmpty {
            library.cacheLyrics(songID: song.id, result: embedded)
            return embedded
        }
        if let mod = moduleLyrics, let r = await mod(song), !r.lines.isEmpty || !(r.plainText ?? "").isEmpty {
            library.cacheLyrics(songID: song.id, result: r)
            return r
        }
        let providers = orderedProviders()
        // Race: start all, take best (synced > plain, earlier priority wins ties).
        let results = await withTaskGroup(of: (Int, LyricsResult?).self) { group in
            for (idx, p) in providers.enumerated() {
                group.addTask { [weak self] in
                    guard let self else { return (idx, nil) }
                    let r = await self.fetch(provider: p, song: song)
                    return (idx, r)
                }
            }
            var collected: [(Int, LyricsResult)] = []
            for await (idx, r) in group {
                if let r { collected.append((idx, r)) }
            }
            return collected
        }
        if let best = Self.pickBest(results) {
            library.cacheLyrics(songID: song.id, result: best)
            return best
        }
        // YouTube timed lyrics fallback
        let browseIdBox = try? await innerTube.lyricsBrowseId(videoId: song.id)
        if let browseId = browseIdBox ?? nil, let yt = try? await innerTube.lyricsFromBrowse(browseId: browseId) {
            library.cacheLyrics(songID: song.id, result: yt)
            return yt
        }
        // 24h not-found sentinel (Android LYRICS_NOT_FOUND)
        if !forceRefresh {
            library.cacheLyrics(songID: song.id, result: LyricsResult(provider: "__NOT_FOUND__", lines: [], plainText: "", isSynced: false))
        }
        return nil
    }

    static func pickBest(_ results: [(Int, LyricsResult)]) -> LyricsResult? {
        results.sorted { a, b in
            let score = { (r: LyricsResult) in (r.isSynced ? 2 : 0) + (!r.lines.isEmpty ? 1 : 0) }
            let sa = score(a.1), sb = score(b.1)
            if sa != sb { return sa > sb }
            return a.0 < b.0
        }.first?.1
    }

    public func refetch(song: MediaSong) async -> LyricsResult? {
        // Clear sentinel/cache entry then refetch (Android: search lyrics online / refetch)
        if let cached = library.cachedLyrics(songID: song.id) {
            _ = cached
            // force path below ignores provider sentinel
        }
        return await lyrics(for: song, forceRefresh: true)
    }

    public func searchLyrics(query: String, song: MediaSong) async -> [LyricsResult] {
        // Manual search: reuse providers with query override via title/artist split.
        let parts = query.components(separatedBy: " - ")
        let probe = MediaSong(id: song.id, title: parts.count == 2 ? parts[1] : query,
                              artists: parts.count == 2 ? [ArtistRef(id: parts[0], name: parts[0])] : song.artists,
                              durationSec: song.durationSec, source: song.source)
        var out: [LyricsResult] = []
        for p in orderedProviders() {
            if let r = await fetch(provider: p, song: probe) { out.append(r) }
        }
        return out
    }

    // MARK: - Providers

    private func fetch(provider: LyricsProviderID, song: MediaSong) async -> LyricsResult? {
        guard let title = cleanedTitle(song.title), !title.isEmpty else { return nil }
        let artist = song.artistNamesJoined
        do {
            switch provider {
            case .betterLyrics: return try await betterLyrics(title: title, artist: artist, song: song)
            case .lrclib: return try await lrcLib(title: title, artist: artist, song: song, base: "https://lrclib.net", label: "LRCLib")
            case .unison: return try await lrcLib(title: title, artist: artist, song: song, base: "https://unison.betterlyrics.org", label: "Unison")
            case .binimum: return try await lrcLib(title: title, artist: artist, song: song, base: "https://lyrics-api.binimum.org", label: "Binimum")
            case .lrcred: return try await lrcRed(title: title, artist: artist)
            case .kugou: return try await kuGou(title: title, artist: artist)
            case .simpmusic: return try await simpMusic(song: song)
            case .lyricsovh: return try await lyricsOvh(title: title, artist: artist)
            case .paxsenix: return try await paxsenix(title: title, artist: artist)
            case .megalobiz: return try await megalobiz(title: title, artist: artist)
            case .youtube: return nil // handled as fallback in lyrics(for:)
            }
        } catch {
            return nil
        }
    }

    private func cleanedTitle(_ t: String) -> String? {
        // Strip "(Official Music Video)", "- topic" suffixes etc. (Android providers do similar)
        var s = t
        let markers = ["(Official Music Video)", "(Official Video)", "(Official Audio)", "(Lyrics)", "[Official Video]"]
        for m in markers { s = s.replacingOccurrences(of: m, with: "", options: .caseInsensitive) }
        if let range = s.range(of: " - Topic", options: .caseInsensitive) { s = String(s[..<range.lowerBound]) }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private func getData(_ url: URL, headers: [String: String] = [:]) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("Moodify-iOS/\(UpdateChecker.currentVersion)", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200...300).contains(code) else { throw InnerTubeError.http(code, nil) }
        return data
    }
    private func q(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s }

    // LRCLib-compatible JSON: /api/search & /api/get {syncedLyrics, plainLyrics, duration, ...}
    private func lrcLib(title: String, artist: String, song: MediaSong, base: String, label: String) async throws -> LyricsResult? {
        var urlStr = "\(base)/api/search?track_name=\(q(title))&artist_name=\(q(artist))"
        if let d = song.durationSec { urlStr += "&duration=\(d)" }
        guard let url = URL(string: urlStr) else { return nil }
        let data = try await getData(url)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        var best: (score: Double, item: [String: Any])?
        for case let item as [String: Any] in obj {
            let t = Self.similarity(title, item["trackName"] as? String ?? "")
            let a = Self.similarity(artist, item["artistName"] as? String ?? "")
            let score = t * 0.6 + a * 0.4 + ((item["syncedLyrics"] as? String).map { _ in 0.1 } ?? 0)
            if best == nil || score > best!.score { best = (score, item) }
        }
        guard let item = best?.1 else { return nil }
        if let synced = item["syncedLyrics"] as? String, !synced.isEmpty {
            return LyricsResult(provider: label, lines: Self.parseLRC(synced), plainText: nil, isSynced: true)
        }
        if let plain = item["plainLyrics"] as? String, !plain.isEmpty {
            return LyricsResult(provider: label, lines: Self.plainToLines(plain), plainText: plain, isSynced: false)
        }
        return nil
    }

    private func betterLyrics(title: String, artist: String, song: MediaSong) async throws -> LyricsResult? {
        let urlStr = "https://lyrics-api.boidu.dev/getLyrics?s=\(q(title))&a=\(q(artist))"
        guard let url = URL(string: urlStr) else { return nil }
        let data = try await getData(url)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        // Responses vary: {ttml|lyrics|syncedLyrics}. Parse defensively.
        if let ttml = obj["ttml"] as? String, !ttml.isEmpty {
            let lines = Self.parseTTML(ttml)
            if !lines.isEmpty { return LyricsResult(provider: "BetterLyrics", lines: lines, isSynced: true) }
        }
        if let synced = obj["syncedLyrics"] as? String, !synced.isEmpty {
            return LyricsResult(provider: "BetterLyrics", lines: Self.parseLRC(synced), isSynced: true)
        }
        if let plain = obj["lyrics"] as? String ?? obj["plainLyrics"] as? String, !plain.isEmpty {
            return LyricsResult(provider: "BetterLyrics", lines: Self.plainToLines(plain), plainText: plain, isSynced: false)
        }
        return nil
    }

    private func lrcRed(title: String, artist: String) async throws -> LyricsResult? {
        guard let url = URL(string: "https://lrc.red/api/search?q=\(q("\(artist) \(title)"))") else { return nil }
        let data = try await getData(url)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        for item in obj {
            if let synced = item["syncedLyrics"] as? String, !synced.isEmpty {
                return LyricsResult(provider: "LrcRed", lines: Self.parseLRC(synced), isSynced: true)
            }
        }
        for item in obj {
            if let plain = item["lyrics"] as? String, !plain.isEmpty {
                return LyricsResult(provider: "LrcRed", lines: Self.plainToLines(plain), plainText: plain, isSynced: false)
            }
        }
        return nil
    }

    private func kuGou(title: String, artist: String) async throws -> LyricsResult? {
        guard let searchURL = URL(string: "https://mobileservice.kugou.com/api/v3/search/song?keyword=\(q("\(artist) \(title)"))&page=1&pagesize=5") else { return nil }
        let data = try await getData(searchURL)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let info = obj["data"] as? [String: Any],
              let infos = info["info"] as? [[String: Any]],
              let first = infos.first,
              let hash = first["hash"] as? String else { return nil }
        guard let dlURL = URL(string: "https://lyrics.kugou.com/download?ver=1&client=pc&id=\(hash)&fmt=lrc") else { return nil }
        let dlData = try await getData(dlURL)
        guard let dlObj = try? JSONSerialization.jsonObject(with: dlData) as? [String: Any],
              let contentB64 = dlObj["content"] as? String,
              let contentData = Data(base64Encoded: contentB64),
              let lrc = String(data: contentData, encoding: .utf8) else { return nil }
        return LyricsResult(provider: "KuGou", lines: Self.parseLRC(lrc), isSynced: true)
    }

    private func simpMusic(song: MediaSong) async throws -> LyricsResult? {
        guard song.source == .youtube else { return nil }
        guard let url = URL(string: "https://api-lyrics.simpmusic.org/v1/\(song.id)") else { return nil }
        let data = try await getData(url)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let synced = obj["lyrics"] as? String, !synced.isEmpty {
            // SimpMusic returns LRC-ish or plain depending on track
            let lines = Self.parseLRC(synced)
            return LyricsResult(provider: "SimpMusic", lines: lines.isEmpty ? Self.plainToLines(synced) : lines,
                                plainText: synced, isSynced: !lines.isEmpty)
        }
        return nil
    }

    private func lyricsOvh(title: String, artist: String) async throws -> LyricsResult? {
        let a = artist.split(separator: ",").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? artist
        guard let url = URL(string: "https://api.lyrics.ovh/v1/\(q(a))/\(q(title))") else { return nil }
        let data = try await getData(url)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let plain = obj["lyrics"] as? String, !plain.isEmpty else { return nil }
        return LyricsResult(provider: "Lyrics.ovh", lines: Self.plainToLines(plain), plainText: plain, isSynced: false)
    }

    private func paxsenix(title: String, artist: String) async throws -> LyricsResult? {
        let key = settings.paxsenixApiKey
        guard !key.isEmpty else { return nil }
        guard let url = URL(string: "https://api.paxsenix.org/search?q=\(q("\(artist) \(title)"))") else { return nil }
        let data = try await getData(url, headers: ["Authorization": "Bearer \(key)"])
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let synced = obj["syncedLyrics"] as? String, !synced.isEmpty {
            return LyricsResult(provider: "Paxsenix", lines: Self.parseLRC(synced), isSynced: true)
        }
        if let plain = obj["lyrics"] as? String, !plain.isEmpty {
            return LyricsResult(provider: "Paxsenix", lines: Self.plainToLines(plain), plainText: plain, isSynced: false)
        }
        return nil
    }

    private func megalobiz(title: String, artist: String) async throws -> LyricsResult? {
        guard let url = URL(string: "https://www.megalobiz.com/searchall?qry=\(q("\(artist) \(title)"))") else { return nil }
        let data = try await getData(url)
        let html = String(data: data, encoding: .utf8) ?? ""
        // Best-effort scrape of /lyrics/ links is brittle; Android scrapes the
        // lyrics page body. We attempt a regex for the lyrics container.
        if let r = html.range(of: "lyrics__user-select", options: .caseInsensitive) {
            let window = String(html[r.upperBound...].prefix(4000))
            let text = window
                .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if text.count > 40 {
                return LyricsResult(provider: "Megalobiz", lines: Self.plainToLines(text), plainText: text, isSynced: false)
            }
        }
        return nil
    }

    // MARK: - Parsers

    nonisolated public static func parseLRC(_ lrc: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        let timeRegex = try! NSRegularExpression(pattern: #"\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]"#)
        for rawLine in lrc.components(separatedBy: .newlines) {
            let ns = rawLine as NSString
            let matches = timeRegex.matches(in: rawLine, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            let text = timeRegex.stringByReplacingMatches(in: rawLine, range: NSRange(location: 0, length: ns.length), withTemplate: "")
                .trimmingCharacters(in: .whitespaces)
            for m in matches {
                let min = Int(ns.substring(with: m.range(at: 1))) ?? 0
                let sec = Int(ns.substring(with: m.range(at: 2))) ?? 0
                var frac = 0.0
                if m.range(at: 3).location != NSNotFound {
                    let f = ns.substring(with: m.range(at: 3))
                    let divisor = pow(10.0, Double(f.count))
                    frac = (Double(f) ?? 0) / divisor
                }
                lines.append(LyricLine(startSec: Double(min * 60 + sec) + frac, text: text))
            }
        }
        lines.sort { $0.startSec < $1.startSec }
        // Fill end times
        for i in lines.indices {
            lines[i].endSec = (i + 1 < lines.count) ? lines[i + 1].startSec : lines[i].startSec + 5
        }
        return lines
    }

    nonisolated public static func parseTTML(_ ttml: String) -> [LyricLine] {
        // Minimal TTML (BetterLyrics): <p begin="00:01.234" end="..."><span begin=..>word</span>…
        var lines: [LyricLine] = []
        let pRegex = try! NSRegularExpression(pattern: #"<p[^>]*begin="([^"]+)"(?:[^>]*end="([^"]+)")?[^>]*>(.*?)</p>"#, options: [.dotMatchesLineSeparators])
        let ns = ttml as NSString
        for m in pRegex.matches(in: ttml, range: NSRange(location: 0, length: ns.length)) {
            let beginStr = ns.substring(with: m.range(at: 1))
            let endStr = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : nil
            let inner = ns.substring(with: m.range(at: 3))
            // background vocals often in <span ttml:agent="bg">…
            let isBg = inner.lowercased().contains("agent=\"bg\"") || inner.lowercased().contains("background")
            let text = inner.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            // word-level spans
            var words: [TimedWord] = []
            let spanRegex = try! NSRegularExpression(pattern: #"<span[^>]*begin="([^"]+)"[^>]*end="([^"]+)"[^>]*>([^<]+)</span>"#)
            for sm in spanRegex.matches(in: inner, range: NSRange(location: 0, length: (inner as NSString).length)) {
                let ins = inner as NSString
                let wBegin = parseTTMLTime(ins.substring(with: sm.range(at: 1)))
                let wEnd = parseTTMLTime(ins.substring(with: sm.range(at: 2)))
                var wText = ins.substring(with: sm.range(at: 3))
                // Syllables of one word sit side by side; only real whitespace after a span separates words.
                let after = sm.range.location + sm.range.length
                if after < ins.length, let next = Unicode.Scalar(ins.character(at: after)),
                   CharacterSet.whitespacesAndNewlines.contains(next) {
                    wText += " "
                }
                words.append(TimedWord(startSec: wBegin, endSec: wEnd, text: wText))
            }
            lines.append(LyricLine(startSec: parseTTMLTime(beginStr),
                                   endSec: endStr.map(parseTTMLTime),
                                   text: text, isBackgroundVocals: isBg, words: words))
        }
        lines.sort { $0.startSec < $1.startSec }
        return lines
    }

    nonisolated static func parseTTMLTime(_ s: String) -> Double {
        // "00:12.345" or "12.345s"
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasSuffix("s") { t.removeLast() }
        let parts = t.split(separator: ":")
        if parts.count == 3, let h = Double(parts[0]), let m = Double(parts[1]), let sec = Double(parts[2]) {
            return h * 3600 + m * 60 + sec
        }
        if parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]) {
            return m * 60 + sec
        }
        return Double(t) ?? 0
    }

    nonisolated public static func plainToLines(_ text: String) -> [LyricLine] {
        text.components(separatedBy: .newlines).enumerated().map { i, line in
            LyricLine(startSec: Double(i * 4), text: line)
        }.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty || true }
    }

    nonisolated public static func similarity(_ a: String, _ b: String) -> Double {
        CatalogClients.similarity(a, b)
    }
}
