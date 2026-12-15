// Moodify iOS — SwiftData entities (mirror Android Room entities in db/entities/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android Room maps 1:1 roughly:
//   SongEntity→DBSong, ArtistEntity→DBArtist, AlbumEntity→DBAlbum,
//   PlaylistEntity→DBPlaylist, PlaylistSong→DBPlaylistSongMap,
//   LyricsEntity→DBLyrics, Event→DBEvent, PodcastEntity→DBPodcast,
//   SearchHistory→DBSearchHistory, FormatEntity→DBDownloadedFormat,
//   PlayCountEntity→ derived from events + DBSong.playCount cache.
// Denormalized ID/name arrays replace join tables (SongArtistMap etc.) to
// keep SwiftData models simple; backup/restore uses the same JSON shape.

import Foundation
import SwiftData

@Model
public final class DBSong {
    @Attribute(.unique) public var id: String
    public var title: String
    public var artistIDs: [String] = []
    public var artistNames: [String] = []
    public var albumID: String?
    public var albumTitle: String?
    public var durationSec: Int?
    public var thumbnailURLString: String?
    public var explicit: Bool = false
    public var isVideo: Bool = false
    public var sourceRaw: String = MediaSource.youtube.rawValue
    public var liked: Bool = false
    public var likedDate: Date?
    public var playCount: Int = 0
    public var lastPlayedDate: Date?
    public var createdDate: Date = Date()
    public var downloadedFileName: String?
    public var localFilePath: String?
    public var isLocal: Bool = false

    public init(id: String, title: String, artistIDs: [String] = [], artistNames: [String] = [],
                albumID: String? = nil, albumTitle: String? = nil, durationSec: Int? = nil,
                thumbnailURLString: String? = nil, explicit: Bool = false, isVideo: Bool = false,
                sourceRaw: String = MediaSource.youtube.rawValue, liked: Bool = false, likedDate: Date? = nil,
                playCount: Int = 0, lastPlayedDate: Date? = nil, downloadedFileName: String? = nil,
                localFilePath: String? = nil, isLocal: Bool = false) {
        self.id = id; self.title = title; self.artistIDs = artistIDs; self.artistNames = artistNames
        self.albumID = albumID; self.albumTitle = albumTitle; self.durationSec = durationSec
        self.thumbnailURLString = thumbnailURLString; self.explicit = explicit; self.isVideo = isVideo
        self.sourceRaw = sourceRaw; self.liked = liked; self.likedDate = likedDate
        self.playCount = playCount; self.lastPlayedDate = lastPlayedDate
        self.downloadedFileName = downloadedFileName; self.localFilePath = localFilePath; self.isLocal = isLocal
    }
}

@Model
public final class DBArtist {
    @Attribute(.unique) public var id: String
    public var name: String
    public var thumbnailURLString: String?
    public var subscribed: Bool = false

    public init(id: String, name: String, thumbnailURLString: String? = nil, subscribed: Bool = false) {
        self.id = id; self.name = name; self.thumbnailURLString = thumbnailURLString; self.subscribed = subscribed
    }
}

@Model
public final class DBAlbum {
    @Attribute(.unique) public var id: String
    public var title: String
    public var artistIDs: [String] = []
    public var artistNames: [String] = []
    public var thumbnailURLString: String?
    public var year: Int?

    public init(id: String, title: String, artistIDs: [String] = [], artistNames: [String] = [],
                thumbnailURLString: String? = nil, year: Int? = nil) {
        self.id = id; self.title = title; self.artistIDs = artistIDs; self.artistNames = artistNames
        self.thumbnailURLString = thumbnailURLString; self.year = year
    }
}

@Model
public final class DBPlaylist {
    @Attribute(.unique) public var id: String
    public var title: String
    public var author: String?
    public var thumbnailURLString: String?
    public var isLocal: Bool = false
    public var sourceRaw: String = MediaSource.youtube.rawValue
    public var browseID: String?
    public var createdDate: Date = Date()
    public var lastModifiedDate: Date = Date()
    public var hidden: Bool = false
    public var tagsCSV: String = ""

    public init(id: String, title: String, author: String? = nil, thumbnailURLString: String? = nil,
                isLocal: Bool = false, sourceRaw: String = MediaSource.youtube.rawValue, browseID: String? = nil,
                hidden: Bool = false, tagsCSV: String = "") {
        self.id = id; self.title = title; self.author = author; self.thumbnailURLString = thumbnailURLString
        self.isLocal = isLocal; self.sourceRaw = sourceRaw; self.browseID = browseID
        self.hidden = hidden; self.tagsCSV = tagsCSV
    }
    public var tags: [String] { tagsCSV.isEmpty ? [] : tagsCSV.components(separatedBy: "\u{1F}") }
}

@Model
public final class DBPlaylistSong {
    /// `${playlistID}|${songID}|${position}` — position kept in `position`.
    @Attribute(.unique) public var id: String
    public var playlistID: String
    public var songID: String
    public var position: Int

    public init(playlistID: String, songID: String, position: Int) {
        self.id = "\(playlistID)|\(songID)|\(position)"
        self.playlistID = playlistID; self.songID = songID; self.position = position
    }
}

@Model
public final class DBLyrics {
    @Attribute(.unique) public var songID: String
    public var provider: String
    public var text: String
    public var isSynced: Bool
    /// JSON-encoded [LyricLine], nil for plain text.
    public var linesJSON: String?
    public var fetchedDate: Date = Date()

