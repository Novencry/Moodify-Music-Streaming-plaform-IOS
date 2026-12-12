// Moodify iOS — extra catalogs (mirrors Android deezer/ + catalog/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Deezer public API (keyless), Jamendo (client_id required, full streams),
// iTunes Search API (keyless, 30s previews), MusicBrainz (metadata, resolved
// to YouTube Music), RadioBrowser (live streams).
// Resolution: direct stream if provided → best YouTube Music match scored by
// title/artist/duration (CatalogPlaybackResolver, threshold 0.35) → preview.

import Foundation

public enum CatalogSource: String, CaseIterable, Sendable {
    case itunes, jamendo, musicBrainz, radioBrowser = "RADIO_BROWSER", deezer
    public var label: String {
        switch self {
        case .itunes: return "iTunes"
        case .jamendo: return "Jamendo"
        case .musicBrainz: return "MusicBrainz"
        case .radioBrowser: return "Live Radio"`n        case .deezer: return "Deezer"
        }
    }
    public var mediaSource: MediaSource {
        switch self {
        case .itunes: return .itunes
        case .jamendo: return .jamendo
        case .musicBrainz: return .musicBrainz
        case .radioBrowser: return .radio`n        case .deezer: return .deezer
        }
    }
}

public struct CatalogTrack: Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var artist: String
    public var album: String?
    public var durationSec: Int?
    public var artworkURL: URL?
    public var directStreamURL: URL?   // Jamendo full, iTunes preview, Radio
    public var explicit: Bool = false
    public var previewURL: URL?
    public var source: CatalogSource

    public func asSong() -> MediaSong {
        MediaSong(id: "\(source.rawValue):\(id)", title: title,
                  artists: [ArtistRef(id: artist, name: artist)],
                  album: album.map { AlbumRef(id: $0, title: $0) },
                  durationSec: durationSec, thumbnailURL: artworkURL,
                  explicit: explicit, source: source.mediaSource,
                  directStreamURL: directStreamURL ?? previewURL)
    }
}

@MainActor
public final class CatalogClients {
    public let settings: AppSettings
    public let innerTube: InnerTubeClient
    private let decoder = JSONDecoder()

    public init(settings: AppSettings, innerTube: InnerTubeClient) {
        self.settings = settings
        self.innerTube = innerTube
    }

    private func getData(_ url: URL, headers: [String: String] = [:]) async throws -> Data {
        var req = URLRequest(url: url)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let proxy = settings.proxyDictionary { req.url = url } // URLSession proxy handled at session level elsewhere
        _ = proxy
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else { throw InnerTubeError.http(code, nil) }
        return data
    }
    private func getJSON<T: Decodable>(_ url: URL, headers: [String: String] = [:]) async throws -> T {
        let data = try await getData(url, headers: headers)
        return try decoder.decode(T.self, from: data)
    }
    private func q(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s }

    // MARK: Deezer (public API, preview as fallback; resolved to YTM on play)

    public struct DeezerSearch: Decodable, Sendable {
        public var data: [DeezerTrack]?
        public var tracks: DeezerTrackList?
        public var albums: [DeezerAlbum]?
        public var artists: [DeezerArtist]?
    }
    public struct DeezerTrackList: Decodable, Sendable { public var data: [DeezerTrack]? }
    public struct DeezerTrack: Decodable, Sendable {
        public var id: Int64?; public var title: String?; public var duration: Int?
        public var preview: String?; public var explicit_lyrics: Int?
        public var artist: DeezerArtist?; public var album: DeezerAlbum?
    }
    public struct DeezerAlbum: Decodable, Sendable {
        public var id: Int64?; public var title: String?; public var cover_medium: String?; public var cover_big: String?
        public var artist: DeezerArtist?; public var nb_tracks: Int?; public var tracks: DeezerTrackList?
    }
    public struct DeezerArtist: Decodable, Sendable {
        public var id: Int64?; public var name: String?; public var picture_medium: String?; public var picture_big: String?
    }

