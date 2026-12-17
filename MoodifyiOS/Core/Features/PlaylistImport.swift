// Moodify iOS: playlist import (Spotify link, Moodify share link/file, m3u)
// GPL-3.0, see LICENSE / NOTICE.md
//
// Ports the desktop importers: SpotifyClient_library.cpp (importViaEmbed,
// parseEmbedPlaylist), LibrarySidebar_p.h (parseSpotifyLink), PlaylistShare.cpp
// (moodify://playlist/<base64url> links and .moodify-playlist.json files) and
// LocalFileImporter::parsePlaylist (m3u). Every entry is matched to a YouTube
// Music song through InnerTube search unless it already carries a videoId.

import Foundation
import Compression

// MARK: - Pure parsing (begin)

public enum PlaylistImportError: Error, LocalizedError, Sendable, Equatable {
    case message(String)
    public var errorDescription: String? {
        if case .message(let m) = self { return m }
        return nil
    }
    public var text: String { errorDescription ?? "" }
}

/// One track to import, before it is matched to a playable song.
public struct ImportEntry: Sendable, Hashable {
    public var title: String
    public var artist: String
    public var album: String = ""
    public var durationSec: Int = 0
    /// Set when the source already names a YouTube video (shared playlists, m3u links).
    public var videoID: String?
    public var artworkURL: URL?
    /// m3u entry that pointed at a file on disk (cannot be read on iOS).
    public var fromLocalPath: Bool = false
}

public enum SpotifyLinkKind: Sendable, Equatable { case invalid, playlist, album }

public struct SpotifyEmbedPlaylist: Sendable {
    public var title: String
    public var entries: [ImportEntry]
    public var coverURL: URL?
}

public struct SharedPlaylistPayload: Sendable {
    public var title: String
    public var entries: [ImportEntry]
}

public enum PlaylistParsing {
    public static let spotifyEmbedTrackCap = 100
    static let maxLinkChars = 256 * 1024
    static let maxDecodedBytes = 2 * 1024 * 1024
    static let maxSharedTracks = 5000
    static let sharePrefix = "moodify://playlist/"

    // MARK: Spotify link (desktop parseSpotifyLink)