    public init(songID: String, provider: String, text: String, isSynced: Bool, linesJSON: String? = nil) {
        self.songID = songID; self.provider = provider; self.text = text; self.isSynced = isSynced; self.linesJSON = linesJSON
    }
}

@Model
public final class DBLyricsSyncOffset {
    @Attribute(.unique) public var songID: String
    public var offsetMs: Int
    public init(songID: String, offsetMs: Int) { self.songID = songID; self.offsetMs = offsetMs }
}

@Model
public final class DBEvent {
    @Attribute(.unique) public var id: String   // UUID string
    public var songID: String
    public var timestamp: Date
    public var source: String = "local"        // local | remote

    public init(id: String = UUID().uuidString, songID: String, timestamp: Date = Date(), source: String = "local") {
        self.id = id; self.songID = songID; self.timestamp = timestamp; self.source = source
    }
}

@Model
public final class DBPodcast {
    @Attribute(.unique) public var id: String
    public var title: String
    public var publisher: String?
    public var artworkURLString: String?
    public var isRSS: Bool = false
    public var feedURLString: String?
    public var subscribed: Bool = true

    public init(id: String, title: String, publisher: String? = nil, artworkURLString: String? = nil,
                isRSS: Bool = false, feedURLString: String? = nil, subscribed: Bool = true) {
        self.id = id; self.title = title; self.publisher = publisher; self.artworkURLString = artworkURLString
        self.isRSS = isRSS; self.feedURLString = feedURLString; self.subscribed = subscribed
    }
}

@Model
public final class DBSearchHistory {
    @Attribute(.unique) public var query: String
    public var timestamp: Date

    public init(query: String, timestamp: Date = Date()) { self.query = query; self.timestamp = timestamp }
}

@Model
public final class DBDownloadedFormat {
    @Attribute(.unique) public var songID: String
    public var fileName: String
    public var mimeType: String?
    public var fileSize: Int64 = 0
    public var downloadedDate: Date = Date()

    public init(songID: String, fileName: String, mimeType: String? = nil, fileSize: Int64 = 0) {
        self.songID = songID; self.fileName = fileName; self.mimeType = mimeType; self.fileSize = fileSize
    }
}

/// All Moodify SwiftData models.
public enum MoodifySchema {
    public static var models: [any PersistentModel.Type] {
        [DBSong.self, DBArtist.self, DBAlbum.self, DBPlaylist.self, DBPlaylistSong.self,
         DBLyrics.self, DBLyricsSyncOffset.self, DBEvent.self, DBPodcast.self,
         DBSearchHistory.self, DBDownloadedFormat.self]
    }
    public static func makeContainer() throws -> ModelContainer {
        try ModelContainer(for: Schema(models))
    }
}

// MARK: - Conversions

public extension DBSong {
    func toMediaSong() -> MediaSong {
        MediaSong(
            id: id, title: title,
            artists: zip(artistIDs, artistNames).map { ArtistRef(id: $0.0, name: $0.1) },
            album: albumID.map { AlbumRef(id: $0, title: albumTitle ?? "", thumbnailURL: thumbnailURLString.flatMap(URL.init(string:))) },
            durationSec: durationSec,
            thumbnailURL: thumbnailURLString.flatMap(URL.init(string:)),
            explicit: explicit, isVideo: isVideo,
            source: MediaSource(rawValue: sourceRaw) ?? .youtube,
            directStreamURL: localFileURL,
            downloadedFileName: downloadedFileName)
    }

    /// The container path changes between installs, so only the file name is trusted.
    var localFileURL: URL? {
        guard isLocal, let path = localFilePath else { return nil }
        return LocalMediaService.localMusicDirectory().appendingPathComponent((path as NSString).lastPathComponent)
    }
    convenience init(media: MediaSong) {
        self.init(
            id: media.id, title: media.title,
            artistIDs: media.artists.map(\.id), artistNames: media.artists.map(\.name),
            albumID: media.album?.id, albumTitle: media.album?.title,
            durationSec: media.durationSec,
            thumbnailURLString: media.thumbnailURL?.absoluteString,
            explicit: media.explicit, isVideo: media.isVideo,
            sourceRaw: media.source.rawValue,
            downloadedFileName: media.downloadedFileName,
            isLocal: media.source == .local)
    }
    func update(from media: MediaSong) {
        title = media.title
        if !media.artists.isEmpty { artistIDs = media.artists.map(\.id); artistNames = media.artists.map(\.name) }
        if let album = media.album { albumID = album.id; albumTitle = album.title }
        if let d = media.durationSec { durationSec = d }
        if let t = media.thumbnailURL { thumbnailURLString = t.absoluteString }
        if media.downloadedFileName != nil { downloadedFileName = media.downloadedFileName }
        sourceRaw = media.source.rawValue
    }
}

public extension ArtistRef {
    init(db: DBArtist) { self.init(id: db.id, name: db.name, thumbnailURL: db.thumbnailURLString.flatMap(URL.init(string:))) }
}
public extension AlbumRef {
    init(db: DBAlbum) {
        self.init(id: db.id, title: db.title,
                  artists: zip(db.artistIDs, db.artistNames).map { ArtistRef(id: $0.0, name: $0.1) },
                  thumbnailURL: db.thumbnailURLString.flatMap(URL.init(string:)), year: db.year)
    }
}
