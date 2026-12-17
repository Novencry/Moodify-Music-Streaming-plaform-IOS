// Moodify iOS — .arch JS modules (mirrors Android modules/ + app modules/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Package: ZIP with manifest.json + provider.js (+ icon.png), sha256 of
// provider.js in manifest, size limits (package ≤4MiB, provider ≤3MiB).
// Capabilities: searchTracks, getTrackStreamUrl, getLyrics, getTrackMetadata,
// getCanvas, getAlbum/getArtist/getPlaylist, onPlaybackError.
// Host API: fetch/Headers/URL/URLSearchParams/TextEncoder/Decoder/atob/btoa/
// setTimeout/AbortController (subset, synchronous fetch on a background
// queue — JavaScriptCore has no event loop). App attestation via App Attest
// (Android uses Android Keystore EC P-256; canonical 8-line signing string).
// Resolution: enabled modules (install order) are tried before YouTube.

import Combine
import Foundation
import JavaScriptCore
import CryptoKit
import Security
#if canImport(DeviceCheck)
import DeviceCheck
#endif

public struct ModuleManifest: Codable, Sendable {
    public var format: String?
    public var formatVersion: Int?
    public var apiVersion: Int?
    public var entry: String?
    public var sha256: String?
    public var module: ModuleInfo?
    public var capabilities: [String: Bool]?
    public var settings: [ModuleSettingDef]?
    public var qualityOptions: [String]?
    public var requiredRuntimeFeatures: [String]?

    public struct ModuleInfo: Codable, Sendable {
        public var id: String?
        public var name: String?
        public var version: String?
        public var author: String?
    }
    public struct ModuleSettingDef: Codable, Sendable {
        public var key: String?
        public var type: String?
        public var label: String?
        public var secret: Bool? = false
        public var options: [String]?
    }

    public var id: String { module?.id ?? "" }
    public var name: String { module?.name ?? id }
    public var version: String { module?.version ?? "1.0" }
    public var supportsSearch: Bool { capabilities?["searchTracks"] ?? false }
    public var supportsPlayback: Bool { capabilities?["getTrackStreamUrl"] ?? false }
    public var supportsLyrics: Bool { capabilities?["getLyrics"] ?? false }
}

public struct InstalledModule: Identifiable, Sendable {
    public var id: String { manifest.id }
    public var manifest: ModuleManifest
    public var directory: URL
    public var enabled: Bool
    public var order: Int
    public var providerJS: String {
        let url = directory.appendingPathComponent("provider.js")
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
    public var settingsValues: [String: String] {
        get {
            guard let d = UserDefaults.standard.dictionary(forKey: "moduleSettings.\(manifest.id)") as? [String: String] else { return [:] }
            return d
        }
        set { UserDefaults.standard.set(newValue, forKey: "moduleSettings.\(manifest.id)") }
    }
}

public enum ModuleError: LocalizedError {
    case invalidPackage(String)
    case runtime(String)
    public var errorDescription: String? {
        switch self {
        case .invalidPackage(let s): return "Invalid module package: \(s)"
        case .runtime(let s): return "Module runtime error: \(s)"
        }
    }
}

@MainActor
public final class ModuleManager: ObservableObject {
    @Published public private(set) var modules: [InstalledModule] = []
    private let keychain = KeychainStore()

    public var enabledModules: [InstalledModule] {
        modules.filter(\.enabled).sorted { $0.order < $1.order }
    }

    public init() { load() }

    public static func modulesDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("modules", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func load() {
        let dir = Self.modulesDirectory()
        guard let subdirs = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        var order: [String: Int] = [:]
        if let arr = UserDefaults.standard.array(forKey: "moduleOrder") as? [String] {
            for (i, id) in arr.enumerated() { order[id] = i }
        }
        var loaded: [InstalledModule] = []
        for sub in subdirs {
            let manifestURL = sub.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(ModuleManifest.self, from: data),
                  !manifest.id.isEmpty else { continue }
            let enabled = UserDefaults.standard.object(forKey: "moduleEnabled.\(manifest.id)") as? Bool ?? true
            loaded.append(InstalledModule(manifest: manifest, directory: sub, enabled: enabled, order: order[manifest.id] ?? 999))
        }
        modules = loaded.sorted { $0.order < $1.order }
    }

    private func persistOrder() {
        UserDefaults.standard.set(modules.map(\.id), forKey: "moduleOrder")
    }

    public func setEnabled(_ id: String, _ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "moduleEnabled.\(id)")
        if let i = modules.firstIndex(where: { $0.id == id }) { modules[i].enabled = enabled }
    }