    /// Accepts open.spotify.com[/intl-xx]/playlist/<id>[?si=...] and spotify:playlist:<id>.
    public static func parseSpotifyLink(_ text: String) -> (kind: SpotifyLinkKind, id: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"^(?:https?://)?open\.spotify\.com/(?:embed/)?(?:intl-[A-Za-z-]+/)?(playlist|album)/([0-9A-Za-z]{22})(?:[/?#].*)?$"#,
            #"^spotify:(playlist|album):([0-9A-Za-z]{22})$"#,
        ]
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let m = re.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                  let kindRange = Range(m.range(at: 1), in: trimmed),
                  let idRange = Range(m.range(at: 2), in: trimmed) else { continue }
            let kind: SpotifyLinkKind = trimmed[kindRange].lowercased() == "playlist" ? .playlist : .album
            return (kind, String(trimmed[idRange]))
        }
        return (.invalid, "")
    }

    // MARK: Spotify embed page (desktop parseEmbedPlaylist)

    /// Reads props.pageProps.state.data.entity { name, trackList[] { uri, title, subtitle, duration } }
    /// from the embed page's __NEXT_DATA__ JSON. Returns nil when the page has no such data.
    public static func parseSpotifyEmbed(html: Data) -> SpotifyEmbedPlaylist? {
        let page = String(decoding: html, as: UTF8.self)
        guard let marker = page.range(of: "id=\"__NEXT_DATA__\""),
              let open = page.range(of: ">", range: marker.upperBound..<page.endIndex),
              let close = page.range(of: "</script>", range: open.upperBound..<page.endIndex),
              let json = try? JSONSerialization.jsonObject(with: Data(page[open.upperBound..<close.lowerBound].utf8)) as? [String: Any],
              let entity = (((((json["props"] as? [String: Any])?["pageProps"] as? [String: Any])?["state"] as? [String: Any])?["data"] as? [String: Any])?["entity"] as? [String: Any]),
              !entity.isEmpty else { return nil }

        var title = (entity["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = (entity["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

        let prefix = "spotify:track:"
        var entries: [ImportEntry] = []
        for item in entity["trackList"] as? [[String: Any]] ?? [] {
            guard let uri = item["uri"] as? String, uri.hasPrefix(prefix), uri.count > prefix.count,
                  let trackTitle = item["title"] as? String, !trackTitle.isEmpty else { continue }
            let artist = (item["subtitle"] as? String ?? "").replacingOccurrences(of: "\u{00A0}", with: " ")
            let ms = (item["duration"] as? NSNumber)?.intValue ?? 0
            entries.append(ImportEntry(title: trackTitle, artist: artist, durationSec: ms / 1000))
        }
        return SpotifyEmbedPlaylist(title: title, entries: entries, coverURL: largestCover(entity["coverArt"]))
    }

    /// coverArt.sources[] { url, width }; width is often null, then the first source is used.
    static func largestCover(_ coverArt: Any?) -> URL? {
        let sources = (coverArt as? [String: Any])?["sources"] as? [[String: Any]] ?? []
        let best = sources.max { ($0["width"] as? Int ?? 0) < ($1["width"] as? Int ?? 0) } ?? sources.first
        guard let raw = best?["url"] as? String, let url = URL(string: raw), url.scheme == "https" else { return nil }
        return url
    }

    // MARK: Moodify share link / file (desktop PlaylistShare.cpp)

    public static func isShareLink(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix(sharePrefix)
    }

    /// Mirrors decodeShareLink: moodify://playlist/<base64url of qCompress(json)>, or the legacy
    /// uncompressed JSON payload.
    public static func decodeShareLink(_ link: String) throws -> SharedPlaylistPayload {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > maxLinkChars { throw PlaylistImportError.message("playlist link is too large") }
        guard isShareLink(trimmed) else { throw PlaylistImportError.message("not a Moodify playlist link") }

        var b64 = String(trimmed.dropFirst(sharePrefix.count))
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        if b64.count % 4 == 1 { throw PlaylistImportError.message("corrupt playlist link") }
        b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
        guard let decoded = Data(base64Encoded: b64) else { throw PlaylistImportError.message("corrupt playlist link") }
        let bytes = [UInt8](decoded)

        let json: Data
        if bytes.first == UInt8(ascii: "{") {
            json = decoded
        } else {
            json = try qUncompress(bytes)
        }
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            return try decodeShareJSON(json)
        }
        if object["tr"] != nil { return try decodeLinkObject(object) }
        return try decodeShareJSON(json)
    }

    /// Qt qCompress layout: 4-byte big-endian size, then a zlib (RFC 1950) stream.
    static func qUncompress(_ bytes: [UInt8]) throws -> Data {
        guard bytes.count >= 4 + 2 + 4 else { throw PlaylistImportError.message("corrupt playlist link") }
        let declared = (Int(bytes[0]) << 24) | (Int(bytes[1]) << 16) | (Int(bytes[2]) << 8) | Int(bytes[3])
        if declared > maxDecodedBytes { throw PlaylistImportError.message("playlist link is too large") }
        let cmf = Int(bytes[4]), flg = Int(bytes[5])
        guard declared > 0, cmf & 0x0F == 8, (cmf << 8 | flg) % 31 == 0, flg & 0x20 == 0 else {
            throw PlaylistImportError.message("corrupt playlist link")
        }
        let deflate = Array(bytes[6..<(bytes.count - 4)])
        var out = [UInt8](repeating: 0, count: declared)
        let written = out.withUnsafeMutableBufferPointer { dst in
            deflate.withUnsafeBufferPointer { src in
                compression_decode_buffer(dst.baseAddress!, declared, src.baseAddress!, deflate.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == declared else { throw PlaylistImportError.message("corrupt playlist link") }
        return Data(out)
    }

    private static func int(_ value: Any?) -> Int {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return 0 }
        return n.intValue
    }

    private static func sharedEntry(source: String, id: String, title: String, artist: String,
                                    album: String, duration: Int, artwork: String?) -> ImportEntry {
        var entry = ImportEntry(title: title, artist: artist, album: album, durationSec: max(0, duration))
        if source != "spotify", isYouTubeVideoID(id), id != title { entry.videoID = id }
        if let artwork, let url = URL(string: artwork), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            entry.artworkURL = url
        }
        return entry
    }

    /// Compact v2 link payload: { v: 2, t: title, tr: [[source, id, title, artist, album, durationSec], ...] }.
    private static func decodeLinkObject(_ root: [String: Any]) throws -> SharedPlaylistPayload {
        guard int(root["v"]) == 2 else { throw PlaylistImportError.message("unsupported playlist link version") }
        let rows = root["tr"] as? [Any] ?? []
        if rows.count > maxSharedTracks { throw PlaylistImportError.message("playlist has too many tracks") }
        var entries: [ImportEntry] = []
        for row in rows {
            guard let f = row as? [Any], f.count >= 4 else { continue }
            let title = f[2] as? String ?? ""
            if title.isEmpty { continue }
            entries.append(sharedEntry(source: f[0] as? String ?? "", id: f[1] as? String ?? "", title: title,
                                       artist: f[3] as? String ?? "",
                                       album: f.count > 4 ? f[4] as? String ?? "" : "",
                                       duration: f.count > 5 ? int(f[5]) : 0, artwork: nil))
        }
        return SharedPlaylistPayload(title: root["t"] as? String ?? "", entries: entries)
    }

    /// .moodify-playlist.json: { format: "moodify-playlist", version: 1, title, tracks: [{ s, id, t, a, al, d, art }] }.
    public static func decodeShareJSON(_ json: Data) throws -> SharedPlaylistPayload {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw PlaylistImportError.message("not a playlist file")
        }
        guard root["format"] as? String == "moodify-playlist" else {
            throw PlaylistImportError.message("not a Moodify playlist file")
        }
        guard int(root["version"]) == 1 else { throw PlaylistImportError.message("unsupported playlist version") }
        let rows = root["tracks"] as? [Any] ?? []
        if rows.count > maxSharedTracks { throw PlaylistImportError.message("playlist has too many tracks") }
        var entries: [ImportEntry] = []
        for row in rows {
            guard let o = row as? [String: Any], let title = o["t"] as? String, !title.isEmpty else { continue }
            entries.append(sharedEntry(source: o["s"] as? String ?? "", id: o["id"] as? String ?? "", title: title,
                                       artist: o["a"] as? String ?? "", album: o["al"] as? String ?? "",
                                       duration: int(o["d"]), artwork: o["art"] as? String))
        }
        return SharedPlaylistPayload(title: root["title"] as? String ?? "", entries: entries)
    }

    /// Any Moodify playlist input: a moodify:// link, or the JSON file contents.
    public static func isShareFileContents(_ data: Data) -> Bool {
        guard let first = data.first(where: { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 || $0 == 0xEF || $0 == 0xBB || $0 == 0xBF) }) else { return false }
        return first == UInt8(ascii: "{")
    }

    // MARK: YouTube ids

    public static func isYouTubeVideoID(_ s: String) -> Bool {
        guard s.utf8.count == 11 else { return false }
        return s.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || $0 == 45 || $0 == 95 }
    }

    static func youTubeVideoID(inURLString s: String) -> String? {
        let pattern = #"^https?://(?:www\.|m\.|music\.)?(?:youtu\.be/|youtube\.com/(?:watch\?(?:[^#]*&)?v=|embed/|shorts/|v/))([A-Za-z0-9_-]{11})"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    // MARK: m3u (desktop LocalFileImporter::parsePlaylist)

    static let audioExtensions: Set<String> = ["mp3", "flac", "wav", "ogg", "m4a", "aac", "opus", "wma", "aif", "aiff", "webm"]

    /// "01. Artist - Title" / "Artist - Title" / "Title"; a leading track number is not part of the title.
    static func splitFileName(_ fileName: String) -> (artist: String, title: String) {
        var base = fileName
        if let re = try? NSRegularExpression(pattern: #"^0*\d{1,3}\s*[-._]\s+"#),
           let m = re.firstMatch(in: base, range: NSRange(base.startIndex..., in: base)),
           let r = Range(m.range, in: base) {
            base.removeSubrange(r)
        }
        var artist = "", title = ""
        if let sep = base.range(of: " - "), sep.lowerBound > base.startIndex {
            artist = base[..<sep.lowerBound].trimmingCharacters(in: .whitespaces)
            title = base[sep.upperBound...].trimmingCharacters(in: .whitespaces)
        } else {
            title = base.trimmingCharacters(in: .whitespaces)
        }
        if title.isEmpty { title = fileName.trimmingCharacters(in: .whitespaces) }
        return (artist, title)
    }

    static func completeBaseName(ofPath path: String) -> String {
        let name = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return name }
        return String(name[..<dot])
    }

    static func pathExtension(_ s: String) -> String {
        guard let dot = s.lastIndex(of: ".") else { return "" }
        return s[s.index(after: dot)...].lowercased()
    }

    /// Lines: #EXTINF:<sec>,<Artist> - <Title> followed by a path, a URL, or a bare "Artist - Title".
    public static func parseM3U(_ contents: String) -> [ImportEntry] {
        var entries: [ImportEntry] = []
        var pendingArtist = "", pendingTitle = ""
        var pendingDuration = 0

        for rawLine in contents.replacingOccurrences(of: "\u{FEFF}", with: "").split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                if line.lowercased().hasPrefix("#extinf:") {
                    let body = String(line.dropFirst(8))
                    if let comma = body.firstIndex(of: ",") {
                        pendingDuration = max(0, Int(body[..<comma].trimmingCharacters(in: .whitespaces)) ?? 0)
                        let label = body[body.index(after: comma)...].trimmingCharacters(in: .whitespaces)
                        if let sep = label.range(of: " - "), sep.lowerBound > label.startIndex {
                            pendingArtist = label[..<sep.lowerBound].trimmingCharacters(in: .whitespaces)
                            pendingTitle = label[sep.upperBound...].trimmingCharacters(in: .whitespaces)
                        } else {
                            pendingArtist = ""
                            pendingTitle = label
                        }
                    }
                }
                continue
            }

            var entry = ImportEntry(title: "", artist: "", durationSec: pendingDuration)
            var target = line
            if target.lowercased().hasPrefix("file://") {
                target = String(target.dropFirst(7)).removingPercentEncoding ?? String(target.dropFirst(7))
            }
            let isWebURL = target.lowercased().hasPrefix("http://") || target.lowercased().hasPrefix("https://")
            let linkedVideoID = isWebURL ? youTubeVideoID(inURLString: target) : nil
            entry.videoID = linkedVideoID
            let looksLikePath = target.contains("/") || target.contains("\\") || audioExtensions.contains(pathExtension(target))
            if looksLikePath {
                entry.fromLocalPath = !isWebURL
                if !pendingTitle.isEmpty {
                    entry.artist = pendingArtist
                    entry.title = pendingTitle
                } else {
                    let parts = splitFileName(completeBaseName(ofPath: target))
                    entry.artist = parts.artist
                    entry.title = parts.title
                }
            } else {
                entry.artist = pendingArtist
                entry.title = pendingTitle
                if entry.title.isEmpty {
                    if let sep = target.range(of: " - "), sep.lowerBound > target.startIndex {
                        entry.artist = target[..<sep.lowerBound].trimmingCharacters(in: .whitespaces)
                        entry.title = target[sep.upperBound...].trimmingCharacters(in: .whitespaces)
                    } else {
                        entry.title = target
                    }
                }
            }
            if linkedVideoID != nil, pendingTitle.isEmpty { entry.title = "YouTube video" }
            if !entry.title.isEmpty { entries.append(entry) }
            pendingArtist = ""; pendingTitle = ""; pendingDuration = 0
        }
        return entries
    }

    // MARK: Matching a track to a YouTube Music song

    public struct Candidate: Sendable {
        public var title: String
        public var artists: [String]
        public var durationSec: Int?
        public init(title: String, artists: [String], durationSec: Int?) {
            self.title = title; self.artists = artists; self.durationSec = durationSec
        }
    }

    static func normalize(_ text: String) -> String {
        func clean(_ s: String, stripExtras: Bool) -> String {
            var t = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            if stripExtras {
                t = t.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
                if let dash = t.range(of: " - ") {
                    let suffix = String(t[dash.upperBound...])
                    if suffix.range(of: #"remaster|version|mix|edit|live|mono|stereo|from |deluxe|bonus|acoustic|demo"#, options: .regularExpression) != nil {
                        t = String(t[..<dash.lowerBound])
                    }
                }
                t = t.replacingOccurrences(of: #"\b(?:feat|ft|featuring)\b\.?.*$"#, with: " ", options: .regularExpression)
            }
            t = t.replacingOccurrences(of: "&", with: " and ")
            t = t.replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            return t.trimmingCharacters(in: .whitespaces)
        }
        let stripped = clean(text, stripExtras: true)
        return stripped.isEmpty ? clean(text, stripExtras: false) : stripped
    }

    static func artistParts(_ artist: String) -> [String] {
        let lowered = artist.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let separated = lowered.replacingOccurrences(of: #"\s*(?:,|;|/|&|\bfeat\b\.?|\bft\b\.?|\bfeaturing\b|\band\b|\bwith\b)\s*"#,
                                                     with: "|", options: .regularExpression)
        var parts = separated.split(separator: "|").map { normalize(String($0)) }.filter { !$0.isEmpty }
        let whole = normalize(artist)
        if !whole.isEmpty { parts.append(whole) }
        return parts
    }

    private static func containsWords(_ haystack: String, _ needle: String) -> Bool {
        !needle.isEmpty && " \(haystack) ".contains(" \(needle) ")
    }

    /// Higher is better; nil means "not the same song". Title must match, an artist must match
    /// when the entry names one, and a duration more than 30 seconds off rejects the candidate.
    public static func matchScore(entry: ImportEntry, candidate: Candidate) -> Double? {
        let a = normalize(entry.title), b = normalize(candidate.title)
        guard !a.isEmpty, !b.isEmpty else { return nil }

        let titleScore: Double
        if a == b {
            titleScore = 1
        } else if containsWords(b, a) || containsWords(a, b) {
            titleScore = 0.85
        } else {
            let ta = Set(a.split(separator: " ")), tb = Set(b.split(separator: " "))
            let union = ta.union(tb).count
            titleScore = union == 0 ? 0 : Double(ta.intersection(tb).count) / Double(union)
        }

        let wantedArtists = artistParts(entry.artist)
        var artistScore = 0.0
        if wantedArtists.isEmpty {
            guard titleScore >= 0.85 else { return nil }
        } else {
            guard titleScore >= 0.6 else { return nil }
            let have = candidate.artists.map(normalize)
            let haveJoined = have.joined(separator: " | ")
            let wholeWanted = normalize(entry.artist)
            let hit = wantedArtists.contains { containsWords(haveJoined, $0) || have.contains { containsWords(wholeWanted, $0) } }
            guard hit else { return nil }
            artistScore = 2
        }

        var durationScore = 0.0
        if entry.durationSec > 0, let d = candidate.durationSec, d > 0 {
            let diff = abs(entry.durationSec - d)
            if diff > 30 { return nil }
            durationScore = diff <= 3 ? 1.0 : diff <= 6 ? 0.6 : diff <= 10 ? 0.2 : -0.5
        }
        return titleScore * 3 + artistScore + durationScore
    }

    public static func bestCandidateIndex(entry: ImportEntry, candidates: [Candidate]) -> Int? {
        var best: (index: Int, score: Double)?
        for (i, c) in candidates.enumerated() {
            guard let s = matchScore(entry: entry, candidate: c) else { continue }
            if best == nil || s > best!.score { best = (i, s) }
        }
        return best?.index
    }
}

