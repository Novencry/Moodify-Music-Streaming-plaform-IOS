// Moodify iOS — Last.fm / ListenBrainz scrobbling (mirrors Android lastfm/ + ListenBrainzManager)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Last.fm: MD5 api_sig, auth.getToken → browser → auth.getSession,
// track.scrobble / track.updateNowPlaying. Timer: scrobble at
// min(50% × duration, 180s) for songs ≥30s. Fallback compat key/secret
// "moodify" when blank (Android parity).
// ListenBrainz: POST /1/submit-listens, playing_now + single listen.

import Combine
import Foundation
import CryptoKit

public enum ScrobbleEvent: Sendable {
    case nowPlaying(MediaSong)
    case scrobble(MediaSong, startedAt: Date, listenedSec: Double)
}

@MainActor
public final class ScrobblingService: ObservableObject {
    public let settings: AppSettings
    @Published public var lastFmSessionKey: String = ""
    @Published public var lastFmUsername: String = ""

    public init(settings: AppSettings) {
        self.settings = settings
        lastFmSessionKey = UserDefaults.standard.string(forKey: "lastfmSessionKey") ?? ""
        lastFmUsername = UserDefaults.standard.string(forKey: "lastfmUsername") ?? ""
    }

    private var apiKey: String { settings.lastFmApiKey.isEmpty ? "moodify" : settings.lastFmApiKey }
    private var apiSecret: String { settings.lastFmSecret.isEmpty ? "moodify" : settings.lastFmSecret }
    public var lastFmReady: Bool { settings.lastFmEnabled && !lastFmSessionKey.isEmpty }
    public var listenBrainzReady: Bool { !settings.listenBrainzToken.isEmpty }

    // MARK: - Last.fm auth

    public func fetchAuthURL() async throws -> (url: URL, token: String) {
        let res = try await lastFmCall(method: "auth.getToken", params: [:], signed: true, keyOnly: true)
        guard let tokenStr = res.token, !tokenStr.isEmpty else { throw InnerTubeError.decoding("Last.fm token missing") }
        let url = URL(string: "https://www.last.fm/api/auth/?api_key=\(apiKey)&token=\(tokenStr)")!
        return (url, tokenStr)
    }

    public func completeAuth(token: String) async throws {
        let res = try await lastFmCall(method: "auth.getSession", params: ["token": token], signed: true, keyOnly: true)
        guard let session = res.session else { throw InnerTubeError.decoding("Last.fm session missing") }
        lastFmSessionKey = session.key
        lastFmUsername = session.name
        UserDefaults.standard.set(session.key, forKey: "lastfmSessionKey")
        UserDefaults.standard.set(session.name, forKey: "lastfmUsername")
    }

    public func disconnectLastFm() {
        lastFmSessionKey = ""; lastFmUsername = ""
        UserDefaults.standard.removeObject(forKey: "lastfmSessionKey")
        UserDefaults.standard.removeObject(forKey: "lastfmUsername")
    }

    private struct LastFmResponse: Decodable {
        var token: String?
        var session: Session?
        struct Session: Decodable { var name: String; var key: String }
    }

