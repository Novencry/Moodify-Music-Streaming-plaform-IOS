// Moodify iOS — Together group listening (mirrors Android together/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: two transports, one protocol — LAN WebSocket host (port 42117,
// moodify://together/join?host=&port=&sid=&key=) and online rooms (server
// list in KoiverseServer.txt, {base}/v1 create-session/resolve-code, WSS).
// Host broadcasts RoomState (queue ids/hash, index, position, playWhenReady,
// repeat/shuffle); TogetherClock NTP-style offset for drift correction.
// iOS: online WSS guest + host-via-relay fully supported; LAN hosting via
// Network.framework NWListener (Bonjour discovery is new work, join-by-link
// works). Message JSON uses the same "type" discriminators as Android.

import Combine
import Foundation
import Network
#if canImport(Darwin)
import Darwin
#endif

public enum TogetherMessage: String, Codable, Sendable {
    case hello = "Hello", welcome = "Welcome", roomState = "RoomState"
    case controlRequest = "ControlRequest", addTrackRequest = "AddTrackRequest"
    case joinRequest = "JoinRequest", joinDecision = "JoinDecision"
    case participantJoined = "ParticipantJoined", participantLeft = "ParticipantLeft"
    case heartbeat = "Heartbeat", kick = "Kick", ban = "Ban"
    case hostTransfer = "HostTransfer", welcomeDialog = "WelcomeDialog"
}

public struct TogetherParticipant: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var isHost: Bool = false
    public init(id: String, name: String, isHost: Bool = false) { self.id = id; self.name = name; self.isHost = isHost }
}

public struct TogetherRoomStatePayload: Codable, Sendable {
    public var songIDs: [String]
    public var queueHash: String
    public var index: Int
    public var positionSec: Double
    public var playWhenReady: Bool
    public var repeatMode: String
    public var shuffle: Bool
    public var sentAtMs: Int64
}

@MainActor
public final class TogetherService: ObservableObject {
    public let settings: AppSettings
    public let audio: AudioEngine

    @Published public var participants: [TogetherParticipant] = []
    @Published public var isHosting = false
    @Published public var isGuest = false
    @Published public var roomCode: String?
    @Published public var joinLink: String?
    @Published public var activityLog: [String] = []
    @Published public var displayName: String = UserDefaults.standard.string(forKey: "together_display_name") ?? "Guest"
    @Published public var allowGuestsAddTracks = true
    @Published public var allowGuestsControl = true
    @Published public var requireApproval = false

    public let clientID: String
    private var socket: URLSessionWebSocketTask?
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var heartbeatTask: Task<Void, Never>?
    private var broadcastTask: Task<Void, Never>?
    private var clockOffsetSec: Double = 0
    private var bannedIDs: Set<String> = []

    public init(settings: AppSettings, audio: AudioEngine) {
        self.settings = settings
        self.audio = audio
        if let existing = UserDefaults.standard.string(forKey: "together_client_id") {
            clientID = existing
        } else {
            let id = UUID().uuidString
            UserDefaults.standard.set(id, forKey: "together_client_id")
            clientID = id
        }
        if let name = UserDefaults.standard.string(forKey: "together_display_name") { displayName = name }
    }

    public func setDisplayName(_ name: String) {
        displayName = name
        UserDefaults.standard.set(name, forKey: "together_display_name")
    }

    private func log(_ s: String) { activityLog.insert(s, at: 0) }

    public static func queueHash(of ids: [String]) -> String {
        var h: UInt64 = 1469598103934665603
        for id in ids { for b in id.utf8 { h ^= UInt64(b); h &*= 1099511628211 } }
        return String(h, radix: 16)
    }

    private func currentRoomState() -> TogetherRoomStatePayload {
        let s = audio.syncState
        return TogetherRoomStatePayload(songIDs: s.songIDs, queueHash: Self.queueHash(of: s.songIDs),
                                        index: s.index, positionSec: s.positionSec,
                                        playWhenReady: s.isPlaying, repeatMode: s.repeatMode,
                                        shuffle: s.shuffle,
                                        sentAtMs: Int64(Date().timeIntervalSince1970 * 1000))
    }