// MARK: - Pure parsing (end)

// MARK: - Importer

public struct PlaylistImportProgress: Equatable, Sendable {
    public var title: String
    public var step: String
    public var done: Int
    public var total: Int
    public var matched: Int
}

public struct PlaylistImportSummary: Equatable, Sendable {
    public var playlistID: String
    public var title: String
    public var imported: Int
    public var total: Int
    public var notes: [String]
    public var headline: String { "Imported \(imported) of \(total) songs" }
}

public enum PlaylistImportPhase: Equatable, Sendable {
    case idle
    case working(PlaylistImportProgress)
    case finished(PlaylistImportSummary)
    case failed(String)
}

@MainActor
public final class PlaylistImporter: ObservableObject {
    @Published public private(set) var phase: PlaylistImportPhase = .idle

    private let library: LibraryStore
    private let innerTube: InnerTubeClient
    private var task: Task<Void, Never>?

    private static let searchConcurrency = 3
    private static let queueBatch = 50

    public init(library: LibraryStore, innerTube: InnerTubeClient) {
        self.library = library
        self.innerTube = innerTube
    }

    public var isWorking: Bool {
        if case .working = phase { return true }
        return false
    }

    // MARK: Entry points

    public func importSpotify(link: String) {
        guard !isWorking else { return }
        let parsed = PlaylistParsing.parseSpotifyLink(link)
        switch parsed.kind {
        case .invalid:
            phase = .failed("That doesn't look like a Spotify playlist link. Use a link like https://open.spotify.com/playlist/... or spotify:playlist:...")
        case .album:
            phase = .failed("Albums can't be imported yet. Paste a playlist link.")
        case .playlist:
            let id = parsed.id
            run(title: "Spotify playlist", step: "Reading the playlist from Spotify") {
                let playlist = try await Self.fetchSpotifyPlaylist(id: id)
                var notes: [String] = []
                if playlist.entries.count >= PlaylistParsing.spotifyEmbedTrackCap {
                    notes.append("Without a Spotify sign-in, Moodify can read only the first \(PlaylistParsing.spotifyEmbedTrackCap) songs of a playlist, so this one may be missing some.")
                }
                return Prepared(title: playlist.title.isEmpty ? "Spotify playlist" : playlist.title,
                                entries: playlist.entries, notes: notes, coverURL: playlist.coverURL)
            }
        }
    }

