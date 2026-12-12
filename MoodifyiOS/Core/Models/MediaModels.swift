// Moodify iOS — media domain models (mirrors Android `models/` + Room entities)
// GPL-3.0 — see LICENSE / NOTICE.md

import Foundation

/// Where a track came from. Mirrors Android's provider chain
/// (local/downloaded → cache → .arch modules → catalogs → InnerTube).
public enum MediaSource: String, Codable, CaseIterable, Sendable {
    case youtube
    case local
    case deezer
    case jamendo
    case itunes
    case musicBrainz
    case rssPodcast
    case spotify
    case module
    /// RadioBrowser live stream
    case radio
}

public struct ArtistRef: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var thumbnailURL: URL?

    public init(id: String, name: String, thumbnailURL: URL? = nil) {
        self.id = id
        self.name = name
        self.thumbnailURL = thumbnailURL
    }
}

public struct AlbumRef: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var artists: [ArtistRef]
    public var thumbnailURL: URL?
    public var year: Int?

    public init(id: String, title: String, artists: [ArtistRef] = [], thumbnailURL: URL? = nil, year: Int? = nil) {
        self.id = id
        self.title = title
        self.artists = artists
        self.thumbnailURL = thumbnailURL
        self.year = year
    }
}

/// A playable song/video. `id` is the YouTube videoId for YouTube tracks,
/// a file path/id for local files, or a provider id otherwise.
public struct MediaSong: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var artists: [ArtistRef]
    public var album: AlbumRef?
    public var durationSec: Int?
    public var thumbnailURL: URL?
    public var explicit: Bool = false
    public var isVideo: Bool = false
    public var source: MediaSource = .youtube
    /// Direct stream/file URL when known without resolution (Jamendo, iTunes
    /// preview, RadioBrowser, RSS enclosure, local file). nil ⇒ resolve via
    /// the provider chain (InnerTube `player` endpoint).
    public var directStreamURL: URL?
    /// Local filename inside the app's Downloads directory, when downloaded.
    public var downloadedFileName: String?
    /// RSS podcast resume position (seconds) — Android keeps per-episode positions.
    public var podcastResumeSec: Double?
    /// Set for podcast episodes; nil for songs.
    public var podcastID: String?

    public init(
        id: String, title: String, artists: [ArtistRef] = [], album: AlbumRef? = nil,
        durationSec: Int? = nil, thumbnailURL: URL? = nil, explicit: Bool = false,
        isVideo: Bool = false, source: MediaSource = .youtube, directStreamURL: URL? = nil,
        downloadedFileName: String? = nil, podcastResumeSec: Double? = nil, podcastID: String? = nil
    ) {
        self.id = id; self.title = title; self.artists = artists; self.album = album
        self.durationSec = durationSec; self.thumbnailURL = thumbnailURL
        self.explicit = explicit; self.isVideo = isVideo; self.source = source
        self.directStreamURL = directStreamURL; self.downloadedFileName = downloadedFileName
        self.podcastResumeSec = podcastResumeSec; self.podcastID = podcastID
    }

    public var duration: TimeInterval { TimeInterval(durationSec ?? 0) }
    public var artistNamesJoined: String { artists.map(\.name).joined(separator: ", ") }
    public var isDownloaded: Bool { downloadedFileName != nil }
}

public struct MediaPlaylist: Codable, Hashable, Identifiable, Sendable {
    public var id: String            // browseId (VL…/OLAK…) or local UUID
    public var title: String
    public var author: String?
    public var thumbnailURL: URL?
    public var songCount: Int?
    public var isLocal: Bool = false
    public var source: MediaSource = .youtube
    public var songs: [MediaSong] = []

    public init(id: String, title: String, author: String? = nil, thumbnailURL: URL? = nil,
                songCount: Int? = nil, isLocal: Bool = false, source: MediaSource = .youtube, songs: [MediaSong] = []) {
        self.id = id; self.title = title; self.author = author; self.thumbnailURL = thumbnailURL
        self.songCount = songCount; self.isLocal = isLocal; self.source = source; self.songs = songs
    }
}

