// Moodify iOS — local files (mirrors Android localmedia/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: MediaStore scan + SAF folders; supported extensions list; tags +
// embedded art via MediaMetadataRetriever; embedded lyrics (ID3 USLT/SYLT,
// MP4 ©lyr, Vorbis comment) preferred over remote; identity from
// folder+filename hash (survives moves best-effort).
// iOS: Photos/Music library is not generally readable, so local files come
// from the document picker / Files (security-scoped bookmarks) copied into
// ApplicationSupport/LocalMusic, metadata via AVAsset, same allow/block
// extension lists, same embedded-lyrics extraction (pure byte parsing).

import Combine
import Foundation
import AVFoundation
import CryptoKit
import UIKit

public enum SupportedLocalAudio {
    public static let allowedExtensions: Set<String> = [
        "aac","amr","flac","m4a","m4b","m4p","mid","mka","mp3","mp4","oga","ogg","opus","wav","weba","webm","3ga","3gp",
    ]
    public static let blockedExtensions: Set<String> = [
        "ape","cue","dsd","dsf","dff","midi","iso","tta","wv","wvc",
    ]
    public static func isSupported(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if blockedExtensions.contains(ext) { return false }
        return allowedExtensions.contains(ext)
    }
}

@MainActor
public final class LocalMediaService: ObservableObject {
    public let library: LibraryStore
    @Published public private(set) var isScanning = false
    @Published public private(set) var scanError: String?
    @Published public var minDurationSeconds: Int = 0 {
        didSet { UserDefaults.standard.set(minDurationSeconds, forKey: "local_songs_min_duration_seconds") }
    }

    public init(library: LibraryStore) {
        self.library = library
        minDurationSeconds = UserDefaults.standard.integer(forKey: "local_songs_min_duration_seconds")
    }

