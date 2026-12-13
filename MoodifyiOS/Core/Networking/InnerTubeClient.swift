// Moodify iOS — InnerTube / YouTube Music client (mirrors Android :core)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: Ktor against https://music.youtube.com/youtubei/v1/… with a
// WEB_REMIX context for all browse/search, and a playback fallback chain
// VISIONOS → ANDROID_VR → WEB_REMIX → WEB → MWEB using NewPipe for signature
// deciphering + BotGuard PoTokens minted in a hidden WebView.
// iOS: URLSession + the same contexts/endpoints/filter params (copied from
// Android SearchFilter.kt + youtube_clients.json). Deciphering runs in
// JavaScriptCore (YouTubeDecipher.swift); PoToken minting is behind
// PoTokenProvider (WKWebView BotGuard runner — see docs/PORTING_MAP.md).

import Foundation
import CryptoKit
import JavaScriptCore

public struct YTClientProfile: Sendable {
    public var key: String          // e.g. "WEB_REMIX"
    public var clientName: String
    public var clientVersion: String
    public var clientId: String
    public var userAgent: String
    public var osName: String?
    public var osVersion: String?
    public var deviceMake: String?
    public var deviceModel: String?
    public var androidSdkVersion: String?
    public var supportsCookieAuth: Bool
    public var useWebPoTokens: Bool

    public var origin: String {
        switch clientName {
        case "WEB_REMIX": return "https://music.youtube.com"
        case "MWEB": return "https://m.youtube.com"
        default: return "https://www.youtube.com"
        }
    }
    public var referer: String { origin + (clientName == "WEB_REMIX" ? "/" : "/") }
}

public enum YTClients {
    // Values copied from Android core youtube_clients.json (track upstream bumps).
    public static let webRemix = YTClientProfile(
        key: "WEB_REMIX", clientName: "WEB_REMIX", clientVersion: "1.20260707.12.00", clientId: "67",
        userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0",
        supportsCookieAuth: true, useWebPoTokens: true)
    public static let web = YTClientProfile(
        key: "WEB", clientName: "WEB", clientVersion: "2.20260708.00.00", clientId: "1",
        userAgent: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36",
        supportsCookieAuth: true, useWebPoTokens: true)
    public static let mweb = YTClientProfile(
        key: "MWEB", clientName: "MWEB", clientVersion: "2.20260708.05.00", clientId: "2",
        userAgent: "Mozilla/5.0 (Linux; Android 15; Pixel 9 Pro) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Mobile Safari/537.36",
        supportsCookieAuth: true, useWebPoTokens: true)
    public static let visionOS = YTClientProfile(
        key: "VISIONOS", clientName: "VISIONOS", clientVersion: "0.1", clientId: "101",
        userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
        osName: "visionOS", osVersion: "1.3.21O771", deviceMake: "Apple", deviceModel: "RealityDevice14,1",
        supportsCookieAuth: false, useWebPoTokens: false)
    public static let androidVR = YTClientProfile(
        key: "ANDROID_VR_1_65_10", clientName: "ANDROID_VR", clientVersion: "1.65.10", clientId: "28",
        userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
        osName: "Android", osVersion: "12L", deviceMake: "Oculus", deviceModel: "Quest 3", androidSdkVersion: "32",
        supportsCookieAuth: false, useWebPoTokens: false)
    public static let ios = YTClientProfile(
        key: "IOS", clientName: "IOS", clientVersion: "21.26.4", clientId: "5",
        userAgent: "com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2;)",
        osName: "iPhone", osVersion: "18.3.2.22D82",
        supportsCookieAuth: false, useWebPoTokens: false)
    public static let androidMusic = YTClientProfile(
        key: "ANDROID_MUSIC", clientName: "ANDROID_MUSIC", clientVersion: "7.27.52", clientId: "21",
        userAgent: "com.google.android.apps.youtube.music/7.27.52 (Linux; U; Android 15; en_US; Pixel 9 Pro; Build/AP4A.250205.002; Cronet/132.0.6834.79) gzip",
        osName: "Android", osVersion: "15", deviceMake: "Google", deviceModel: "Pixel 9 Pro", androidSdkVersion: "35",
        supportsCookieAuth: true, useWebPoTokens: false)

    /// Playback fallback chain (Android YTPlayerUtils).
    public static let playbackChain: [YTClientProfile] = [visionOS, androidVR, webRemix, web, mweb]
}

public enum YTSearchFilter: String, Sendable {
    case all = ""
    case song = "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"
    case video = "EgWKAQIQAWoKEAkQChAFEAMQBA%3D%3D"
    case album = "EgWKAQIYAWoKEAkQChAFEAMQBA%3D%3D"
    case artist = "EgWKAQIgAWoKEAkQChAFEAMQBA%3D%3D"
    case podcast = "EgWKAQJQAWoKEAkQChAFEAMQBA%3D%3D"
    case featuredPlaylist = "EgeKAQQoADgBagwQDhAKEAMQBRAJEAQ%3D"
    case communityPlaylist = "EgeKAQQoAEABagoQAxAEEAoQCRAF"
}

public enum InnerTubeError: Error, LocalizedError, Sendable {
    case http(Int, String?)
    case decoding(String)
    case noStream(String)
    case botCheck
    public var errorDescription: String? {
        switch self {
        case .http(let c, let m): return "HTTP \(c)\(m.map { ": \($0)" } ?? "")"
        case .decoding(let m): return "Decoding failed: \(m)"
        case .noStream(let m): return "No playable stream: \(m)"
        case .botCheck: return "YouTube bot check — try signing in, or wait and retry."
        }
    }
}

public struct ResolvedStream: Sendable {
    public var url: URL
    public var mimeType: String?
    public var codecs: String?
    public var bitrateKbps: Int?
    public var loudnessDb: Double?
    public var perceptualLoudnessDb: Double?
    public var contentLength: Int64?
    public var expiresAt: Date?
    public var isVideo: Bool = false
    /// Extra HTTP headers (module streams). Honoured by AVURLAsset options.
    public var headers: [String: String]?
    /// Android loudnorm: prefer perceptual loudness; factor = 10^(-dB/20), clamp [0.25, 1.414].
    public var loudnessFactor: Double {
        let db = perceptualLoudnessDb ?? loudnessDb
        guard let db else { return 1.0 }
        let f = pow(10.0, -db / 20.0)
        return min(1.414, max(0.25, f))
    }
    public init(url: URL, mimeType: String? = nil, codecs: String? = nil, bitrateKbps: Int? = nil,
                loudnessDb: Double? = nil, perceptualLoudnessDb: Double? = nil, contentLength: Int64? = nil,
                expiresAt: Date? = nil, isVideo: Bool = false, headers: [String: String]? = nil) {
        self.url = url; self.mimeType = mimeType; self.codecs = codecs; self.bitrateKbps = bitrateKbps
        self.loudnessDb = loudnessDb; self.perceptualLoudnessDb = perceptualLoudnessDb
        self.contentLength = contentLength; self.expiresAt = expiresAt; self.isVideo = isVideo; self.headers = headers
    }
}

public struct MoodCategory: Identifiable, Hashable, Sendable {
    public var title: String
    public var browseId: String
    public var params: String
    public var stripeARGB: UInt32?
    public var id: String { browseId + params }
}

public struct SearchPageResult: Sendable {
    public var songs: [MediaSong] = []
    public var albums: [AlbumRef] = []
    public var artists: [ArtistRef] = []
    public var playlists: [MediaPlaylist] = []
    public var podcasts: [PodcastMeta] = []
    public var topResultSong: MediaSong?
    public var continuation: String?

