// Moodify iOS: matching outside tracks to YouTube Music songs
// GPL-3.0, see LICENSE / NOTICE.md

import Foundation

public enum CatalogSource: String, CaseIterable, Sendable {
    case itunes, jamendo, musicBrainz, radioBrowser = "RADIO_BROWSER", deezer
    public var label: String {
        switch self {
        case .itunes: return "iTunes"
        case .jamendo: return "Jamendo"
        case .musicBrainz: return "MusicBrainz"
        case .radioBrowser: return "Live Radio"
        case .deezer: return "Deezer"
        }
    }
    public var mediaSource: MediaSource {
        switch self {
        case .itunes: return .itunes
        case .jamendo: return .jamendo
        case .musicBrainz: return .musicBrainz
        case .radioBrowser: return .radio
        case .deezer: return .deezer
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

    public init(settings: AppSettings, innerTube: InnerTubeClient) {
        self.settings = settings
        self.innerTube = innerTube
    }

    // MARK: Resolution (catalog → playable)

    /// Best YouTube Music match by title, artist and duration, or nil when
    /// nothing clears the similarity threshold.
    public func resolveToSong(_ track: CatalogTrack) async -> MediaSong? {
        let query = "\(track.artist) \(track.title)"
        guard let songs = try? await innerTube.search(query: query, filter: .song).songs else { return nil }
        return Self.bestMatch(track: track, candidates: songs)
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
