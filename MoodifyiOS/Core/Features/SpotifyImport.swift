// Moodify iOS — Spotify import (mirrors Android spotifycore/ + spotify/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: cookie/TOTP scraping into a reverse-engineered Spotify client
// (sp_dc/sp_key → partner GraphQL). That path is brittle and cannot survive
// review; iOS uses official Spotify Web API + PKCE OAuth instead.
// Tracks resolve to YouTube Music streams via CatalogClients.bestMatch.

import Combine
import Foundation
import CryptoKit
import UIKit
import Security

@MainActor
public final class SpotifyService: ObservableObject {
    public let settings: AppSettings
    public let catalogs: CatalogClients

    @Published public private(set) var isConnected = false
    @Published public var accountName: String?
    @Published public var accountAvatarURL: URL?

    // Developer supplies these via Config/Secrets.xcconfig (Spotify dashboard).
    public var clientID: String {
        Bundle.main.object(forInfoDictionaryKey: "SPOTIFY_CLIENT_ID") as? String ?? ""
    }
    public var redirectURI: String { "moodify-spotify://callback" }

    private var verifier: String = ""
    private var accessToken: String {
        get { UserDefaults.standard.string(forKey: "spotify_access_token") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "spotify_access_token") }
    }
    private var refreshToken: String {
        get { UserDefaults.standard.string(forKey: "spotify_refresh_token") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "spotify_refresh_token") }
    }
    private var expiresAt: Date {
        get { (UserDefaults.standard.object(forKey: "spotify_token_expires_at") as? Date) ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: "spotify_token_expires_at") }
    }

    public init(settings: AppSettings, catalogs: CatalogClients) {
        self.settings = settings
        self.catalogs = catalogs
        isConnected = !accessToken.isEmpty
    }

    public var hasClientID: Bool { !clientID.isEmpty }

    public func authorizeURL() -> URL? {
        guard hasClientID else { return nil }
        verifier = Self.randomCodeVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        UserDefaults.standard.set(verifier, forKey: "spotify_pkce_verifier")
        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "scope", value: "playlist-read-private playlist-read-collaborative user-library-read user-read-email"),
        ]
        return comps.url
    }

    public func handleRedirect(url: URL) async throws {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let code = comps.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw InnerTubeError.decoding("Spotify redirect missing code")
        }
        let verifier = UserDefaults.standard.string(forKey: "spotify_pkce_verifier") ?? ""
        try await exchange(code: code, verifier: verifier)
        try await fetchProfile()
    }

    private func exchange(code: String, verifier: String) async throws {
        guard let url = URL(string: "https://accounts.spotify.com/api/token") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = [
            "grant_type": "authorization_code", "code": code,
            "redirect_uri": redirectURI, "client_id": clientID, "code_verifier": verifier,
        ]
        req.httpBody = body.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0.value)" }
            .joined(separator: "&").data(using: .utf8)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = obj["access_token"] as? String else {
            throw InnerTubeError.decoding("Spotify token exchange failed")
        }
        accessToken = token
        refreshToken = obj["refresh_token"] as? String ?? refreshToken
        let expiresIn = (obj["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        expiresAt = Date().addingTimeInterval(expiresIn)
        isConnected = true
        UserDefaults.standard.set(Date(), forKey: "spotify_connected_at")
    }

    private func refreshIfNeeded() async throws {
        guard Date() < expiresAt else {
            guard !refreshToken.isEmpty, let url = URL(string: "https://accounts.spotify.com/api/token") else {
                throw InnerTubeError.decoding("Spotify session expired — reconnect")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let body = "grant_type=refresh_token&refresh_token=\(refreshToken)&client_id=\(clientID)"
            req.httpBody = Data(body.utf8)
            let (data, _) = try await URLSession.shared.data(for: req)
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = obj["access_token"] as? String else {
                throw InnerTubeError.decoding("Spotify refresh failed")
            }
            accessToken = token
            let exp = (obj["expires_in"] as? NSNumber)?.doubleValue ?? 3600
            expiresAt = Date().addingTimeInterval(exp)
            return
        }
    }

    public func fetchProfile() async throws {
        try await refreshIfNeeded()
        let obj = try await apiGet("/me")
        accountName = obj["display_name"] as? String
        if let images = obj["images"] as? [[String: Any]], let first = images.first?["url"] as? String {
            accountAvatarURL = URL(string: first)
        }
        UserDefaults.standard.set(accountName ?? "", forKey: "spotify_account_name")
    }

    public func disconnect() {
        accessToken = ""; refreshToken = ""; expiresAt = .distantPast
        isConnected = false; accountName = nil; accountAvatarURL = nil
    }

    private func apiGet(_ path: String) async throws -> [String: Any] {
        try await refreshIfNeeded()
        guard let url = URL(string: "https://api.spotify.com/v1\(path)") else { throw InnerTubeError.decoding("bad spotify url") }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else { throw InnerTubeError.http(code, nil) }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    public struct SpotifyPlaylistSummary: Identifiable, Sendable {
        public var id: String
        public var name: String
        public var owner: String?
        public var trackCount: Int?
        public var artworkURL: URL?
    }

    public func myPlaylists() async throws -> [SpotifyPlaylistSummary] {
        var all: [SpotifyPlaylistSummary] = []
        var urlPath: String? = "/me/playlists?limit=50"
        while let path = urlPath {
            let obj = try await apiGet(path)
            for item in (obj["items"] as? [[String: Any]] ?? []) {
                let images = item["images"] as? [[String: Any]]
                all.append(SpotifyPlaylistSummary(
                    id: item["id"] as? String ?? "",
                    name: item["name"] as? String ?? "Playlist",
                    owner: (item["owner"] as? [String: Any])?["display_name"] as? String,
                    trackCount: ((item["tracks"] as? [String: Any])?["total"] as? NSNumber)?.intValue,
                    artworkURL: (images?.first?["url"] as? String).flatMap(URL.init(string:))))
            }
            urlPath = (obj["next"] as? String).flatMap { u in
                guard let c = URLComponents(string: u) else { return nil }
                return c.path + (c.query.map { "?\($0)" } ?? "")
            }
            if all.count > 200 { break }
        }
        // Cache for Library (Android caches spotify_library_playlists_cache)
        if let data = try? JSONEncoder().encode(all.map { ["id": $0.id, "name": $0.name] }) {
            UserDefaults.standard.set(data, forKey: "spotify_library_playlists_cache")
        }
        return all
    }

    public func playlistSongs(id: String) async throws -> [MediaSong] {
        let obj = try await apiGet("/playlists/\(id)/tracks?limit=100&fields=items(track(name,artists(name),duration_ms,explicit,album(name,images(url))))")
        var songs: [MediaSong] = []
        for item in (obj["items"] as? [[String: Any]] ?? []) {
            guard let track = item["track"] as? [String: Any] else { continue }
            songs.append(spotifyTrackToCatalog(track).asSong())
        }
        return songs
    }

    public func likedSongs() async throws -> [MediaSong] {
        let obj = try await apiGet("/me/tracks?limit=50")
        var songs: [MediaSong] = []
        for item in (obj["items"] as? [[String: Any]] ?? []) {
            guard let track = item["track"] as? [String: Any] else { continue }
            songs.append(spotifyTrackToCatalog(track).asSong())
        }
        return songs
    }

    private func spotifyTrackToCatalog(_ track: [String: Any]) -> CatalogTrack {
        let artists = (track["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", ") ?? ""
        let album = track["album"] as? [String: Any]
        let images = album?["images"] as? [[String: Any]]
        return CatalogTrack(
            id: track["id"] as? String ?? UUID().uuidString,
            title: track["name"] as? String ?? "",
            artist: artists,
            album: album?["name"] as? String,
            durationSec: ((track["duration_ms"] as? NSNumber)?.intValue).map { $0 / 1000 },
            artworkURL: (images?.first?["url"] as? String).flatMap(URL.init(string:)),
            explicit: track["explicit"] as? Bool ?? false,
            source: .musicBrainz) // resolved to YTM by CatalogClients (provider-slot reuse; source re-tagged on resolve)
    }

    /// Resolve a Spotify playlist to playable YouTube tracks (Android resolver parity).
    public func resolvePlaylist(id: String) async throws -> [MediaSong] {
        let catalogTracks = try await playlistSongs(id: id)
        var out: [MediaSong] = []
        for s in catalogTracks {
            let track = CatalogTrack(id: s.id, title: s.title, artist: s.artistNamesJoined,
                                     album: s.album?.title, durationSec: s.durationSec,
                                     artworkURL: s.thumbnailURL, explicit: s.explicit, source: .musicBrainz)
            out.append(await catalogs.resolveToSong(track))
        }
        return out
    }

    // PKCE helpers
    static func randomCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = bitsFromRandom(&bytes)
        return base64URL(Data(bytes))
    }
    static func bitsFromRandom(_ bytes: inout [UInt8]) -> Bool {
        SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess
    }
    static func codeChallenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }
    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
