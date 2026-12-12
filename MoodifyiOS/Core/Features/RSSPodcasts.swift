// Moodify iOS — RSS podcasts (mirrors Android rsspodcast/RssPodcast.kt)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Subscribe by feed URL; XMLParser for channel/item (title, enclosure,
// pubDate, description, itunes:duration, itunes:image). Resume positions
// keyed "rss:" + first 32 hex of SHA-256(streamUrl), saved if >5s.
// Downloads to ApplicationSupport/rss/<key>.<ext> via .part atomic replace.

import Combine
import Foundation
import CryptoKit
import UIKit

public struct RSSFeed: Codable, Sendable {
    public var feedURL: URL
    public var title: String
    public var artworkURL: URL?
    public var episodes: [PodcastEpisode] = []
}

@MainActor
public final class RSSPodcastService: ObservableObject {
    public let settings: AppSettings
    public let library: LibraryStore

    @Published public private(set) var subscriptions: [RSSFeed] = []
    @Published public private(set) var downloadingEpisodes: [String: Double] = [:]

    private var positions: [String: Double] {
        get {
            guard let d = UserDefaults.standard.data(forKey: "podcastPositions"),
                  let m = try? JSONDecoder().decode([String: Double].self, from: d) else { return [:] }
            return m
        }
        set {
            if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: "podcastPositions") }
        }
    }

    public init(settings: AppSettings, library: LibraryStore) {
        self.settings = settings
        self.library = library
        if let d = UserDefaults.standard.data(forKey: "rssPodcasts"),
           let feeds = try? JSONDecoder().decode([RSSFeed].self, from: d) {
            subscriptions = feeds
        }
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(subscriptions) {
            UserDefaults.standard.set(d, forKey: "rssPodcasts")
        }
    }

    public static func positionKey(streamURL: URL) -> String {
        let hash = SHA256.hash(data: Data(streamURL.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return "rss:" + String(hash.prefix(32))
    }

    public func position(for episode: PodcastEpisode) -> Double {
        guard let url = episode.audioURL else { return 0 }
        return positions[Self.positionKey(streamURL: url)] ?? 0
    }
    public func savePosition(for episode: PodcastEpisode, sec: Double) {
        guard let url = episode.audioURL, sec > 5 else { return }
        var p = positions; p[Self.positionKey(streamURL: url)] = sec; positions = p
    }

    public func subscribe(feedURL: URL) async throws -> RSSFeed {
        let feed = try await fetchFeed(feedURL: feedURL)
        if let idx = subscriptions.firstIndex(where: { $0.feedURL == feedURL }) {
            subscriptions[idx] = feed
        } else {
            subscriptions.append(feed)
            library.upsertPodcast(PodcastMeta(id: feedURL.absoluteString, title: feed.title,
                                              artworkURL: feed.artworkURL, isRSS: true, feedURL: feedURL))
        }
        persist()
        if settings.podcastAutoDownload, let latest = feed.episodes.first {
            Task { await downloadEpisode(latest) }
        }
        return feed
    }

    public func unsubscribe(feedURL: URL) {
        subscriptions.removeAll { $0.feedURL == feedURL }
        persist()
    }

    public func refreshAll() async {
        for feed in subscriptions {
            if let fresh = try? await fetchFeed(feedURL: feed.feedURL) {
                if let idx = subscriptions.firstIndex(where: { $0.feedURL == feed.feedURL }) {
                    subscriptions[idx] = fresh
                }
            }
        }
        persist()
    }

    public func fetchFeed(feedURL: URL) async throws -> RSSFeed {
        let (data, resp) = try await URLSession.shared.data(from: feedURL)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else { throw InnerTubeError.http(code, nil) }
        let parser = RSSParser()
        parser.parse(data: data, feedURL: feedURL)
        guard let feed = parser.result else { throw InnerTubeError.decoding("Could not parse RSS feed") }
        // Attach resume positions as song resume info via episode.podcastID
        return feedWithPositions(feed)
    }

    private func feedWithPositions(_ feed: RSSFeed) -> RSSFeed {
        var f = feed
        for i in f.episodes.indices {
            if let url = f.episodes[i].audioURL {
                f.episodes[i].podcastID = Self.positionKey(streamURL: url)
            }
        }
        return f
    }

    public static func rssDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("rss", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func localFileURL(for episode: PodcastEpisode) -> URL? {
        guard let url = episode.audioURL else { return nil }
        let key = String(Self.positionKey(streamURL: url).dropFirst(4))
        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
        let candidate = Self.rssDirectory().appendingPathComponent("\(key).\(ext)")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    @discardableResult
    public func downloadEpisode(_ episode: PodcastEpisode) async -> URL? {
        guard let url = episode.audioURL else { return nil }
        let key = String(Self.positionKey(streamURL: url).dropFirst(4))
        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
        let dest = Self.rssDirectory().appendingPathComponent("\(key).\(ext)")
        if FileManager.default.fileExists(atPath: dest.path) { return dest }
        let part = dest.appendingPathExtension("part")
        downloadingEpisodes[episode.id] = 0
        defer { downloadingEpisodes[episode.id] = nil }
        do {
            let (tempURL, _) = try await URLSession.shared.download(from: url)
            try? FileManager.default.removeItem(at: part)
            try FileManager.default.moveItem(at: tempURL, to: part)
            try FileManager.default.moveItem(at: part, to: dest)
            return dest
        } catch {
            try? FileManager.default.removeItem(at: part)
            return nil
        }
    }

    public func song(for episode: PodcastEpisode) -> MediaSong {
        var s = episode.asSong()
        s.artists = []
        s.podcastResumeSec = position(for: episode)
        if let local = localFileURL(for: episode) {
            s.directStreamURL = local
            s.downloadedFileName = local.lastPathComponent
        }
        return s
    }
}

// MARK: - XML parsing

final class RSSParser: NSObject, XMLParserDelegate {
    var result: RSSFeed?
    private var feedURL: URL!
    private var currentTag = ""
    private var currentText = ""
    private var inItem = false
    private var inChannelImage = false
    private var episodes: [PodcastEpisode] = []
    private var channelTitle = ""
    private var channelImage: String?
    // current episode fields
    private var epTitle: String?
    private var epDescription: String?
    private var epPubDate: String?
    private var epEnclosure: String?
    private var epDuration: String?
    private var epImage: String?
    private var epGUID: String?

    func parse(data: Data, feedURL: URL) {
        self.feedURL = feedURL
        let p = XMLParser(data: data)
        p.delegate = self
        p.shouldProcessNamespaces = true
        _ = p.parse()
        // Build even if title empty
        result = RSSFeed(feedURL: feedURL, title: channelTitle.isEmpty ? feedURL.host ?? "Podcast" : channelTitle,
                         artworkURL: channelImage.flatMap(URL.init(string:)), episodes: episodes)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let tag = (qName ?? elementName).components(separatedBy: ":").last ?? elementName
        currentTag = tag
        currentText = ""
        if tag == "item" {
            inItem = true
            epTitle = nil; epDescription = nil; epPubDate = nil; epEnclosure = nil; epDuration = nil; epImage = nil; epGUID = nil
        }
        if tag == "enclosure" {
            epEnclosure = attributeDict["url"]
        }
        if tag == "image" && !inItem { inChannelImage = true }
        if tag == "image" && inItem {
            epImage = attributeDict["href"]
        }
        if qName?.hasSuffix("itunes:image") == true || tag == "image" {
            if let href = attributeDict["href"] {
                if inItem { epImage = href } else { channelImage = href }
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let tag = (qName ?? elementName).components(separatedBy: ":").last ?? elementName
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if inItem {
            switch tag {
            case "title": epTitle = text
            case "description": epDescription = text
            case "pubDate": epPubDate = text
            case "enclosure": break // url from attributes
            case "duration": epDuration = text
            case "guid": epGUID = text
            case "image": if !text.isEmpty, epImage == nil { epImage = text }
            case "item":
                defer { inItem = false }
                guard let title = epTitle, !title.isEmpty else { return }
                let audioURL = epEnclosure.flatMap(URL.init(string:))
                let date = epPubDate.flatMap(Self.parseRFC822)
                let ep = PodcastEpisode(
                    id: epGUID ?? audioURL?.absoluteString ?? title,
                    title: title, descriptionText: epDescription,
                    publishedDate: date, durationSec: epDuration.flatMap(Self.parseDuration),
                    artworkURL: (epImage ?? channelImage).flatMap(URL.init(string:)),
                    audioURL: audioURL, podcastID: feedURL.absoluteString)
                episodes.append(ep)
            default: break
            }
        } else {
            switch tag {
            case "title": if channelTitle.isEmpty { channelTitle = text }
            case "url": if inChannelImage { channelImage = text }
            case "image": inChannelImage = false
            default: break
            }
        }
        currentText = ""
    }

    static func parseDuration(_ s: String) -> Int? {
        let parts = s.split(separator: ":").compactMap { Int($0) }
        if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
        if parts.count == 2 { return parts[0] * 60 + parts[1] }
        if parts.count == 1 { return parts[0] }
        return nil
    }

    static func parseRFC822(_ s: String) -> Date? {
        let fmts = ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz",
                    "dd MMM yyyy HH:mm:ss Z", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd HH:mm:ss"]
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in fmts {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}
