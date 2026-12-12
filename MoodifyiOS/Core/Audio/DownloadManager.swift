// Moodify iOS — downloads (mirrors Android DownloadUtil / ExoDownloadService)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: Media3 DownloadManager, max 3 parallel, resumable, never-evict
// download cache; downloaded ⇔ song row + format row.
// iOS: URLSession background downloads (resumable data), max 3 concurrent,
// files in ApplicationSupport/Downloads, registry in SwiftData.

import Combine
import Foundation

@MainActor
public final class DownloadManager: ObservableObject {
    public let settings: AppSettings
    public let library: LibraryStore
    public let innerTube: InnerTubeClient
    public var moduleResolver: (@MainActor (MediaSong) async -> ResolvedStream?)?

    @Published public private(set) var activeDownloads: [String: Double] = [:] // songID → progress 0...1

    private var session: URLSession!
    private var continuations: [String: CheckedContinuation<URL, Error>] = [:]
    private var queue: [MediaSong] = []
    private var running = 0
    private let maxConcurrent = 3

    public init(settings: AppSettings, library: LibraryStore, innerTube: InnerTubeClient) {
        self.settings = settings
        self.library = library
        self.innerTube = innerTube
        let cfg = URLSessionConfiguration.background(withIdentifier: "com.moodify.player.downloads")
        cfg.sessionSendsLaunchEvents = true
        cfg.timeoutIntervalForResource = 60 * 60
        self.session = URLSession(configuration: cfg, delegate: DownloadDelegate.shared, delegateQueue: nil)
        DownloadDelegate.shared.manager = self
    }

    nonisolated public static func downloadsDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func enqueue(_ song: MediaSong) {
        queue.append(song)
        pump()
    }
    public func enqueueAll(_ songs: [MediaSong]) {
        queue.append(contentsOf: songs)
        pump()
    }

    private func pump() {
        while running < maxConcurrent, !queue.isEmpty {
            let song = queue.removeFirst()
            running += 1
            Task { [weak self] in
                guard let self else { return }
                await self.performDownload(song)
                self.running -= 1
                self.pump()
            }
        }
    }

    private func performDownload(_ song: MediaSong) async {
        activeDownloads[song.id] = 0
        defer { activeDownloads[song.id] = nil }
        do {
            let stream: ResolvedStream
            if let direct = song.directStreamURL {
                stream = ResolvedStream(url: direct)
            } else if let resolver = moduleResolver, let s = await resolver(song) {
                stream = s
            } else {
                stream = try await innerTube.resolveStream(videoId: song.id)
            }
            let ext = Self.extensionForMime(stream.mimeType, url: stream.url)
            let fileName = "\(song.id)\(ext)"
            let dest = Self.downloadsDirectory().appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: dest.path) {
                library.setDownloaded(songID: song.id, fileName: fileName, mimeType: stream.mimeType, size: 0)
                _ = library.upsertSong(song)
                return
            }
            let tmpDest = dest.appendingPathExtension("part")
            let downloadedURL = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
                continuations[song.id] = cont
                let task = session.downloadTask(with: stream.url)
                register(taskID: task.taskIdentifier, songID: song.id)
                task.resume()
                activeDownloads[song.id] = 0.01
            }
            if downloadedURL.absoluteString.hasSuffix(".part") {
                if FileManager.default.fileExists(atPath: dest.path) {
                    try? FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.moveItem(at: downloadedURL, to: dest)
            } else {
                try FileManager.default.copyItem(at: downloadedURL, to: dest)
            }
            let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
            _ = library.upsertSong(song)
            library.setDownloaded(songID: song.id, fileName: fileName, mimeType: stream.mimeType, size: size)
        } catch {
            print("[MoodifyDownload] failed \(song.id): \(error)")
        }
    }

    public func deleteDownload(song: MediaSong) {
        if let file = library.downloadedFileName(songID: song.id) ?? song.downloadedFileName {
            try? FileManager.default.removeItem(at: Self.downloadsDirectory().appendingPathComponent(file))
        }
        if let db = library.song(id: song.id) {
            db.downloadedFileName = nil
            library.save()
        }
        objectWillChange.send()
    }

    public func totalDownloadSizeBytes() -> Int64 {
        let dir = Self.downloadsDirectory()
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for f in files {
            if let v = try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize { total += Int64(v) }
        }
        return total
    }

    public func clearAllDownloads() {
        let dir = Self.downloadsDirectory()
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
        for s in library.downloadedSongs() { s.downloadedFileName = nil }
        library.save()
    }

    static func extensionForMime(_ mime: String?, url: URL) -> String {
        let fromURL = url.pathExtension
        if !fromURL.isEmpty, fromURL.count <= 5, !fromURL.contains("/") { return "." + fromURL }
        switch mime?.lowercased() {
        case "audio/webm": return ".webm"
        case "audio/mp4", "audio/m4a", "audio/x-m4a": return ".m4a"
        case "audio/mpeg": return ".mp3"
        case "audio/ogg": return ".ogg"
        case "audio/flac": return ".flac"
        case "audio/aac": return ".aac"
        case "audio/opus": return ".opus"
        default: return ".m4a"
        }
    }

    // Called by the session delegate on the main actor.
    func finish(songID: String, url: URL?, error: Error?) {
        guard let cont = continuations.removeValue(forKey: songID) else { return }
        if let error { cont.resume(throwing: error) }
        else if let url { cont.resume(returning: url) }
        else { cont.resume(throwing: URLError(.unknown)) }
    }
    func updateProgress(songID: String, fraction: Double) {
        activeDownloads[songID] = fraction
    }
}

final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = DownloadDelegate()
    weak var manager: DownloadManager?
    private var taskSongIDs: [Int: String] = [:]
    private let lock = NSLock()

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        lock.lock(); let sid = taskSongIDs[downloadTask.taskIdentifier]; lock.unlock()
        guard let manager, let sid else { return }
        // location is a temp file that disappears after this callback — move it
        // synchronously into Downloads/<songID>.part before finishing.
        let dest = DownloadManager.downloadsDirectory().appendingPathComponent("\(sid).part")
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            Task { @MainActor in manager.finish(songID: sid, url: dest, error: nil) }
        } catch {
            Task { @MainActor in manager.finish(songID: sid, url: nil, error: error) }
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let sid = taskSongIDs[task.taskIdentifier]; lock.unlock()
        guard let manager, let sid, let error else { return }
        // Only finish with error if we didn't already finish successfully.
        Task { @MainActor in manager.finish(songID: sid, url: nil, error: error) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        lock.lock(); let sid = taskSongIDs[downloadTask.taskIdentifier]; lock.unlock()
        guard let manager, let sid, totalBytesExpectedToWrite > 0 else { return }
        let frac = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in manager.updateProgress(songID: sid, fraction: frac) }
    }
    var _register: ((Int, String) -> Void)? { { id, sid in
        self.lock.lock(); self.taskSongIDs[id] = sid; self.lock.unlock()
    } }
}

extension DownloadManager {
    func register(taskID: Int, songID: String) {
        DownloadDelegate.shared._register?(taskID, songID)
    }
}
