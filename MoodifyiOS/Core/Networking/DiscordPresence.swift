// Moodify iOS — Discord Rich Presence (mirrors Android discord/ + utils/DiscordRPC)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: user OAuth → wss://gateway.discord.gg v9 (HELLO/IDENTIFY/
// heartbeat), fully templated activity payload, app id
// 1471077862894207160 (same as desktop). Together "Listen Along" button
// carries a moodify:// join link as the party secret.
// iOS: same gateway protocol over URLSessionWebSocketTask (sideload personal
// use; token handled exactly like Android's stored OAuth token).

import Combine
import Foundation

public struct DiscordActivityPayload: Sendable {
    public var name: String?
    public var details: String?
    public var state: String?
    public var type: Int = 2 // LISTENING
    public var largeImage: String?
    public var largeText: String?
    public var smallImage: String?
    public var smallText: String?
    public var startTimestamp: Int64?
    public var endTimestamp: Int64?
    public var button1Label: String?
    public var button1URL: String?
    public var button2Label: String?
    public var button2URL: String?
    public var partyID: String?
    public var partySize: Int?
    public var partyMax: Int?

    public init() {}
}

@MainActor
public final class DiscordPresenceService: ObservableObject {
    public let settings: AppSettings
    public var applicationId: String {
        if let v = Bundle.main.object(forInfoDictionaryKey: "DISCORD_APPLICATION_ID") as? String,
           !v.trimmingCharacters(in: .whitespaces).isEmpty, !v.hasPrefix("$(") {
            return v
        }
        return "1471077862894207160"
    }

    /// OAuth helpers (DiscordOAuthRepository equivalent).
    public var authorizeURL: URL {
        URL(string: "https://discord.com/oauth2/authorize?client_id=\(applicationId)&redirect_uri=discord-\(applicationId)%3A%2F%2Fauth&response_type=code&scope=identify%20rpc.activities.write")!
    }

    private var socket: URLSessionWebSocketTask?
    private var heartbeatTimer: Task<Void, Never>?
    private var heartbeatURL: String?
    private var sessionID: String?
    private var seq: Int?
    private(set) var isConnected = false
    @Published public private(set) var connected: Bool = false

    public init(settings: AppSettings) { self.settings = settings }

    public var isEnabled: Bool { settings.discordEnabled && !settings.discordAccessToken.isEmpty }

    public func connect() {
        guard isEnabled, socket == nil else { return }
        detachSocket()
        let task = URLSession.shared.webSocketTask(with: URL(string: "wss://gateway.discord.gg/?v=9&encoding=json")!)
        socket = task
        task.resume()
        Task { await receiveLoop() }
        connected = true; isConnected = true
    }

    public func disconnect() {
        heartbeatTimer?.cancel(); heartbeatTimer = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        connected = false; isConnected = false
        sessionID = nil; seq = nil
    }

    private func detachSocket() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private func receiveLoop() async {
        guard let socket else { return }
        do {
            while true {
                let msg = try await socket.receive()
                let text: String
                switch msg {
                case .string(let s): text = s
                case .data(let d): text = String(data: d, encoding: .utf8) ?? ""
                @unknown default: continue
                }
                guard let data = text.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let op = obj["op"] as? Int ?? -1
                if let s = obj["s"] as? NSNumber { seq = s.intValue }
                switch op {
                case 0: // DISPATCH
                    let event = obj["t"] as? String
                    if event == "READY", let d = obj["d"] as? [String: Any] {
                        sessionID = d["session_id"] as? String
                    }
                case 10: // HELLO
                    let d = obj["d"] as? [String: Any]
                    heartbeatURL = d?["heartbeat_interval"].flatMap { "\($0)" }.map { _ in "wss://gateway.discord.gg" }
                    let intervalMs = (d?["heartbeat_interval"] as? NSNumber)?.doubleValue ?? 41250
                    await sendIdentify()
                    startHeartbeat(intervalMs: intervalMs)
                case 1: // Heartbeat request
                    await sendHeartbeat()
                case 7: // Reconnect
                    disconnect(); connect()
                case 9: // Invalid session
                    sessionID = nil
                    await sendIdentify()
                default: break
                }
            }
        } catch {
            // socket closed
        }
        connected = false; isConnected = false
    }

