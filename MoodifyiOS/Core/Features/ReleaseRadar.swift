// Moodify iOS - Release Radar + new-release notifications
// GPL-3.0 - see LICENSE / NOTICE.md
//
// Port of desktop services/ReleaseRadar.cpp (feed rules) and the new-release
// part of services/NotificationService.cpp. Desktop asks iTunes for each
// followed artist; here the source is the YouTube Music artist page, which only
// exposes a release year, so "new" means released this year (previous year too
// in January and February).

import Foundation
import UserNotifications

public struct ReleaseRadarItem: Codable, Identifiable, Hashable, Sendable {
    /// Album browse id (opens AppRoute.album).
    public var id: String
    public var title: String
    public var artist: String
    public var thumbnailURL: URL?
    public var year: Int
}

private enum ReleaseRadarStore {
    static let itemsKey = "moodify.releaseRadar.items"
    static let lastCheckKey = "moodify.releaseRadar.lastCheck"
    static let seenKey = "moodify.releaseRadar.seen"

    static func loadItems() -> [ReleaseRadarItem] {
        guard let data = UserDefaults.standard.data(forKey: itemsKey),
              let items = try? JSONDecoder().decode([ReleaseRadarItem].self, from: data) else { return [] }
        return items
    }

    static func saveItems(_ items: [ReleaseRadarItem]) {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: itemsKey) }
    }
}

@MainActor
public final class ReleaseRadarService: ObservableObject {
    @Published public private(set) var items: [ReleaseRadarItem] = ReleaseRadarStore.loadItems()
    @Published public private(set) var isChecking = false

    /// At most one network pass (and one set of notifications) per 12 hours.
    private let checkInterval: TimeInterval = 12 * 3600
    private let maxArtists = 12
    private let maxPerArtist = 3
    private let feedLimit = 12

    public init() {}

    private struct Followed {
        var id: String
        var name: String
        var rank: Int
    }

    private struct Candidate {
        var item: ReleaseRadarItem
        var artistRank: Int
        var pageOrder: Int
    }

    public func refreshIfDue(library: LibraryStore, innerTube: InnerTubeClient, force: Bool = false) async {
        guard !isChecking else { return }
        let defaults = UserDefaults.standard
        let now = Date()
        if !force, let last = defaults.object(forKey: ReleaseRadarStore.lastCheckKey) as? Date,
           now.timeIntervalSince(last) < checkInterval {
            return
        }
        let followed = followedArtists(library)
        guard !followed.isEmpty else { return }

        isChecking = true
        defer { isChecking = false }

        var candidates: [Candidate] = []
        var pagesLoaded = 0
        await withTaskGroup(of: [Candidate]?.self) { group in
            for artist in followed {
                group.addTask { @MainActor in await self.releases(of: artist, innerTube: innerTube, now: now) }
            }
            for await found in group {
                guard let found else { continue }
                pagesLoaded += 1
                candidates += found
            }
        }
        // Every artist page failed (offline): keep the cached feed and retry on the next appear.
        guard pagesLoaded > 0 else { return }

        let feed = buildFeed(candidates, library: library)
        items = feed
        ReleaseRadarStore.saveItems(feed)
        defaults.set(now, forKey: ReleaseRadarStore.lastCheckKey)
        await notifyNewReleases(feed)
    }

    // MARK: Followed artists

