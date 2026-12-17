// Moodify iOS: checks GitHub Releases for a newer sideloadable build.
// GPL-3.0, see LICENSE / NOTICE.md
//
// A sideloaded app cannot replace itself, so an update means: tell the user a
// newer version exists and open its release page to download the new .ipa.

import Foundation

public struct AvailableUpdate: Identifiable, Equatable, Sendable {
    public var id: String { version }
    public var version: String
    public var notes: String
    public var pageURL: URL
    public var ipaURL: URL?
}

public enum UpdateCheckResult: Equatable, Sendable {
    case upToDate
    case available(AvailableUpdate)
    case failed(String)
}

@MainActor
public final class UpdateChecker: ObservableObject {
    /// Set when a newer version should be offered to the user once.
    @Published public var prompt: AvailableUpdate?

    private let defaults = UserDefaults.standard
    private let lastCheckKey = "updateLastCheck"
    private let dismissedKey = "updateDismissedVersion"
    private let checkInterval: TimeInterval = 24 * 3600

    public init() {}

    nonisolated public static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Compares dotted versions numerically; a leading "v" is ignored.
    nonisolated public static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            let trimmed = s.hasPrefix("v") || s.hasPrefix("V") ? String(s.dropFirst()) : s
            return trimmed.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Runs on launch; checks at most once a day and offers each new version once.
    public func checkIfDue() async {
        if let last = defaults.object(forKey: lastCheckKey) as? Date,
           Date().timeIntervalSince(last) < checkInterval { return }
        if case .available(let update) = await check(),
           defaults.string(forKey: dismissedKey) != update.version {
            prompt = update
        }
    }

    /// Always asks GitHub; used by the "Check for updates" button.
    @discardableResult
    public func check() async -> UpdateCheckResult {
        do {
            let releases = try await GitHubReleases.fetch(limit: 10)
            defaults.set(Date(), forKey: lastCheckKey)
            guard let latest = releases.first(where: { $0.prerelease != true }) else { return .upToDate }
            guard Self.isNewer(latest.tagName, than: Self.currentVersion) else { return .upToDate }
            let version = latest.tagName.hasPrefix("v") ? String(latest.tagName.dropFirst()) : latest.tagName
            let ipa = latest.assets?.first { ($0.name ?? "").lowercased().hasSuffix(".ipa") }?
                .browserDownloadURL.flatMap(URL.init(string:))
            let page = latest.htmlURL.flatMap(URL.init(string:)) ?? GitHubReleases.repoURL
            return .available(AvailableUpdate(version: version, notes: latest.body ?? "", pageURL: page, ipaURL: ipa))
        } catch {
            return .failed("Couldn't reach GitHub. Check your connection and try again.")
        }
    }

    public func dismiss(_ update: AvailableUpdate) {
        defaults.set(update.version, forKey: dismissedKey)
        prompt = nil
    }
}