public struct PodcastMeta: Codable, Hashable, Identifiable, Sendable {
    public var id: String            // browseId for YTM podcasts, feed URL for RSS
    public var title: String
    public var publisher: String?
    public var artworkURL: URL?
    public var isRSS: Bool = false
    public var feedURL: URL?

    public init(id: String, title: String, publisher: String? = nil, artworkURL: URL? = nil, isRSS: Bool = false, feedURL: URL? = nil) {
        self.id = id; self.title = title; self.publisher = publisher
        self.artworkURL = artworkURL; self.isRSS = isRSS; self.feedURL = feedURL
    }
}

public struct PodcastEpisode: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var descriptionText: String?
    public var publishedDate: Date?
    public var durationSec: Int?
    public var artworkURL: URL?
    public var audioURL: URL?        // RSS enclosure / resolved stream
    public var podcastID: String?

    public init(id: String, title: String, descriptionText: String? = nil, publishedDate: Date? = nil,
                durationSec: Int? = nil, artworkURL: URL? = nil, audioURL: URL? = nil, podcastID: String? = nil) {
        self.id = id; self.title = title; self.descriptionText = descriptionText
        self.publishedDate = publishedDate; self.durationSec = durationSec
        self.artworkURL = artworkURL; self.audioURL = audioURL; self.podcastID = podcastID
    }

    public func asSong() -> MediaSong {
        MediaSong(id: id, title: title, durationSec: durationSec, thumbnailURL: artworkURL,
                  source: .rssPodcast, directStreamURL: audioURL, podcastID: podcastID)
    }
}

/// One timed lyric line (LRC). `endSec` nil for plain LRC lines.
public struct LyricLine: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(startSec)-\(text)" }
    public var startSec: Double
    public var endSec: Double?
    public var text: String
    public var isBackgroundVocals: Bool = false
    /// Optional word-level timing for karaoke rendering (ENHANCED mode).
    public var words: [TimedWord] = []

    public init(startSec: Double, endSec: Double? = nil, text: String, isBackgroundVocals: Bool = false, words: [TimedWord] = []) {
        self.startSec = startSec; self.endSec = endSec; self.text = text
        self.isBackgroundVocals = isBackgroundVocals; self.words = words
    }
}

public struct TimedWord: Codable, Hashable, Sendable {
    public var startSec: Double
    public var endSec: Double
    public var text: String
    public init(startSec: Double, endSec: Double, text: String) {
        self.startSec = startSec; self.endSec = endSec; self.text = text
    }
}

public struct LyricsResult: Codable, Hashable, Sendable {
    public var provider: String
    public var lines: [LyricLine]
    public var plainText: String?
    public var isSynced: Bool

    public init(provider: String, lines: [LyricLine], plainText: String? = nil, isSynced: Bool = true) {
        self.provider = provider; self.lines = lines; self.plainText = plainText; self.isSynced = isSynced
    }
}

/// Home/feed section — mirrors Android generic YTM home sections.
public struct BrowseSection: Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String?
    public var songs: [MediaSong] = []
    public var albums: [AlbumRef] = []
    public var artists: [ArtistRef] = []
    public var playlists: [MediaPlaylist] = []
    public var podcasts: [PodcastMeta] = []
    public var browseId: String?     // "See all" target

    public init(id: String, title: String? = nil) { self.id = id; self.title = title }
    public var isEmpty: Bool { songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty && podcasts.isEmpty }
}

/// Audio quality tier — Android `audioQuality` + desktop cache-tier policy.
public enum AudioQuality: String, Codable, CaseIterable, Sendable {
    case auto, high, highest, low

    public var label: String {
        switch self {
        case .auto: return "Auto (recommended)"
        case .high: return "High"
        case .highest: return "Highest"
        case .low: return "Low (data saver)"
        }
    }
}

public enum RepeatMode: String, Codable, CaseIterable, Sendable {
    case off, all, one
}

public func formatClock(_ sec: Double) -> String {
    guard sec.isFinite, sec >= 0 else { return "0:00" }
    let s = Int(sec)
    let h = s / 3600, m = (s % 3600) / 60, r = s % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
}

public func formatDurationLong(_ sec: Int?) -> String {
    guard let sec, sec > 0 else { return "" }
    return formatClock(Double(sec))
}
