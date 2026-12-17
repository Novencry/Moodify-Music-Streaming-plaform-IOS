// Moodify iOS — library store over SwiftData (mirrors Android DatabaseDao)
// GPL-3.0 — see LICENSE / NOTICE.md

import Foundation
import SwiftData
import SwiftUI

@MainActor
public final class LibraryStore: ObservableObject {
    public let container: ModelContainer
    public var context: ModelContext { container.mainContext }

    @Published public private(set) var changeVersion: Int = 0
    private func touch() { changeVersion &+= 1 }
    /// For writes made outside the store (imports, rescans) that screens must see.
    public func notifyChanged() { touch() }

    public init(container: ModelContainer) {
        self.container = container
    }

    public convenience init() {
        let container = try! MoodifySchema.makeContainer()
        self.init(container: container)
    }

    // MARK: - fetch helpers

    public func song(id: String) -> DBSong? {
        var d = FetchDescriptor<DBSong>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }
    public func artist(id: String) -> DBArtist? {
        var d = FetchDescriptor<DBArtist>(predicate: #Predicate { $0.id == id }); d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }
    public func album(id: String) -> DBAlbum? {
        var d = FetchDescriptor<DBAlbum>(predicate: #Predicate { $0.id == id }); d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }
    public func playlist(id: String) -> DBPlaylist? {
        var d = FetchDescriptor<DBPlaylist>(predicate: #Predicate { $0.id == id }); d.fetchLimit = 1
        return (try? context.fetch(d))?.first
    }

    public func allSongs(sortedBy descriptor: SortDescriptor<DBSong>? = nil) -> [DBSong] {
        let d = FetchDescriptor<DBSong>(sortBy: descriptor.map { [$0] } ?? [SortDescriptor(\DBSong.createdDate, order: .reverse)])
        return (try? context.fetch(d)) ?? []
    }
    public func likedSongs() -> [DBSong] {
        let d = FetchDescriptor<DBSong>(predicate: #Predicate { $0.liked == true },
                                        sortBy: [SortDescriptor(\DBSong.likedDate, order: .reverse)])
        return (try? context.fetch(d)) ?? []
    }
    public func downloadedSongs() -> [DBSong] {
        let d = FetchDescriptor<DBSong>(predicate: #Predicate { $0.downloadedFileName != nil },
                                        sortBy: [SortDescriptor(\DBSong.createdDate, order: .reverse)])
        return (try? context.fetch(d)) ?? []
    }
    public func localSongsInLibrary() -> [DBSong] {
        let d = FetchDescriptor<DBSong>(predicate: #Predicate { $0.isLocal == true },
                                        sortBy: [SortDescriptor(\DBSong.title)])
        return (try? context.fetch(d)) ?? []
    }
    public func allPlaylists(includeHidden: Bool = false) -> [DBPlaylist] {
        let d = FetchDescriptor<DBPlaylist>(sortBy: [SortDescriptor(\DBPlaylist.lastModifiedDate, order: .reverse)])
        let all = (try? context.fetch(d)) ?? []
        return includeHidden ? all : all.filter { !$0.hidden }
    }
    public func playlistSongs(playlistID: String) -> [MediaSong] {
        let d = FetchDescriptor<DBPlaylistSong>(predicate: #Predicate { $0.playlistID == playlistID },
                                                sortBy: [SortDescriptor(\DBPlaylistSong.position)])
        let maps = (try? context.fetch(d)) ?? []
        return maps.compactMap { song(id: $0.songID)?.toMediaSong() }
    }
    public func allArtists() -> [DBArtist] {
        (try? context.fetch(FetchDescriptor<DBArtist>(sortBy: [SortDescriptor(\DBArtist.name)]))) ?? []
    }
    public func allAlbums() -> [DBAlbum] {
        (try? context.fetch(FetchDescriptor<DBAlbum>(sortBy: [SortDescriptor(\DBAlbum.title)]))) ?? []
    }
    public func subscribedPodcasts() -> [DBPodcast] {
        (try? context.fetch(FetchDescriptor<DBPodcast>(predicate: #Predicate { $0.subscribed == true }))) ?? []
    }
    public func searchHistory() -> [String] {
        let d = FetchDescriptor<DBSearchHistory>(sortBy: [SortDescriptor(\DBSearchHistory.timestamp, order: .reverse)])
        return ((try? context.fetch(d)) ?? []).map(\.query)
    }

    // MARK: - upserts

    @discardableResult
    public func upsertSong(_ media: MediaSong) -> DBSong {
        if let existing = song(id: media.id) {
            existing.update(from: media)
            save(); return existing
        }
        let db = DBSong(media: media)
        context.insert(db)
        for a in media.artists {
            if artist(id: a.id) == nil {
                context.insert(DBArtist(id: a.id, name: a.name, thumbnailURLString: a.thumbnailURL?.absoluteString))
            }
        }
        if let album = media.album, self.album(id: album.id) == nil {
            context.insert(DBAlbum(id: album.id, title: album.title,
                                   artistIDs: album.artists.map(\.id), artistNames: album.artists.map(\.name),
                                   thumbnailURLString: album.thumbnailURL?.absoluteString, year: album.year))
        }
        save()
        return db
    }

    public func upsertSongs(_ songs: [MediaSong]) { songs.forEach { _ = upsertSong($0) } }

    public func setLiked(songID: String, liked: Bool, media: MediaSong? = nil) {
        let db: DBSong
        if let existing = song(id: songID) { db = existing }
        else if let media { db = upsertSong(media) }
        else { return }
        let changed = db.liked != liked
        db.liked = liked
        db.likedDate = liked ? Date() : nil
        save(); touch()
        if changed { onLikeChanged?(db.toMediaSong(), liked) }
    }
    public var onLikeChanged: ((MediaSong, Bool) -> Void)?
    public func isLiked(songID: String) -> Bool { song(id: songID)?.liked ?? false }

    public func setFollowing(_ ref: ArtistRef, following: Bool) {
        if let existing = artist(id: ref.id) {
            existing.subscribed = following
            if existing.thumbnailURLString == nil { existing.thumbnailURLString = ref.thumbnailURL?.absoluteString }
        } else {
            context.insert(DBArtist(id: ref.id, name: ref.name, thumbnailURLString: ref.thumbnailURL?.absoluteString, subscribed: following))
        }
        save(); touch()
    }
    public func isFollowing(artistID: String) -> Bool { artist(id: artistID)?.subscribed ?? false }

    /// Library shows only what the user kept: albums of liked songs, and artists
    /// they follow or have liked songs by. Playing or importing alone adds nothing.
    public func savedAlbums() -> [DBAlbum] {
        let ids = Set(likedSongs().compactMap(\.albumID))
        return allAlbums().filter { ids.contains($0.id) }
    }
    public func savedArtists() -> [DBArtist] {
        let ids = Set(likedSongs().flatMap(\.artistIDs))
        return allArtists().filter { $0.subscribed || ids.contains($0.id) }
    }

    /// Record a play (Android: Event row + totalPlayTime, after history threshold).
    public func recordPlay(_ media: MediaSong, playTimeSec: Double = 0) {
        let db = upsertSong(media)
        db.playCount += 1
        db.lastPlayedDate = Date()
        context.insert(DBEvent(songID: media.id, timestamp: Date()))
        save(); touch()
    }

    public func deleteSong(id: String) {
        if let db = song(id: id) { context.delete(db); save(); touch() }
    }

    // MARK: - playlists

    @discardableResult
    public func createPlaylist(title: String, songs: [MediaSong] = []) -> DBPlaylist {
        let pl = DBPlaylist(id: "LP" + UUID().uuidString, title: title, isLocal: true)
        context.insert(pl)
        save()
        if !songs.isEmpty { setPlaylistSongs(playlistID: pl.id, songs: songs) }
        touch()
        return pl
    }

    public func setPlaylistSongs(playlistID: String, songs: [MediaSong]) {
        upsertSongs(songs)
        let old = FetchDescriptor<DBPlaylistSong>(predicate: #Predicate { $0.playlistID == playlistID })
        if let maps = try? context.fetch(old) { maps.forEach { context.delete($0) } }
        for (i, s) in songs.enumerated() {
            context.insert(DBPlaylistSong(playlistID: playlistID, songID: s.id, position: i))
        }
        if let pl = playlist(id: playlistID) { pl.lastModifiedDate = Date() }
        save(); touch()
    }

    public func addToPlaylist(playlistID: String, song: MediaSong) {
        _ = upsertSong(song)
        let existing = playlistSongs(playlistID: playlistID)
        guard !existing.contains(where: { $0.id == song.id }) else { return }
        context.insert(DBPlaylistSong(playlistID: playlistID, songID: song.id, position: existing.count))
        if let pl = playlist(id: playlistID) { pl.lastModifiedDate = Date() }
        save(); touch()
    }

    public func removeFromPlaylist(playlistID: String, songID: String) {
        var songs = playlistSongs(playlistID: playlistID).filter { $0.id != songID }
        setPlaylistSongs(playlistID: playlistID, songs: songs)
        _ = songs
    }

    public func deletePlaylist(id: String) {
        guard let pl = playlist(id: id) else { return }
        let d = FetchDescriptor<DBPlaylistSong>(predicate: #Predicate { $0.playlistID == id })
        if let maps = try? context.fetch(d) { maps.forEach { context.delete($0) } }
        context.delete(pl); save(); touch()
    }

    // MARK: - history / search

    public func recordSearch(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        if let existing = (try? context.fetch(FetchDescriptor<DBSearchHistory>(predicate: #Predicate { $0.query == q })))?.first {
            existing.timestamp = Date()
        } else {
            context.insert(DBSearchHistory(query: q))
        }
        save()
    }
    public func deleteSearchHistory(_ query: String) {
        if let h = (try? context.fetch(FetchDescriptor<DBSearchHistory>(predicate: #Predicate { $0.query == query })))?.first {
            context.delete(h); save()
        }
    }
    public func clearSearchHistory() {
        if let all = try? context.fetch(FetchDescriptor<DBSearchHistory>()) { all.forEach { context.delete($0) } }
        save()
    }

    /// Grouped history events (Today / Yesterday / This week / …), newest first.
    public func historyEvents(limit: Int = 500) -> [(song: MediaSong, date: Date)] {
        let d = FetchDescriptor<DBEvent>(sortBy: [SortDescriptor(\DBEvent.timestamp, order: .reverse)])
        let events = ((try? context.fetch(d)) ?? []).prefix(limit)
        return events.compactMap { e in
            guard let s = song(id: e.songID) else { return nil }
            var m = s.toMediaSong(); m.downloadedFileName = s.downloadedFileName
            return (m, e.timestamp)
        }
    }
    public func clearHistory() {
        if let all = try? context.fetch(FetchDescriptor<DBEvent>()) { all.forEach { context.delete($0) } }
        if let songs = try? context.fetch(FetchDescriptor<DBSong>()) {
            songs.forEach { $0.playCount = 0; $0.lastPlayedDate = nil }
        }
        save(); touch()
    }

    // MARK: - lyrics cache

    public func cachedLyrics(songID: String) -> LyricsResult? {
        guard let row = (try? context.fetch(FetchDescriptor<DBLyrics>(predicate: #Predicate { $0.songID == songID })))?.first else { return nil }
        var lines: [LyricLine] = []
        if let json = row.linesJSON, let data = json.data(using: .utf8) {
            lines = (try? JSONDecoder().decode([LyricLine].self, from: data)) ?? []
        }
        return LyricsResult(provider: row.provider, lines: lines, plainText: row.text, isSynced: row.isSynced)
    }
    public func cacheLyrics(songID: String, result: LyricsResult) {
        if let row = (try? context.fetch(FetchDescriptor<DBLyrics>(predicate: #Predicate { $0.songID == songID })))?.first {
            row.provider = result.provider; row.text = result.plainText ?? ""; row.isSynced = result.isSynced
            row.linesJSON = (try? JSONEncoder().encode(result.lines)).flatMap { String(data: $0, encoding: .utf8) }
            row.fetchedDate = Date()
        } else {
            let json = (try? JSONEncoder().encode(result.lines)).flatMap { String(data: $0, encoding: .utf8) }
            context.insert(DBLyrics(songID: songID, provider: result.provider, text: result.plainText ?? "",
                                    isSynced: result.isSynced, linesJSON: json))
        }
        save()
    }
    public func lyricsFetchedDate(songID: String) -> Date? {
        (try? context.fetch(FetchDescriptor<DBLyrics>(predicate: #Predicate { $0.songID == songID })))?.first?.fetchedDate
    }
    public func lyricsOffsetMs(songID: String) -> Int {
        (try? context.fetch(FetchDescriptor<DBLyricsSyncOffset>(predicate: #Predicate { $0.songID == songID })))?.first?.offsetMs ?? 0
    }
    public func setLyricsOffsetMs(songID: String, ms: Int) {
        if let row = (try? context.fetch(FetchDescriptor<DBLyricsSyncOffset>(predicate: #Predicate { $0.songID == songID })))?.first {
            row.offsetMs = ms
        } else {
            context.insert(DBLyricsSyncOffset(songID: songID, offsetMs: ms))
        }
        save()
    }

    // MARK: - downloads registry

    public func setDownloaded(songID: String, fileName: String, mimeType: String?, size: Int64) {
        if let song = song(id: songID) {
            song.downloadedFileName = fileName
            if mimeType != nil { /* mime kept in format row */ }
        }
        if let row = (try? context.fetch(FetchDescriptor<DBDownloadedFormat>(predicate: #Predicate { $0.songID == songID })))?.first {
            row.fileName = fileName; row.mimeType = mimeType; row.fileSize = size; row.downloadedDate = Date()
        } else {
            context.insert(DBDownloadedFormat(songID: songID, fileName: fileName, mimeType: mimeType, fileSize: size))
        }
        save(); touch()
    }
    public func downloadedFileName(songID: String) -> String? { song(id: songID)?.downloadedFileName }

    // MARK: - podcasts

    public func upsertPodcast(_ meta: PodcastMeta) {
        if let existing = (try? context.fetch(FetchDescriptor<DBPodcast>(predicate: #Predicate { $0.id == meta.id })))?.first {
            existing.title = meta.title; existing.publisher = meta.publisher
            existing.artworkURLString = meta.artworkURL?.absoluteString
            existing.subscribed = true
        } else {
            context.insert(DBPodcast(id: meta.id, title: meta.title, publisher: meta.publisher,
                                     artworkURLString: meta.artworkURL?.absoluteString, isRSS: meta.isRSS,
                                     feedURLString: meta.feedURL?.absoluteString))
        }
        save(); touch()
    }

    // MARK: - smart shelves (Home / Library mixes)

    public func quickPicksLocal(limit: Int = 12) -> [MediaSong] {
        let songs = allSongs().filter { $0.playCount > 0 }
        return songs.sorted { ($0.lastPlayedDate ?? .distantPast) > ($1.lastPlayedDate ?? .distantPast) }
            .prefix(limit).map { $0.toMediaSong() }
    }
    public func forgottenFavorites(limit: Int = 12) -> [MediaSong] {
        likedSongs().filter { $0.playCount == 0 }.prefix(limit).map { $0.toMediaSong() }
    }
    public func keepListening(limit: Int = 12) -> [MediaSong] {
        allSongs().filter { $0.playCount > 0 }
            .sorted { ($0.lastPlayedDate ?? .distantPast) > ($1.lastPlayedDate ?? .distantPast) }
            .prefix(limit).map { $0.toMediaSong() }
    }
    public func mostPlayedSongs(limit: Int = 25) -> [DBSong] {
        allSongs().filter { $0.playCount > 0 }.sorted { $0.playCount > $1.playCount }.prefix(limit).map { $0 }
    }
    public func mostPlayedAlbum() -> DBAlbum? {
        let counts = Dictionary(grouping: allSongs().filter { $0.playCount > 0 && $0.albumID != nil }, by: { $0.albumID! })
            .mapValues { $0.reduce(0) { $0 + $1.playCount } }
        guard let bestID = counts.max(by: { $0.value < $1.value })?.key else { return nil }
        return album(id: bestID)
    }

    // MARK: - stats (events-derived)

    public struct StatsSnapshot: Sendable {
        public var totalPlays: Int = 0
        public var totalMinutes: Double = 0
        public var uniqueSongs: Int = 0
        public var uniqueArtists: Int = 0
        public var uniqueAlbums: Int = 0
        public var topSongs: [(song: MediaSong, plays: Int)] = []
        public var topArtists: [(name: String, plays: Int)] = []
        public var topAlbums: [(album: AlbumRef, plays: Int)] = []
        public var listeningByHour: [Int] = Array(repeating: 0, count: 24)
        public var listeningByWeekday: [Int] = Array(repeating: 0, count: 7) // Mon-first
        public var favouriteArtist: String?
        public var favouriteSong: MediaSong?
    }

    public func stats(from: Date? = nil, to: Date? = nil) -> StatsSnapshot {
        let events = (try? context.fetch(FetchDescriptor<DBEvent>())) ?? []
        let cal = Calendar.current
        var snap = StatsSnapshot()
        var songPlays: [String: Int] = [:]
        var artistPlays: [String: Int] = [:]
        var albumPlays: [String: (AlbumRef, Int)] = [:]
        var totalMinutes: Double = 0
        for e in events {
            if let from, e.timestamp < from { continue }
            if let to, e.timestamp > to { continue }
            snap.totalPlays += 1
            songPlays[e.songID, default: 0] += 1
            let hour = cal.component(.hour, from: e.timestamp)
            if (0..<24).contains(hour) { snap.listeningByHour[hour] += 1 }
            let weekday = (cal.component(.weekday, from: e.timestamp) + 5) % 7 // Mon=0
            snap.listeningByWeekday[weekday] += 1
            guard let s = song(id: e.songID) else { continue }
            totalMinutes += Double(s.durationSec ?? 0) / 60.0
            for name in s.artistNames { artistPlays[name, default: 0] += 1 }
            if let aid = s.albumID {
                let ref = AlbumRef(id: aid, title: s.albumTitle ?? "", thumbnailURL: s.thumbnailURLString.flatMap(URL.init(string:)))
                let cur = albumPlays[aid]
                albumPlays[aid] = (ref, (cur?.1 ?? 0) + 1)
            }
        }
        snap.totalMinutes = totalMinutes
        snap.uniqueSongs = songPlays.count
        snap.uniqueArtists = artistPlays.count
        snap.uniqueAlbums = albumPlays.count
        snap.topSongs = songPlays.sorted { $0.value > $1.value }.prefix(25).compactMap { (id, n) in
            song(id: id).map { (song: $0.toMediaSong(), plays: n) }
        }
        snap.topArtists = artistPlays.sorted { $0.value > $1.value }.prefix(10).map { (name: $0.key, plays: $0.value) }
        snap.topAlbums = albumPlays.values.sorted { $0.1 > $1.1 }.prefix(10).map { (album: $0.0, plays: $0.1) }
        snap.favouriteArtist = snap.topArtists.first?.name
        snap.favouriteSong = snap.topSongs.first?.song
        return snap
    }

    public func save() { try? context.save() }
}
