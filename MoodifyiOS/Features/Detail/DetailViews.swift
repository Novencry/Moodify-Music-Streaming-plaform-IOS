// Moodify iOS — media detail pages (mirrors Android Album/Artist/Playlist/Podcast screens)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Shared immersive header (blurred backdrop, artwork, title, metadata),
// Play/Shuffle/Download-all/overflow actions, song list with download state.

import SwiftUI

public struct ImmersiveHeader: View {
    public var artworkURL: URL?
    public var title: String
    public var subtitle: String?
    public var badge: String?
    public var size: CGFloat = 190
    @EnvironmentObject private var env: AppEnvironment

    public init(artworkURL: URL?, title: String, subtitle: String? = nil, badge: String? = nil, size: CGFloat = 190) {
        self.artworkURL = artworkURL; self.title = title; self.subtitle = subtitle; self.badge = badge; self.size = size
    }

    public var body: some View {
        ZStack {
            if let url = artworkURL, !env.settings.disableBlur {
                AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { Color.clear }
                    .frame(height: 320).clipped()
                    .blur(radius: CGFloat(env.settings.backdropBlurAmount))
                    .opacity(0.65)
                    .overlay(LinearGradient(colors: [.clear, Color(uiColor: .systemBackground)], startPoint: .center, endPoint: .bottom))
            }
            VStack(spacing: 12) {
                ArtworkImage(url: artworkURL, size: size, cornerRadius: 16)
                    .shadow(radius: 14, y: 8)
                if let badge {
                    Text(badge).font(.system(size: 11, weight: .bold)).tracking(1.2)
                        .foregroundStyle(env.themeState.accent)
                }
                Text(title)
                    .font(.system(size: 26, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if let subtitle {
                    Text(subtitle).font(.system(size: 15)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).lineLimit(2)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
        }
    }
}

public struct PlaybackActionRow: View {
    public var songs: [MediaSong]
    public var title: String
    public var onDownloadAll: (() -> Void)?
    public var extra: (() -> AnyView)?
    @EnvironmentObject private var env: AppEnvironment
    @State private var layout: String = "Play"

    public init(songs: [MediaSong], title: String, onDownloadAll: (() -> Void)? = nil) {
        self.songs = songs; self.title = title; self.onDownloadAll = onDownloadAll
    }

    public var body: some View {
        HStack(spacing: 10) {
            Button {
                Task { await env.audio.playQueue(songs: songs, title: title) }
            } label: {
                Label("Play", systemImage: "play.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .background(env.themeState.accent, in: Capsule()).foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(songs.isEmpty)
            Button {
                Task { await env.audio.playQueue(songs: songs.shuffled(), title: title) }
            } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(songs.isEmpty)
            Spacer()
            if let onDownloadAll {
                Button(action: onDownloadAll) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 22))
                        .frame(width: 42, height: 42)
                        .background(Color.secondary.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

public func songListView(songs: [MediaSong], queueTitle: String?) -> some View {
    // Helper not used as a ViewBuilder here; views inline SongRow loops.
    EmptyView()
}

// MARK: - Album

public struct AlbumDetailView: View {
    public var albumID: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var album: AlbumRef?
    @State private var songs: [MediaSong] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var otherVersions: [AlbumRef] = []

    public init(albumID: String) { self.albumID = albumID }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else if let album {
                    ImmersiveHeader(artworkURL: album.thumbnailURL, title: album.title,
                                    subtitle: ([album.artists.map(\.name).joined(separator: ", "), album.year.map(String.init)].compactMap { $0 }.joined(separator: " • ")))
                    PlaybackActionRow(songs: songs, title: album.title) {
                        env.downloads.enqueueAll(songs)
                    }
                    .padding(.top, 8)
                    ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                        SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                            Task { await env.audio.playQueue(songs: songs, startIndex: idx, title: album.title) }
                        } onMenu: { env.songMenuRequest = song }
                        .padding(.horizontal, 16)
                    }
                    if !otherVersions.isEmpty {
                        SectionHeader("Other versions")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(otherVersions, id: \.id) { other in
                                    NavigationLink(value: AppRoute.album(other.id)) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ArtworkImage(url: other.thumbnailURL, size: 130, cornerRadius: 14)
                                            Text(other.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                        }
                                        .frame(width: 130)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                } else {
                    EmptyStateView(icon: "square.stack", title: "Album unavailable", message: loadError,
                                   retryTitle: "Retry") { Task { await load() } }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle(album?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        // Local album first
        if let dbAlbum = env.library.album(id: albumID) {
            let local = env.library.allSongs().filter { $0.albumID == albumID }.map { $0.toMediaSong() }
            if !local.isEmpty {
                await MainActor.run {
                    album = AlbumRef(db: dbAlbum); songs = local; isLoading = false
                }
                return
            }
        }
        do {
            let res = try await env.innerTube.album(browseId: albumID)
            await MainActor.run {
                album = res.album
                songs = res.songs
                for s in res.songs { _ = env.library.upsertSong(s) }
                isLoading = false
            }
            if let continuation = res.continuation {
                // Load remaining pages for long albums
                var cont = continuation
                var guardCount = 0
                while let token = cont, guardCount < 10 {
                    guardCount += 1
                    let obj = try? await env.innerTube.browse(browseId: albumID, continuation: token)
                    guard let obj else { break }
                    let secs = YTRendererParser.parseSections(obj)
                    let more = secs.flatMap(\.songs)
                    if more.isEmpty { break }
                    await MainActor.run { songs.append(contentsOf: more) }
                    cont = YTRendererParser.continuationToken(obj)
                }
            }
        } catch {
            await MainActor.run { loadError = error.localizedDescription; isLoading = false }
        }
    }
}

// MARK: - Artist

public struct ArtistDetailView: View {
    public var artistID: String
    public var artistName: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var artist: ArtistRef?
    @State private var sections: [BrowseSection] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var subscribed = false

    public init(artistID: String, artistName: String) {
        self.artistID = artistID; self.artistName = artistName
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else if let artist {
                    ImmersiveHeader(artworkURL: artist.thumbnailURL, title: artist.name,
                                    subtitle: subscribed ? "Subscribed" : nil, size: 170)
                    HStack(spacing: 10) {
                        let topSongs = sections.flatMap(\.songs)
                        Button {
                            Task { await env.audio.playQueue(songs: topSongs, title: artist.name) }
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .padding(.horizontal, 20).padding(.vertical, 10)
                                .background(env.themeState.accent, in: Capsule()).foregroundStyle(.white)
                        }
                        .buttonStyle(.plain).disabled(topSongs.isEmpty)
                        Button { toggleSubscribe() } label: {
                            Label(subscribed ? "Subscribed" : "Subscribe", systemImage: subscribed ? "bell.fill" : "bell")
                                .font(.system(size: 15, weight: .semibold))
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Color.secondary.opacity(0.15), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(.horizontal, 16)

                    ForEach(Array(sections.enumerated()), id: \.element.id) { sIdx, section in
                        sectionBlock(section, index: sIdx)
                    }
                } else {
                    EmptyStateView(icon: "person", title: "Artist unavailable", message: loadError,
                                   retryTitle: "Retry") { Task { await load() } }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle(artist?.name ?? artistName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private func sectionBlock(_ section: BrowseSection, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let t = section.title {
                SectionHeader(t, actionTitle: "See all") {
                    NotificationCenter.default.post(name: .moodifyPushRoute,
                        object: AppRoute.artistSongs(artistID, artistName))
                }
            }
            if !section.songs.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(section.songs.prefix(8).enumerated()), id: \.element.id) { idx, song in
                        SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                            Task { await env.audio.playQueue(songs: section.songs, startIndex: idx, title: section.title ?? artistName) }
                        } onMenu: { env.songMenuRequest = song }
                        .padding(.horizontal, 16)
                    }
                }
            }
            if !section.albums.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(section.albums.prefix(10), id: \.id) { album in
                            NavigationLink(value: AppRoute.album(album.id)) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ArtworkImage(url: album.thumbnailURL, size: 140, cornerRadius: 14)
                                    Text(album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                    if let y = album.year { Text(String(y)).font(.caption).foregroundStyle(.secondary) }
                                }
                                .frame(width: 140)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            if !section.artists.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(section.artists.prefix(10), id: \.id) { a in
                            NavigationLink(value: AppRoute.artist(a.id, a.name)) {
                                VStack(spacing: 6) {
                                    ArtworkImage(url: a.thumbnailURL, size: 84, cornerRadius: 42, isCircle: true)
                                    Text(a.name).font(.caption).lineLimit(1)
                                }
                                .frame(width: 84)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            if !section.playlists.isEmpty {
                ForEach(section.playlists.prefix(5), id: \.id) { pl in
                    NavigationLink(value: AppRoute.onlinePlaylist(pl.id)) {
                        HStack(spacing: 12) {
                            ArtworkImage(url: pl.thumbnailURL, size: 52, cornerRadius: 10)
                            Text(pl.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func toggleSubscribe() {
        subscribed.toggle()
        if subscribed, artistID.hasPrefix("UC") {
            Task { try? await env.innerTube.subscribe(artistID, true) }
        }
    }

    private func load() async {
        isLoading = true
        do {
            let (a, page) = try await env.innerTube.artist(browseId: artistID)
            await MainActor.run {
                artist = a
                sections = env.innerTube.artistSections(page)
                isLoading = false
            }
        } catch {
            await MainActor.run { loadError = error.localizedDescription; isLoading = false }
        }
    }
}

public struct ArtistItemsListView: View {
    public var artistID: String
    public var artistName: String
    public var kind: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var items: [MediaSong] = []
    @State private var albums: [AlbumRef] = []
    @State private var isLoading = true

    public var body: some View {
        Group {
            if isLoading {
                ProgressView()
            } else if kind == "songs" {
                List {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, song in
                        SongRow(song: song) {
                            Task { await env.audio.playQueue(songs: items, startIndex: idx, title: artistName) }
                        } onMenu: { env.songMenuRequest = song }
                    }
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                        ForEach(albums, id: \.id) { album in
                            NavigationLink(value: AppRoute.album(album.id)) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ArtworkImage(url: album.thumbnailURL, size: 160, cornerRadius: 14)
                                    Text(album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle(artistName)
        .task {
            if let (_, page) = try? await env.innerTube.artist(browseId: artistID) {
                let secs = YTRendererParser.parseSections(page)
                items = secs.flatMap(\.songs)
                albums = secs.flatMap(\.albums)
                isLoading = false
            }
        }
    }
}

// MARK: - Local playlist

public struct LocalPlaylistDetailView: View {
    public var playlistID: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var isEditing = false
    @State private var selection: Set<String> = []
    @State private var showRename = false
    @State private var newName = ""
    @State private var sortDesc = false
    @State private var songsState: [MediaSong] = []

    public init(playlistID: String) { self.playlistID = playlistID }

    private var playlist: DBPlaylist? { env.library.playlist(id: playlistID) }
    private var songs: [MediaSong] { songsState }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if let pl = playlist {
                    ImmersiveHeader(artworkURL: songs.first?.thumbnailURL, title: pl.title,
                                    subtitle: "\(songs.count) songs")
                    PlaybackActionRow(songs: songs, title: pl.title) {
                        env.downloads.enqueueAll(songs)
                    }
                    .padding(.top, 8)
                    headerControls(pl)
                    if songs.isEmpty {
                        EmptyStateView(icon: "list.bullet.rectangle", title: "No songs yet",
                                       message: "Add songs from any song menu (⋯ → Add to playlist).")
                    } else {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                            HStack(spacing: 8) {
                                if isEditing {
                                    Button { toggleSel(song.id) } label: {
                                        Image(systemName: selection.contains(song.id) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selection.contains(song.id) ? env.themeState.accent : .secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                                    if isEditing { toggleSel(song.id) }
                                    else { Task { await env.audio.playQueue(songs: songs, startIndex: idx, title: pl.title) } }
                                } onMenu: { env.songMenuRequest = song }
                            }
                            .padding(.horizontal, 16)
                        }
                        if isEditing && !selection.isEmpty {
                            selectionBar(pl)
                        }
                    }
                    // Suggestions (similar to last song)
                    if let last = songs.last {
                        suggestionsSection(seed: last)
                    }
                } else {
                    EmptyStateView(icon: "exclamationmark.triangle", title: "Playlist not found")
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle(playlist?.title ?? "Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button { showRename = true; newName = playlist?.title ?? "" } label: { Label("Rename", systemImage: "pencil") }
                    Button { toggleSort() } label: { Label(sortDesc ? "Sort ascending" : "Sort descending", systemImage: "arrow.up.arrow.down") }
                    Button { isEditing.toggle(); if !isEditing { selection = [] } } label: { Label(isEditing ? "Done selecting" : "Select songs", systemImage: "checkmark.circle") }
                    Button { // hide from library
                        if let pl = playlist { pl.hidden = true; env.library.save() }
                    } label: { Label("Hide from Library", systemImage: "eye.slash") }
                    Button(role: .destructive) { env.library.deletePlaylist(id: playlistID) } label: { Label("Delete playlist", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis") }
            }
        }
        .alert("Rename playlist", isPresented: $showRename) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let pl = playlist {
                    pl.title = newName.trimmingCharacters(in: .whitespaces).isEmpty ? pl.title : newName
                    pl.lastModifiedDate = Date()
                    env.library.save()
                }
            }
        }
        .onAppear { reload() }
    }

    @ViewBuilder
    private func headerControls(_ pl: DBPlaylist) -> some View {
        HStack(spacing: 10) {
            Menu {
                Button("Shuffle") { Task { await env.audio.playQueue(songs: songs.shuffled(), title: pl.title) } }
                Button("Select") { isEditing = true }
            } label: { Image(systemName: "ellipsis.circle").font(.title3) }
            Spacer()
            Text(pl.tags.isEmpty ? "" : pl.tags.joined(separator: ", "))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func selectionBar(_ pl: DBPlaylist) -> some View {
        HStack(spacing: 16) {
            Button("All") { selection = Set(songs.map(\.id)) }
            Button("Download") {
                env.downloads.enqueueAll(songs.filter { selection.contains($0.id) })
            }
            Button(role: .destructive) {
                let remaining = songs.filter { !selection.contains($0.id) }
                env.library.setPlaylistSongs(playlistID: pl.id, songs: remaining)
                selection = []
                reload()
            } label: { Text("Delete") }
            Spacer()
            Text("\(selection.count)").foregroundStyle(.secondary)
        }
        .font(.system(size: 14, weight: .medium))
        .padding()
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func suggestionsSection(seed: MediaSong) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader("Suggestions")
            Text("Start radio from “\(seed.title)” to build a mix.")
                .font(.subheadline).foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            Button {
                Task {
                    if let page = try? await env.innerTube.radio(videoId: seed.id), !page.songs.isEmpty {
                        await env.audio.playQueue(songs: page.songs, title: "Radio · \(seed.title)", isRadio: true)
                    }
                }
            } label: {
                Label("Play radio", systemImage: "radio")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(env.themeState.accent, in: Capsule()).foregroundStyle(.white)
            }
            .padding(.horizontal, 16)
        }
    }

    private func reload() { songsState = env.library.playlistSongs(playlistID: playlistID) }
    private func toggleSel(_ id: String) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }
    private func toggleSort() {
        sortDesc.toggle()
        songsState = sortDesc ? songs.reversed() : songs.reversed()
    }
}

// MARK: - Online playlist

public struct OnlinePlaylistDetailView: View {
    public var browseID: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var playlist: MediaPlaylist?
    @State private var songs: [MediaSong] = []
    @State private var continuation: String?
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var bookmarked = false

    public init(browseID: String) { self.browseID = browseID }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                } else if let playlist {
                    ImmersiveHeader(artworkURL: playlist.thumbnailURL, title: playlist.title,
                                    subtitle: playlist.author.map { "\($0) • \(songs.count) songs" } ?? "\(songs.count) songs")
                    HStack(spacing: 10) {
                        PlaybackActionRow(songs: songs, title: playlist.title) {
                            env.downloads.enqueueAll(songs)
                        }
                        Button { bookmarked.toggle() } label: {
                            Image(systemName: bookmarked ? "bookmark.fill" : "bookmark")
                                .frame(width: 42, height: 42)
                                .background(Color.secondary.opacity(0.12), in: Circle())
                                .foregroundStyle(bookmarked ? env.themeState.accent : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                        SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                            Task { await env.audio.playQueue(songs: songs, startIndex: idx, title: playlist.title) }
                        } onMenu: { env.songMenuRequest = song }
                        .padding(.horizontal, 16)
                    }
                    if continuation != nil {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            Text("Load more").font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity).padding(.vertical, 12)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                        .padding(.horizontal, 16).padding(.top, 8)
                    }
                } else {
                    EmptyStateView(icon: "list.bullet.rectangle", title: "Playlist unavailable", message: loadError,
                                   retryTitle: "Retry") { Task { await load() } }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle(playlist?.title ?? "Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        do {
            let res = try await env.innerTube.playlist(browseId: browseID)
            await MainActor.run {
                playlist = res.playlist
                songs = res.songs
                continuation = res.continuation
                isLoading = false
            }
        } catch {
            await MainActor.run { loadError = error.localizedDescription; isLoading = false }
        }
    }
    private func loadMore() async {
        guard let cont = continuation else { return }
        if let res = try? await env.innerTube.playlist(browseId: browseID, continuation: cont) {
            await MainActor.run {
                songs.append(contentsOf: res.songs)
                continuation = res.continuation
            }
        }
    }
}

// MARK: - Spotify playlist / liked

public struct SpotifyPlaylistDetailView: View {
    public var playlistID: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var songs: [MediaSong] = []
    @State private var resolved: [MediaSong] = []
    @State private var isLoading = true
    @State private var isResolving = false

    public init(playlistID: String) { self.playlistID = playlistID }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ImmersiveHeader(artworkURL: songs.first?.thumbnailURL, title: "Spotify playlist",
                                subtitle: "\(songs.count) tracks", badge: "SPOTIFY")
                PlaybackActionRow(songs: resolved.isEmpty ? songs : resolved, title: "Spotify playlist") {
                    env.downloads.enqueueAll(resolved.isEmpty ? songs : resolved)
                }
                .padding(.top, 8)
                if isResolving {
                    HStack { ProgressView(); Text("Resolving to YouTube Music…").font(.subheadline) }
                        .padding(.horizontal, 16)
                }
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                        SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                            Task { await playFrom(idx: idx) }
                        } onMenu: { env.songMenuRequest = song }
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("Spotify playlist")
        .task { await load() }
    }

    private func load() async {
        songs = (try? await env.spotify.playlistSongs(id: playlistID)) ?? []
        isLoading = false
        isResolving = true
        resolved = (try? await env.spotify.resolvePlaylist(id: playlistID)) ?? songs
        isResolving = false
    }
    private func playFrom(idx: Int) async {
        let queue = resolved.isEmpty ? songs : resolved
        await env.audio.playQueue(songs: queue, startIndex: min(idx, max(0, queue.count - 1)), title: "Spotify playlist")
    }
}

public struct SpotifyLikedView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var songs: [MediaSong] = []
    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ImmersiveHeader(artworkURL: songs.first?.thumbnailURL, title: "Liked Songs (Spotify)",
                                subtitle: "\(songs.count) songs", badge: "SPOTIFY")
                PlaybackActionRow(songs: songs, title: "Spotify Liked")
                ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                    SongRow(song: song) {
                        Task { await env.audio.playQueue(songs: songs, startIndex: idx, title: "Spotify Liked") }
                    } onMenu: { env.songMenuRequest = song }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 120)
        }
        .task { songs = (try? await env.spotify.likedSongs()) ?? [] }
    }
}

// MARK: - Podcast (YouTube)

public struct PodcastDetailView: View {
    public var podcastID: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var episodes: [MediaSong] = []
    @State private var meta: PodcastMeta?
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var continuation: String?
    @State private var subscribed = false

    public init(podcastID: String) { self.podcastID = podcastID }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ImmersiveHeader(artworkURL: meta?.artworkURL, title: meta?.title ?? "Podcast",
                                subtitle: meta?.publisher, badge: "PODCAST", size: 170)
                HStack(spacing: 10) {
                    PlaybackActionRow(songs: episodes, title: meta?.title ?? "Podcast")
                    Button { toggleSubscribe() } label: {
                        Image(systemName: subscribed ? "bell.fill" : "bell")
                            .frame(width: 42, height: 42)
                            .background(Color.secondary.opacity(0.12), in: Circle())
                            .foregroundStyle(subscribed ? env.themeState.accent : .primary)
                    }
                    .buttonStyle(.plain)
                }
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else if episodes.isEmpty {
                    EmptyStateView(icon: "podcast", title: "No episodes", message: loadError,
                                   retryTitle: "Retry") { Task { await load() } }
                } else {
                    ForEach(Array(episodes.enumerated()), id: \.element.id) { idx, ep in
                       _episodeRow(ep, index: idx)
                    }
                    if continuation != nil {
                        Button("Load more") { Task { await loadMore() } }
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle(meta?.title ?? "Podcast")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder
    private func _episodeRow(_ ep: MediaSong, index: Int) -> some View {
        HStack(spacing: 12) {
            ArtworkImage(url: ep.thumbnailURL, size: 60, cornerRadius: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(ep.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
                HStack(spacing: 6) {
                    if let d = ep.durationSec { Text(formatClock(Double(d))) }
                    if let resume = ep.podcastResumeSec, resume > 5 { Text("· Resume \(formatClock(resume))") }
                }
                .font(.caption).foregroundStyle(.secondary)
                if let d = ep.durationSec, let resume = ep.podcastResumeSec, resume > 5, d > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.25))
                            Capsule().fill(env.themeState.accent)
                                .frame(width: geo.size.width * CGFloat(min(1, resume / Double(d))))
                        }
                    }
                    .frame(height: 3)
                }
            }
            Spacer()
            Button { Task { await env.audio.playQueue(songs: episodes, startIndex: index, title: meta?.title ?? "Podcast") } } label: {
                Image(systemName: env.audio.currentSong?.id == ep.id && env.audio.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 42, height: 42)
                    .background(env.themeState.accent.opacity(0.18), in: Circle())
                    .foregroundStyle(env.themeState.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { Task { await env.audio.playQueue(songs: episodes, startIndex: index, title: meta?.title ?? "Podcast") } }
    }

    private func toggleSubscribe() {
        subscribed.toggle()
        if subscribed, let meta {
            env.library.upsertPodcast(meta)
        }
    }

    private func load() async {
        isLoading = true
        do {
            let obj = try await env.innerTube.browse(browseId: podcastID)
            let secs = YTRendererParser.parseSections(obj)
            episodes = secs.flatMap(\.songs)
            continuation = YTRendererParser.continuationToken(obj)
            var title = "Podcast"; var publisher: String?; var art: URL?
            YTJSONWalk.visit(obj) { _, node in
                if let h = node["musicResponsiveHeaderRenderer"] as? [String: Any] {
                    let t = YTRendererParser.runsText(h["title"] as? [String: Any])
                    if let t, !t.isEmpty { title = t }
                    art = YTRendererParser.bestThumbnail(h["thumbnail"] as? [String: Any])
                    if let sub = h["subtitle"] as? [String: Any] { publisher = YTRendererParser.runsText(sub) }
                }
            }
            await MainActor.run {
                meta = PodcastMeta(id: podcastID, title: title, publisher: publisher, artworkURL: art)
                isLoading = false
            }
        } catch {
            await MainActor.run { loadError = error.localizedDescription; isLoading = false }
        }
    }
    private func loadMore() async {
        guard let cont = continuation else { return }
        if let obj = try? await env.innerTube.browse(browseId: podcastID, continuation: cont) {
            let secs = YTRendererParser.parseSections(obj)
            await MainActor.run {
                episodes.append(contentsOf: secs.flatMap(\.songs))
                continuation = YTRendererParser.continuationToken(obj)
            }
        }
    }
}

// MARK: - Browse / Mood & Genres / Charts / New releases

public struct BrowseGridView: View {
    public var browseID: String
    public var titleText: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var sections: [BrowseSection] = []
    @State private var isLoading = true
    @State private var loadError: String?

    public init(browseID: String, title: String) { self.browseID = browseID; self.titleText = title }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                } else if sections.isEmpty {
                    EmptyStateView(icon: "square.grid.2x2", title: "Nothing here", message: loadError,
                                   retryTitle: "Retry") { Task { await load() } }
                } else {
                    ForEach(sections, id: \.id) { section in
                        if !section.songs.isEmpty {
                            if let t = section.title { SectionHeader(t) }
                            ForEach(Array(section.songs.enumerated()), id: \.element.id) { idx, song in
                                SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                                    Task { await env.audio.playQueue(songs: section.songs, startIndex: idx, title: section.title) }
                                } onMenu: { env.songMenuRequest = song }
                                .padding(.horizontal, 16)
                            }
                        }
                        if !section.albums.isEmpty {
                            if let t = section.title { SectionHeader(t) }
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                                ForEach(section.albums, id: \.id) { album in
                                    NavigationLink(value: AppRoute.album(album.id)) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ArtworkImage(url: album.thumbnailURL, size: 160, cornerRadius: 14)
                                            Text(album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        if !section.playlists.isEmpty {
                            if let t = section.title { SectionHeader(t) }
                            ForEach(section.playlists, id: \.id) { pl in
                                NavigationLink(value: AppRoute.onlinePlaylist(pl.id)) {
                                    HStack(spacing: 12) {
                                        ArtworkImage(url: pl.thumbnailURL, size: 52, cornerRadius: 10)
                                        Text(pl.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 16)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle(titleText)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        isLoading = true
        do {
            let obj = try await env.innerTube.browse(browseId: browseID)
            await MainActor.run { sections = YTRendererParser.parseSections(obj); isLoading = false }
        } catch {
            await MainActor.run { loadError = error.localizedDescription; isLoading = false }
        }
    }
}

public struct YouTubeBrowseView: View {
    public var browseID: String
    public var titleText: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var sections: [BrowseSection] = []
    @State private var tab = 0
    @State private var isLoading = true

    public init(browseID: String, title: String) { self.browseID = browseID; self.titleText = title }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("All").tag(0)
                Text("Songs").tag(1)
                Text("Playlists").tag(2)
                Text("Albums").tag(3)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if isLoading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                    } else {
                        ForEach(sections, id: \.id) { section in
                            if tab == 0 || tab == 1 {
                                ForEach(Array(section.songs.enumerated()), id: \.element.id) { idx, song in
                                    SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                                        Task { await env.audio.playQueue(songs: section.songs, startIndex: idx, title: section.title ?? titleText) }
                                    } onMenu: { env.songMenuRequest = song }
                                    .padding(.horizontal, 16)
                                }
                            }
                            if tab == 0 || tab == 3 {
                                ForEach(section.albums, id: \.id) { album in
                                    NavigationLink(value: AppRoute.album(album.id)) {
                                        HStack(spacing: 12) {
                                            ArtworkImage(url: album.thumbnailURL, size: 54, cornerRadius: 10)
                                            VStack(alignment: .leading) {
                                                Text(album.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                                Text(album.artists.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 16)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            if tab == 0 || tab == 2 {
                                ForEach(section.playlists, id: \.id) { pl in
                                    NavigationLink(value: AppRoute.onlinePlaylist(pl.id)) {
                                        HStack(spacing: 12) {
                                            ArtworkImage(url: pl.thumbnailURL, size: 54, cornerRadius: 10)
                                            Text(pl.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                                            Spacer()
                                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 16)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 120)
            }
        }
        .navigationTitle(titleText)
        .task {
            if let obj = try? await env.innerTube.browse(browseId: browseID) {
                sections = YTRendererParser.parseSections(obj)
            }
            isLoading = false
        }
    }
}

public struct MoodAndGenresView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var sections: [BrowseSection] = []
    @State private var isLoading = true

    public var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(Array(sections.flatMap(\.songs).prefix(18).enumerated()), id: \.element.id) { idx, song in
                    NavigationLink(value: AppRoute.youTubeBrowse(id: song.id, title: song.title)) {
                        ZStack(alignment: .bottomLeading) {
                            ArtworkImage(url: song.thumbnailURL, size: 170, cornerRadius: 16)
                            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                            Text(song.title).font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                                .padding(12).lineLimit(2)
                            _ = idx
                        }
                        .frame(height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            if isLoading { ProgressView().padding() }
        }
        .navigationTitle("Mood & Genres")
        .task {
            sections = (try? await env.innerTube.moodAndGenres()) ?? []
            isLoading = false
        }
    }
}

public struct ChartsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var sections: [BrowseSection] = []
    @State private var isLoading = true

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ImmersiveHeader(artworkURL: sections.first?.songs.first?.thumbnailURL, title: "Charts", badge: "TRENDING", size: 150)
                if isLoading { ProgressView().frame(maxWidth: .infinity).padding() }
                ForEach(sections, id: \.id) { section in
                    if let t = section.title { SectionHeader(t) }
                    ForEach(Array(section.songs.enumerated()), id: \.element.id) { idx, song in
                        HStack(spacing: 12) {
                            Text("\(idx + 1)").font(.system(size: 17, weight: .bold, design: .rounded))
                                .frame(width: 30).foregroundStyle(env.themeState.accent)
                            SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                                Task { await env.audio.playQueue(songs: section.songs, startIndex: idx, title: section.title ?? "Charts") }
                            } onMenu: { env.songMenuRequest = song }
                        }
                        .padding(.horizontal, 16)
                    }
                    // Wide video cards
                    ForEach(section.songs.filter { $0.isVideo }.prefix(4), id: \.id) { song in
                        HStack(spacing: 12) {
                            ArtworkImage(url: song.thumbnailURL, size: 120, cornerRadius: 12)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                                Text(song.artistNamesJoined).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .onTapGesture { Task { await env.audio.playQueue(songs: [song], title: "Charts") } }
                    }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("Charts")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            sections = (try? await env.innerTube.charts()) ?? []
            isLoading = false
        }
    }
}

public struct NewReleasesView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var sections: [BrowseSection] = []
    @State private var tab = 0
    @State private var isLoading = true

    public var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("All").tag(0)
                Text("Albums").tag(1)
                Text("Singles").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if isLoading { ProgressView().frame(maxWidth: .infinity).padding(.top, 60) }
                    let albums = sections.flatMap(\.albums)
                    if tab == 0 || tab == 1 {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                            ForEach(albums, id: \.id) { album in
                                NavigationLink(value: AppRoute.album(album.id)) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ArtworkImage(url: album.thumbnailURL, size: 160, cornerRadius: 14)
                                        Text(album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                        Text(album.artists.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    if tab == 0 || tab == 2 {
                        ForEach(sections, id: \.id) { sec in
                            ForEach(Array(sec.songs.enumerated()), id: \.element.id) { idx, song in
                                SongRow(song: song) {
                                    Task { await env.audio.playQueue(songs: sec.songs, startIndex: idx, title: "New releases") }
                                } onMenu: { env.songMenuRequest = song }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                    Text("\(albums.count) albums").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16)
                }
                .padding(.bottom, 120)
            }
        }
        .navigationTitle("New Releases")
        .task {
            sections = (try? await env.innerTube.newReleases()) ?? []
            isLoading = false
        }
        .refreshable {
            sections = (try? await env.innerTube.newReleases()) ?? sections
        }
    }
}

// MARK: - Auto / Top / Cache / Downloads / Local songs

public struct AutoPlaylistView: View {
    public var kind: String
    @EnvironmentObject private var env: AppEnvironment
    private var songs: [MediaSong] {
        if kind == "liked" {
            return env.library.likedSongs().map { $0.toMediaSong() }
        }
        return env.library.downloadedSongs().map { $0.toMediaSong() }
    }
    private var title: String { kind == "liked" ? "Liked Songs" : "Downloaded" }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ImmersiveHeader(artworkURL: songs.first?.thumbnailURL, title: title,
                                subtitle: "\(songs.count) songs", badge: kind == "liked" ? "LIKED" : "DOWNLOADED")
                PlaybackActionRow(songs: songs, title: title) { env.downloads.enqueueAll(songs) }
                if songs.isEmpty {
                    EmptyStateView(icon: "heart", title: kind == "liked" ? "No liked songs yet" : "Nothing downloaded",
                                   message: kind == "liked" ? "Tap ❤️ on any song to like it." : "Download songs for offline listening.")
                } else {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                        SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                            Task { await env.audio.playQueue(songs: songs, startIndex: idx, title: title) }
                        } onMenu: { env.songMenuRequest = song }
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

public struct TopPlaylistView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var period = "ALL"
    private var songs: [(MediaSong, Int)] {
        env.library.mostPlayedSongs(limit: 50).map { ($0.toMediaSong(), $0.playCount) }
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ImmersiveHeader(artworkURL: songs.first?.0.thumbnailURL, title: "My Top \(songs.count)",
                                subtitle: "Your most played", badge: "TOP")
                Picker("", selection: $period) {
                    Text("All time").tag("ALL")
                    Text("Day").tag("DAY"); Text("Week").tag("WEEK"); Text("Month").tag("MONTH"); Text("Year").tag("YEAR")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                PlaybackActionRow(songs: songs.map(\.0), title: "My Top")
                ForEach(Array(songs.enumerated()), id: \.offset) { idx, pair in
                    HStack(spacing: 12) {
                        Text("\(idx + 1)").font(.system(size: 16, weight: .bold)).frame(width: 28)
                            .foregroundStyle(env.themeState.accent)
                        SongRow(song: pair.0, isCurrent: env.audio.currentSong?.id == pair.0.id, isPlaying: env.audio.isPlaying) {
                            Task { await env.audio.playQueue(songs: songs.map(\.0), startIndex: idx, title: "My Top") }
                        } onMenu: { env.songMenuRequest = pair.0 }
                        Text("\(pair.1)").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                }
                if songs.isEmpty {
                    EmptyStateView(icon: "crown", title: "No plays yet", message: "Your top songs will appear after you listen.")
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("My Top")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: period) { _, _ in /* period filtering is event-based; stats() honours it in Stats screen */ }
    }
}

public struct CachePlaylistView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var streamed: [MediaSong] = []

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ImmersiveHeader(artworkURL: streamed.first?.thumbnailURL, title: "Cached",
                                subtitle: "\(streamed.count) streamed songs", badge: "CACHE", size: 150)
                PlaybackActionRow(songs: streamed, title: "Cached")
                if streamed.isEmpty {
                    EmptyStateView(icon: "bolt", title: "Nothing cached yet",
                                   message: "Songs you stream are cached here for instant replay.")
                } else {
                    ForEach(Array(streamed.enumerated()), id: \.element.id) { idx, song in
                        SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                            Task { await env.audio.playQueue(songs: streamed, startIndex: idx, title: "Cached") }
                        } onMenu: { env.songMenuRequest = song }
                        .padding(.horizontal, 16)
                        .contextMenu {
                            Button("Remove from cache", role: .destructive) {
                                streamed.removeAll { $0.id == song.id }
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("Cached")
        .task {
            // Cached = songs with play history but not downloaded (streaming cache proxy on iOS)
            streamed = env.library.allSongs().filter { $0.playCount > 0 && $0.downloadedFileName == nil }.map { $0.toMediaSong() }
        }
    }
}

public struct DownloadsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var showClearConfirm = false

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                let songs = env.library.downloadedSongs().map { $0.toMediaSong() }
                ImmersiveHeader(artworkURL: songs.first?.thumbnailURL, title: "Downloads",
                                subtitle: "\(songs.count) songs · \(formatBytes(env.downloads.totalDownloadSizeBytes()))", badge: "OFFLINE", size: 150)
                PlaybackActionRow(songs: songs, title: "Downloads")
                HStack {
                    Spacer()
                    Button(role: .destructive) { showClearConfirm = true } label: { Text("Clear all downloads").font(.system(size: 14)) }
                        .disabled(songs.isEmpty)
                }
                .padding(.horizontal, 16)
                if songs.isEmpty {
                    EmptyStateView(icon: "arrow.down.circle", title: "No downloads yet",
                                   message: "Download songs from any song menu (⋯ → Download).")
                } else {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                        SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                            Task { await env.audio.playQueue(songs: songs, startIndex: idx, title: "Downloads") }
                        } onMenu: { env.songMenuRequest = song }
                        .padding(.horizontal, 16)
                    }
                }
                // Downloaded albums/playlists summary
                let albums = env.library.allAlbums().filter { album in
                    env.library.allSongs().contains { $0.albumID == album.id && $0.downloadedFileName != nil }
                }
                if !albums.isEmpty {
                    SectionHeader("Downloaded albums")
                    ForEach(albums, id: \.id) { album in
                        NavigationLink(value: AppRoute.album(album.id)) {
                            HStack(spacing: 12) {
                                ArtworkImage(url: album.thumbnailURLString.flatMap(URL.init(string:)), size: 52, cornerRadius: 10)
                                Text(album.title).font(.system(size: 15, weight: .medium))
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 16)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("Downloads")
        .confirmationDialog("Delete all downloaded songs?", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { env.downloads.clearAllDownloads() }
            Button("Cancel", role: .cancel) {}
        }
        .refreshable { }
    }
}

public func formatBytes(_ v: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    return f.string(fromByteCount: v)
}

public struct LocalSongsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var query = ""
    @State private var sortDesc = false
    @State private var showImporter = false

    private var songs: [MediaSong] {
        var list = env.library.localSongsInLibrary().map { $0.toMediaSong() }
        if !query.isEmpty {
            let q = query.lowercased()
            list = list.filter { $0.title.lowercased().contains(q) || $0.artistNamesJoined.lowercased().contains(q) }
        }
        return sortDesc ? Array(list.reversed()) : list
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search local songs", text: $query)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Color.secondary.opacity(0.12), in: Capsule())
                Menu {
                    Button(sortDesc ? "Sort A–Z" : "Sort Z–A") { sortDesc.toggle() }
                    Button("Rescan") { Task { await env.localMedia.rescan() } }
                    Button("Import files…") { showImporter = true }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 38, height: 38)
                        .background(Color.secondary.opacity(0.12), in: Circle())
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)

            if env.localMedia.isScanning {
                HStack { ProgressView(); Text("Scanning…").font(.subheadline) }.padding()
            }
            if let err = env.localMedia.scanError {
                Text(err).font(.caption).foregroundStyle(.red).padding(.horizontal, 16)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if songs.isEmpty {
                        EmptyStateView(icon: "folder", title: "No local songs",
                                       message: "Import audio files from Files to listen offline. Supported: MP3, FLAC, M4A, WAV, OGG and more.")
                        Button("Import files") { showImporter = true }
                            .buttonStyle(.borderedProminent).tint(env.themeState.accent)
                    } else {
                        HStack {
                            Text("History").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Button("Shuffle") {
                                Task { await env.audio.playQueue(songs: songs.shuffled(), title: "Local songs") }
                            }
                            .font(.system(size: 14, weight: .semibold))
                        }
                        .padding(.horizontal, 16)
                        ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                            SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                                Task { await env.audio.playQueue(songs: songs, startIndex: idx, title: "Local songs") }
                            } onMenu: { env.songMenuRequest = song }
                            .padding(.horizontal, 16)
                        }
                    }
                }
                .padding(.bottom, 120)
            }
        }
        .navigationTitle("Local songs")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav, .flac]) { result in
            if case .success(let urls) = result {
                Task { await env.localMedia.importFiles(at: urls) }
            }
        }
        .refreshable { await env.localMedia.rescan() }
    }
}

// MARK: - History / Account

public struct HistoryView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var source = 0 // 0 local 1 remote
    @State private var query = ""
    @State private var remoteSections: [BrowseSection] = []
    @State private var isLoadingRemote = false

    public var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $source) {
                Text("On this device").tag(0)
                Text("YouTube Music").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)
            if source == 0 {
                localHistory
            } else {
                remoteHistory
            }
        }
        .navigationTitle("History")
        .toolbar {
            if source == 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Clear history", role: .destructive) { env.library.clearHistory() }
                    } label: { Image(systemName: "ellipsis") }
                }
            }
        }
        .task(id: source) {
            if source == 1, remoteSections.isEmpty {
                isLoadingRemote = true
                remoteSections = (try? await env.innerTube.watchHistory()) ?? []
                isLoadingRemote = false
            }
        }
    }

    private var grouped: [(String, [(MediaSong, Date)])] {
        let events = env.library.historyEvents(limit: 500).filter {
            query.isEmpty || $0.song.title.lowercased().contains(query.lowercased())
        }
        let cal = Calendar.current
        let now = Date()
        func bucket(_ d: Date) -> String {
            if cal.isDateInToday(d) { return "Today" }
            if cal.isDateInYesterday(d) { return "Yesterday" }
            if let days = cal.dateComponents([.day], from: d, to: now).day, days < 7 { return "This week" }
            if let days = cal.dateComponents([.day], from: d, to: now).day, days < 14 { return "Last week" }
            if cal.isDate(d, equalTo: now, toGranularity: .year) { return "Earlier this year" }
            return "Older"
        }
        var order: [String] = []
        var map: [String: [(MediaSong, Date)]] = [:]
        for e in events {
            let b = bucket(e.date)
            if map[b] == nil { order.append(b) }
            map[b, default: []].append(e)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    @ViewBuilder
    private var localHistory: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search history", text: $query)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            .padding(.horizontal, 16).padding(.vertical, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    let groups = grouped
                    if groups.isEmpty {
                        EmptyStateView(icon: "clock", title: "No history yet",
                                       message: env.settings.pauseListeningHistory ? "Listening history is paused in Settings → Privacy." : "Songs you play will appear here.")
                    }
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                        let (title, events) = group
                        HStack {
                            Text(title).font(.system(size: 16, weight: .bold))
                            Spacer()
                            Button("Shuffle") {
                                Task { await env.audio.playQueue(songs: events.map(\.song).shuffled(), title: title) }
                            }
                            .font(.system(size: 13, weight: .semibold))
                        }
                        .padding(.horizontal, 16)
                        ForEach(Array(events.enumerated()), id: \.offset) { _, event in
                            let idx = grouped.flatMap(\.1).firstIndex(where: { $0.song.id == event.song.id }) ?? 0
                            _ = idx
                            SongRow(song: event.song, isCurrent: env.audio.currentSong?.id == event.song.id, isPlaying: env.audio.isPlaying) {
                                let all = historyEventsAll()
                                Task { await env.audio.playQueue(songs: all, startIndex: all.firstIndex(where: { $0.id == event.song.id }) ?? 0, title: "History") }
                            } onMenu: { env.songMenuRequest = event.song }
                            .padding(.horizontal, 16)
                            .contextMenu {
                                ShareLink("Share", item: "\(event.song.title) — \(event.song.artistNamesJoined)")
                            }
                        }
                    }
                }
                .padding(.bottom, 120)
            }
        }
    }

    private func historyEventsAll() -> [MediaSong] {
        env.library.historyEvents(limit: 500).map(\.song)
    }

    @ViewBuilder
    private var remoteHistory: some View {
        if isLoadingRemote {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if remoteSections.isEmpty {
            EmptyStateView(icon: "wifi.exclamationmark", title: "Couldn't load YouTube history",
                           message: env.settings.isLoggedIn ? "Check your connection and try again." : "Sign in to see your YouTube Music history.",
                           retryTitle: "Retry") {
                Task {
                    isLoadingRemote = true
                    remoteSections = (try? await env.innerTube.watchHistory()) ?? []
                    isLoadingRemote = false
                }
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(remoteSections, id: \.id) { section in
                        if let t = section.title { SectionHeader(t) }
                        ForEach(Array(section.songs.enumerated()), id: \.element.id) { idx, song in
                            SongRow(song: song) {
                                Task { await env.audio.playQueue(songs: section.songs, startIndex: idx, title: section.title) }
                            } onMenu: { env.songMenuRequest = song }
                            .padding(.horizontal, 16)
                        }
                    }
                }
                .padding(.bottom, 120)
            }
        }
    }
}

public struct HistoryDetailView: View {
    public var songID: String
    @EnvironmentObject private var env: AppEnvironment
    public var body: some View {
        Group {
            if let db = env.library.song(id: songID) {
                let song = db.toMediaSong()
                List {
                    Section {
                        SongRow(song: song) {
                            Task { await env.audio.playQueue(songs: [song], title: song.title) }
                        } onMenu: { env.songMenuRequest = song }
                    }
                    Section("Stats") {
                        LabeledContent("Plays", value: "\(db.playCount)")
                        if let lp = db.lastPlayedDate {
                            LabeledContent("Last played", value: lp.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let ld = db.likedDate {
                            LabeledContent("Liked", value: ld.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                }
            } else {
                EmptyStateView(icon: "exclamationmark.triangle", title: "Song not found")
            }
        }
        .navigationTitle("Song details")
    }
}

public struct AccountView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var sections: [BrowseSection] = []
    @State private var chip = 0
    @State private var isLoading = true

    public var body: some View {
        VStack(spacing: 0) {
            accountHeader
            Picker("", selection: $chip) {
                Text("Playlists").tag(0)
                Text("Albums").tag(1)
                Text("Artists").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16).padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if isLoading { ProgressView().frame(maxWidth: .infinity).padding(.top, 40) }
                    else if chip == 0 {
                        ForEach(sections.flatMap(\.playlists), id: \.id) { pl in
                            NavigationLink(value: AppRoute.onlinePlaylist(pl.id)) {
                                HStack(spacing: 12) {
                                    ArtworkImage(url: pl.thumbnailURL, size: 56, cornerRadius: 10)
                                    VStack(alignment: .leading) {
                                        Text(pl.title).font(.system(size: 16, weight: .medium)).lineLimit(1)
                                        if let a = pl.author { Text(a).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 16)
                            }
                            .buttonStyle(.plain)
                        }
                    } else if chip == 1 {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                            ForEach(sections.flatMap(\.albums), id: \.id) { album in
                                NavigationLink(value: AppRoute.album(album.id)) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ArtworkImage(url: album.thumbnailURL, size: 160, cornerRadius: 14)
                                        Text(album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 14) {
                            ForEach(sections.flatMap(\.artists), id: \.id) { artist in
                                NavigationLink(value: AppRoute.artist(artist.id, artist.name)) {
                                    VStack(spacing: 6) {
                                        ArtworkImage(url: artist.thumbnailURL, size: 100, cornerRadius: 50, isCircle: true)
                                        Text(artist.name).font(.caption).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    if !isLoading, sections.isEmpty {
                        EmptyStateView(icon: "person.crop.circle", title: env.settings.isLoggedIn ? "Nothing here" : "Not signed in",
                                       message: env.settings.isLoggedIn ? "Your YouTube Music library is empty." : "Sign in to sync your YouTube Music library.")
                    }
                }
                .padding(.bottom, 120)
            }
        }
        .navigationTitle("Account")
        .task {
            if env.settings.isLoggedIn {
                sections = (try? await env.innerTube.libraryPage()) ?? []
            }
            isLoading = false
        }
    }

    @ViewBuilder
    private var accountHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(env.themeState.accent.opacity(0.2))
                Text((env.settings.accountName.first.map(String.init) ?? "?"))
                    .font(.system(size: 26, weight: .bold)).foregroundStyle(env.themeState.accent)
            }
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(env.settings.accountName.isEmpty ? (env.settings.isLoggedIn ? "Signed in" : "Not signed in") : env.settings.accountName)
                    .font(.system(size: 18, weight: .bold))
                if !env.settings.accountEmail.isEmpty {
                    Text(env.settings.accountEmail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if env.settings.isLoggedIn {
                Button("Sign out", role: .destructive) {
                    env.settings.youtubeCookie = ""
                    env.settings.accountName = ""
                    env.settings.accountEmail = ""
                    env.settings.dataSyncID = ""
                }
                .buttonStyle(.bordered)
            } else {
                NavigationLink(value: AppRoute.login) {
                    Text("Sign in").font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(env.themeState.accent, in: Capsule()).foregroundStyle(.white)
                }
            }
        }
        .padding(16)
    }
}