    private func signature(method: String, params: [String: String]) -> String {
        var toSign = "method\(method)"
        for k in params.keys.sorted() where k != "api_key" && k != "format" {
            toSign += "\(k)\(params[k]!)"
        }
        toSign += apiSecret
        return Insecure.MD5.hash(data: Data(toSign.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func lastFmCall(method: String, params: [String: String], signed: Bool, keyOnly: Bool = false) async throws -> LastFmResponse {
        var all = params
        all["method"] = method
        all["api_key"] = apiKey
        if signed { all["api_sig"] = signature(method: method, params: params.merging(["method": method]) { $1 }) }
        all["format"] = "json"
        var comps = URLComponents(string: "https://ws.audioscrobbler.com/2.0/")!
        comps.queryItems = all.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = comps.url else { throw InnerTubeError.decoding("bad lastfm url") }
        let (data, resp) = try await URLSession.shared.data(from: url)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else { throw InnerTubeError.http(code, String(data: data.prefix(200), encoding: .utf8)) }
        return try JSONDecoder().decode(LastFmResponse.self, from: data)
    }

    private func lastFmTrackCall(method: String, params: [String: String]) async {
        var all = params
        all["sk"] = lastFmSessionKey
        all["api_sig"] = signature(method: method, params: all.merging(["method": method]) { $1 })
        all["api_key"] = apiKey
        all["method"] = method
        all["format"] = "json"
        var comps = URLComponents(string: "https://ws.audioscrobbler.com/2.0/")!
        comps.queryItems = all.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = comps.url else { return }
        _ = try? await URLSession.shared.data(from: url)
    }

    public func nowPlaying(_ song: MediaSong) async {
        if lastFmReady {
            await lastFmTrackCall(method: "track.updateNowPlaying", params: [
                "track": song.title, "artist": song.artists.first?.name ?? "",
            ])
        }
        if listenBrainzReady {
            await listenBrainz(event: "playing_now", song: song, listenedAt: nil)
        }
    }

    public func scrobble(_ song: MediaSong, startedAt: Date, listenedSec: Double) async {
        // Android ScrobbleManager: only if duration ≥30s and listened past half/180s rule (caller enforces timer)
        if lastFmReady {
            await lastFmTrackCall(method: "track.scrobble", params: [
                "track": song.title, "artist": song.artists.first?.name ?? "",
                "timestamp": String(Int(startedAt.timeIntervalSince1970)),
            ])
        }
        if listenBrainzReady {
            await listenBrainz(event: "listen", song: song, listenedAt: startedAt)
        }
    }

    private func listenBrainz(event: String, song: MediaSong, listenedAt: Date?) async {
        guard let url = URL(string: "https://api.listenbrainz.org/1/submit-listens") else { return }
        var payload: [String: Any] = ["listen_type": event] // playing_now uses "playing_now", listens use "single"
        if event == "listen" { payload["listen_type"] = "single" }
        var listen: [String: Any] = [
            "track_metadata": [
                "track_name": song.title,
                "artist_name": song.artists.first?.name ?? "",
                "release_name": song.album?.title ?? "",
            ] as [String: Any]
        ]
        if let listenedAt { listen["listened_at"] = Int(listenedAt.timeIntervalSince1970) }
        payload["payload"] = [listen]
        do {
            let data = try JSONSerialization.data(withJSONObject: payload)
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("Token \(settings.listenBrainzToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = data
            _ = try? await URLSession.shared.data(for: req)
        } catch { /* best effort */ }
    }

    /// The Android scrobble timer rule.
    public static func shouldScrobble(durationSec: Double, listenedSec: Double) -> Bool {
        guard durationSec >= 30 else { return false }
        let threshold = min(durationSec * 0.5, 180.0)
        return listenedSec >= threshold
    }
}

/// Drives scrobble timing from the playback engine clock.
@MainActor
public final class ScrobbleTimer: ObservableObject {
    public let service: ScrobblingService
    private var current: MediaSong?
    private var startedAt = Date()
    private var lastPosition: Double = 0
    private var accumulated = 0.0
    private var didScrobble = false
    private var wasPlaying = false

    public init(service: ScrobblingService) { self.service = service }

    public func trackChanged(to song: MediaSong?) async {
        if let prev = current, !didScrobble, let d = prev.durationSec {
            if ScrobblingService.shouldScrobble(durationSec: Double(d), listenedSec: accumulated) {
                didScrobble = true
                await service.scrobble(prev, startedAt: startedAt, listenedSec: accumulated)
            }
        }
        current = song
        startedAt = Date()
        accumulated = 0; lastPosition = 0; didScrobble = false
        if let song { await service.nowPlaying(song) }
    }

    public func tick(positionSec: Double, isPlaying: Bool, durationSec: Double) async {
        if isPlaying, wasPlaying, positionSec >= lastPosition {
            accumulated += positionSec - lastPosition
        }
        lastPosition = positionSec
        wasPlaying = isPlaying
        if let song = current, !didScrobble,
           ScrobblingService.shouldScrobble(durationSec: durationSec, listenedSec: accumulated) {
            didScrobble = true
            await service.scrobble(song, startedAt: startedAt, listenedSec: accumulated)
        }
    }
}
