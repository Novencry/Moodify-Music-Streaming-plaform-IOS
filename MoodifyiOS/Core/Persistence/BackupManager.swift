// Moodify iOS — verified backups (mirrors Android backup/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: ZIP with settings.xml (DataStore prefs, account/secret keys
// excluded unless ACCOUNT category), modules.json (secrets stripped),
// song.db(+wal), manifest.json LAST {"format":"moodify-backup","version":1,
// "entries":{name:sha256}}; restore verifies manifest BEFORE applying.
// iOS: same ZIP + manifest format (manifest is byte-compatible), settings
// exported as the same settings.xml shape; library exported as library.json
// (SwiftData has no portable .db file — documented deviation); modules.json
// same shape with secrets stripped. Android song.db import is not supported
// (no SQLite reader) — see PORTING_MAP.md.

import Foundation
import CryptoKit

public enum BackupCategory: String, CaseIterable, Sendable {
    case library, account, settings, downloads
    public var label: String {
        switch self {
        case .library: return "Library (songs, playlists, history)"
        case .account: return "Account (logins & tokens)"
        case .settings: return "Settings"
        case .downloads: return "Downloads (file list)"
        }
    }
}

public struct BackupManifest: Codable {
    public var format: String = "moodify-backup"
    public var version: Int = 1
    public var entries: [String: String] = [:] // name → sha256 hex

    public func encoded() throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try enc.encode(self)
    }
    public static func decode(_ data: Data) -> BackupManifest? {
        try? JSONDecoder().decode(BackupManifest.self, from: data)
    }
}

public enum BackupError: LocalizedError {
    case manifestMismatch(String)
    case invalidBackup(String)
    case io(String)
    public var errorDescription: String? {
        switch self {
        case .manifestMismatch(let n): return "Backup verification failed for entry: \(n). Nothing was restored."
        case .invalidBackup(let s): return "Invalid backup: \(s)"
        case .io(let s): return "Backup I/O error: \(s)"
        }
    }
}

@MainActor
public final class BackupManager {
    public let settings: AppSettings
    public let library: LibraryStore
    public var modulesExport: (() -> Data?)?      // wired by environment (modules.json)
    public var modulesImport: ((Data) -> Void)?

    /// Keys excluded from settings.xml unless ACCOUNT is selected
    /// (Android ACCOUNT_PREFERENCE_KEYS).
    static let secretKeys: Set<String> = [
        "innerTubeCookie", "youtubeCookie", "visitorData", "dataSyncID", "dataSyncId",
        "poToken", "poTokenGvs", "poTokenPlayer", "spotify_sp_dc", "spotify_sp_key",
        "lastfmSessionKey", "LASTFM_API_KEY", "LASTFM_SECRET", "discordAccessToken",
        "discordToken", "listenBrainzToken", "paxsenixApiKey", "aiApiKey",
        "proxyUsername", "proxyPassword", "spotify_access_token",
    ]