    nonisolated public static func localMusicDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("LocalMusic", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Import picked files (copies into app storage; Android copies shared
    /// audio intents the same way). Returns imported songs.
    @discardableResult
    public func importFiles(at urls: [URL]) async -> [MediaSong] {
        isScanning = true; scanError = nil
        defer { isScanning = false; library.notifyChanged() }
        var imported: [MediaSong] = []
        for url in urls {
            guard SupportedLocalAudio.isSupported(url) else { continue }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let dest = Self.localMusicDirectory().appendingPathComponent(url.lastPathComponent)
            if !FileManager.default.fileExists(atPath: dest.path) {
                do { try FileManager.default.copyItem(at: url, to: dest) }
                catch { scanError = error.localizedDescription; continue }
            }
            if let song = await indexFile(at: dest) { imported.append(song) }
        }
        return imported
    }

    /// Scan the local music directory (rescan = re-index; prune missing files).
    public func rescan() async {
        isScanning = true; scanError = nil
        defer { isScanning = false; library.notifyChanged() }
        let dir = Self.localMusicDirectory()
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        var seenIDs = Set<String>()
        for url in files where SupportedLocalAudio.isSupported(url) {
            if let song = await indexFile(at: url) { seenIDs.insert(song.id) }
        }
        // Prune DB rows whose files vanished
        for db in library.localSongsInLibrary() where !seenIDs.contains(db.id) {
            if let file = db.localFileURL, !FileManager.default.fileExists(atPath: file.path) {
                library.deleteSong(id: db.id)
            }
        }
    }

    public func indexFile(at url: URL) async -> MediaSong? {
        let asset = AVURLAsset(url: url)
        let metadata = (try? await asset.load(.commonMetadata)) ?? []
        func stringValue(_ key: AVMetadataKey) -> String? {
            metadata.first(where: { $0.commonKey == key })?.stringValue
        }
        let title = stringValue(.commonKeyTitle) ?? url.deletingPathExtension().lastPathComponent
        let artistName = stringValue(.commonKeyArtist) ?? stringValue(.commonKeyCreator) ?? "Unknown Artist"
        let albumTitle = stringValue(.commonKeyAlbumName)
        let durationSec: Int? = {
            let d = asset.duration.seconds
            guard d.isFinite, d > 0 else { return nil }
            return Int(d)
        }()
        if let durationSec, minDurationSeconds > 0, durationSec < minDurationSeconds { return nil }

        var artwork: UIImage?
        if let item = metadata.first(where: { $0.commonKey == .commonKeyArtwork }),
           let data = item.dataValue, let img = UIImage(data: data) {
            artwork = img
        }
        // Persist artwork next to audio for AsyncImage-less reuse (cache by id)
        let songID = Self.stableID(for: url)
        var thumbURL: URL?
        if let artwork, let data = artwork.pngData() {
            let artDir = Self.localMusicDirectory().appendingPathComponent("artwork", isDirectory: true)
            try? FileManager.default.createDirectory(at: artDir, withIntermediateDirectories: true)
            let artURL = artDir.appendingPathComponent("\(songID).png")
            try? data.write(to: artURL, options: .atomic)
            thumbURL = artURL
        }

        let artist = ArtistRef(id: "local-artist:\(artistName.lowercased())", name: artistName)
        let album = albumTitle.map { AlbumRef(id: "local-album:\($0.lowercased())", title: $0, artists: [artist], thumbnailURL: thumbURL) }
        let song = MediaSong(id: songID, title: title, artists: [artist], album: album,
                             durationSec: durationSec, thumbnailURL: thumbURL, source: .local,
                             directStreamURL: url)
        let db = library.upsertSong(song)
        db.isLocal = true
        db.localFilePath = url.path
        library.save()

        // Embedded lyrics (preferred over remote providers)
        if let data = try? Data(contentsOf: url),
           let lyrics = EmbeddedLyricsExtractor.extract(from: data) {
            library.cacheLyrics(songID: db.id, result: lyrics)
        }
        return song
    }

    /// Stable id from folder+filename identity (Android fileIdentity) —
    /// SHA-256 of filename + size + modification date-ish (path-independent enough).
    public static func stableID(for url: URL) -> String {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        let raw = "\(url.lastPathComponent)|\(size)"
        let hash = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return "local:" + String(hash.prefix(24))
    }

    public func deleteLocalFile(song: MediaSong) {
        if let path = library.song(id: song.id)?.localFilePath {
            try? FileManager.default.removeItem(atPath: path)
        }
        library.deleteSong(id: song.id)
    }
}

// MARK: - Embedded lyrics (pure byte parsing, Android EmbeddedLyricsExtractor parity)

public enum EmbeddedLyricsExtractor {
    /// ID3v2 USLT, MP4 ©lyr, Vorbis/FLAC "LYRICS=" — first hit wins.
    public static func extract(from data: Data) -> LyricsResult? {
        if let s = extractID3USLT(data) { return makeResult(s, provider: "Embedded (ID3)") }
        if let s = extractMP4Lyrics(data) { return makeResult(s, provider: "Embedded (MP4)") }
        if let s = extractVorbisLyrics(data) { return makeResult(s, provider: "Embedded (Vorbis)") }
        return nil
    }

    static func makeResult(_ text: String, provider: String) -> LyricsResult? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lines = LyricsService.parseLRC(trimmed)
        if !lines.isEmpty {
            return LyricsResult(provider: provider, lines: lines, plainText: nil, isSynced: true)
        }
        return LyricsResult(provider: provider, lines: LyricsService.plainToLines(trimmed), plainText: trimmed, isSynced: false)
    }

    static func extractID3USLT(_ data: Data) -> String? {
        // Search for "USLT" frame; payload: encoding byte, language(3), descriptor NUL-terminated, text.
        guard let range = data.range(of: Data("USLT".utf8)) else { return nil }
        let start = range.upperBound
        guard data.count > start + 7 else { return nil }
        // frame size: ID3v2.3 plain int32 BE (v2.4 syncsafe — handle plain first)
        let sizeBytes = [UInt8](data[start..<(start + 4)])
        var frameSize = (Int(sizeBytes[0]) << 24) | (Int(sizeBytes[1]) << 16) | (Int(sizeBytes[2]) << 8) | Int(sizeBytes[3])
        if frameSize <= 0 || frameSize > data.count {
            // syncsafe
            frameSize = (Int(sizeBytes[0] & 0x7F) << 21) | (Int(sizeBytes[1] & 0x7F) << 14) | (Int(sizeBytes[2] & 0x7F) << 7) | Int(sizeBytes[3] & 0x7F)
        }
        let payloadStart = start + 4
        guard payloadStart < data.count else { return nil }
        let encoding = data[payloadStart]
        // skip encoding(1) + language(3) + descriptor (NUL-terminated; UTF-16 has double NUL)
        var idx = payloadStart + 4
        if encoding == 1 || encoding == 2 { // UTF-16
            while idx + 1 < data.count, !(data[idx] == 0 && data[idx + 1] == 0) { idx += 2 }
            idx += 2
            let bytes = Data(data[idx..<min(data.count, payloadStart + frameSize)])
            return String(data: bytes, encoding: .utf16)
        } else { // Latin1/UTF-8
            while idx < data.count, data[idx] != 0 { idx += 1 }
            idx += 1
            let bytes = Data(data[idx..<min(data.count, payloadStart + frameSize)])
            return String(data: bytes, encoding: encoding == 3 ? .utf8 : .isoLatin1)
        }
    }

    static func extractMP4Lyrics(_ data: Data) -> String? {
        // ©lyr atom: 0xA9 'l' 'y' 'r' then size(4)+type(4)+flags(4) then text
        let marker = Data([0xA9, UInt8(ascii: "l"), UInt8(ascii: "y"), UInt8(ascii: "r")])
        guard let range = data.range(of: marker) else { return nil }
        var idx = range.upperBound
        // atom header after name: data atom = size(4) type(4)= 'data' locale(4) flags(4)
        guard data.count > idx + 12 else { return nil }
        let sizeBytes = [UInt8](data[idx..<(idx + 4)])
        let atomSize = (Int(sizeBytes[0]) << 24) | (Int(sizeBytes[1]) << 16) | (Int(sizeBytes[2]) << 8) | Int(sizeBytes[3])
        idx += 12
        let end = min(data.count, range.lowerBound + atomSize)
        guard idx < end else { return nil }
        let bytes = Data(data[idx..<end])
        return String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .isoLatin1)
    }

    static func extractVorbisLyrics(_ data: Data) -> String? {
        // FLAC/Vorbis comments: "LYRICS=" (case-insensitive) followed by text until NUL/new comment.
        guard let range = data.range(of: Data("LYRICS=".utf8)) ?? data.range(of: Data("lyrics=".utf8)) else { return nil }
        let start = range.upperBound
        var end = start
        while end < data.count, data[end] != 0 { end += 1 }
        let bytes = Data(data[start..<end])
        return String(data: bytes, encoding: .utf8)
    }
}