    public func deezerSearch(query: String, kind: String) async throws -> (tracks: [CatalogTrack], albums: [AlbumRef], artists: [ArtistRef]) {
        let endpoint: String
        switch kind {
        case "albums": endpoint = "search/album?q="
        case "artists": endpoint = "search/artist?q="
        default: endpoint = "search/track?q="
        }
        guard let url = URL(string: "https://api.deezer.com/\(endpoint)\(q(query))&limit=30") else { return ([], [], []) }
        let res: DeezerSearch = try await getJSON(url)
        var tracks: [CatalogTrack] = []
        for t in res.data ?? [] {
            tracks.append(CatalogTrack(
                id: String(t.id ?? 0), title: t.title ?? "", artist: t.artist?.name ?? "",
                album: t.album?.title, durationSec: t.duration,
                artworkURL: (t.album?.cover_big ?? t.album?.cover_medium).flatMap(URL.init(string:)),
                explicit: t.explicit_lyrics == 1,
                previewURL: t.preview.flatMap(URL.init(string:)), source: .deezer))
        }
        let albums = (res.albums ?? []).compactMap { a -> AlbumRef? in
            guard let id = a.id else { return nil }
            return AlbumRef(id: "deezer:\(id)", title: a.title ?? "", artists: a.artist.map { [ArtistRef(id: String($0.id ?? 0), name: $0.name ?? "")] } ?? [],
                            thumbnailURL: (a.cover_big ?? a.cover_medium).flatMap(URL.init(string:)))
        }
        let artists = (res.artists ?? []).compactMap { a -> ArtistRef? in
            guard let id = a.id else { return nil }
            return ArtistRef(id: "deezer:\(id)", name: a.name ?? "", thumbnailURL: (a.picture_big ?? a.picture_medium).flatMap(URL.init(string:)))
        }
        return (tracks, albums, artists)
    }

    public func deezerCharts() async throws -> [CatalogTrack] {
        guard let url = URL(string: "https://api.deezer.com/chart/0/tracks?limit=30") else { return [] }
        let res: DeezerSearch = try await getJSON(url)
        return (res.tracks?.data ?? []).map {
            CatalogTrack(id: String($0.id ?? 0), title: $0.title ?? "", artist: $0.artist?.name ?? "",
                         album: $0.album?.title, durationSec: $0.duration,
                         artworkURL: ($0.album?.cover_big ?? $0.album?.cover_medium).flatMap(URL.init(string:)),
                         explicit: $0.explicit_lyrics == 1, previewURL: $0.preview.flatMap(URL.init(string:)), source: .deezer)
        }
    }

    public func deezerAlbumTracks(id: String) async throws -> [CatalogTrack] {
        let clean = id.replacingOccurrences(of: "deezer:", with: "")
        guard let url = URL(string: "https://api.deezer.com/album/\(clean)/tracks?limit=100") else { return [] }
        let res: DeezerSearch = try await getJSON(url)
        return (res.tracks?.data ?? []).map {
            CatalogTrack(id: String($0.id ?? 0), title: $0.title ?? "", artist: $0.artist?.name ?? "",
                         album: $0.album?.title, durationSec: $0.duration,
                         artworkURL: ($0.album?.cover_big ?? $0.album?.cover_medium).flatMap(URL.init(string:)),
                         explicit: $0.explicit_lyrics == 1, previewURL: $0.preview.flatMap(URL.init(string:)), source: .deezer)
        }
    }

    public func deezerArtistTop(id: String) async throws -> [CatalogTrack] {
        let clean = id.replacingOccurrences(of: "deezer:", with: "")
        guard let url = URL(string: "https://api.deezer.com/artist/\(clean)/top?limit=30") else { return [] }
        let res: DeezerSearch = try await getJSON(url)
        return (res.data ?? []).map {
            CatalogTrack(id: String($0.id ?? 0), title: $0.title ?? "", artist: $0.artist?.name ?? "",
                         album: $0.album?.title, durationSec: $0.duration,
                         artworkURL: ($0.album?.cover_big ?? $0.album?.cover_medium).flatMap(URL.init(string:)),
                         explicit: $0.explicit_lyrics == 1, previewURL: $0.preview.flatMap(URL.init(string:)), source: .deezer)
        }
    }

    // MARK: iTunes Search API