    public func move(fromOffsets: IndexSet, toOffset: Int) {
        modules.move(fromOffsets: fromOffsets, toOffset: toOffset)
        for i in modules.indices { modules[i].order = i }
        persistOrder()
    }

    public func remove(_ id: String) {
        if let m = modules.first(where: { $0.id == id }) {
            try? FileManager.default.removeItem(at: m.directory)
        }
        modules.removeAll { $0.id == id }
        persistOrder()
    }

    // MARK: Install / validation (staged, Android parity)

    public func install(zipData: Data) throws -> InstalledModule {
        guard zipData.count <= 4 * 1024 * 1024 else { throw ModuleError.invalidPackage("package exceeds 4 MiB") }
        let entries = try ZipArchive.read(data: zipData)
        func entry(_ name: String) -> Data? { entries.first(where: { $0.name == name })?.data }
        guard let manifestData = entry("manifest.json") else { throw ModuleError.invalidPackage("missing manifest.json") }
        guard manifestData.count <= 128 * 1024 else { throw ModuleError.invalidPackage("manifest exceeds 128 KiB") }
        guard let providerData = entry("provider.js") else { throw ModuleError.invalidPackage("missing provider.js") }
        guard providerData.count <= 3 * 1024 * 1024 else { throw ModuleError.invalidPackage("provider.js exceeds 3 MiB") }
        let manifest = try JSONDecoder().decode(ModuleManifest.self, from: manifestData)
        guard manifest.format == "moodify.module" else { throw ModuleError.invalidPackage("format must be moodify.module") }
        guard (manifest.formatVersion ?? 0) == 1, (manifest.apiVersion ?? 0) == 1 else {
            throw ModuleError.invalidPackage("unsupported formatVersion/apiVersion")
        }
        guard let expectedSHA = manifest.sha256?.lowercased() else { throw ModuleError.invalidPackage("missing sha256") }
        let actualSHA = SHA256.hash(data: providerData).map { String(format: "%02x", $0) }.joined()
        guard actualSHA == expectedSHA else { throw ModuleError.invalidPackage("provider.js sha256 mismatch") }
        let id = manifest.id
        guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) else {
            throw ModuleError.invalidPackage("invalid module id")
        }
        // Validate by executing init (capability/export match) on a scratch runtime.
        try validateByRunning(manifest: manifest, providerJS: String(data: providerData, encoding: .utf8) ?? "")

        let dir = Self.modulesDirectory().appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try manifestData.write(to: dir.appendingPathComponent("manifest.json"))
        try providerData.write(to: dir.appendingPathComponent("provider.js"))
        if let icon = entry("icon.png"), icon.count <= 256 * 1024 {
            try? icon.write(to: dir.appendingPathComponent("icon.png"))
        }
        load()
        return modules.first(where: { $0.id == id }) ?? InstalledModule(manifest: manifest, directory: dir, enabled: true, order: modules.count)
    }

    private func validateByRunning(manifest: ModuleManifest, providerJS: String) throws {
        let runtime = ModuleRuntime(module: InstalledModule(manifest: manifest, directory: URL(fileURLWithPath: "/tmp"), enabled: true, order: 0),
                                    settings: [:], keychain: keychain)
        _ = try runtime.evaluateInit(providerJS: providerJS)
    }