    /// A moodify://playlist/... link typed in or opened from outside the app.
    /// A Spotify link pasted here is imported as a Spotify playlist.
    public func importLink(_ text: String) {
        guard !isWorking else { return }
        if PlaylistParsing.isShareLink(text) {
            importShareLink(text)
        } else if PlaylistParsing.parseSpotifyLink(text).kind != .invalid {
            importSpotify(link: text)
        } else {
            phase = .failed("That is not a Moodify or Spotify playlist link. Moodify links start with moodify://playlist/")
        }
    }

    public func importShareLink(_ link: String) {
        guard !isWorking else { return }
        do {
            let shared = try PlaylistParsing.decodeShareLink(link)
            startShared(shared)
        } catch {
            phase = .failed(Self.sentence((error as? PlaylistImportError)?.text ?? error.localizedDescription))
        }
    }

    /// File chosen in the Files app: .m3u/.m3u8 or a .moodify-playlist.json shared playlist.
    public func importFile(_ result: Result<URL, Error>) {
        guard !isWorking else { return }
        guard case .success(let url) = result else {
            phase = .failed("Could not read that file.")
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            phase = .failed("Could not read that file.")
            return
        }
        let ext = url.pathExtension.lowercased()
        if ext == "json" || (ext != "m3u" && ext != "m3u8" && PlaylistParsing.isShareFileContents(data)) {
            do {
                startShared(try PlaylistParsing.decodeShareJSON(data))
            } catch {
                phase = .failed(Self.sentence((error as? PlaylistImportError)?.text ?? error.localizedDescription))
            }
            return
        }
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        let entries = PlaylistParsing.parseM3U(text)
        guard !entries.isEmpty else {
            phase = .failed("No tracks found in that file.")
            return
        }
        let name = PlaylistParsing.completeBaseName(ofPath: url.lastPathComponent)
        let title = name.isEmpty ? "Imported" : name
        var importNotes: [String] = []
        let local = entries.filter(\.fromLocalPath).count
        if local > 0 {
            importNotes.append("\(local) of the songs pointed to files on another device. Moodify cannot read those files here, so it matched them to YouTube Music by their names.")
        }
        let notes = importNotes
        run(title: title, step: "Reading the playlist") {
            Prepared(title: title, entries: entries, notes: notes)
        }
    }

