// Moodify iOS — CarPlay (mirrors Android Auto MediaLibraryService tree)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android Auto root → home, library, song/artist/album/playlist routes,
// liked, downloaded, recent, quick_picks, search.
// iOS CarPlay needs the CarPlay entitlement (Apple approval for production;
// sideloaded personal builds can request it for their app id "CarPlay" capability
// in Xcode — if unavailable, this scene simply never connects).
// Templates: Now Playing + browse lists (Home quick picks, Liked, Playlists).

import Foundation
import CarPlay
import MediaPlayer
import UIKit

@objc(MoodifyiOSCarPlaySceneDelegate)
final class CarPlaySceneDelegate: NSObject, CPTemplateApplicationSceneDelegate {
    private let searchDelegate = CarPlaySearchDelegate()
    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        let nowPlaying = CPNowPlayingTemplate.shared
        // (CPNowPlayingTemplate up-next customization APIs are not exposed in the Swift SDK;
        // the system Now Playing controls still work via MPNowPlayingInfoCenter.)
        let home = makeList(title: "Home") { env in
            var items: [CPListItem] = []
            func addSongs(_ songs: [MediaSong], _ header: String) {
                if songs.isEmpty { return }
                for song in songs.prefix(10) {
                    let item = CPListItem(text: song.title, detailText: song.artistNamesJoined, image: nil, accessoryImage: nil, accessoryType: .none)
                    item.handler = { _, completion in
                        Task { @MainActor in await env.audio.playQueue(songs: songs, startIndex: songs.firstIndex(of: song) ?? 0, title: header) }
                        completion()
                    }
                    items.append(item)
                }
            }
            addSongs(env.library.quickPicksLocal(limit: 10), "Quick Picks")
            addSongs(env.library.likedSongs().prefix(10).map { $0.toMediaSong() }, "Liked")
            addSongs(env.library.downloadedSongs().prefix(10).map { $0.toMediaSong() }, "Downloaded")
            return [CPListSection(items: items, header: nil, sectionIndexTitle: nil)]
        }
        let library = makeList(title: "Library") { env in
            var items: [CPListItem] = []
            for pl in env.library.allPlaylists().prefix(20) {
                let songs = env.library.playlistSongs(playlistID: pl.id)
                let item = CPListItem(text: pl.title, detailText: "\(songs.count) songs", image: nil, accessoryImage: nil, accessoryType: .none)
                item.handler = { _, completion in
                    Task { @MainActor in await env.audio.playQueue(songs: songs, title: pl.title) }
                    completion()
                }
                items.append(item)
            }
            return [CPListSection(items: items, header: nil, sectionIndexTitle: nil)]
        }
        let search = CPSearchTemplate()
        search.delegate = searchDelegate

        let tabBar = CPTabBarTemplate(templates: [nowPlaying, home, library, search])
        // CarPlay tab bars: first template should be Now Playing for quick access.
        interfaceController.setRootTemplate(tabBar, animated: false, completion: nil)
    }

    func templateApplicationScene(_ templateApplicationScene: CPTemplateApplicationScene,
                                  didDisconnect interfaceController: CPInterfaceController) {
        // Playback continues in background (audio background mode).
    }

    private func makeList(title: String,
                          sections: @escaping @MainActor (AppEnvironment) -> [CPListSection]) -> CPListTemplate {
        let template = CPListTemplate(title: title, sections: [])
        // Populate immediately so first appearance isn't empty.
        Task { @MainActor in template.updateSections(sections(AppEnvironment.shared)) }
        return template
    }
}

@MainActor
final class CarPlaySearchDelegate: NSObject, CPSearchTemplateDelegate {
    func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String,
                        completionHandler: @escaping ([CPListItem]) -> Void) {
        Task { @MainActor in
            let env = AppEnvironment.shared
            let songs = (try? await env.innerTube.search(query: searchText, filter: .song).songs) ?? []
            let items = songs.prefix(20).map { song -> CPListItem in
                let item = CPListItem(text: song.title, detailText: song.artistNamesJoined, image: nil, accessoryImage: nil, accessoryType: .none)
                item.handler = { _, completion in
                    Task { @MainActor in await env.audio.playQueue(songs: songs, startIndex: songs.firstIndex(of: song) ?? 0, title: "Search") }
                    completion()
                }
                return item
            }
            completionHandler(Array(items))
        }
    }

    func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem,
                        completionHandler: @escaping () -> Void) {
        // Playback is handled by the item's handler; just complete.
        completionHandler()
    }
}