    private func startHeartbeat(intervalMs: Double) {
        heartbeatTimer?.cancel()
        heartbeatTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(intervalMs * 1_000_000 * 0.9))
                guard let self, !Task.isCancelled else { return }
                await self.sendHeartbeat()
            }
        }
    }

    private func sendHeartbeat() async {
        await send(["op": 1, "d": seq ?? -1])
    }

    private func sendIdentify() async {
        let payload: [String: Any] = [
            "op": 2,
            "d": [
                "token": settings.discordAccessToken,
                "properties": ["os": "iOS", "browser": "Moodify", "device": "iPhone"],
                "presence": [
                    "activities": [],
                    "status": "online",
                    "since": NSNull(),
                    "afk": false,
                ] as [String: Any],
                "intents": 0,
            ] as [String: Any],
        ]
        await send(payload)
    }

    public func setPresence(_ activity: DiscordActivityPayload?) async {
        guard isEnabled, socket != nil else { return }
        var act: [String: Any] = [:]
        if let v = activity?.name { act["name"] = v }
        if let v = activity?.details { act["details"] = v }
        if let v = activity?.state { act["state"] = v }
        act["type"] = activity?.type ?? 2
        if let start = activity?.startTimestamp { act["timestamps"] = ["start": start] }
        if let li = activity?.largeImage { act["assets"] = ["large_image": li, "large_text": activity?.largeText ?? ""] as [String: Any] }
        if let si = activity?.smallImage {
            var assets = (act["assets"] as? [String: Any]) ?? [:]
            assets["small_image"] = si; assets["small_text"] = activity?.smallText ?? ""
            act["assets"] = assets
        }
        var buttons: [Any] = []
        var meta: [String: Any] = ["button_urls": []]
        var urls: [String] = []
        if let l = activity?.button1Label, let u = activity?.button1URL { buttons.append(l); urls.append(u) }
        if let l = activity?.button2Label, let u = activity?.button2URL { buttons.append(l); urls.append(u) }
        if !buttons.isEmpty {
            act["buttons"] = buttons
            meta["button_urls"] = urls
            act["metadata"] = meta
        }
        if let pid = activity?.partyID {
            act["party"] = ["id": pid] as [String: Any]
        }
        await send([
            "op": 3,
            "d": [
                "since": NSNull(),
                "activities": activity == nil ? [] : [act],
                "status": activity == nil ? "online" : "online",
                "afk": false,
            ] as [String: Any],
        ])
    }

    private func send(_ payload: [String: Any]) async {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        try? await socket.send(.string(text))
    }

    /// Build the Android-default activity for a track ("Listening to Moodify").
    public func activity(for song: MediaSong, isPlaying: Bool, durationSec: Double,
                         positionSec: Double, togetherPartyID: String? = nil,
                         togetherJoinURL: String? = nil) -> DiscordActivityPayload? {
        if !isPlaying, !settings.discordShowWhenPaused { return nil }
        var a = DiscordActivityPayload()
        a.name = "Moodify"
        a.details = song.title
        a.state = song.artistNamesJoined
        a.type = 2 // LISTENING
        a.largeImage = song.thumbnailURL?.absoluteString
        a.largeText = song.album?.title
        a.smallImage = "play"
        a.smallText = isPlaying ? "Playing" : "Paused"
        if durationSec > 0 {
            let now = Int64(Date().timeIntervalSince1970)
            a.startTimestamp = now - Int64(positionSec)
            a.endTimestamp = a.startTimestamp! + Int64(durationSec)
        }
        if let party = togetherPartyID {
            a.partyID = party
            if let join = togetherJoinURL {
                a.button1Label = "Listen Along"
                a.button1URL = join
            }
        }
        a.button2Label = a.button2Label ?? "Open in Moodify"
        return a
    }
}