    /// Stops a running import. Nothing is added to the library.
    public func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    /// Closes the result of a finished or failed import.
    public func dismiss() {
        guard !isWorking else { return }
        phase = .idle
    }

    // MARK: Pipeline

    private struct Prepared: Sendable {
        var title: String
        var entries: [ImportEntry]
        var notes: [String]
        var coverURL: URL? = nil
    }

    private func startShared(_ shared: SharedPlaylistPayload) {
        guard !shared.entries.isEmpty else {
            phase = .failed("No tracks found in that playlist.")
            return
        }
        let title = shared.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = title.isEmpty ? "Shared playlist" : title
        run(title: name, step: "Reading the playlist") {
            Prepared(title: name, entries: shared.entries, notes: [])
        }
    }

    private func run(title: String, step: String, prepare: @escaping @Sendable () async throws -> Prepared) {
        task?.cancel()
        phase = .working(PlaylistImportProgress(title: title, step: step, done: 0, total: 0, matched: 0))
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let prepared = try await prepare()
                try Task.checkCancellation()
                guard !prepared.entries.isEmpty else {
                    throw PlaylistImportError.message("That playlist has no songs to import.")
                }
                let summary = try await self.resolveAndCreate(prepared)
                try Task.checkCancellation()
                self.phase = .finished(summary)
                NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.localPlaylist(summary.playlistID))
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                self.phase = .failed((error as? PlaylistImportError)?.text ?? error.localizedDescription)
            }
        }
    }

    private func setProgress(_ title: String, step: String, done: Int, total: Int, matched: Int) {
        guard !Task.isCancelled else { return }
        phase = .working(PlaylistImportProgress(title: title, step: step, done: done, total: total, matched: matched))
    }

    private enum MatchOutcome: Sendable {
        case song(MediaSong)
        case none
        case failed
    }

    private func resolveAndCreate(_ prepared: Prepared) async throws -> PlaylistImportSummary {
        let entries = prepared.entries
        let total = entries.count
        var resolved = [MediaSong?](repeating: nil, count: total)
        var done = 0, matched = 0
        var searchFailures = 0

        // Entries that already name a YouTube video: read their metadata directly.
        let direct = entries.indices.filter { entries[$0].videoID != nil }
        for start in stride(from: 0, to: direct.count, by: Self.queueBatch) {
            let chunk = Array(direct[start..<min(start + Self.queueBatch, direct.count)])
            setProgress(prepared.title, step: "Reading songs", done: done, total: total, matched: matched)
            let found = (try? await innerTube.getQueue(videoIds: chunk.compactMap { entries[$0].videoID })) ?? []
            try Task.checkCancellation()
            let byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in chunk {
                let id = entries[i].videoID!
                resolved[i] = byID[id] ?? Self.fallbackSong(for: entries[i], id: id)
                matched += 1
            }
            done += chunk.count
        }

        // Everything else: search YouTube Music songs by title and artist.
        let toSearch = entries.indices.filter { entries[$0].videoID == nil }
        setProgress(prepared.title, step: "Matching songs on YouTube Music", done: done, total: total, matched: matched)
        let innerTube = self.innerTube
        await withTaskGroup(of: (Int, MatchOutcome).self) { group in
            var next = 0
            func enqueue() {
                guard next < toSearch.count else { return }
                let index = toSearch[next]
                let entry = entries[index]
                next += 1
                group.addTask { (index, await Self.searchMatch(entry: entry, innerTube: innerTube)) }
            }
            for _ in 0..<Self.searchConcurrency { enqueue() }
            for await (index, outcome) in group {
                if Task.isCancelled { group.cancelAll(); break }
                switch outcome {
                case .song(let song): resolved[index] = song; matched += 1
                case .none: break
                case .failed: searchFailures += 1
                }
                done += 1
                setProgress(prepared.title, step: "Matching songs on YouTube Music", done: done, total: total, matched: matched)
                enqueue()
            }
        }
        try Task.checkCancellation()

        var songs: [MediaSong] = []
        var seen = Set<String>()
        var repeats = 0
        for song in resolved.compactMap({ $0 }) {
            if seen.insert(song.id).inserted { songs.append(song) } else { repeats += 1 }
        }
        guard !songs.isEmpty else {
            if searchFailures > 0 {
                throw PlaylistImportError.message("Could not reach YouTube Music. Check your connection and try again.")
            }
            throw PlaylistImportError.message("No songs could be matched on YouTube Music.")
        }

        var notes = prepared.notes
        let unmatched = total - matched
        if unmatched > 0 {
            notes.append("\(unmatched) \(unmatched == 1 ? "song was" : "songs were") skipped because no close match was found on YouTube Music.")
        }
        if searchFailures > 0 {
            notes.append("\(searchFailures) \(searchFailures == 1 ? "search" : "searches") failed, so those songs were skipped.")
        }
        if repeats > 0 { notes.append("Repeats skipped: \(repeats).") }

        let playlist = library.createPlaylist(title: prepared.title, songs: songs)
        if let cover = prepared.coverURL {
            playlist.thumbnailURLString = cover.absoluteString
            library.save()
        }
        return PlaylistImportSummary(playlistID: playlist.id, title: prepared.title, imported: songs.count,
                                     total: total, notes: notes)
    }

    // MARK: Network

    nonisolated private static func fetchSpotifyPlaylist(id: String) async throws -> SpotifyEmbedPlaylist {
        guard let url = URL(string: "https://open.spotify.com/embed/playlist/\(id)") else {
            throw PlaylistImportError.message("That is not a valid Spotify playlist link.")
        }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw PlaylistImportError.message("Could not reach Spotify (\(error.localizedDescription)).")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if status == 404 || status == 400 {
            throw PlaylistImportError.message("Spotify could not find that playlist. It may be private or deleted.")
        }
        guard (200..<300).contains(status) else {
            throw PlaylistImportError.message("Could not reach Spotify (HTTP \(status)).")
        }
        guard let playlist = PlaylistParsing.parseSpotifyEmbed(html: data) else {
            throw PlaylistImportError.message("Spotify returned an unexpected page for that playlist.")
        }
        if playlist.entries.isEmpty { throw PlaylistImportError.message("That playlist has no songs to import.") }
        return playlist
    }

    nonisolated private static func searchMatch(entry: ImportEntry, innerTube: InnerTubeClient) async -> MatchOutcome {
        let query = [entry.title, entry.artist].filter { !$0.isEmpty }.joined(separator: " ")
        do {
            let result = try await innerTube.search(query: query, filter: .song)
            var songs = result.songs
            if let top = result.topResultSong, !songs.contains(where: { $0.id == top.id }) { songs.insert(top, at: 0) }
            let candidates = songs.map {
                PlaylistParsing.Candidate(title: $0.title, artists: $0.artists.map(\.name), durationSec: $0.durationSec)
            }
            if let i = PlaylistParsing.bestCandidateIndex(entry: entry, candidates: candidates) { return .song(songs[i]) }
            return .none
        } catch {
            return .failed
        }
    }

    nonisolated private static func fallbackSong(for entry: ImportEntry, id: String) -> MediaSong {
        let names = PlaylistParsing.artistNames(entry.artist)
        return MediaSong(id: id, title: entry.title, artists: names.map { ArtistRef(id: $0, name: $0) },
                         durationSec: entry.durationSec > 0 ? entry.durationSec : nil,
                         thumbnailURL: entry.artworkURL ?? URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg"))
    }

    nonisolated private static func sentence(_ text: String) -> String {
        guard let first = text.first else { return "Could not import that playlist." }
        let capital = first.uppercased() + text.dropFirst()
        return capital.hasSuffix(".") ? capital : capital + "."
    }
}

extension PlaylistParsing {
    /// Display names from a "A, B" artist string.
    static func artistNames(_ artist: String) -> [String] {
        artist.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
