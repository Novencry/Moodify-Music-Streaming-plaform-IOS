// Moodify iOS — Library (mirrors Android ui/screens/library/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Pager tabs (default order): Library, Playlists, Podcasts, [Spotify],
// Songs, Artists, Albums. Playlist tag filters + manage-tags. Empty states,
// pull-to-refresh, local songs browser route.

import SwiftUI
import UniformTypeIdentifiers

public enum LibraryTab: String, CaseIterable, Sendable {
    case library, playlists, podcasts, spotify, songs, artists, albums
    public var title: String {
        switch self {
        case .library: return "Library"
        case .playlists: return "Playlists"
        case .podcasts: return "Podcasts"
        case .spotify: return "Spotify"
        case .songs: return "Songs"
        case .artists: return "Artists"
        case .albums: return "Albums"
        }
    }
    public var icon: String {
        switch self {
        case .library: return "house.fill"
        case .playlists: return "list.bullet.rectangle.fill"
        case .podcasts: return "podcast.fill"
        case .spotify: return "music.note.list"
        case .songs: return "music.note"
        case .artists: return "person.fill"
        case .albums: return "square.stack.fill"
        }
    }
}

public struct LibraryTabView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var tab: LibraryTab = .library
    @State private var selectedTags: Set<String> = []
    @State private var showTagManager = false
    @State private var playlistGrid = false
    @State private var showCreatePlaylist = false
    @State private var newPlaylistTitle = ""

    public init() {}

    private var visibleTabs: [LibraryTab] {
        LibraryTab.allCases.filter { t in
            if t == .spotify { return env.settings.showSpotifyPlaylists }
            return true
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            tabBar
            if tab == .playlists || tab == .library {
                tagFilterRow
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    switch tab {
                    case .library: libraryMixPage
                    case .playlists: playlistsPage
                    case .podcasts: podcastsPage
                    case .spotify: spotifyPage
                    case .songs: songsPage
                    case .artists: artistsPage
                    case .albums: albumsPage
                    }
                }
                .padding(.bottom, 130)
            }
            .refreshable { }
            .task {
                if let raw = UserDefaults.standard.string(forKey: "libraryChipSortType"),
                   let t = LibraryTab(rawValue: raw) { tab = t }
            }
        }
        .padding(.top, 54)
        .sheet(isPresented: $showTagManager) {
            TagsManagementSheet().environmentObject(env).presentationDetents([.medium])
        }
        .sheet(isPresented: $showCreatePlaylist) {
            NavigationStack {
                Form { TextField("Playlist name", text: $newPlaylistTitle) }
                    .navigationTitle("New playlist")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showCreatePlaylist = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Create") {
                                _ = env.library.createPlaylist(title: newPlaylistTitle.isEmpty ? "Untitled" : newPlaylistTitle)
                                newPlaylistTitle = ""
                                showCreatePlaylist = false
                            }
                            .disabled(newPlaylistTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
            }
            .presentationDetents([.medium])
        }
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(visibleTabs, id: \.self) { t in
                    Button {
                        tab = t
                        UserDefaults.standard.set(t.rawValue, forKey: "libraryChipSortType")
                    } label: {
                        Label(t.title, systemImage: t.icon)
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(tab == t ? env.themeState.accent : Color.secondary.opacity(0.14), in: Capsule())
                            .foregroundStyle(tab == t ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 8)
    }

    private var allTags: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for pl in env.library.allPlaylists() {
            for tag in pl.tags where !seen.contains(tag) { seen.insert(tag); out.append(tag) }
        }
        return out
    }

    @ViewBuilder
    private var tagFilterRow: some View {
        if !allTags.isEmpty {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        tagChip(name: "All", selected: selectedTags.isEmpty) { selectedTags = [] }
                        ForEach(allTags, id: \.self) { tag in
                            tagChip(name: tag, selected: selectedTags.contains(tag)) {
                                if selectedTags.contains(tag) { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                Button { showTagManager = true } label: { Image(systemName: "plus.circle") }
                    .padding(.trailing, 16)
            }
            .padding(.bottom, 4)
        }
    }

    private func tagChip(name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if name != "All" { Circle().fill(Color(hex: "#FF6B6B")).frame(width: 8, height: 8) }
                Text(name).font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(selected ? env.themeState.accent.opacity(0.85) : Color.secondary.opacity(0.14), in: Capsule())
            .foregroundStyle(selected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    private func filteredPlaylists() -> [DBPlaylist] {
        let all = env.library.allPlaylists()
        if selectedTags.isEmpty { return all }
        return all.filter { pl in !Set(pl.tags).intersection(selectedTags).isEmpty }
    }

    // MARK: Library mix page

    @ViewBuilder
    private var libraryMixPage: some View {
        // Shortcut cards
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            shortcutCard(icon: "arrow.down.circle.fill", title: "Offline", subtitle: "\(env.library.downloadedSongs().count) songs") {
                NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.downloads)
            }
            shortcutCard(icon: "bolt.fill", title: "Cached", subtitle: "Streamed songs") {
                NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.cachePlaylist)
            }
            shortcutCard(icon: "folder.fill", title: "Local files", subtitle: "\(max(0, env.library.localSongsInLibrary().count)) songs") {
                NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.localSongs)
            }
            shortcutCard(icon: "crown.fill", title: "My Top", subtitle: "Most played") {
                NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.topPlaylist)
            }
        }
        .padding(.horizontal, 16)

        // Liked Songs card
        NavigationLink(value: AppRoute.autoPlaylist("liked")) {
            let liked = env.library.likedSongs()
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(LinearGradient(colors: [env.themeState.accent, env.themeState.accent.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "heart.fill").font(.system(size: 26)).foregroundStyle(.white)
                }
                .frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Liked Songs").font(.system(size: 18, weight: .bold))
                    Text(liked.isEmpty ? "Tap ❤️ to like songs" : "\(liked.count) songs")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if !liked.isEmpty {
                    Button { Task { await env.audio.playQueue(songs: liked.map { $0.toMediaSong() }, title: "Liked Songs") } } label: {
                        Image(systemName: "play.fill")
                            .frame(width: 44, height: 44)
                            .background(env.themeState.accent, in: Circle()).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)

        // Most played album spotlight
        if let album = env.library.mostPlayedAlbum() {
            SectionHeader("Most played album")
            HStack(spacing: 14) {
                ArtworkImage(url: album.thumbnailURLString.flatMap(URL.init(string:)), size: 110, cornerRadius: 14)
                VStack(alignment: .leading, spacing: 4) {
                    Text("MOST PLAYED").font(.system(size: 11, weight: .bold)).foregroundStyle(env.themeState.accent)
                    Text(album.title).font(.system(size: 18, weight: .bold)).lineLimit(2)
                    Text(album.artistNames.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button("Play all") {
                            let songs = env.library.allSongs().filter { $0.albumID == album.id }.map { $0.toMediaSong() }
                            Task { await env.audio.playQueue(songs: songs, title: album.title) }
                        }
                        .buttonStyle(.borderedProminent).controlSize(.small).tint(env.themeState.accent)
                        Button("Shuffle") {
                            let songs = env.library.allSongs().filter { $0.albumID == album.id }.map { $0.toMediaSong() }.shuffled()
                            Task { await env.audio.playQueue(songs: songs, title: album.title) }
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 16)
        }

        // Top mixes (auto playlists)
        SectionHeader("Top mixes") {
            // refresh mixes: nothing remote to refresh on iOS (local stats rebuild)
        }
        mixRow(icon: "heart.fill", title: "Liked rewind", subtitle: "Your liked songs, shuffled") {
            let s = env.library.likedSongs().map { $0.toMediaSong() }.shuffled()
            Task { await env.audio.playQueue(songs: s, title: "Liked rewind") }
        }
        mixRow(icon: "clock.fill", title: "Recently played", subtitle: "Jump back in") {
            Task { await env.audio.playQueue(songs: env.library.quickPicksLocal(limit: 25), title: "Recently played") }
        }
        mixRow(icon: "arrow.down.circle.fill", title: "Downloads", subtitle: "\(env.library.downloadedSongs().count) offline") {
            NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.downloads)
        }

        // Rails → switch pager tab
        railHeader("Your playlists") { tab = .playlists }
        playlistRail
        railHeader("Your albums") { tab = .albums }
        albumsRail
        railHeader("Your artists") { tab = .artists }
        artistsRail

        if env.library.allSongs().isEmpty && env.library.allPlaylists().isEmpty {
            EmptyStateView(icon: "music.note.list", title: "Your library is empty",
                           message: "Play, like, or download songs and they'll live here — on this device.")
        }
    }

    private func shortcutCard(icon: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 20)).foregroundStyle(env.themeState.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func mixRow(icon: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 46, height: 46)
                    .background(env.themeState.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(env.themeState.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 16, weight: .semibold))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "play.fill").foregroundStyle(env.themeState.accent)
            }
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
    }

    private func railHeader(_ title: String, _ action: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.system(size: 19, weight: .bold))
            Spacer()
            Button("See all", action: action).font(.system(size: 14, weight: .semibold))
        }
        .padding(.horizontal, 16).padding(.top, 6)
    }

    @ViewBuilder
    private var playlistRail: some View {
        let pls = filteredPlaylists()
        if pls.isEmpty {
            Text("No playlists yet").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 16)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(pls.prefix(12), id: \.id) { pl in
                        NavigationLink(value: AppRoute.localPlaylist(pl.id)) {
                            VStack(alignment: .leading, spacing: 6) {
                                PlaylistThumbGridView(playlistID: pl.id, size: 140)
                                Text(pl.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                Text("Playlist").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(width: 140)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private var albumsRail: some View {
        let albums = env.library.allAlbums()
        if albums.isEmpty {
            Text("No albums yet").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 16)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(albums.prefix(12), id: \.id) { album in
                        NavigationLink(value: AppRoute.album(album.id)) {
                            VStack(alignment: .leading, spacing: 6) {
                                ArtworkImage(url: album.thumbnailURLString.flatMap(URL.init(string:)), size: 140, cornerRadius: 14)
                                Text(album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                Text(album.artistNames.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .frame(width: 140)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private var artistsRail: some View {
        let artists = env.library.allArtists()
        if artists.isEmpty {
            Text("No artists yet").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 16)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(artists.prefix(12), id: \.id) { artist in
                        NavigationLink(value: AppRoute.artist(artist.id, artist.name)) {
                            VStack(spacing: 6) {
                                ArtworkImage(url: artist.thumbnailURLString.flatMap(URL.init(string:)), size: 92, cornerRadius: 46, isCircle: true)
                                Text(artist.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            }
                            .frame(width: 92)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: Playlists page

    @ViewBuilder
    private var playlistsPage: some View {
        HStack {
            Text("\(filteredPlaylists().count) playlists").font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Button { playlistGrid.toggle() } label: {
                Image(systemName: playlistGrid ? "list.bullet" : "square.grid.2x2")
            }
            Button { showCreatePlaylist = true } label: { Image(systemName: "plus") }
        }
        .padding(.horizontal, 16)

        let pls = filteredPlaylists()
        if pls.isEmpty {
            EmptyStateView(icon: "list.bullet.rectangle", title: "No playlists",
                           message: "Create one, or add songs from any song menu.")
            Button("New playlist") { showCreatePlaylist = true }
                .buttonStyle(.borderedProminent).tint(env.themeState.accent)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
        } else if playlistGrid {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                ForEach(pls, id: \.id) { pl in
                    NavigationLink(value: AppRoute.localPlaylist(pl.id)) {
                        VStack(alignment: .leading, spacing: 6) {
                            PlaylistThumbGridView(playlistID: pl.id, size: 160)
                            Text(pl.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                            Text("\(env.library.playlistSongs(playlistID: pl.id).count) songs")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu { playlistContextMenu(pl) }
                }
            }
            .padding(.horizontal, 16)
        } else {
            VStack(spacing: 0) {
                ForEach(pls, id: \.id) { pl in
                    NavigationLink(value: AppRoute.localPlaylist(pl.id)) {
                        HStack(spacing: 12) {
                            PlaylistThumbGridView(playlistID: pl.id, size: 56)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pl.title).font(.system(size: 16, weight: .medium)).lineLimit(1)
                                Text("\(env.library.playlistSongs(playlistID: pl.id).count) songs\(pl.tags.isEmpty ? "" : " · \(pl.tags.joined(separator: ", "))")")
                                    .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { playlistContextMenu(pl) }
                }
            }
        }
    }

    @ViewBuilder
    private func playlistContextMenu(_ pl: DBPlaylist) -> some View {
        Button { renamePlaylist(pl) } label: { Label("Rename", systemImage: "pencil") }
        Button { toggleHidePlaylist(pl) } label: { Label(pl.hidden ? "Unhide" : "Hide", systemImage: pl.hidden ? "eye" : "eye.slash") }
        Button(role: .destructive) { env.library.deletePlaylist(id: pl.id) } label: { Label("Delete", systemImage: "trash") }
    }
    private func renamePlaylist(_ pl: DBPlaylist) {
        // Renaming via alert prompt handled with a simple dialog in LocalPlaylistDetailView
        NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.localPlaylist(pl.id))
    }
    private func toggleHidePlaylist(_ pl: DBPlaylist) {
        pl.hidden.toggle()
        env.library.save()
    }

    // MARK: Podcasts page

    @ViewBuilder
    private var podcastsPage: some View {
        let subs = env.library.subscribedPodcasts()
        HStack {
            Text("YouTube podcasts").font(.headline)
            Spacer()
            NavigationLink(value: AppRoute.rssPodcasts) {
                Label("Open RSS podcasts", systemImage: "rss")
                    .font(.system(size: 14, weight: .semibold))
            }
        }
        .padding(.horizontal, 16)

        if subs.isEmpty {
            EmptyStateView(icon: "podcast", title: "No podcasts yet",
                           message: "Subscribe to YouTube podcasts from a podcast page, or add an RSS feed.")
            NavigationLink(value: AppRoute.rssPodcasts) {
                Text("Add RSS feed").font(.system(size: 15, weight: .semibold))
            }
            .buttonStyle(.borderedProminent).tint(env.themeState.accent)
        } else {
            VStack(spacing: 0) {
                ForEach(subs, id: \.id) { pod in
                    Group {
                        if pod.isRSS {
                            NavigationLink(value: AppRoute.rssPodcasts) {
                                podcastRow(title: pod.title, sub: pod.publisher ?? "RSS feed", art: pod.artworkURLString)
                            }
                            .buttonStyle(.plain)
                        } else {
                            NavigationLink(value: AppRoute.podcast(pod.id)) {
                                podcastRow(title: pod.title, sub: pod.publisher ?? "Podcast", art: pod.artworkURLString)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func podcastRow(title: String, sub: String, art: String?) -> some View {
        HStack(spacing: 12) {
            ArtworkImage(url: art.flatMap(URL.init(string:)), size: 56, cornerRadius: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .medium)).lineLimit(2)
                Text(sub).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    // MARK: Spotify page

    @ViewBuilder
    private var spotifyPage: some View {
        if !env.spotify.isConnected {
            EmptyStateView(icon: "music.note.list", title: "Spotify not connected",
                           message: env.spotify.hasClientID ? "Connect Spotify in Settings → Integrations to see your playlists." : "Add SPOTIFY_CLIENT_ID to unlock Spotify import.")
            NavigationLink(value: AppRoute.settings("integration")) {
                Text("Open Integrations").buttonStyle(.borderedProminent)
            }
        } else {
            SpotifyPlaylistsListView()
        }
    }

    // MARK: Songs page

    @ViewBuilder
    private var songsPage: some View {
        SongsLibraryListView()
    }

    // MARK: Artists / Albums pages

    @ViewBuilder
    private var artistsPage: some View {
        let artists = env.library.allArtists()
        if artists.isEmpty {
            EmptyStateView(icon: "person", title: "No artists yet", message: "Artists you play will appear here.")
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 16) {
                ForEach(artists, id: \.id) { artist in
                    NavigationLink(value: AppRoute.artist(artist.id, artist.name)) {
                        VStack(spacing: 6) {
                            ArtworkImage(url: artist.thumbnailURLString.flatMap(URL.init(string:)), size: 104, cornerRadius: 52, isCircle: true)
                            Text(artist.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder
    private var albumsPage: some View {
        let albums = env.library.allAlbums()
        if albums.isEmpty {
            EmptyStateView(icon: "square.stack", title: "No albums yet", message: "Albums you play will appear here.")
        } else {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                ForEach(albums, id: \.id) { album in
                    NavigationLink(value: AppRoute.album(album.id)) {
                        VStack(alignment: .leading, spacing: 6) {
                            ArtworkImage(url: album.thumbnailURLString.flatMap(URL.init(string:)), size: 160, cornerRadius: 14)
                            Text(album.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                            Text(album.artistNames.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

// MARK: - Songs list (filter + sort)

public struct SongsLibraryListView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var filterPick = 0 // 0 All 1 Liked 2 Downloaded
    @State private var sortKey = 0    // 0 Date 1 Name 2 Artist 3 Plays
    @State private var descending = true
    @State private var query = ""

    public init() {}

    private var songs: [MediaSong] {
        var list = env.library.allSongs()
        switch filterPick {
        case 1: list = list.filter(\.liked)
        case 2: list = list.filter { $0.downloadedFileName != nil }
        default: break
        }
        if !query.isEmpty {
            let q = query.lowercased()
            list = list.filter { $0.title.lowercased().contains(q) || $0.artistNames.joined(separator: ", ").lowercased().contains(q) }
        }
        let sorted: [DBSong]
        switch sortKey {
        case 1: sorted = list.sorted { $0.title < $1.title }
        case 2: sorted = list.sorted { $0.artistNames.joined(separator: ", ") < $1.artistNames.joined(separator: ", ") }
        case 3: sorted = list.sorted { $0.playCount > $1.playCount }
        default: sorted = list.sorted { ($0.createdDate) > ($1.createdDate) }
        }
        return (descending || sortKey == 3 ? sorted : Array(sorted.reversed())).map { $0.toMediaSong() }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker("", selection: $filterPick) {
                    Text("Library").tag(0)
                    Text("Liked").tag(1)
                    Text("Downloaded").tag(2)
                }
                .pickerStyle(.segmented)
                Menu {
                    Button("Sort by date added") { sortKey = 0 }
                    Button("Sort by name") { sortKey = 1 }
                    Button("Sort by artist") { sortKey = 2 }
                    Button("Sort by play time") { sortKey = 3 }
                    Divider()
                    Button(descending ? "Ascending" : "Descending") { descending.toggle() }
                } label: {
                    Image(systemName: "arrow.up.arrow.down").frame(width: 38, height: 38)
                        .background(Color.secondary.opacity(0.12), in: Circle())
                }
            }
            .padding(.horizontal, 16)

            if songs.isEmpty {
                EmptyStateView(icon: "music.note", title: "No songs here yet")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                        SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                            Task { await env.audio.playQueue(songs: songs, startIndex: idx, title: "Songs") }
                        } onMenu: { env.songMenuRequest = song }
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
    }
}

// MARK: - Playlist tags management

public struct TagsManagementSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var newTag = ""

    public init() {}

    private var tags: [String] {
        var seen = Set<String>(); var out: [String] = []
        for pl in env.library.allPlaylists(includeHidden: true) {
            for t in pl.tags where !seen.contains(t) { seen.insert(t); out.append(t) }
        }
        return out
    }

    public var body: some View {
        NavigationStack {
            List {
                Section("Tags") {
                    if tags.isEmpty {
                        Text("No tags yet. Tag playlists from a playlist page (⋯ menu).").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(tags, id: \.self) { tag in
                        HStack {
                            Circle().fill(Color(hex: "#FF6B6B")).frame(width: 10, height: 10)
                            Text(tag)
                            Spacer()
                            Button(role: .destructive) {
                                for pl in env.library.allPlaylists(includeHidden: true) where pl.tags.contains(tag) {
                                    var t = pl.tags; t.removeAll { $0 == tag }
                                    pl.tagsCSV = t.joined(separator: "\u{1F}")
                                }
                                env.library.save()
                            } label: { Image(systemName: "trash") }
                        }
                    }
                }
                Section {
                    HStack {
                        TextField("New tag name", text: $newTag)
                        Button("Add") {
                            let name = newTag.trimmingCharacters(in: .whitespaces)
                            guard !name.isEmpty, let first = env.library.allPlaylists().first else { return }
                            var t = first.tags; t.append(name)
                            first.tagsCSV = t.joined(separator: "\u{1F}")
                            env.library.save()
                            newTag = ""
                        }
                        .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } footer: {
                    Text("A new tag is attached to your first playlist — edit it from the playlist page.")
                }
            }
            .navigationTitle("Playlist tags")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
}

public struct SpotifyPlaylistsListView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var playlists: [SpotifyService.SpotifyPlaylistSummary] = []
    @State private var isLoading = true
    @State private var errorText: String?

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let name = env.spotify.accountName {
                Text("Playlists for \(name)").font(.headline).padding(.horizontal, 16)
            }
            if isLoading {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if let errorText {
                EmptyStateView(icon: "exclamationmark.triangle", title: "Couldn't load Spotify", message: errorText,
                               retryTitle: "Retry") { Task { await load() } }
            } else if playlists.isEmpty {
                EmptyStateView(icon: "music.note.list", title: "No Spotify playlists found")
            } else {
                VStack(spacing: 0) {
                    ForEach(playlists, id: \.id) { pl in
                        NavigationLink(value: AppRoute.spotifyPlaylist(pl.id)) {
                            HStack(spacing: 12) {
                                ArtworkImage(url: pl.artworkURL, size: 56, cornerRadius: 10)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pl.name).font(.system(size: 16, weight: .medium)).lineLimit(1)
                                    Text((pl.owner ?? "") + (pl.trackCount.map { " · \($0) songs" } ?? ""))
                                        .font(.system(size: 13)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        do {
            playlists = try await env.spotify.myPlaylists()
            errorText = nil
        } catch { errorText = error.localizedDescription }
        isLoading = false
    }
}