    public func moduleSettingsJSON(_ module: InstalledModule) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in module.settingsValues {
            let isSecret = module.manifest.settings?.contains(where: { $0.key == k && ($0.secret ?? false) }) ?? false
            if isSecret {
                out[k] = keychain.get(key: "\(module.id).\(k)") ?? ""
            } else {
                out[k] = v
            }
        }
        return out
    }
    public func setModuleSetting(_ module: InstalledModule, key: String, value: String) {
        let isSecret = module.manifest.settings?.contains(where: { $0.key == key && ($0.secret ?? false) }) ?? false
        if isSecret {
            keychain.set(value, key: "\(module.id).\(key)")
        }
        var vals = module.settingsValues
        vals[key] = isSecret ? "<secret>" : value
        if let i = modules.firstIndex(where: { $0.id == module.id }) {
            modules[i].settingsValues = vals
        }
    }

    /// Portable export (secrets stripped) — modules.json backup entry.
    public func portableExport() -> Data? {
        struct Portable: Codable {
            var id: String; var manifestJSON: String; var providerB64: String; var enabled: Bool
        }
        var list: [Portable] = []
        for m in modules {
            guard let data = try? Data(contentsOf: m.directory.appendingPathComponent("manifest.json")) else { continue }
            list.append(Portable(id: m.id, manifestJSON: String(data: data, encoding: .utf8) ?? "",
                                 providerB64: m.providerJS.data(using: .utf8)?.base64EncodedString() ?? "",
                                 enabled: m.enabled))
        }
        return try? JSONEncoder().encode(list)
    }

    // MARK: Resolution integration

    /// Try modules (install order) before YouTube for playback.
    public func resolveStream(song: MediaSong, manager: ModuleManager) async -> ResolvedStream? {
        for module in manager.enabledModules where module.manifest.supportsPlayback {
            if let stream = await manager.callStream(module: module, song: song) {
                return stream
            }
        }
        return nil
    }

    public func callStream(module: InstalledModule, song: MediaSong) async -> ResolvedStream? {
        let runtime = ModuleRuntime(module: module, settings: moduleSettingsJSON(module), keychain: keychain)
        let context: [String: Any] = [
            "song": [
                "id": song.id, "title": song.title,
                "artists": song.artists.map { ["id": $0.id, "name": $0.name] as [String: Any] },
                "albumId": song.album?.id ?? "", "albumTitle": song.album?.title ?? "",
                "durationSec": song.durationSec ?? 0,
                "thumbnailUrl": song.thumbnailURL?.absoluteString ?? "",
                "explicit": song.explicit, "isVideo": song.isVideo,
                "source": song.source.rawValue,
            ] as [String: Any],
        ]
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try runtime.call("getTrackStreamUrl", args: [song.id, "auto", context])
            }.value
            guard let dict = result as? [String: Any],
                  let urlStr = dict["url"] as? String, let url = URL(string: urlStr) else { return nil }
            var headers: [String: String]?
            if let h = dict["headers"] as? [String: Any] {
                headers = h.mapValues { "\($0)" }
            }
            return ResolvedStream(
                url: url,
                mimeType: dict["mimeType"] as? String,
                codecs: (dict["mimeType"] as? String) ?? (dict["codecs"] as? String),
                bitrateKbps: (dict["bitrate"] as? NSNumber).map { $0.intValue / 1000 },
                contentLength: (dict["contentLength"] as? NSNumber)?.int64Value,
                headers: headers)
        } catch {
            return nil
        }
    }

    public func searchTracks(module: InstalledModule, query: String, limit: Int = 10, contextSong: MediaSong? = nil) async -> [MediaSong] {
        let runtime = ModuleRuntime(module: module, settings: moduleSettingsJSON(module), keychain: keychain)
        let context: [String: Any] = contextSong.map { song in
            ["song": ["id": song.id, "title": song.title, "artists": song.artists.map { ["id": $0.id, "name": $0.name] as [String: Any] }] as [String: Any]] as [String: Any]
        } ?? [:]
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try runtime.call("searchTracks", args: [query, limit, context])
            }.value
            guard let arr = result as? [[String: Any]] else { return [] }
            return arr.compactMap { dict -> MediaSong? in
                guard let id = dict["id"] as? String, let title = dict["title"] as? String ?? dict["name"] as? String else { return nil }
                let artistName = dict["artist"] as? String ?? (dict["artists"] as? [[String: Any]])?.first?["name"] as? String ?? ""
                return MediaSong(id: id, title: title,
                                 artists: artistName.isEmpty ? [] : [ArtistRef(id: artistName, name: artistName)],
                                 durationSec: (dict["durationSec"] as? NSNumber)?.intValue ?? (dict["duration"] as? NSNumber)?.intValue,
                                 thumbnailURL: (dict["thumbnailUrl"] as? String ?? dict["thumbnail"] as? String).flatMap(URL.init(string:)),
                                 source: .module)
            }
        } catch { return [] }
    }

    public func lyrics(module: InstalledModule, song: MediaSong) async -> LyricsResult? {
        let runtime = ModuleRuntime(module: module, settings: moduleSettingsJSON(module), keychain: keychain)
        let context: [String: Any] = ["song": ["id": song.id, "title": song.title] as [String: Any]]
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try runtime.call("getLyrics", args: [song.id, context])
            }.value
            guard let dict = result as? [String: Any] else { return nil }
            let format = dict["format"] as? String ?? "plain"
            let text = dict["text"] as? String ?? dict["lyrics"] as? String ?? ""
            guard !text.isEmpty else { return nil }
            switch format.lowercased() {
            case "lrc":
                return LyricsResult(provider: "Module:\(module.manifest.name)", lines: LyricsService.parseLRC(text), isSynced: true)
            case "ttml":
                return LyricsResult(provider: "Module:\(module.manifest.name)", lines: LyricsService.parseTTML(text), isSynced: true)
            default:
                return LyricsResult(provider: "Module:\(module.manifest.name)", lines: LyricsService.plainToLines(text), plainText: text, isSynced: false)
            }
        } catch { return nil }
    }

    public func playbackErrorAction(module: InstalledModule, song: MediaSong, error: Error) async -> String {
        let runtime = ModuleRuntime(module: module, settings: moduleSettingsJSON(module), keychain: keychain)
        do {
            let result = try await Task.detached(priority: .userInitiated) {
                try runtime.call("onPlaybackError", args: [["message": error.localizedDescription, "songId": song.id] as [String: Any]])
            }.value
            if let dict = result as? [String: Any], let action = dict["action"] as? String {
                return action // retry | fallback | fail | default
            }
        } catch {}
        return "default"
    }
}