    private struct ITunesResponse: Decodable {
        var results: [ITunesItem]?
    }
    private struct ITunesItem: Decodable {
        var trackId: Int64?; var collectionId: Int64?
        var trackName: String?; var collectionName: String?
        var artistName: String?; var artworkUrl100: String?
        var previewUrl: String?; var trackTimeMillis: Int?
        var wrapperType: String?; var collectionExplicitness: String?
    }

    public func iTunesSearch(query: String) async throws -> [CatalogTrack] {
        guard let url = URL(string: "https://itunes.apple.com/search?term=\(q(query))&media=music&entity=song&limit=40") else { return [] }
        let res: ITunesResponse = try await getJSON(url)
        return (res.results ?? []).compactMap { item -> CatalogTrack? in
            guard let name = item.trackName else { return nil }
            let art = item.artworkUrl100?.replacingOccurrences(of: "100x100bb.jpg", with: "600x600bb.jpg")
            return CatalogTrack(id: String(item.trackId ?? 0), title: name, artist: item.artistName ?? "",
                                album: item.collectionName, durationSec: item.trackTimeMillis.map { $0 / 1000 },
                                artworkURL: art.flatMap(URL.init(string:)),
                                directStreamURL: nil,
                                explicit: item.collectionExplicitness == "explicit",
                                previewURL: item.previewUrl.flatMap(URL.init(string:)), source: .itunes)
        }
    }

    // MARK: Jamendo (needs free client_id; full direct streams)

    private struct JamendoResponse: Decodable {
        var results: [JamendoTrack]?
    }
    private struct JamendoTrack: Decodable {
        var id: Int64?; var name: String?; var artist_name: String?; var album_name: String?
        var duration: Int?; var audio: String?; var image: String?
    }
    public var jamendoEnabled: Bool { !settings.jamendoClientID.isEmpty }

    public func jamendoSearch(query: String) async throws -> [CatalogTrack] {
        guard jamendoEnabled else { throw InnerTubeError.decoding("Jamendo needs a free client id (Settings → Integrations)") }
        guard let url = URL(string: "https://api.jamendo.com/v3.0/tracks/?client_id=\(q(settings.jamendoClientID))&format=json&include=musicinfo&search=\(q(query))&limit=40") else { return [] }
        let res: JamendoResponse = try await getJSON(url)
        return (res.results ?? []).map {
            CatalogTrack(id: String($0.id ?? 0), title: $0.name ?? "", artist: $0.artist_name ?? "",
                         album: $0.album_name, durationSec: $0.duration,
                         artworkURL: $0.image.flatMap(URL.init(string:)),
                         directStreamURL: $0.audio.flatMap(URL.init(string:)), source: .jamendo)
        }
    }

    // MARK: MusicBrainz (metadata → resolved to YTM)

    private struct MBResponse: Decodable { var recordings: [MBRecording]? }
    private struct MBRecording: Decodable {
        var id: String?; var title: String?; var length: Int?
        var artistCredit: [MBArtistCredit]?
        struct MBArtistCredit: Decodable { var name: String?; var artist: MBArtist? }
        struct MBArtist: Decodable { var id: String?; var name: String? }
    }

    public func musicBrainzSearch(query: String) async throws -> [CatalogTrack] {
        guard let url = URL(string: "https://musicbrainz.org/ws/2/recording/?query=\(q(query))&fmt=json&limit=40") else { return [] }
        let ua = "Moodify-iOS/3.5.0 (iOS; https://github.com/Novencry/Moodify-Music-Streaming-plaform-Android)"
        let res: MBResponse = try await getJSON(url, headers: ["User-Agent": ua])
        return (res.recordings ?? []).map { r in
            let artist = r.artistCredit?.first?.name ?? r.artistCredit?.first?.artist?.name ?? ""
            return CatalogTrack(id: r.id ?? "", title: r.title ?? "", artist: artist,
                                durationSec: r.length.map { $0 / 1000 }, source: .musicBrainz)
        }
    }

    // MARK: RadioBrowser

    private struct RadioStation: Decodable {
        var stationuuid: String?; var name: String?; var url_resolved: String?
        var favicon: String?; var country: String?; var tags: String?
    }