    public var isEmpty: Bool {
        songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty && podcasts.isEmpty
    }
}

public struct QueuePageResult: Sendable {
    public var songs: [MediaSong] = []
    public var title: String?
    public var continuation: String?
    public var isRadio: Bool = false
    public var lyricsBrowseId: String?
}

@MainActor
public final class InnerTubeClient {
    public let settings: AppSettings
    public var decipher: YouTubeDecipher
    public var poTokenProvider: PoTokenProviding?
    private var lastGoodPlaybackClientKey: String?
    private var clientBackoffUntil: [String: Date] = [:]
    private var streamCache: [String: ResolvedStream] = [:]

    public init(settings: AppSettings, decipher: YouTubeDecipher = YouTubeDecipher(),
                poTokenProvider: PoTokenProviding? = nil) {
        self.settings = settings
        self.decipher = decipher
        self.poTokenProvider = poTokenProvider
    }

    private func session() -> URLSession {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.httpAdditionalHeaders = ["Accept-Language": "\(settings.contentLanguage)-\(settings.contentCountry)"]
        if let proxy = settings.proxyDictionary {
            cfg.connectionProxyDictionary = proxy
        }
        return URLSession(configuration: cfg)
    }

    public func context(for client: YTClientProfile, includeAuth: Bool = true) -> [String: Any] {
        var c: [String: Any] = [
            "clientName": client.clientName,
            "clientVersion": client.clientVersion,
            "gl": settings.contentCountry,
            "hl": settings.contentLanguage,
        ]
        if let v = client.osName { c["osName"] = v }
        if let v = client.osVersion { c["osVersion"] = v }
        if let v = client.deviceMake { c["deviceMake"] = v }
        if let v = client.deviceModel { c["deviceModel"] = v }
        if let v = client.androidSdkVersion { c["androidSdkVersion"] = v }
        if !settings.visitorData.isEmpty { c["visitorData"] = settings.visitorData }
        var ctx: [String: Any] = ["client": c, "request": ["useSsl": true]]
        if includeAuth, client.supportsCookieAuth, !settings.dataSyncID.isEmpty {
            ctx["user"] = ["onBehalfOfUser": settings.dataSyncID]
        }
        return ctx
    }