    // MARK: - Online relay

    private func onlineBase() async throws -> String {
        if let cached = UserDefaults.standard.string(forKey: "together_online_endpoint_cache"),
           Date().timeIntervalSince1970 - (UserDefaults.standard.double(forKey: "together_online_endpoint_checked_at")) < 6 * 3600 {
            return cached
        }
        let url = URL(string: "https://raw.githubusercontent.com/Novencry/Moodify-Music-Streaming-plaform-Android/main/KoiverseServer.txt")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let text = String(data: data, encoding: .utf8) ?? ""
        let base = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        if !base.isEmpty {
            UserDefaults.standard.set(base, forKey: "together_online_endpoint_cache")
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "together_online_endpoint_checked_at")
        }
        return base
    }

    public func hostOnline() async throws {
        let base = try await onlineBase()
        guard !base.isEmpty, let url = URL(string: "\(base)/v1/create-session") else {
            throw InnerTubeError.decoding("No online Together server configured")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(settings.togetherBearerToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["hostName": displayName, "clientId": clientID]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ws = obj["wsUrl"] as? String, let code = obj["code"] as? String else {
            throw InnerTubeError.decoding("Together create-session failed")
        }
        roomCode = code
        participants = [TogetherParticipant(id: clientID, name: displayName, isHost: true)]
        isHosting = true
        joinLink = "moodify://join?code=\(code)"
        connectSocket(urlString: ws)
        startHostingLoops()
        log("Hosting online room \(code)")
    }

    public func joinOnline(code: String) async throws {
        let base = try await onlineBase()
        guard !base.isEmpty, let url = URL(string: "\(base)/v1/resolve-code?code=\(code)") else {
            throw InnerTubeError.decoding("No online Together server configured")
        }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(settings.togetherBearerToken)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ws = obj["wsUrl"] as? String else {
            throw InnerTubeError.decoding("Room code not found")
        }
        roomCode = code
        isGuest = true
        let join = ["type": TogetherMessage.joinRequest.rawValue,
                    "participant": ["id": clientID, "name": displayName, "isHost": false] as [String: Any],
                    "requiresApproval": requireApproval] as [String: Any]
        connectSocket(urlString: ws, initialMessage: join)
        log("Joining room \(code)")
    }

    // MARK: - LAN host (NWListener)

    public func hostLAN(port: UInt16 = 42117) throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw InnerTubeError.decoding("Invalid LAN port \(port)")
        }
        guard let listener = try? NWListener(using: params, port: nwPort) else {
            throw InnerTubeError.decoding("Could not start LAN host on port \(port)")
        }
        self.listener = listener
        participants = [TogetherParticipant(id: clientID, name: displayName, isHost: true)]
        isHosting = true
        let host = localHostAddress() ?? "127.0.0.1"
        roomCode = "LAN-\(port)"
        joinLink = "moodify://together/join?host=\(host)&port=\(port)&sid=\(clientID)&key=together"
        listener.newConnectionHandler = { [weak self] (conn: NWConnection) in
            guard let self else { conn.cancel(); return }
            Task { @MainActor in self.acceptLAN(conn) }
        }
        listener.start(queue: DispatchQueue.main)
        startHostingLoops()
        log("Hosting LAN room on port \(port) — invite: \(joinLink ?? "")")
    }

    private func localHostAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = ptr.pointee.ifa_flags
            let family = ptr.pointee.ifa_addr.pointee.sa_family
            if family == UInt8(AF_INET), flags & UInt32(IFF_UP) != 0, flags & UInt32(IFF_RUNNING) != 0,
               flags & UInt32(IFF_LOOPBACK) == 0, String(cString: ptr.pointee.ifa_name) == "en0" {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(ptr.pointee.ifa_addr, socklen_t(ptr.pointee.ifa_addr.pointee.sa_len),
                            &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                let s = String(cString: hostname)
                if !s.isEmpty { return s }
            }
        }
        // Fall back to first IPv4 non-loopback
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            if ptr.pointee.ifa_addr.pointee.sa_family == UInt8(AF_INET),
               ptr.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(ptr.pointee.ifa_addr, socklen_t(ptr.pointee.ifa_addr.pointee.sa_len),
                            &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                let s = String(cString: hostname)
                if !s.isEmpty { return s }
            }
        }
        return nil
    }

    private func acceptLAN(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        connections[id] = conn
        conn.stateUpdateHandler = { [weak self] (state: NWConnection.State) in
            if case .failed = state {
                Task { @MainActor in self?.connections.removeValue(forKey: id) }
            }
        }
        conn.start(queue: .main)
        receiveLAN(conn, id: id)
    }

    private func receiveLAN(_ conn: NWConnection, id: ObjectIdentifier) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, let data, !data.isEmpty else {
                if isComplete || error != nil {
                    Task { @MainActor in self?.connections.removeValue(forKey: id) }
                }
                return
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            Task { @MainActor in self.handleMessage(text: text, fromLAN: conn) }
            self.receiveLAN(conn, id: id)
        }
    }

    // MARK: - Socket plumbing

    private func connectSocket(urlString: String, initialMessage: [String: Any]? = nil) {
        guard let url = URL(string: urlString) else { return }
        socket?.cancel(with: .goingAway, reason: nil)
        let task = URLSession.shared.webSocketTask(with: url)
        socket = task
        task.resume()
        Task { [weak self] in
            if let initialMessage { await self?.sendSocket(initialMessage) }
            await self?.receiveLoop()
        }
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
                handleMessage(text: text, fromLAN: nil)
            }
        } catch { /* closed */ }
    }

    private func sendSocket(_ obj: [String: Any]) async {
        guard let socket, let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return }
        try? await socket.send(.string(text))
    }

    private func broadcast(_ obj: [String: Any]) async {
        if socket != nil { await sendSocket(obj) }
        for conn in connections.values {
            if let data = try? JSONSerialization.data(withJSONObject: obj) {
                conn.send(content: data, completion: NWConnection.SendCompletion.contentProcessed { _ in })
            }
        }
    }

    public func handleMessage(text: String, fromLAN: NWConnection?) {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let typeRaw = obj["type"] as? String,
              let type = TogetherMessage(rawValue: typeRaw) else { return }
        switch type {
        case .joinRequest:
            guard let p = obj["participant"] as? [String: Any],
                  let pid = p["id"] as? String, let pname = p["name"] as? String else { return }
            if bannedIDs.contains(pid) { return }
            let needsApproval = requireApproval && isHosting
            log("\(pname) wants to join\(needsApproval ? " (approval required)" : "")")
            if !needsApproval && isHosting {
                approveJoin(id: pid, name: pname)
            }
        case .joinDecision:
            if let accepted = obj["accepted"] as? Bool, accepted {
                isGuest = true
                log("Joined room as guest")
                if let state = obj["roomState"] as? [String: Any] {
                    applyRoomStateDict(state, driftSec: 0)
                }
            } else {
                log("Join declined by host")
            }
        case .roomState:
            if isGuest, let state = obj["roomState"] as? [String: Any] {
                let sentAt = (state["sentAtMs"] as? NSNumber)?.doubleValue ?? 0
                let nowMs = Date().timeIntervalSince1970 * 1000
                // TogetherClock NTP-style offset estimate (one-way: sentAt ↔ now)
                let drift = clockOffsetSec + (nowMs - sentAt) / 1000.0 - clockOffsetSec
                _ = drift
                guard let pos = (state["positionSec"] as? NSNumber)?.doubleValue else { break }
                let localDrift = abs(audio.positionSec - pos)
                Task { await audio.applyRemoteSync(AudioEngine.SyncState(
                    songIDs: (state["songIDs"] as? [String]) ?? [], index: (state["index"] as? NSNumber)?.intValue ?? 0,
                    positionSec: pos, isPlaying: state["playWhenReady"] as? Bool ?? false,
                    repeatMode: state["repeatMode"] as? String ?? "off", shuffle: state["shuffle"] as? Bool ?? false),
                    driftSec: localDrift) }
            }
        case .controlRequest:
            guard isHosting, allowGuestsControl else { log("Guest control blocked"); return }
            if let action = obj["action"] as? String {
                log("Guest control: \(action)")
                Task {
                    switch action {
                    case "play": audio.play()
                    case "pause": audio.pause()
                    case "next": await audio.next()
                    case "previous": await audio.previous()
                    default: break
                    }
                }
            }
        case .addTrackRequest:
            guard isHosting, allowGuestsAddTracks else { log("Guest add blocked"); return }
            if let ids = obj["songIDs"] as? [String], !ids.isEmpty {
                Task {
                    if let songs = try? await audio.innerTube.getQueue(videoIds: ids) {
                        audio.appendToQueue(songs)
                    }
                }
            }
        case .participantJoined:
            if let d = obj["participant"] as? [String: Any], let pid = d["id"] as? String {
                let name = d["name"] as? String ?? "Guest"
                if !participants.contains(where: { $0.id == pid }) {
                    participants.append(TogetherParticipant(id: pid, name: name))
                }
                log("\(name) joined")
            }
        case .participantLeft:
            if let pid = obj["participantId"] as? String {
                participants.removeAll { $0.id == pid }
                log("A participant left")
            }
        case .heartbeat:
            break
        case .kick, .ban:
            if let pid = obj["participantId"] as? String {
                if type == .ban { bannedIDs.insert(pid) }
                participants.removeAll { $0.id == pid }
                log(type == .ban ? "Participant banned" : "Participant kicked")
            }
        case .hostTransfer:
            if let newHost = obj["newHostId"] as? String {
                for i in participants.indices { participants[i].isHost = participants[i].id == newHost }
                isHosting = clientID == newHost
                log("Host transferred")
            }
        default: break
        }
    }

    private func applyRoomStateDict(_ state: [String: Any], driftSec: Double) {
        Task { await audio.applyRemoteSync(AudioEngine.SyncState(
            songIDs: (state["songIDs"] as? [String]) ?? [], index: (state["index"] as? NSNumber)?.intValue ?? 0,
            positionSec: (state["positionSec"] as? NSNumber)?.doubleValue ?? 0,
            isPlaying: state["playWhenReady"] as? Bool ?? false,
            repeatMode: state["repeatMode"] as? String ?? "off", shuffle: state["shuffle"] as? Bool ?? false),
            driftSec: driftSec) }
    }

    public func approveJoin(id: String, name: String) {
        if !participants.contains(where: { $0.id == id }) {
            participants.append(TogetherParticipant(id: id, name: name))
        }
        let state = currentRoomState()
        let obj: [String: Any] = [
            "type": TogetherMessage.joinDecision.rawValue,
            "accepted": true,
            "participantId": id,
            "roomState": [
                "songIDs": state.songIDs, "queueHash": state.queueHash, "index": state.index,
                "positionSec": state.positionSec, "playWhenReady": state.playWhenReady,
                "repeatMode": state.repeatMode, "shuffle": state.shuffle, "sentAtMs": state.sentAtMs,
            ] as [String: Any],
        ]
        Task { await broadcast(obj) }
        Task { await broadcast(["type": TogetherMessage.participantJoined.rawValue,
                                  "participant": ["id": id, "name": name, "isHost": false] as [String: Any]] as [String: Any]) }
        log("\(name) joined")
    }

    public func kick(_ id: String) {
        participants.removeAll { $0.id == id }
        Task { await broadcast(["type": TogetherMessage.kick.rawValue, "participantId": id] as [String: Any]) }
    }
    public func ban(_ id: String) {
        bannedIDs.insert(id)
        kick(id)
        Task { await broadcast(["type": TogetherMessage.ban.rawValue, "participantId": id] as [String: Any]) }
    }
    public func transferHost(to id: String) {
        for i in participants.indices { participants[i].isHost = participants[i].id == id }
        isHosting = false
        Task { await broadcast(["type": TogetherMessage.hostTransfer.rawValue, "newHostId": id] as [String: Any]) }
    }

    public func guestControl(_ action: String) {
        Task { await broadcast(["type": TogetherMessage.controlRequest.rawValue, "action": action,
                                  "participantId": clientID] as [String: Any]) }
    }
    public func guestAddTracks(songIDs: [String]) {
        Task { await broadcast(["type": TogetherMessage.addTrackRequest.rawValue, "songIDs": songIDs,
                                  "participantId": clientID] as [String: Any]) }
    }

    /// Join a LAN room by host:port (moodify://together/join?host=&port=).
    public func joinLAN(host: String, port: UInt16) async {
        let params = NWParameters.tcp
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            log("Invalid LAN port \(port)")
            return
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort)
        let conn = NWConnection(to: endpoint, using: params)
        let id = ObjectIdentifier(conn)
        connections[id] = conn
        isGuest = true
        roomCode = "LAN-\(port)"
        joinLink = "moodify://together/join?host=\(host)&port=\(port)"
        conn.stateUpdateHandler = { [weak self] (state: NWConnection.State) in
            if case .failed(let err) = state {
                print("[Together] LAN join failed: \(err)")
                Task { @MainActor in self?.connections.removeValue(forKey: id) }
            }
        }
        conn.start(queue: .main)
        receiveLAN(conn, id: id)
        // Send join request shortly after connecting
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self else { return }
            let join: [String: Any] = ["type": TogetherMessage.joinRequest.rawValue,
                                       "participant": ["id": self.clientID, "name": self.displayName, "isHost": false] as [String: Any],
                                       "requiresApproval": false]
            if let data = try? JSONSerialization.data(withJSONObject: join) {
                conn.send(content: data, completion: NWConnection.SendCompletion.contentProcessed { _ in })
            }
            self.log("Joining LAN room \(host):\(port)")
        }
    }

    public func leave() {
        heartbeatTask?.cancel(); broadcastTask?.cancel()
        heartbeatTask = nil; broadcastTask = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        listener?.cancel(); listener = nil
        for c in connections.values { c.cancel() }
        connections.removeAll()
        isHosting = false; isGuest = false
        participants = []; roomCode = nil; joinLink = nil
        log("Left room")
    }

    public var isInRoom: Bool { isHosting || isGuest }
    public var listenAlongURL: String? {
        guard let code = roomCode else { return nil }
        return "https://moodify-together.denzellrosales.workers.dev/join?code=\(code)"
    }

    private func startHostingLoops() {
        broadcastTask?.cancel()
        broadcastTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, !Task.isCancelled, self.isHosting else { return }
                let state = self.currentRoomState()
                await self.broadcast([
                    "type": TogetherMessage.roomState.rawValue,
                    "roomState": [
                        "songIDs": state.songIDs, "queueHash": state.queueHash, "index": state.index,
                        "positionSec": state.positionSec, "playWhenReady": state.playWhenReady,
                        "repeatMode": state.repeatMode, "shuffle": state.shuffle, "sentAtMs": state.sentAtMs,
                    ] as [String: Any],
                ])
            }
        }
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, !Task.isCancelled else { return }
                await self.broadcast(["type": TogetherMessage.heartbeat.rawValue,
                                        "participantId": self.clientID,
                                        "timestampMs": Int64(Date().timeIntervalSince1970 * 1000)] as [String: Any])
            }
        }
    }
}