    /// Subscribed artists first, then the most played (liked songs weigh more).
    private func followedArtists(_ library: LibraryStore) -> [Followed] {
        var score: [String: Int] = [:]
        var names: [String: String] = [:]
        for song in library.allSongs() {
            for (id, name) in zip(song.artistIDs, song.artistNames) where id.hasPrefix("UC") {
                score[id, default: 0] += song.playCount + (song.liked ? 3 : 0)
                names[id] = name
            }
        }
        for artist in library.allArtists() where artist.id.hasPrefix("UC") {
            names[artist.id] = artist.name
            if artist.subscribed { score[artist.id, default: 0] += 100_000 }
        }
        return score.filter { $0.value > 0 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(maxArtists)
            .enumerated()
            .compactMap { rank, entry in names[entry.key].map { Followed(id: entry.key, name: $0, rank: rank) } }
    }

    // MARK: Fetch

    private func releases(of artist: Followed, innerTube: InnerTubeClient, now: Date) async -> [Candidate]? {
        guard let page = try? await innerTube.artist(browseId: artist.id).page else { return nil }
        let cal = Calendar.current
        let year = cal.component(.year, from: now)
        let minYear = cal.component(.month, from: now) <= 2 ? year - 1 : year
        var out: [Candidate] = []
        var order = 0
        for section in innerTube.artistSections(page) {
            for album in section.albums {
                order += 1
                guard let albumYear = album.year, albumYear >= minYear, albumYear <= year + 1 else { continue }
                let item = ReleaseRadarItem(id: album.id, title: album.title, artist: artist.name,
                                            thumbnailURL: album.thumbnailURL, year: albumYear)
                out.append(Candidate(item: item, artistRank: artist.rank, pageOrder: order))
            }
        }
        return Array(out.prefix(maxPerArtist))
    }

    // MARK: Feed (desktop buildReleaseRadar)

    private func norm(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    /// Drops albums already in the library and duplicates, then orders newest
    /// year first, then by how much the user plays the artist, then page order.
    private func buildFeed(_ candidates: [Candidate], library: LibraryStore) -> [ReleaseRadarItem] {
        var savedIDs = Set<String>()
        var savedKeys = Set<String>()
        for album in library.allAlbums() {
            savedIDs.insert(album.id)
            for artist in album.artistNames { savedKeys.insert(norm(artist) + "|" + norm(album.title)) }
        }
        var seen = Set<String>()
        var kept: [Candidate] = []
        for c in candidates {
            let key = norm(c.item.artist) + "|" + norm(c.item.title)
            if c.item.title.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if savedIDs.contains(c.item.id) || savedKeys.contains(key) { continue }
            if !seen.insert(key).inserted { continue }
            kept.append(c)
        }
        kept.sort {
            if $0.item.year != $1.item.year { return $0.item.year > $1.item.year }
            if $0.artistRank != $1.artistRank { return $0.artistRank < $1.artistRank }
            return $0.pageOrder < $1.pageOrder
        }
        return kept.prefix(feedLimit).map(\.item)
    }

    // MARK: Notifications

    /// Local notification for releases not seen before. The first ever check only
    /// records what exists, so installing the app never fires a burst.
    private func notifyNewReleases(_ feed: [ReleaseRadarItem]) async {
        let defaults = UserDefaults.standard
        let isFirstRun = defaults.object(forKey: ReleaseRadarStore.seenKey) == nil
        var seen = Set(defaults.stringArray(forKey: ReleaseRadarStore.seenKey) ?? [])
        let fresh = feed.filter { !seen.contains($0.id) }
        seen.formUnion(feed.map(\.id))
        defaults.set(Array(seen), forKey: ReleaseRadarStore.seenKey)
        guard !isFirstRun, !fresh.isEmpty else { return }

        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional || status == .ephemeral else { return }
        if center.delegate == nil { center.delegate = ReleaseNotificationDelegate.shared }

        if fresh.count <= 3 {
            for item in fresh {
                let content = UNMutableNotificationContent()
                content.title = "New release from \(item.artist)"
                content.body = item.title
                content.userInfo = ["albumID": item.id]
                try? await center.add(request(id: "release:\(item.id)", content: content))
            }
        } else {
            let content = UNMutableNotificationContent()
            content.title = "\(fresh.count) new releases"
            content.body = fresh.prefix(3).map { "\($0.artist): \($0.title)" }.joined(separator: ", ")
            content.userInfo = ["albumID": fresh[0].id]
            try? await center.add(request(id: "release:batch", content: content))
        }
    }

    private func request(id: String, content: UNMutableNotificationContent) -> UNNotificationRequest {
        UNNotificationRequest(identifier: id, content: content,
                              trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
    }
}

/// Shows release notifications while the app is in the foreground and opens the
/// album when one is tapped.
public final class ReleaseNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = ReleaseNotificationDelegate()

    public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                       willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    public func userNotificationCenter(_ center: UNUserNotificationCenter,
                                       didReceive response: UNNotificationResponse) async {
        guard let id = response.notification.request.content.userInfo["albumID"] as? String else { return }
        await MainActor.run {
            NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.album(id))
        }
    }
}