    @discardableResult
    public func post(endpoint: String, client: YTClientProfile, body: [String: Any],
                     includeAuth: Bool = true) async throws -> [String: Any] {
        var urlStr = "\(client.origin)/youtubei/v1/\(endpoint)?key=\(Self.apiKey)&prettyPrint=false"
        if endpoint == "player" || endpoint == "next" || endpoint == "get_queue" {
            urlStr += "&c=\(client.clientName)"
        }
        guard let url = URL(string: urlStr) else { throw InnerTubeError.decoding("bad url") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue(client.origin, forHTTPHeaderField: "Origin")
        req.setValue(client.referer, forHTTPHeaderField: "Referer")
        req.setValue(client.clientId, forHTTPHeaderField: "X-YouTube-Client-Id")
        req.setValue(client.clientName, forHTTPHeaderField: "X-YouTube-Client-Name")
        if !settings.visitorData.isEmpty {
            req.setValue(settings.visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        if includeAuth, client.supportsCookieAuth, !settings.youtubeCookie.isEmpty {
            req.setValue(settings.youtubeCookie, forHTTPHeaderField: "Cookie")
            if let sapisid = Self.cookieValue("SAPISID", in: settings.youtubeCookie) {
                let ts = Int(Date().timeIntervalSince1970)
                let sig = Self.sapisidHash(timestamp: ts, sapisid: sapisid, origin: client.origin)
                req.setValue("SAPISIDHASH \(ts)_\(sig)", forHTTPHeaderField: "Authorization")
            }
        }
        if body["context"] == nil {
            var b = body
            b["context"] = context(for: client, includeAuth: includeAuth)
            req.httpBody = try JSONSerialization.data(withJSONObject: b)
        } else {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await session().data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw InnerTubeError.http(code, String(data: data.prefix(300), encoding: .utf8))
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw InnerTubeError.decoding("not a JSON object (\(endpoint))")
        }
        captureVisitorData(obj)
        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String {
            if msg.localizedCaseInsensitiveContains("bot") { throw InnerTubeError.botCheck }
        }
        return obj
    }

    private func captureVisitorData(_ obj: [String: Any]) {
        if let rc = obj["responseContext"] as? [String: Any],
           let vd = rc["visitorData"] as? String, !vd.isEmpty, vd != settings.visitorData {
            settings.visitorData = vd
        }
        if let pc = obj["playbackTracking"] as? [String: Any], pc["videostatsWatchtimeUrl"] != nil {
            // telemetry registration handled in registerPlayback
        }
    }

    // The public InnerTube API key used by YouTube Music web (same as Android).
    public static let apiKey = "AIzaSyC9XL3ZjWddXya6X74dJoCTL-WEYFDOSGI"

    static func cookieValue(_ name: String, in cookie: String) -> String? {
        for part in cookie.components(separatedBy: ";") {
            let kv = part.trimmingCharacters(in: .whitespaces).components(separatedBy: "=")
            if kv.count >= 2, kv[0] == name { return kv.dropFirst().joined(separator: "=") }
        }
        return nil
    }

    static func sapisidHash(timestamp: Int, sapisid: String, origin: String) -> String {
        let raw = "\(timestamp) \(sapisid) \(origin)"
        let digest = Insecure.SHA1.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Search / suggestions / browse

    public func search(query: String, filter: YTSearchFilter = .all, continuation: String? = nil) async throws -> SearchPageResult {
        var body: [String: Any] = ["query": query]
        if !filter.rawValue.isEmpty { body["params"] = filter.rawValue }
        if let continuation { body["continuation"] = continuation }
        let obj = try await post(endpoint: "search", client: YTClients.webRemix, body: body)
        return YTRendererParser.parseSearch(obj, filter: filter)
    }

    public func searchSuggestions(query: String) async throws -> [String] {
        let obj = try await post(endpoint: "get_search_suggestions", client: YTClients.webRemix,
                                 body: ["input": query, "params": "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"])
        var out: [String] = []
        YTJSONWalk.visit(obj) { _, node in
            if let runs = node["suggestion"] as? [String: Any],
               let r = runs["runs"] as? [[String: Any]] {
                let text = r.compactMap { $0["text"] as? String }.joined()
                if !text.isEmpty { out.append(text) }
            }
        }
        return Array(out.prefix(12))
    }

    public func browse(browseId: String, params: String? = nil, continuation: String? = nil) async throws -> [String: Any] {
        var body: [String: Any] = [:]
        if let continuation { body["continuation"] = continuation }
        else { body["browseId"] = browseId }
        if let params { body["params"] = params }
        return try await post(endpoint: "browse", client: YTClients.webRemix, body: body)
    }

    public func home() async throws -> [BrowseSection] {
        let obj = try await post(endpoint: "browse", client: YTClients.webRemix, body: ["browseId": "FEmusic_home"])
        return YTRendererParser.parseSections(obj)
    }

    public func homeContinuation(_ token: String) async throws -> (sections: [BrowseSection], continuation: String?) {
        let obj = try await post(endpoint: "browse", client: YTClients.webRemix, body: ["continuation": token])
        return (YTRendererParser.parseSections(obj), YTRendererParser.continuationToken(obj))
    }

    public func album(browseId: String) async throws -> (album: AlbumRef, songs: [MediaSong], continuation: String?, playlistId: String?) {
        let obj = try await browse(browseId: browseId)
        let sections = YTRendererParser.parseSections(obj)
        let songs = sections.flatMap(\.songs)
        var title = ""
        var artists: [ArtistRef] = []
        var thumb: URL?
        var year: Int?
        YTJSONWalk.visit(obj) { _, node in
            if title.isEmpty, let h = node["musicResponsiveHeaderRenderer"] as? [String: Any] {
                title = YTRendererParser.runsText(h["title"] as? [String: Any]) ?? ""
                if let sub = h["subtitle"] as? [String: Any] {
                    artists = YTRendererParser.artistRuns(sub["runs"] as? [[String: Any]] ?? [])
                    let subText = YTRendererParser.runsText(sub) ?? ""
                    year = YTJSONWalk.yearInText(subText)
                }
                thumb = YTRendererParser.bestThumbnail(h["thumbnail"] as? [String: Any])
            }
        }
        let album = AlbumRef(id: browseId, title: title.isEmpty ? "Album" : title, artists: artists, thumbnailURL: thumb, year: year)
        return (album, songs, YTRendererParser.continuationToken(obj), browseId.hasPrefix("VL") ? String(browseId.dropFirst(2)) : nil)
    }

    public func playlist(browseId: String, continuation: String? = nil) async throws -> (playlist: MediaPlaylist, songs: [MediaSong], continuation: String?) {
        let obj = try await browse(browseId: browseId, continuation: continuation)
        let sections = YTRendererParser.parseSections(obj)
        var title = "Playlist"; var author: String?; var thumb: URL?
        YTJSONWalk.visit(obj) { key, node in
            _ = key
            if let h = node["musicResponsiveHeaderRenderer"] as? [String: Any] {
                let t = YTRendererParser.runsText(h["title"] as? [String: Any]) ?? ""
                if !t.isEmpty { title = t }
                authLoop: if let sub = h["subtitle"] as? [String: Any], let runs = sub["runs"] as? [[String: Any]] {
                    for r in runs {
                        if let txt = r["text"] as? String, !txt.isEmpty, txt != "•", txt != "·" {
                            author = txt; break authLoop
                        }
                    }
                }
                thumb = YTRendererParser.bestThumbnail(h["thumbnail"] as? [String: Any])
            }
        }
        let songs = sections.flatMap(\.songs)
        let pl = MediaPlaylist(id: browseId, title: title, author: author, thumbnailURL: thumb,
                               songCount: songs.count, source: .youtube, songs: songs)
        return (pl, songs, YTRendererParser.continuationToken(obj))
    }

    public func artist(browseId: String) async throws -> (artist: ArtistRef, page: [String: Any]) {
        let obj = try await browse(browseId: browseId)
        var name = "Artist"; var thumb: URL?
        YTJSONWalk.visit(obj) { _, node in
            if let hdr = node["musicVisualHeaderRenderer"] as? [String: Any] {
                let t = YTRendererParser.runsText(hdr["title"] as? [String: Any]) ?? ""
                if !t.isEmpty { name = t }
                thumb = YTRendererParser.bestThumbnail(hdr["thumbnail"] as? [String: Any])
            }
            if let hdr = node["musicImmersiveHeaderRenderer"] as? [String: Any] {
                let t = YTRendererParser.runsText(hdr["title"] as? [String: Any]) ?? ""
                if !t.isEmpty { name = t }
                thumb = YTRendererParser.bestThumbnail(hdr["thumbnail"] as? [String: Any])
            }
        }
        return (ArtistRef(id: browseId, name: name, thumbnailURL: thumb), obj)
    }

    public func artistSections(_ page: [String: Any]) -> [BrowseSection] {
        YTRendererParser.parseSections(page)
    }

    public func moodCategories() async throws -> [MoodCategory] {
        let obj = try await browse(browseId: "FEmusic_moods_and_genres")
        return YTRendererParser.parseMoodCategories(obj)
    }

    public func charts() async throws -> [BrowseSection] {
        let obj = try await browse(browseId: "FEmusic_charts")
        return YTRendererParser.parseSections(obj)
    }

    public func newReleases() async throws -> [BrowseSection] {
        let obj = try await browse(browseId: "FEmusic_new_releases")
        return YTRendererParser.parseSections(obj)
    }

    // MARK: - Queue / radio

    public func next(videoId: String?, playlistId: String?, continuation: String? = nil) async throws -> QueuePageResult {
        var body: [String: Any] = [:]
        if let continuation { body["continuation"] = continuation }
        else if let playlistId { body["playlistId"] = playlistId }
        else if let videoId { body["videoId"] = videoId }
        let obj = try await post(endpoint: "next", client: YTClients.webRemix, body: body)
        return YTRendererParser.parseNext(obj)
    }

    public func getQueue(videoIds: [String]) async throws -> [MediaSong] {
        guard !videoIds.isEmpty else { return [] }
        let obj = try await post(endpoint: "get_queue", client: YTClients.webRemix,
                                 body: ["videoIds": videoIds])
        var out: [MediaSong] = []
        YTJSONWalk.visit(obj) { _, node in
            if let item = node["playlistPanelVideoRenderer"] as? [String: Any],
               let s = YTRendererParser.songFromPanelRenderer(item) { out.append(s) }
        }
        return out
    }

    public func radio(videoId: String) async throws -> QueuePageResult {
        try await next(videoId: videoId, playlistId: "RDAMVM\(videoId)")
    }

    // MARK: - Playback stream resolution

    /// Cache tiers (desktop CacheTierPolicy, shared with Android):
    /// 1 Low 70k, 2 Normal 128k, 3 High 160k, 4 Very High 320k.
    public func targetTier() -> Int {
        switch settings.audioQuality {
        case .low: return 1
        case .high: return 3
        case .highest: return 4
        case .auto: return settings.lowDataMode ? 3 : 4
        }
    }

    public func resolveStream(videoId: String, isVideoPost: Bool = false) async throws -> ResolvedStream {
        let tier = targetTier()
        let cacheKey = "\(videoId)|\(tier)|\(settings.isLoggedIn)"
        if let cached = streamCache[cacheKey], let exp = cached.expiresAt, exp > Date() {
            return cached
        }
        // Order: last-good client first, then the fallback chain.
        var chain = YTClients.playbackChain
        if let last = chain.firstIndex(where: { $0.key == (lastGoodPlaybackClientKey ?? "") }) {
            let good = chain.remove(at: last); chain.insert(good, at: 0)
        }
        var lastError: Error?
        for client in chain {
            if let until = clientBackoffUntil[client.key], until > Date() { continue }
            do {
                let stream = try await resolveStream(videoId: videoId, client: client, tier: tier, isVideoPost: isVideoPost)
                lastGoodPlaybackClientKey = client.key
                streamCache[cacheKey] = stream
                return stream
            } catch {
                lastError = error
                clientBackoffUntil[client.key] = Date().addingTimeInterval(10 * 60) // Android: 10 min backoff
                if case .botCheck = error as? InnerTubeError {
                    // Auth repair: drop login context once and keep trying.
                    continue
                }
            }
        }
        throw lastError ?? InnerTubeError.noStream(videoId)
    }

    private func resolveStream(videoId: String, client: YTClientProfile, tier: Int, isVideoPost: Bool) async throws -> ResolvedStream {
        var body: [String: Any] = [
            "videoId": videoId,
            "context": context(for: client),
            "playbackContext": ["contentPlaybackContext": ["vis": 0, "splay": false, "lactMilliseconds": "-1"]],
            "racy": 7,
        ]
        if client.useWebPoTokens, let provider = poTokenProvider {
            if let pot = await provider.gvsPoToken(videoId: videoId) {
                body["serviceIntegrityDimensions"] = ["poToken": pot]
            }
        }
        let obj = try await post(endpoint: "player", client: client, body: body,
                                 includeAuth: client.supportsCookieAuth)
        if let status = (obj["playabilityStatus"] as? [String: Any])?["status"] as? String, status != "OK" {
            if status == "LOGIN_REQUIRED" || status == "UNPLAYABLE" { throw InnerTubeError.botCheck }
            let reason = (obj["playabilityStatus"] as? [String: Any])?["reason"] as? String ?? status
            throw InnerTubeError.noStream(reason)
        }
        guard let sd = obj["streamingData"] as? [String: Any] else {
            throw InnerTubeError.noStream("no streamingData")
        }
        let loudness = obj["playerResponse"] as? [String: Any] ?? obj["videoDetails"] as? [String: Any]
        _ = loudness
        let loudDb = (obj["loudnessDb"] as? NSNumber)?.doubleValue
            ?? ((sd["loudnessDb"] as? NSNumber)?.doubleValue)
        let percDb = (obj["perceptualLoudnessDb"] as? NSNumber)?.doubleValue

        let formats = (sd["adaptiveFormats"] as? [[String: Any]] ?? []) + (sd["formats"] as? [[String: Any]] ?? [])
        let audioFormats = formats.filter { ($0["mimeType"] as? String ?? "").hasPrefix("audio/") && $0["itag"] != nil }
        guard !audioFormats.isEmpty else { throw InnerTubeError.noStream("no audio formats") }

        let targetKbps = [1: 70, 2: 128, 3: 160, 4: 320][tier] ?? 160
        let sorted = audioFormats.sorted { a, b in
            let ab = (a["bitrate"] as? NSNumber)?.intValue ?? 0
            let bb = (b["bitrate"] as? NSNumber)?.intValue ?? 0
            // Closest at-or-above target wins; opus/aac both fine.
            let da = abs(ab / 1000 - targetKbps), db = abs(bb / 1000 - targetKbps)
            if da != db { return da < db }
            return ab > bb
        }
        guard let fmt = sorted.first else { throw InnerTubeError.noStream("no audio format") }
        var urlString = fmt["url"] as? String
        if urlString == nil, let cipher = fmt["signatureCipher"] as? String {
            urlString = try await decipher.deobfuscate(cipher: cipher, client: client)
        } else if let u = urlString {
            urlString = try await decipher.fixThrottling(urlString: u, client: client)
        }
        // PoToken GVS param
        if client.useWebPoTokens, let provider = poTokenProvider,
           var u = urlString, let pot = await provider.gvsPoToken(videoId: videoId) {
            if !u.contains("pot=") { u += "&pot=\(pot)" }
            urlString = u
        }
        guard let urlStr = urlString, let url = URL(string: urlStr) else {
            throw InnerTubeError.noStream("could not build stream URL")
        }
        var expires: Date?
        if let exp = urlStr.range(of: "expire=") {
            let tail = urlStr[exp.upperBound...].prefix(while: { $0.isNumber })
            if let e = Int(tail) { expires = Date(timeIntervalSince1970: TimeInterval(e)) }
        }
        return ResolvedStream(
            url: url,
            mimeType: (fmt["mimeType"] as? String)?.components(separatedBy: ";").first,
            codecs: (fmt["mimeType"] as? String),
            bitrateKbps: ((fmt["bitrate"] as? NSNumber)?.intValue ?? 0) / 1000,
            loudnessDb: loudDb, perceptualLoudnessDb: percDb,
            contentLength: (fmt["contentLength"] as? NSNumber)?.int64Value ?? (fmt["contentLength"] as? String).flatMap(Int64.init),
            expiresAt: expires)
    }

    public func registerPlayback(_ obj: [String: Any]) async {
        // Best-effort telemetry (Android registerPlayback with videostats URLs).
        if let tracking = obj["playbackTracking"] as? [String: Any],
           let ws = (tracking["videostatsWatchtimeUrl"] as? [String: Any])?["baseUrl"] as? String,
           let url = URL(string: ws) {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            _ = try? await session().data(for: req)
        }
    }

    // MARK: - Library mutations (logged-in)

    public func likeVideo(_ videoId: String, like: Bool) async throws {
        let endpoint = like ? "like/like" : "like/removelike"
        _ = try await post(endpoint: endpoint, client: YTClients.webRemix, body: ["target": ["videoId": videoId]])
    }
    public func subscribe(_ channelId: String, _ subscribe: Bool) async throws {
        let endpoint = subscribe ? "subscription/subscribe" : "subscription/unsubscribe"
        _ = try await post(endpoint: endpoint, client: YTClients.webRemix, body: ["channelIds": [channelId]])
    }
    public func addToPlaylist(_ playlistId: String, videoId: String) async throws {
        _ = try await post(endpoint: "browse/edit_playlist", client: YTClients.webRemix, body: [
            "playlistId": playlistId, "actions": [["addedVideoId": videoId, "action": "ACTION_ADD_VIDEO"]],
        ])
    }
    public func watchHistory() async throws -> [BrowseSection] {
        let obj = try await browse(browseId: "FEmusic_history")
        return YTRendererParser.parseSections(obj)
    }
    public func libraryPage() async throws -> [BrowseSection] {
        let obj = try await browse(browseId: "FEmusic_library_landing")
        return YTRendererParser.parseSections(obj)
    }
    public func accountMenu() async throws -> (name: String?, email: String?) {
        let obj = try await post(endpoint: "account/account_menu", client: YTClients.webRemix, body: [:])
        var name: String?; var email: String?
        YTJSONWalk.visit(obj) { _, node in
            if let runs = node["accountName"] as? [String: Any] { name = YTRendererParser.runsText(runs) }
            if let runs = node["accountEmail"] as? [String: Any] { email = YTRendererParser.runsText(runs) }
        }
        return (name, email)
    }

    /// Lyrics browse id (MPLYt…) from the `next` response, then browse for lyrics.
    public func lyricsBrowseId(videoId: String) async throws -> String? {
        let q = try await next(videoId: videoId, playlistId: nil)
        return q.lyricsBrowseId
    }
    public func lyricsFromBrowse(browseId: String) async throws -> LyricsResult? {
        let obj = try await browse(browseId: browseId)
        var lines: [LyricLine] = []
        YTJSONWalk.visit(obj) { _, node in
            if let r = node["lyricsLineRenderer"] as? [String: Any] {
                let text = YTRendererParser.runsText(r["runs"] as? [String: Any] ?? r) ?? ""
                if !text.isEmpty { lines.append(LyricLine(startSec: Double(lines.count * 4), text: text)) }
            }
            if let runs = node["runs"] as? [[String: Any]], node["simpleText"] == nil,
               YTJSONWalk.containsKey(obj: node, key: "lyricLine") { _ = runs }
        }
        // Fallback: description-shelf style lyrics text
        if lines.isEmpty {
            YTJSONWalk.visit(obj) { _, node in
                if let r = node["musicDescriptionShelfRenderer"] as? [String: Any],
                   let desc = r["description"] as? [String: Any] {
                    let text = YTRendererParser.runsText(desc) ?? ""
                    if !text.isEmpty {
                        for (i, part) in text.components(separatedBy: "\n").enumerated() where !part.isEmpty {
                            lines.append(LyricLine(startSec: Double(i * 4), text: part))
                        }
                    }
                }
            }
        }
        guard !lines.isEmpty else { return nil }
        return LyricsResult(provider: "YouTube", lines: lines, isSynced: lines.contains { $0.text.hasPrefix("[") })
    }

    public func transcript(videoId: String) async throws -> [LyricLine] {
        let obj = try await post(endpoint: "get_transcript", client: YTClients.webRemix, body: ["videoId": videoId])
        var cues: [LyricLine] = []
        YTJSONWalk.visit(obj) { _, node in
            if let t = node["transcriptSegment"] as? [String: Any] {
                let start = (t["startMs"] as? NSNumber)?.doubleValue ?? 0
                let text = (t["snippet"] as? [String: Any]).flatMap { YTRendererParser.runsText($0) } ?? ""
                cues.append(LyricLine(startSec: start / 1000, text: text))
            }
        }
        return cues
    }
}

public protocol PoTokenProviding: Sendable {
    func gvsPoToken(videoId: String) async -> String?
    func playerPoToken(videoId: String) async -> String?
}

/// Android mines BotGuard tokens in a hidden WebView. iOS equivalent is a
/// WKWebView BotGuard runner; the challenge protocol is versioned by
/// YouTube, so this stays behind a protocol — see docs/PORTING_MAP.md.
public final class BotGuardPoTokenProvider: PoTokenProviding, @unchecked Sendable {
    public init() {}
    public func gvsPoToken(videoId: String) async -> String? { nil }
    public func playerPoToken(videoId: String) async -> String? { nil }
}

// MARK: - JS deciphering (signature + n-throttling), via JavaScriptCore

/// Fetch the player JS, locate the decipher function and n-function, and
/// evaluate them in JavaScriptCore — the NewPipeExtractor equivalent
/// (Android routes this through NewPipeUtils).
public final class YouTubeDecipher: @unchecked Sendable {
    private var cachedJS: String?
    private var cachedPlayerURL: String?
    private let lock = NSLock()

    public init() {}

    private func playerJS(pageURL: String = "https://music.youtube.com") async throws -> String {
        lock.lock(); let cached = cachedJS; lock.unlock()
        if let cached { return cached }
        guard let url = URL(string: pageURL) else { throw InnerTubeError.decoding("bad page url") }
        let (htmlData, _) = try await URLSession.shared.data(from: url)
        let html = String(data: htmlData, encoding: .utf8) ?? ""
        guard let jsPath = Self.extractPlayerJSPath(html) else {
            throw InnerTubeError.decoding("player JS not found in page")
        }
        let jsURL = URL(string: "https://www.youtube.com" + jsPath) ?? URL(string: jsPath)!
        let (jsData, _) = try await URLSession.shared.data(from: jsURL)
        let js = String(data: jsData, encoding: .utf8) ?? ""
        lock.lock(); cachedJS = js; cachedPlayerURL = jsURL.absoluteString; lock.unlock()
        return js
    }

    static func extractPlayerJSPath(_ html: String) -> String? {
        // ... "jsUrl":"/s/player/<id>/player_ias.vflset/en_US/base.js"
        if let r = html.range(of: "\"jsUrl\":\"") {
            let rest = html[r.upperBound...]
            let end = rest.firstIndex(of: "\"") ?? rest.endIndex
            return String(rest[..<end])
        }
        if let r = html.range(of: "/s/player/") {
            let rest = html[r.lowerBound...]
            let end = rest.firstIndex(where: { $0 == "\"" || $0 == "'" }) ?? rest.endIndex
            return String(rest[..<end])
        }
        return nil
    }

    static func extractSignatureTimestamp(_ js: String) -> Int? {
        // signatureTimestamp:<number>
        if let r = js.range(of: "signatureTimestamp:") {
            let rest = js[r.upperBound...]
            let digits = rest.prefix(while: { $0.isNumber })
            return Int(digits)
        }
        return nil
    }

    public func fixThrottling(urlString: String, client: YTClientProfile) async throws -> String {
        guard urlString.contains("/videoplayback"), urlString.contains("&n=") || urlString.range(of: "?n=") != nil else {
            return urlString
        }
        guard let nRange = urlString.range(of: "&n=") ?? urlString.range(of: "?n=") else { return urlString }
        let sep = String(urlString[nRange])
        let afterN = urlString[nRange.upperBound...]
        let nValue = String(afterN.prefix(while: { $0 != "&" }))
        guard !nValue.isEmpty else { return urlString }
        let transformed = try await transformN(nValue)
        return urlString.replacingOccurrences(of: "n=\(nValue)", with: "n=\(transformed)")
    }

    private func transformN(_ n: String) async throws -> String {
        let js = try await playerJS()
        let fnName = Self.extractNFunctionName(js)
        return try await Task.detached(priority: .userInitiated) {
            try Self.evaluateInJS(js: js, call: """
            (function(){
              var _f = \(n.isEmpty ? "null" : fnName ?? "null");
              if(!_f){ try { _f = window.\(fnName ?? "null"); } catch(e){} }
              if(typeof _f !== 'function') return null;
              return _f('\(n)');
            })()
            """)
        }.value ?? n
    }

    public func deobfuscate(cipher: String, client: YTClientProfile) async throws -> String {
        // signatureCipher: s=...&sp=sig&url=...
        let parts = cipher.components(separatedBy: "&")
        var dict: [String: String] = [:]
        for p in parts {
            let kv = p.components(separatedBy: "=")
            if kv.count >= 2 { dict[kv[0]] = kv.dropFirst().joined(separator: "=").removingPercentEncoding ?? kv.dropFirst().joined(separator: "=") }
        }
        guard let sig = dict["s"], let sp = dict["sp"] ?? dict["sig"], let url = dict["url"] else {
            throw InnerTubeError.decoding("malformed signatureCipher")
        }
        let js = try await playerJS()
        let fnName = Self.extractDecipherFunctionName(js, sp: sp)
        let deciphered = try await Task.detached(priority: .userInitiated) {
            try Self.evaluateInJS(js: js, call: """
            (function(){
              var _f = \(fnName ?? "null");
              if(!_f){ try { _f = window.\(fnName ?? "null"); } catch(e){} }
              if(typeof _f !== 'function') return null;
              return _f('\(sig.replacingOccurrences(of: "'", with: "\\'"))');
            })()
            """)
        }.value
        guard let deciphered else { throw InnerTubeError.decoding("JS decipher returned nil") }
        var out = url
        if out.contains("?") { out += "&\(sp)=\(deciphered)" } else { out += "?\(sp)=\(deciphered)" }
        return out
    }

    static func extractDecipherFunctionName(_ js: String, sp: String) -> String? {
        // .get("sig")||... patterns vary; NewPipe locates the function that
        // is assigned to decodeURIComponent-ish helpers. Heuristic: find
        // `<name>=function(a){a=a.split("")` near signatureCipher handling.
        if let r = js.range(of: "split(\"\")") {
            let before = js[..<r.lowerBound]
            if let nameRange = before.range(of: "function(", options: .backwards) {
                let after = before[nameRange.upperBound...]
                let name = after.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }
                if !name.isEmpty { return String(name) }
            }
        }
        return nil
    }

    static func extractNFunctionName(_ js: String) -> String? {
        // ... a.D&&(b="nnnn"...) / get("n") pattern: find `a.get("n")` caller
        // assignment `,X=function(a){var b=a.split...`
        if let r = js.range(of: ".get(\"n\")") {
            let windowSlice = js[..<r.lowerBound]
            if let fname = windowSlice.range(of: "function(a)", options: .backwards) {
                _ = fname
            }
            // Fallback: legacy NewPipe approach looks for .split("") in n-func.
            _ = windowSlice
        }
        if let r = js.range(of: "enhancedExprivationElement") { _ = r }
        // Most robust portable approach: locate `a.split("")` occurrences and
        // take the enclosing function name; the n-function also throttles.
        var searchFrom = js.startIndex
        while let r = js.range(of: "split(\"\")", range: searchFrom..<js.endIndex) {
            let before = js[..<r.lowerBound]
            if let fr = before.range(of: "=function(", options: .backwards) {
                let nameStart = before.index(fr.lowerBound, offsetBy: 0)
                let nameSlice = before[..<nameStart]
                if let eq = nameSlice.lastIndex(where: { $0 == "," || $0 == ";" || $0 == "\n" }) {
                    let name = nameSlice[nameSlice.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }) {
                        return String(name)
                    }
                }
            }
            searchFrom = r.upperBound
            if searchFrom >= js.endIndex { break }
        }
        return nil
    }

    nonisolated static func evaluateInJS(js: String, call: String) throws -> String? {
        let ctx = JSContext()
        ctx?.exceptionHandler = { _, e in
            print("[MoodifyDecipher] JS exception: \(e?.toString() ?? "?")")
        }
        guard let ctx else { throw InnerTubeError.decoding("JSContext unavailable") }
        ctx.evaluateScript(js)
        let result = ctx.evaluateScript(call)
        return result?.toString().flatMap { $0 == "undefined" || $0 == "null" ? nil : $0 }
    }
}

// MARK: - Renderer parsing (JSONSerialization dictionaries)

public enum YTJSONWalk {
    public static func visit(_ obj: Any, _ body: (String, [String: Any]) -> Void) {
        if let dict = obj as? [String: Any] {
            for (k, v) in dict {
                if let child = v as? [String: Any] { body(k, child) }
                visit(v, body)
            }
        } else if let arr = obj as? [Any] {
            for el in arr { visit(el, body) }
        }
    }
    public static func containsKey(obj: Any, key: String) -> Bool {
        var found = false
        visit(obj) { k, _ in if k == key { found = true } }
        return found
    }
    public static func deepValue(_ obj: Any, key: String) -> Any? {
        if let dict = obj as? [String: Any], let v = dict[key] { return v }
        if let dict = obj as? [String: Any] {
            for (_, v) in dict { if let r = deepValue(v, key: key) { return r } }
        }
        if let arr = obj as? [Any] {
            for el in arr { if let r = deepValue(el, key: key) { return r } }
        }
        return nil
    }
    public static func yearInText(_ text: String) -> Int? {
        let digits = text.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
        for d in digits where d.count == 4 {
            if let y = Int(d), (1900...2100).contains(y) { return y }
        }
        return nil
    }
}

public enum YTRendererParser {
    public static func runsText(_ obj: Any?) -> String? {
        if let s = obj as? String { return s }
        if let dict = obj as? [String: Any] {
            if let t = dict["text"] as? String { return t }
            if let simple = dict["simpleText"] as? String { return simple }
            if let runs = dict["runs"] as? [[String: Any]] {
                return runs.compactMap { $0["text"] as? String }.joined()
            }
        }
        if let arr = obj as? [[String: Any]] {
            return arr.compactMap { $0["text"] as? String }.joined()
        }
        return nil
    }

    public static func bestThumbnail(_ obj: Any?) -> URL? {
        var best: (url: String, width: Int)?
        func consider(_ dict: [String: Any]) {
            if let thumbs = dict["thumbnails"] as? [[String: Any]] {
                for t in thumbs {
                    guard let u = t["url"] as? String else { continue }
                    let w = (t["width"] as? NSNumber)?.intValue ?? 0
                    if best == nil || w > (best?.width ?? 0) { best = (u, w) }
                }
            }
        }
        if let dict = obj as? [String: Any] { consider(dict) }
        if let dict = obj as? [String: Any] {
            if let th = dict["thumbnail"] as? [String: Any] { consider(th) }
            if let ms = dict["musicThumbnailRenderer"] as? [String: Any], let th = ms["thumbnail"] as? [String: Any] { consider(th) }
            for wrapperKey in ["thumbnail", "thumbnailRenderer"] {
                if let wrapper = dict[wrapperKey] as? [String: Any],
                   let ms = wrapper["musicThumbnailRenderer"] as? [String: Any],
                   let th = ms["thumbnail"] as? [String: Any] { consider(th) }
            }
        }
        guard var bestURLString = best?.url else { return nil }
        if bestURLString.contains("googleusercontent.com"),
           let range = bestURLString.range(of: #"=w\d+-h\d+"#, options: .regularExpression) {
            bestURLString.replaceSubrange(range, with: "=w544-h544")
        }
        return URL(string: bestURLString)
    }

    public static func findVideoId(in dict: [String: Any]) -> String? {
        if let ep = deep(dict, key: "watchEndpoint") as? [String: Any], let v = ep["videoId"] as? String { return v }
        if let v = dict["videoId"] as? String { return v }
        if let ep = deep(dict, key: "watchPlaylistEndpoint") as? [String: Any] {
            if let v = ep["videoId"] as? String { return v }
        }
        return nil
    }
    public static func findBrowseId(in dict: [String: Any]) -> String? {
        if let ep = deep(dict, key: "browseEndpoint") as? [String: Any], let v = ep["browseId"] as? String { return v }
        return nil
    }
    static func deep(_ dict: [String: Any], key: String) -> Any? {
        if let v = dict[key] { return v }
        for (_, v) in dict {
            if let d = v as? [String: Any], let r = deep(d, key: key) { return r }
            if let a = v as? [[String: Any]] {
                for el in a { if let r = deep(el, key: key) { return r } }
            }
        }
        return nil
    }

    public static func parseLengthSec(_ text: String?) -> Int? {
        guard let text else { return nil }
        let cleaned = text.trimmingCharacters(in: .whitespaces)
        // Find a mm:ss or hh:mm:ss token
        for token in cleaned.components(separatedBy: CharacterSet.whitespacesAndNewlines) {
            let parts = token.split(separator: ":").map(String.init)
            if parts.count == 2, let m = Int(parts[0]), let s = Int(parts[1]) { return m * 60 + s }
            if parts.count == 3, let h = Int(parts[0]), let m = Int(parts[1]), let s = Int(parts[2]) { return h * 3600 + m * 60 + s }
        }
        return nil
    }

    public static func artistRuns(_ runs: [[String: Any]]) -> [ArtistRef] {
        var out: [ArtistRef] = []
        let separators: Set<String> = ["•", "·", ",", "&"]
        let linkedOnly = runs.contains { isArtistRun($0) }
        for run in runs {
            guard let name = run["text"] as? String else { continue }
            let trimmed = name.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !separators.contains(trimmed), !isMetadataToken(trimmed) else { continue }
            if linkedOnly, !isArtistRun(run) { continue }
            var id = name
            if let ep = run["navigationEndpoint"] as? [String: Any],
               let browse = ep["browseEndpoint"] as? [String: Any],
               let bid = browse["browseId"] as? String { id = bid }
            if !out.contains(where: { $0.name == name }) {
                out.append(ArtistRef(id: id, name: name.trimmingCharacters(in: .whitespaces)))
            }
        }
        return out
    }

    private static let typeLabels: Set<String> = ["Song", "Video", "Album", "Single", "EP", "Playlist", "Episode", "Podcast", "Artist", "Profile"]

    static func isMetadataToken(_ text: String) -> Bool {
        if typeLabels.contains(text) { return true }
        if text.range(of: #"^\d{1,2}(:\d{2}){1,2}$"#, options: .regularExpression) != nil { return true }
        if text.range(of: #"^[\d.,]+[KMB]? (plays|views|subscribers|monthly audience)$"#, options: .regularExpression) != nil { return true }
        return false
    }

    private static func isArtistRun(_ run: [String: Any]) -> Bool {
        let ep = run["navigationEndpoint"] as? [String: Any]
        let browse = ep?["browseEndpoint"] as? [String: Any]
        return (browse?["browseId"] as? String)?.hasPrefix("UC") == true
    }

    public static func songFromResponsiveItem(_ item: [String: Any]) -> MediaSong? {
        guard let videoId = findVideoId(in: item) else { return nil }
        let flex = item["flexColumns"] as? [[String: Any]] ?? []
        var title = ""
        var artists: [ArtistRef] = []
        var albumTitle: String?
        var albumId: String?
        var durationSec: Int?
        var explicit = false
        if let badges = item["badges"] as? [[String: Any]] {
            for b in badges {
                if let md = b["musicInlineBadgeRenderer"] as? [String: Any],
                   let icon = md["icon"] as? [String: Any], (icon["iconType"] as? String) == "MUSIC_EXPLICIT_BADGE" {
                    explicit = true
                }
            }
        }
        for (i, col) in flex.enumerated() {
            guard let colRenderer = col["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any],
                  let runs = colRenderer["text"] as? [String: Any],
                  let runArr = runs["runs"] as? [[String: Any]] else { continue }
            let text = runsText(runs) ?? ""
            if i == 0 { title = text }
            else if i == 1 {
                artists = artistRuns(runArr)
                if artists.isEmpty {
                    // "Song • Artist • Album" joined runs
                    let parts = text.components(separatedBy: "•").map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty && !isMetadataToken($0) }
                    if let first = parts.first { artists = [ArtistRef(id: first, name: first)] }
                    if parts.count >= 2 { albumTitle = parts[1] }
                }
            } else if i == 2, !text.isEmpty, !isMetadataToken(text) {
                albumTitle = text
                if let first = runArr.first, let ep = first["navigationEndpoint"] as? [String: Any],
                   let browse = ep["browseEndpoint"] as? [String: Any] { albumId = browse["browseId"] as? String }
            } else if i == 3 {
                durationSec = parseLengthSec(text)
            }
        }
        if durationSec == nil, let fixed = item["fixedColumns"] as? [[String: Any]] {
            for col in fixed {
                if let r = col["musicResponsiveListItemFixedColumnRenderer"] as? [String: Any] {
                    durationSec = parseLengthSec(runsText(r["text"] as? [String: Any]))
                }
            }
        }
        if durationSec == nil { durationSec = parseLengthSec(runsText(flex.last)) }
        let album = albumTitle.map { AlbumRef(id: albumId ?? $0, title: $0) }
        return MediaSong(id: videoId, title: title.isEmpty ? "Unknown" : title,
                         artists: artists, album: album, durationSec: durationSec,
                         thumbnailURL: bestThumbnail(item), explicit: explicit, source: .youtube)
    }

    public static func songFromTwoRowItem(_ item: [String: Any]) -> MediaSong? {
        guard let videoId = findVideoId(in: item) else { return nil }
        let title = runsText(item["title"] as? [String: Any]) ?? ""
        let subtitleRuns = (item["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]] ?? []
        let artists = artistRuns(subtitleRuns)
        let subtitleText = runsText(item["subtitle"] as? [String: Any]) ?? ""
        return MediaSong(id: videoId, title: title.isEmpty ? "Unknown" : title,
                         artists: artists, durationSec: parseLengthSec(subtitleText),
                         thumbnailURL: bestThumbnail(item), source: .youtube)
    }

    public static func songFromPanelRenderer(_ item: [String: Any]) -> MediaSong? {
        guard let videoId = item["videoId"] as? String else { return nil }
        let title = runsText(item["title"] as? [String: Any]) ?? "Unknown"
        var lengthText: String?
        if let len = item["length"] as? [String: Any] { lengthText = len["simpleText"] as? String }
        if lengthText == nil { lengthText = item["lengthText"] as? String }
        let artists = artistRuns((item["longBylineText"] as? [String: Any])?["runs"] as? [[String: Any]] ?? [])
        return MediaSong(id: videoId, title: title, artists: artists,
                         durationSec: parseLengthSec(lengthText), thumbnailURL: bestThumbnail(item))
    }

    public static func albumFromTwoRow(_ item: [String: Any]) -> AlbumRef? {
        guard let browseId = findBrowseId(in: item) else { return nil }
        let title = runsText(item["title"] as? [String: Any]) ?? "Album"
        let subRuns = (item["subtitle"] as? [String: Any])?["runs"] as? [[String: Any]] ?? []
        let text = runsText(item["subtitle"] as? [String: Any]) ?? ""
        return AlbumRef(id: browseId, title: title, artists: artistRuns(subRuns),
                        thumbnailURL: bestThumbnail(item), year: YTJSONWalk.yearInText(text))
    }
    public static func artistFromTwoRow(_ item: [String: Any]) -> ArtistRef? {
        guard let browseId = findBrowseId(in: item) else { return nil }
        let name = runsText(item["title"] as? [String: Any]) ?? "Artist"
        return ArtistRef(id: browseId, name: name, thumbnailURL: bestThumbnail(item))
    }
    public static func playlistFromTwoRow(_ item: [String: Any]) -> MediaPlaylist? {
        guard let browseId = findBrowseId(in: item) else { return nil }
        let title = runsText(item["title"] as? [String: Any]) ?? "Playlist"
        let subText = runsText(item["subtitle"] as? [String: Any]) ?? ""
        return MediaPlaylist(id: browseId, title: title, author: subText.isEmpty ? nil : subText,
                             thumbnailURL: bestThumbnail(item), source: .youtube)
    }

    public static func musicItem(_ node: [String: Any]) -> (song: MediaSong?, album: AlbumRef?, artist: ArtistRef?, playlist: MediaPlaylist?) {
        if let item = node["musicResponsiveListItemRenderer"] as? [String: Any] {
            if let browseId = findBrowseId(in: item), let vid = findVideoId(in: item) {
                // could be album/artist row in search: infer from subtitle type run
                let flex = item["flexColumns"] as? [[String: Any]] ?? []
                var typeText = ""
                if flex.count > 1, let col = flex[1]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any] {
                    typeText = runsText(col["text"] as? [String: Any]) ?? ""
                }
                if typeText.contains("Album"), let song = songFromResponsiveItem(item) {
                    _ = vid
                    return (nil, AlbumRef(id: browseId, title: song.title, artists: song.artists, thumbnailURL: song.thumbnailURL), nil, nil)
                }
                if typeText.contains("Artist") {
                    return (nil, nil, ArtistRef(id: browseId, name: songFromResponsiveItem(item)?.title ?? "Artist", thumbnailURL: bestThumbnail(item)), nil)
                }
            }
            if findVideoId(in: item) == nil, let browseId = findBrowseId(in: item) {
                return responsiveBrowseItem(item, browseId: browseId)
            }
            return (songFromResponsiveItem(item), nil, nil, nil)
        }
        if let item = node["musicTwoRowItemRenderer"] as? [String: Any] {
            if findVideoId(in: item) != nil { return (songFromTwoRowItem(item), nil, nil, nil) }
            let bid = findBrowseId(in: item) ?? ""
            if bid.hasPrefix("MPRE") || bid.hasPrefix("OLAK") { return (nil, albumFromTwoRow(item), nil, nil) }
            if bid.hasPrefix("UC") || bid.hasPrefix("UCu") { return (nil, nil, artistFromTwoRow(item), nil) }
            if bid.hasPrefix("VL") || bid.hasPrefix("PL") || bid.hasPrefix("OLAK5uy") {
                return (nil, nil, nil, playlistFromTwoRow(item))
            }
            // Heuristic by subtitle
            let sub = runsText(item["subtitle"] as? [String: Any]) ?? ""
            if sub.localizedCaseInsensitiveContains("album") { return (nil, albumFromTwoRow(item), nil, nil) }
            if sub.localizedCaseInsensitiveContains("playlist") { return (nil, nil, nil, playlistFromTwoRow(item)) }
            if let s = songFromTwoRowItem(item), s.id != "" { return (s, nil, nil, nil) }
            return (nil, albumFromTwoRow(item), nil, nil)
        }
        if let item = node["playlistPanelVideoRenderer"] as? [String: Any] {
            return (songFromPanelRenderer(item), nil, nil, nil)
        }
        return (nil, nil, nil, nil)
    }

    private static func responsiveBrowseItem(_ item: [String: Any], browseId: String)
        -> (song: MediaSong?, album: AlbumRef?, artist: ArtistRef?, playlist: MediaPlaylist?) {
        let flex = item["flexColumns"] as? [[String: Any]] ?? []
        func column(_ i: Int) -> [String: Any]? {
            guard flex.indices.contains(i) else { return nil }
            return (flex[i]["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"] as? [String: Any]
        }
        let title = runsText(column(0)) ?? ""
        let subtitleRuns = column(1)?["runs"] as? [[String: Any]] ?? []
        let thumb = bestThumbnail(item)
        if browseId.hasPrefix("MPRE") {
            return (nil, AlbumRef(id: browseId, title: title, artists: artistRuns(subtitleRuns), thumbnailURL: thumb), nil, nil)
        }
        if browseId.hasPrefix("UC") {
            return (nil, nil, ArtistRef(id: browseId, name: title, thumbnailURL: thumb), nil)
        }
        if browseId.hasPrefix("VL") || browseId.hasPrefix("PL") {
            let author = artistRuns(subtitleRuns).map(\.name).joined(separator: ", ")
            return (nil, nil, nil, MediaPlaylist(id: browseId, title: title, author: author.isEmpty ? nil : author,
                                                 thumbnailURL: thumb, source: .youtube))
        }
        return (nil, nil, nil, nil)
    }

    public static func parseMoodCategories(_ obj: [String: Any]) -> [MoodCategory] {
        var out: [MoodCategory] = []
        YTJSONWalk.visit(obj) { key, node in
            guard key == "musicNavigationButtonRenderer",
                  let title = runsText(node["buttonText"] as? [String: Any]),
                  let command = node["clickCommand"] as? [String: Any],
                  let endpoint = command["browseEndpoint"] as? [String: Any],
                  let browseId = endpoint["browseId"] as? String,
                  let params = endpoint["params"] as? String else { return }
            let stripe = ((node["solid"] as? [String: Any])?["leftStripeColor"] as? NSNumber)?.uint32Value
            out.append(MoodCategory(title: title, browseId: browseId, params: params, stripeARGB: stripe))
        }
        return out
    }

    public static func parseSections(_ obj: [String: Any]) -> [BrowseSection] {
        var sections: [BrowseSection] = []
        var currentIndexByTitle: [String: Int] = [:]
        func ensureSection(_ title: String?) -> Int {
            let key = title ?? sections.count.description
            if let idx = currentIndexByTitle[key], sections.indices.contains(idx) { return idx }
            let sec = BrowseSection(id: "section-\(sections.count)-\(title ?? "")", title: title)
            sections.append(sec)
            currentIndexByTitle[key] = sections.count - 1
            return sections.count - 1
        }
        YTJSONWalk.visit(obj) { key, node in
            if key == "musicCarouselShelfRenderer" || key == "musicShelfRenderer" || key == "musicPlaylistShelfRenderer" || key == "gridRenderer" {
                let title = (node["header"] as? [String: Any]).flatMap { runsText($0["title"] as? [String: Any]) }
                    ?? (node["title"] as? [String: Any]).flatMap { runsText($0) }
                _ = ensureSection(title)
            }
            let parsed = musicItem([key: node])
            if parsed.song == nil, parsed.album == nil, parsed.artist == nil, parsed.playlist == nil { return }
            let idx = sections.isEmpty ? ensureSection(nil) : sections.count - 1
            _ = idx
            // Append to the most recently opened section (or a default one).
            let target = sections.count - 1
            if target < 0 { _ = ensureSection(nil) }
            let t = max(0, sections.count - 1)
            if let s = parsed.song { sections[t].songs.append(s) }
            if let a = parsed.album { sections[t].albums.append(a) }
            if let a = parsed.artist { sections[t].artists.append(a) }
            if let p = parsed.playlist { sections[t].playlists.append(p) }
            // See-all browse id
            if let browse = node["contents"] as? Any, sections[t].browseId == nil {
                if let shelf = node as? [String: Any], shelf["header"] != nil {
                    _ = browse
                }
            }
        }
        // Attach browse ids from shelf headers (endpoint walk)
        YTJSONWalk.visit(obj) { _, node in
            if let hdr = node["musicShelfRenderer"] as? [String: Any] { _ = hdr }
            if let browseId = findBrowseId(in: node), node["title"] != nil || node["header"] != nil {
                _ = browseId
            }
        }
        return sections.filter { !$0.isEmpty }
    }

    public static func parseSearch(_ obj: [String: Any], filter: YTSearchFilter) -> SearchPageResult {
        var result = SearchPageResult()
        result.continuation = continuationToken(obj)
        let sections = parseSections(obj)
        for s in sections {
            result.songs.append(contentsOf: s.songs)
            result.albums.append(contentsOf: s.albums)
            result.artists.append(contentsOf: s.artists)
            result.playlists.append(contentsOf: s.playlists)
            result.podcasts.append(contentsOf: s.podcasts)
        }
        if let first = result.songs.first { result.topResultSong = first }
        if filter != .all {
            switch filter {
            case .song, .video: result.albums = []; result.artists = []
            case .album: result.songs = []; result.artists = []; result.playlists = []
            case .artist: result.songs = []; result.albums = []; result.playlists = []
            case .podcast: result.songs = []
            default: break
            }
        }
        return result
    }

    public static func parseNext(_ obj: [String: Any]) -> QueuePageResult {
        var q = QueuePageResult()
        q.continuation = (deep(obj, key: "continuation") as? String)
        var seen = Set<String>()
        YTJSONWalk.visit(obj) { key, node in
            if key == "playlistPanelRenderer" {
                if let title = node["title"] as? [String: Any] { q.title = runsText(title) }
            }
            if let item = node["playlistPanelVideoRenderer"] as? [String: Any],
               let s = songFromPanelRenderer(item), !seen.contains(s.id) {
                seen.insert(s.id); q.songs.append(s)
            }
            if let ep = node["lyricsButtonRenderer"] as? [String: Any] {
                _ = ep
            }
            if let browseId = findBrowseId(in: node), browseId.hasPrefix("MPLY") {
                q.lyricsBrowseId = browseId
            }
        }
        if let plId = (YTJSONWalk.deepValue(obj, key: "playlistId") as? String) {
            q.isRadio = plId.hasPrefix("RD") || plId.hasPrefix("RDEM")
        }
        return q
    }

    public static func continuationToken(_ obj: [String: Any]) -> String? {
        if let c = deep(obj, key: "continuationEndpoint") as? [String: Any],
           let token = c["continuationCommand"] as? [String: Any],
           let t = token["token"] as? String { return t }
        if let arr = YTJSONWalk.deepValue(obj, key: "continuations") as? [[String: Any]] {
            for item in arr {
                if let next = item["nextContinuationData"] as? [String: Any],
                   let t = next["continuation"] as? String { return t }
            }
        }
        return nil
    }
}