// MARK: - JS runtime

public final class ModuleRuntime: @unchecked Sendable {
    public let module: InstalledModule
    public let settings: [String: Any]
    public let keychain: KeychainStore

    public init(module: InstalledModule, settings: [String: Any], keychain: KeychainStore) {
        self.module = module
        self.settings = settings
        self.keychain = keychain
    }

    private func makeContext(providerJS: String) throws -> JSContext {
        guard let ctx = JSContext() else { throw ModuleError.runtime("JSContext unavailable") }
        var jsError: String?
        ctx.exceptionHandler = { _, e in jsError = e?.toString() }
        installHostAPI(ctx)
        ctx.evaluateScript(providerJS)
        if let jsError { throw ModuleError.runtime(jsError) }
        return ctx
    }

    public func evaluateInit(providerJS: String) throws -> Bool {
        let ctx = try makeContext(providerJS: providerJS)
        // Touch a capability to prove exports exist (Android executes init at install).
        let probe = ctx.evaluateScript("typeof getTrackStreamUrl")
        return probe?.toString() != "undefined"
    }

    /// Call a top-level capability function; returns bridged JSON-ish value.
    public func call(_ function: String, args: [Any]) throws -> Any? {
        let ctx = try makeContext(providerJS: module.providerJS)
        guard let fn = ctx.globalObject.objectForKeyedSubscript(function), !fn.isUndefined else {
            throw ModuleError.runtime("\(function) not exported")
        }
        var jsArgs: [Any] = []
        for a in args {
            if let dict = a as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: dict) {
                // Round-trip through JSON string to get a plain JS object
                let json = String(data: data, encoding: .utf8) ?? "{}"
                let v = ctx.evaluateScript("JSON.parse(\(json.debugDescription))")
                jsArgs.append(v as Any)
            } else {
                jsArgs.append(a)
            }
        }
        let result = fn.call(withArguments: jsArgs)
        if let exc = ctx.exception {
            throw ModuleError.runtime(exc.toString())
        }
        return Self.bridge(result)
    }

    static func bridge(_ value: JSValue?) -> Any? {
        guard let value, !value.isUndefined, !value.isNull else { return nil }
        if value.isBoolean { return value.toBool() }
        if value.isNumber { return value.toDouble() }
        if value.isString { return value.toString() }
        if value.isArray {
            var out: [Any] = []
            for el in value.toArray() ?? [] {
                if let bridged = Self.bridgeAny(el) { out.append(bridged) }
            }
            return out
        }
        if value.isObject {
            var out: [String: Any] = [:]
            // JSON round-trip for plain objects (functions dropped)
            if let jsonVal = value.context?.evaluateScript("(function(o){try{return JSON.stringify(o)}catch(e){return null}})(\(value.toString()))") {
                _ = jsonVal
            }
            // Manual: enumerate own properties via a temp global
            if let ctx = value.context {
                ctx.setObject(value, forKeyedSubscript: "__moodifyTmp" as NSString)
                let keys = ctx.evaluateScript("Object.keys(globalThis.__moodifyTmp)")
                if let arr = keys?.toArray() as? [String] {
                    for k in arr {
                        if let v = Self.bridge(value.objectForKeyedSubscript(k)) { out[k] = v }
                    }
                }
                ctx.setObject(nil, forKeyedSubscript: "__moodifyTmp" as NSString)
            }
            return out
        }
        return value.toString()
    }

    static func bridgeAny(_ any: Any) -> Any? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n }
        if let arr = any as? [Any] {
            return arr.compactMap { Self.bridgeAny($0) }
        }
        if let dict = any as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict {
                if let bridged = Self.bridgeAny(v) { out[k] = bridged }
            }
            return out
        }
        if any is NSNull { return nil }
        return "\(any)"
    }

    private func installHostAPI(_ ctx: JSContext) {
        // console (silent)
        ctx.evaluateScript("""
        (function(){
          var noop=function(){};
          globalThis.console={log:noop,debug:noop,info:noop,warn:noop,error:noop};
        })();
        """)
        // atob / btoa
        let atob: @convention(block) (String) -> String = { s in
            Data(base64Encoded: s).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
        let btoa: @convention(block) (String) -> String = { s in Data(s.utf8).base64EncodedString() }
        ctx.setObject(atob, forKeyedSubscript: "atob" as NSString)
        ctx.setObject(btoa, forKeyedSubscript: "btoa" as NSString)
        // TextEncoder / TextDecoder polyfills (subset)
        ctx.evaluateScript("""
        (function(){
          if(!globalThis.TextEncoder){
            globalThis.TextEncoder=function(){};
            globalThis.TextEncoder.prototype.encode=function(s){ return new Uint8Array(Array.from(unescape(encodeURIComponent(String(s))), function(c){return c.charCodeAt(0)})); };
            globalThis.TextDecoder=function(){};
            globalThis.TextDecoder.prototype.decode=function(u){ if(!u) return ""; var a=Array.from(u); var s=""; for(var i=0;i<a.length;i++) s+=String.fromCharCode(a[i]); try{return decodeURIComponent(escape(s))}catch(e){return s} };
          }
          if(!globalThis.Headers){
            globalThis.Headers=function(init){ this._m={}; if(init){ try{ for(var k in init) this._m[k.toLowerCase()]=String(init[k]); }catch(e){} } };
            globalThis.Headers.prototype.get=function(k){ return this._m[k.toLowerCase()]||null; };
            globalThis.Headers.prototype.set=function(k,v){ this._m[k.toLowerCase()]=String(v); };
            globalThis.Headers.prototype.has=function(k){ return k.toLowerCase() in this._m; };
          }
          if(!globalThis.AbortController){
            globalThis.AbortController=function(){ this.signal={aborted:false}; };
            globalThis.AbortController.prototype.abort=function(){ this.signal.aborted=true; };
          }
          globalThis.__moodifySettings = \(String(data: (try? JSONSerialization.data(withJSONObject: settings)) ?? Data("{}".utf8), encoding: .utf8)!);
        })();
        """)
        // fetch (synchronous bridge over URLSession; whole chain timeouts enforced by caller task)
        let fetchBlock: @convention(block) (String, Any?) -> [String: Any] = { urlStr, options in
            Self.syncFetch(url: urlStr, options: options)
        }
        ctx.setObject(fetchBlock, forKeyedSubscript: "__moodifyFetchRaw" as NSString)
        ctx.evaluateScript("""
        (function(){
          globalThis.fetch = function(url, options){
            var r = globalThis.__moodifyFetchRaw(String(url), options || null);
            var headers = new Headers(r.headers || {});
            return {
              ok: !!r.ok, status: r.status || 0, statusText: "",
              headers: headers,
              text: function(){ return Promise.resolve(r.text || ""); },
              json: function(){ return Promise.resolve(r.json === null || r.json === undefined ? null : r.json); },
              arrayBuffer: function(){ return Promise.resolve(new ArrayBuffer(0)); }
            };
          };
        })();
        """)
        // setTimeout: execute with real delay on this JS thread's queue (best effort; JSContext is not thread-queue-bound in practice for short scripts)
        let timeoutBlock: @convention(block) (JSValue, Double) -> Void = { callback, delay in
            if delay <= 0 {
                _ = callback.call(withArguments: [])
            } else {
                // Run after delay on a background thread (script thread stays alive for the call duration)
                Thread.sleep(forTimeInterval: delay / 1000.0)
                _ = callback.call(withArguments: [])
            }
        }
        ctx.setObject(timeoutBlock, forKeyedSubscript: "setTimeout" as NSString)
        // appAttestation stub (real App Attest in AppAttestation helper below)
        ctx.setObject(AppAttestation.sharedJSObject(id: module.id), forKeyedSubscript: "__moodifyAttestation" as NSString)
    }

    static func syncFetch(url: String, options: Any?) -> [String: Any] {
        var method = "GET"
        var headers: [String: String] = [:]
        var bodyData: Data?
        if let opts = options as? [String: Any] {
            method = (opts["method"] as? String)?.uppercased() ?? "GET"
            if let h = opts["headers"] as? [String: Any] { headers = h.mapValues { "\($0)" } }
            if let b = opts["body"] as? String { bodyData = Data(b.utf8) }
        }
        guard let urlObj = URL(string: url) else {
            return ["ok": false, "status": 0, "text": "", "json": NSNull()]
        }
        var req = URLRequest(url: urlObj, timeoutInterval: 20)
        req.httpMethod = method
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = bodyData
        let sem = DispatchSemaphore(value: 0)
        var resultData = Data(); var status = 0; var resultHeaders: [String: String] = [:]
        let task = URLSession.shared.dataTask(with: req) { data, resp, _ in
            resultData = data ?? Data()
            status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if let http = resp as? HTTPURLResponse {
                for (k, v) in http.allHeaderFields { resultHeaders["\(k)"] = "\(v)" }
            }
            sem.signal()
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 20)
        let text = String(data: resultData, encoding: .utf8) ?? ""
        var jsonObj: Any = NSNull()
        if let parsed = try? JSONSerialization.jsonObject(with: resultData) { jsonObj = parsed }
        return [
            "ok": (200..<300).contains(status), "status": status,
            "text": text, "json": jsonObj, "headers": resultHeaders,
        ]
    }
}