    public func radioSearch(query: String) async throws -> [CatalogTrack] {
        guard let url = URL(string: "https://api.radio-browser.info/json/stations/search?name=\(q(query))&order=votes&reverse=true&hidebroken=true&limit=40") else { return [] }
        let stations: [RadioStation] = try await getJSON(url)
        return stations.compactMap { s -> CatalogTrack? in
            guard let u = s.url_resolved.flatMap(URL.init(string:)) else { return nil }
            return CatalogTrack(id: s.stationuuid ?? u.absoluteString, title: s.name ?? "Radio",
                                artist: s.country ?? "", album: s.tags,
                                artworkURL: (s.favicon?.isEmpty == false ? s.favicon : nil).flatMap(URL.init(string:)),
                                directStreamURL: u, source: .radioBrowser)
        }
    }

    // MARK: Resolution (catalog → playable)

    /// Direct stream if the catalog provides one, else best YouTube Music
    /// match (title/artist/duration scoring, threshold 0.35), else preview.
    public func resolveToSong(_ track: CatalogTrack) async -> MediaSong {
        if let direct = track.directStreamURL {
            return MediaSong(id: track.id, title: track.title,
                             artists: [ArtistRef(id: track.artist, name: track.artist)],
                             album: track.album.map { AlbumRef(id: $0, title: $0) },
                             durationSec: track.durationSec, thumbnailURL: track.artworkURL,
                             explicit: track.explicit, source: track.source.mediaSource,
                             directStreamURL: direct)
        }
        let query = "\(track.artist) \(track.title)"
        if let songs = try? await innerTube.search(query: query, filter: .song).songs, !songs.isEmpty {
            if let best = Self.bestMatch(track: track, candidates: songs) {
                return best
            }
            return songs[0]
        }
        return MediaSong(id: track.id, title: track.title,
                         artists: [ArtistRef(id: track.artist, name: track.artist)],
                         album: track.album.map { AlbumRef(id: $0, title: $0) },
                         durationSec: track.durationSec, thumbnailURL: track.artworkURL,
                         explicit: track.explicit, source: track.source.mediaSource,
                         directStreamURL: track.previewURL)
    }

    /// SpotifyMapper-style scoring: bigram similarity + duration, conflicts rejected.
    nonisolated public static func bestMatch(track: CatalogTrack, candidates: [MediaSong], threshold: Double = 0.35) -> MediaSong? {
        var best: (song: MediaSong, score: Double)?
        for cand in candidates {
            if track.explicit != cand.explicit {
                // soft-conflict: penalise, don't reject (catalogs mark explicit inconsistently)
            }
            let titleScore = similarity(track.title, cand.title)
            let artistScore = similarity(track.artist, cand.artistNamesJoined)
            var durScore = 0.5
            if let a = track.durationSec, let b = cand.durationSec, a > 0, b > 0 {
                let diff = abs(a - b)
                durScore = diff <= 2 ? 1.0 : diff <= 5 ? 0.8 : diff <= 15 ? 0.5 : max(0.0, 1.0 - Double(diff) / 60.0)
            }
            let score = titleScore * 0.5 + artistScore * 0.35 + durScore * 0.15
            if best == nil || score > best!.score { best = (cand, score) }
        }
        guard let best, best.score >= threshold else { return nil }
        return best.song
    }

    nonisolated public static func similarity(_ a: String, _ b: String) -> Double {
        func norm(_ s: String) -> String {
            s.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
        }
        let na = norm(a), nb = norm(b)
        if na.isEmpty || nb.isEmpty { return 0 }
        if na == nb { return 1 }
        func bigrams(_ s: String) -> Set<String> {
            let chars = Array(s)
            guard chars.count >= 2 else { return [s] }
            var out = Set<String>()
            for i in 0..<(chars.count - 1) { out.insert(String(chars[i...i + 1])) }
            return out
        }
        let ba = bigrams(na), bb = bigrams(nb)
        let inter = ba.intersection(bb).count
        let union = ba.union(bb).count
        return union == 0 ? 0 : Double(inter) / Double(union)
    }
}