    public init(settings: AppSettings, library: LibraryStore) {
        self.settings = settings
        self.library = library
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Export

    public func createBackup(categories: Set<BackupCategory>) throws -> Data {
        var entries: [ZipArchive.Entry] = []
        var manifest = BackupManifest()

        if categories.contains(.settings) || categories.contains(.account) {
            let xml = settingsXML(includeSecrets: categories.contains(.account))
            entries.append(ZipArchive.Entry(name: "settings.xml", data: Data(xml.utf8)))
        }
        if let mod = modulesExport?() {
            entries.append(ZipArchive.Entry(name: "modules.json", data: mod))
        }
        if categories.contains(.library) {
            let lib = libraryJSON()
            entries.append(ZipArchive.Entry(name: "library.json", data: lib))
        }
        if categories.contains(.downloads) {
            let list = library.downloadedSongs().map(\.downloadedFileName).compactMap { $0 }
            let data = try JSONEncoder().encode(list)
            entries.append(ZipArchive.Entry(name: "downloads.json", data: data))
        }
        for e in entries { manifest.entries[e.name] = Self.sha256Hex(e.data) }
        entries.append(ZipArchive.Entry(name: "manifest.json", data: try manifest.encoded()))
        return ZipArchive.write(entries: entries)
    }

    public func libraryJSON() -> Data {
        struct LibDump: Codable {
            var songs: [SongDump] = []
            var playlists: [PlaylistDump] = []
            var playlistSongs: [String: [String]] = [:]
            var events: [EventDump] = []
        }
        struct SongDump: Codable {
            var id: String; var title: String; var artistIDs: [String]; var artistNames: [String]
            var albumID: String?; var albumTitle: String?; var durationSec: Int?
            var thumbnailURL: String?; var explicit: Bool; var liked: Bool; var playCount: Int
            var downloadedFileName: String?; var sourceRaw: String
        }
        struct PlaylistDump: Codable { var id: String; var title: String; var isLocal: Bool }
        struct EventDump: Codable { var songID: String; var timestamp: TimeInterval }
        var dump = LibDump()
        for s in library.allSongs() {
            dump.songs.append(SongDump(
                id: s.id, title: s.title, artistIDs: s.artistIDs, artistNames: s.artistNames,
                albumID: s.albumID, albumTitle: s.albumTitle, durationSec: s.durationSec,
                thumbnailURL: s.thumbnailURLString, explicit: s.explicit, liked: s.liked,
                playCount: s.playCount, downloadedFileName: s.downloadedFileName, sourceRaw: s.sourceRaw))
        }
        for p in library.allPlaylists(includeHidden: true) {
            dump.playlists.append(PlaylistDump(id: p.id, title: p.title, isLocal: p.isLocal))
            dump.playlistSongs[p.id] = library.playlistSongs(playlistID: p.id).map(\.id)
        }
        for e in library.historyEvents(limit: 5000) {
            dump.events.append(EventDump(songID: e.song.id, timestamp: e.date.timeIntervalSince1970))
        }
        return (try? JSONEncoder().encode(dump)) ?? Data()
    }

    public func settingsXML(includeSecrets: Bool) -> String {
        var rows: [String] = []
        let all = UserDefaults.standard.dictionaryRepresentation()
        let portable = all.filter { key, _ in
            if key.hasPrefix("Apple") || key == "NSApplicationDepartment" { return false }
            if Set(["together_online_endpoint_cache", "together_online_endpoint_checked_at",
                    "lastBackupDate", "scheduledBackupEnabled"]).contains(key) { return false }
            if !includeSecrets && Self.secretKeys.contains(key) { return false }
            return true
        }
        for (k, v) in portable.sorted(by: { $0.key < $1.key }) {
            let prefix = "moodify."
            let tag: String
            let val: String
            if CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID(), let b = v as? Bool {
                tag = "boolean"; val = b ? "true" : "false"
            } else if let n = v as? NSNumber {
                tag = "int"; val = "\(n.intValue)"
            } else { tag = "string"; val = "\(v)" }
            let name = k.hasPrefix(prefix) ? String(k.dropFirst(prefix.count)) : k
            rows.append("    <\(tag) name=\"\(xmlEsc(name))\" value=\"\(xmlEsc(val))\" />")
            _ = name
        }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<map>\n" + rows.joined(separator: "\n") + "\n</map>\n"
    }

    private func xmlEsc(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: Restore (verify first, then apply)

    public struct RestorePlan {
        public var entries: [String: Data] = [:]
        public var manifest: BackupManifest?
        public var hasManifest: Bool { manifest != nil }
    }

    public func planRestore(data: Data) throws -> RestorePlan {
        let entries = try ZipArchive.read(data: data)
        var byName: [String: Data] = [:]
        for e in entries { byName[e.name] = e.data }
        var plan = RestorePlan()
        plan.entries = byName
        if let mdata = byName["manifest.json"], let manifest = BackupManifest.decode(mdata) {
            plan.manifest = manifest
            for (name, expected) in manifest.entries.sorted(by: { $0.key < $1.key }) {
                guard let entryData = byName[name] else { throw BackupError.manifestMismatch(name) }
                let actual = Self.sha256Hex(entryData)
                guard actual == expected else { throw BackupError.manifestMismatch(name) }
            }
        }
        return plan
    }

    public func applyRestore(plan: RestorePlan, categories: Set<BackupCategory>) throws {
        // Only reached after manifest verification succeeded (legacy backups without
        // a manifest restore as before — Android parity).
        if (categories.contains(.settings) || categories.contains(.account)),
           let xmlData = plan.entries["settings.xml"],
           let xml = String(data: xmlData, encoding: .utf8) {
            applySettingsXML(xml, allowSecrets: categories.contains(.account))
        }
        if let data = plan.entries["modules.json"] {
            modulesImport?(data)
        }
        if categories.contains(.library), let data = plan.entries["library.json"] {
            try importLibraryJSON(data)
        }
    }

    private func applySettingsXML(_ xml: String, allowSecrets: Bool) {
        struct Row { var tag: String; var name: String; var value: String }
        var rows: [Row] = []
        for line in xml.components(separatedBy: .newlines) {
            guard line.contains("<boolean") || line.contains("<int") || line.contains("<long") ||
                  line.contains("<float") || line.contains("<string") || line.contains("<string-set") else { continue }
            func attr(_ key: String, _ s: String) -> String? {
                guard let r = s.range(of: "\(key)=\"") else { return nil }
                let rest = s[r.upperBound...]
                guard let end = rest.firstIndex(of: "\"") else { return nil }
                return String(rest[..<end]).replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
            }
            guard let name = attr("name", line), let value = attr("value", line) else { continue }
            let tag = line.contains("<boolean") ? "boolean" : (line.contains("<int") || line.contains("<long") ? "int" : (line.contains("<float") ? "float" : "string"))
            rows.append(Row(tag: tag, name: name, value: value))
        }
        let defaults = UserDefaults.standard
        for row in rows {
            if !allowSecrets && Self.secretKeys.contains(row.name) { continue }
            switch row.tag {
            case "boolean": defaults.set(row.value == "true", forKey: row.name)
            case "int": defaults.set(Int(row.value) ?? 0, forKey: row.name)
            case "float": defaults.set(Double(row.value) ?? 0, forKey: row.name)
            default: defaults.set(row.value, forKey: row.name)
            }
        }
        // Settings object does not auto-reload UserDefaults; caller recreates if needed.
    }

    private func importLibraryJSON(_ data: Data) throws {
        struct SongDump: Codable {
            var id: String; var title: String; var artistIDs: [String]; var artistNames: [String]
            var albumID: String?; var albumTitle: String?; var durationSec: Int?
            var thumbnailURL: String?; var explicit: Bool; var liked: Bool; var playCount: Int
            var downloadedFileName: String?; var sourceRaw: String
        }
        struct PlaylistDump: Codable { var id: String; var title: String; var isLocal: Bool }
        struct EventDump: Codable { var songID: String; var timestamp: TimeInterval }
        struct LibDump: Codable {
            var songs: [SongDump]; var playlists: [PlaylistDump]
            var playlistSongs: [String: [String]]; var events: [EventDump]
        }
        let dump = try JSONDecoder().decode(LibDump.self, from: data)
        for s in dump.songs {
            _ = library.upsertSong(MediaSong(
                id: s.id, title: s.title,
                artists: zip(s.artistIDs, s.artistNames).map { ArtistRef(id: $0.0, name: $0.1) },
                album: s.albumID.map { AlbumRef(id: $0, title: s.albumTitle ?? "") },
                durationSec: s.durationSec, thumbnailURL: s.thumbnailURL.flatMap(URL.init(string:)),
                explicit: s.explicit, source: MediaSource(rawValue: s.sourceRaw) ?? .youtube,
                downloadedFileName: s.downloadedFileName))
            if s.liked { library.setLiked(songID: s.id, liked: true) }
        }
        for p in dump.playlists {
            if library.playlist(id: p.id) == nil {
                library.createPlaylist(title: p.title)
            }
            if let ids = dump.playlistSongs[p.id] {
                let songs = ids.compactMap { library.song(id: $0)?.toMediaSong() }
                library.setPlaylistSongs(playlistID: p.id, songs: songs)
            }
        }
        // Events recorded via recordPlay would double-count playCount; insert directly.
        for e in dump.events {
            library.context.insert(DBEvent(songID: e.songID, timestamp: Date(timeIntervalSince1970: e.timestamp)))
        }
        library.save()
    }

    // MARK: Scheduled backup (launch-time check; BGTask registration in App)

    public func backupDue() -> Bool {
        guard settings.scheduledBackupEnabled else { return false }
        guard let last = UserDefaults.standard.object(forKey: "lastBackupDate") as? Date else { return true }
        return Date().timeIntervalSince(last) > 24 * 3600
    }

    @discardableResult
    public func runScheduledBackup(to directory: URL) throws -> URL {
        let data = try createBackup(categories: [.library, .settings])
        let name = "moodify-backup-\(Self.dateStamp()).backup"
        let dest = directory.appendingPathComponent(name)
        try data.write(to: dest, options: .atomic)
        UserDefaults.standard.set(Date(), forKey: "lastBackupDate")
        settings.lastBackupDateISO = ISO8601DateFormatter().string(from: Date())
        return dest
    }

    static func dateStamp() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}