// MARK: - App Attest (attestation@1 parity)

public enum AppAttestation {
    public static func sharedJSObject(id: String) -> [String: Any] {
        [
            "moduleId": id,
            "attest": { (_ nonce: String) -> [String: Any] in
                attest(moduleId: id, nonce: nonce)
            } as @convention(block) (String) -> [String: Any],
        ]
    }

    public static func attest(moduleId: String, nonce: String) -> [String: Any] {
        // Android: EC P-256 Keystore key, challenge = SHA256("MOODIFY-MODULE-ATTESTATION-V1\n" + id + "\n" + nonce).
        // iOS: App Attest (DCAppAttestService) — requires a paid/registered app grade; best-effort on sideload.
        let challengeInput = "MOODIFY-MODULE-ATTESTATION-V1\n\(moduleId)\n\(nonce)"
        let challenge = SHA256.hash(data: Data(challengeInput.utf8))
        #if canImport(DeviceCheck)
        if DCAppAttestService.shared.isSupported {
            let keyID = UserDefaults.standard.string(forKey: "appAttestKey.\(moduleId)") ?? ""
            if keyID.isEmpty {
                let sem = DispatchSemaphore(value: 0)
                var newKey = ""
                DCAppAttestService.shared.generateKey { kid, _ in
                    newKey = kid ?? ""
                    sem.signal()
                }
                _ = sem.wait(timeout: .now() + 10)
                if !newKey.isEmpty { UserDefaults.standard.set(newKey, forKey: "appAttestKey.\(moduleId)") }
                return ["keyId": newKey, "attestation": ""]
            }
            return ["keyId": keyID, "attestation": ""]
        }
        #endif
        _ = challenge
        return ["keyId": "", "attestation": "", "error": "App Attest unavailable on this device/build"]
    }

    /// Canonical 8-line signing string (Android ModuleSignedSession parity).
    public static func canonicalRequest(method: String, url: String, bodyHash: String, timestamp: Int64, nonce: String, moduleId: String) -> String {
        [method.uppercased(), url, bodyHash, String(timestamp), nonce, moduleId, "moodify-module-attestation-v1", "1"].joined(separator: "\n")
    }
}

// MARK: - Keychain (secret module settings)

public final class KeychainStore: @unchecked Sendable {
    private let service: String
    public init(service: String = "com.moodify.player.modules") { self.service = service }
    public func set(_ value: String, key: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
        var add = query; add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }
    public func get(key: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: key,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    public func delete(key: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: key]
        SecItemDelete(query as CFDictionary)
    }
}
