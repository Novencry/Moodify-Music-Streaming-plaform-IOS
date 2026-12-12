// Moodify iOS — Search (mirrors Android ui/screens/search/)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Tab landing: fake search field → shell overlay; Explore (mood & genres
// tiles) / Suggestions (songs/artists/albums shelves).
// Overlay: source toggle (online/local, persisted), recent searches,
// suggestions; submit → results with filter chips + sort.

import SwiftUI

public struct SearchTabView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var selectedSeg = 0
    @State private var genres: [BrowseSection] = []
    @State private var suggestions: [BrowseSection] = []
    @State private var isLoading = true
    @State private var loadError: String?

    public init() {}

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                searchField
                Picker("", selection: $selectedSeg) {
                    Text("Explore").tag(0)
                    Text("Suggestions").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if isLoading {
                    ForEach(0..<4, id: \.self) { _ in ShimmerRow() }
                } else if selectedSeg == 0 {
                    exploreContent
                } else {
                    suggestionsContent
                }
            }
            .padding(.top, 60)
            .padding(.bottom, 130)
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private var searchField: some View {
        Button {
            NotificationCenter.default.post(name: .moodifyOpenSearch, object: nil)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                Text("Search YouTube Music").foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var exploreContent: some View {
        if genres.isEmpty {
            EmptyStateView(icon: "music.note.list", title: "Nothing to explore", message: loadError,
                           retryTitle: "Retry") { Task { await load() } }
        } else {
            Text("Mood & Genres")
                .font(.system(size: 20, weight: .bold))
                .padding(.horizontal, 16)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(genreTiles, id: \.id) { tile in
                    NavigationLink(value: AppRoute.youTubeBrowse(id: tile.id, title: tile.title)) {
                        ZStack(alignment: .bottomLeading) {
                            LinearGradient(colors: [tile.color, tile.color.opacity(0.65)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            if let url = tile.artwork {
                                AsyncImage(url: url) { img in img.resizable().scaledToFill().opacity(0.45) } placeholder: { Color.clear }
                                    .frame(height: 86).clipped()
                            }
                            Text(tile.title)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 86)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private struct GenreTile: Identifiable {
        var id: String { title + browseId }
        var title: String
        var browseId: String
        var color: Color
        var artwork: URL?
    }
    private var genreTiles: [GenreTile] {
        let palette: [Color] = [Color(hex: "#E91E63"), Color(hex: "#9C27B0"), Color(hex: "#3F51B5"), Color(hex: "#009688"),
                                Color(hex: "#FF9800"), Color(hex: "#F44336"), Color(hex: "#2196F3"), Color(hex: "#4CAF50")]
        var tiles: [GenreTile] = []
        for (i, sec) in genres.enumerated() {
            for pl in sec.playlists {
                tiles.append(GenreTile(title: pl.title, browseId: pl.id, color: palette[tiles.count % palette.count],
                                       artwork: pl.thumbnailURL))
            }
            for song in sec.songs.prefix(2) {
                tiles.append(GenreTile(title: song.title, browseId: song.id, color: palette[(i + tiles.count) % palette.count],
                                       artwork: song.thumbnailURL))
            }
        }
        // Fallback browse ids from generic sections
        if tiles.isEmpty {
            for sec in genres {
                if let bid = sec.browseId, let title = sec.title {
                    tiles.append(GenreTile(title: title, browseId: bid, color: palette[tiles.count % palette.count], artwork: nil))
                }
            }
        }
        return Array(tiles.prefix(24))
    }

    @ViewBuilder
    private var suggestionsContent: some View {
        if suggestions.isEmpty {
            EmptyStateView(icon: "sparkles", title: "No suggestions yet", message: loadError,
                           retryTitle: "Retry") { Task { await load() } }
        } else {
            ForEach(suggestions, id: \.id) { section in
                VStack(alignment: .leading, spacing: 6) {
                    if let t = section.title {
                        SectionHeader(t)
                    }
                    if !section.songs.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(section.songs.prefix(8).enumerated()), id: \.element.id) { idx, song in
                                SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                                    Task { await env.audio.playQueue(songs: section.songs, startIndex: idx, title: section.title) }
                                } onMenu: { env.songMenuRequest = song }
                                .padding(.horizontal, 16)
                            }
                        }
                    }
                    if !section.artists.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 16) {
                                ForEach(section.artists.prefix(10), id: \.id) { artist in
                                    NavigationLink(value: AppRoute.artist(artist.id, artist.name)) {
                                        VStack(spacing: 6) {
                                            ArtworkImage(url: artist.thumbnailURL, size: 84, cornerRadius: 42, isCircle: true)
                                            Text(artist.name).font(.caption).lineLimit(1)
                                        }
                                        .frame(width: 84)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    if !section.albums.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(section.albums.prefix(10), id: \.id) { album in
                                    NavigationLink(value: AppRoute.album(album.id)) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ArtworkImage(url: album.thumbnailURL, size: 130, cornerRadius: 14)
                                            Text(album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                        }
                                        .frame(width: 130)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
        }
    }

    private func load() async {
        do {
            async let g = env.innerTube.moodAndGenres()
            async let h = env.innerTube.home()
            let (genreSecs, homeSecs) = try await (g, h)
            await MainActor.run {
                genres = genreSecs
                suggestions = Array(homeSecs.prefix(3))
                isLoading = false
                loadError = nil
            }
        } catch {
            await MainActor.run { loadError = error.localizedDescription; isLoading = false }
        }
    }
}

// MARK: - Shell search overlay

public struct SearchOverlayView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var suggestions: [String] = []
    @State private var history: [String] = []
    @State private var localResults: [MediaSong] = []
    @State private var isLoading = false
    @State private var showClearConfirm = false
    @State private var debounceTask: Task<Void, Never>?

    public init() {}

    private var source: Binding<SearchSourcePref> {
        Binding(get: { env.settings.searchSource }, set: { env.settings.searchSource = $0 })
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button { dismiss() } label: { Image(systemName: "arrow.left").font(.system(size: 17, weight: .semibold)) }
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(source.wrappedValue == .online ? "Search YouTube Music" : "Search library", text: $query)
                            .focused($focused)
                            .submitLabel(.search)
                            .onSubmit { submit() }
                            .onChange(of: query) { _, v in onQueryChange(v) }
                        if !query.isEmpty {
                            Button { query = ""; suggestions = [] } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                    Menu {
                        Button { source.wrappedValue = .online } label: { Label("YouTube Music", systemImage: "globe") }
                        Button { source.wrappedValue = .local } label: { Label("Your library", systemImage: "music.note.list") }
                    } label: {
                        Image(systemName: source.wrappedValue == .online ? "globe" : "music.note.list")
                            .font(.system(size: 17))
                            .frame(width: 40, height: 40)
                            .background(Color.secondary.opacity(0.12), in: Circle())
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)

                if query.isEmpty {
                    recentList
                } else if source.wrappedValue == .local {
                    localList
                } else {
                    suggestionsList
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cancel") { dismiss() } } }
        }
        .onAppear {
            focused = true
            history = env.library.searchHistory()
        }
    }

    @ViewBuilder
    private var recentList: some View {
        if history.isEmpty {
            EmptyStateView(icon: "clock", title: "Recent searches will appear here")
        } else {
            HStack {
                Text("Recent").font(.headline)
                Spacer()
                Button("Clear all") { showClearConfirm = true }
                    .font(.system(size: 14)).foregroundStyle(env.themeState.accent)
            }
            .padding(.horizontal, 16).padding(.top, 6)
            List {
                ForEach(history, id: \.self) { q in
                    Button { query = q; submit() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock").foregroundStyle(.secondary)
                            Text(q)
                            Spacer()
                            Button { env.library.deleteSearchHistory(q); history = env.library.searchHistory() } label: {
                                Image(systemName: "xmark").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
            .confirmationDialog("Clear recent searches?", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("Clear all", role: .destructive) {
                    env.library.clearSearchHistory(); history = []
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    @ViewBuilder
    private var localList: some View {
        if localResults.isEmpty {
            EmptyStateView(icon: "magnifyingglass", title: "No local matches",
                           message: "Nothing in your library matches “\(query)”.")
        } else {
            List {
                ForEach(localResults, id: \.id) { song in
                    SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                        Task { await env.audio.playQueue(songs: localResults, startIndex: localResults.firstIndex(of: song) ?? 0, title: "Library search") }
                        dismiss()
                    } onMenu: { env.songMenuRequest = song }
                }
            }
            .listStyle(.plain)
        }
    }

    @ViewBuilder
    private var suggestionsList: some View {
        if isLoading {
            VStack { ProgressView().padding(); Spacer() }
        } else if suggestions.isEmpty {
            EmptyStateView(icon: "magnifyingglass", title: "Start typing to search",
                           message: "Press search to see full results for “\(query)”.")
        } else {
            List {
                ForEach(suggestions, id: \.self) { s in
                    Button { query = s; submit() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            Text(s)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.plain)
        }
    }

    private func onQueryChange(_ v: String) {
        debounceTask?.cancel()
        guard source.wrappedValue == .online else { localSearch(v); return }
        debounceTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            isLoading = true
            let sugg = (try? await env.innerTube.searchSuggestions(query: v)) ?? []
            await MainActor.run { suggestions = sugg; isLoading = false }
        }
    }

    private func localSearch(_ q: String) {
        let needle = q.lowercased()
        localResults = env.library.allSongs().filter {
            $0.title.lowercased().contains(needle) || $0.artistNames.joined(separator: ", ").lowercased().contains(needle)
        }.map { $0.toMediaSong() }
    }

    private func submit() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        if !env.settings.pauseSearchHistory {
            env.library.recordSearch(q)
        }
        // Hand off to the results screen via route notification + dismiss overlay.
        NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.onlineSearch(q))
        dismiss()
    }
}

// MARK: - Online search results

public struct OnlineSearchResultView: View {
    public var query: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var filter: YTSearchFilter = .all
    @State private var result: SearchPageResult?
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var sortDescending = false
    @State private var isLoadingMore = false

    public init(query: String) { self.query = query }

    private var filterChips: [(YTSearchFilter, String, String)] {
        [(.all, "All", "magnifyingglass"), (.song, "Songs", "music.note"),
         (.video, "Videos", "play.rectangle"), (.album, "Albums", "square.stack"),
         (.artist, "Artists", "person"), (.podcast, "Podcasts", "podcast"),
         (.featuredPlaylist, "Featured", "star"), (.communityPlaylist, "Community", "person.2")]
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(filterChips.enumerated()), id: \.offset) { _, chip in
                        let (f, title, icon) = chip
                        Button {
                            filter = f
                            Task { await load() }
                        } label: {
                            Label(title, systemImage: icon)
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(filter == f ? env.themeState.accent : Color.secondary.opacity(0.15), in: Capsule())
                                .foregroundStyle(filter == f ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            content
        }
        .navigationTitle(query)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(sortDescending ? "Sort: Title A–Z" : "Sort: Title Z–A") { sortDescending.toggle() }
                } label: { Image(systemName: "arrow.up.arrow.down") }
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            ScrollView { VStack(spacing: 0) { ForEach(0..<6, id: \.self) { _ in ShimmerRow() } } }
        } else if let loadError, result == nil {
            EmptyStateView(icon: "wifi.exclamationmark", title: "Search failed", message: loadError,
                           retryTitle: "Retry") { Task { await load() } }
        } else if let result {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if filter == .all, let top = result.topResultSong {
                        topResultCard(top)
                    }
                    songsList(result.songs)
                    albumsGrid(result.albums)
                    artistsRow(result.artists)
                    playlistsList(result.playlists)
                    podcastsGrid(result.podcasts)
                    if isLoadingMore { ProgressView().frame(maxWidth: .infinity).padding() }
                }
                .padding(.bottom, 40)
                .onAppear { Task { await loadMore() } }
            }
        }
    }

    private func topResultCard(_ song: MediaSong) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Top result").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                ArtworkImage(url: song.thumbnailURL, size: 88, cornerRadius: 14)
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.title).font(.system(size: 19, weight: .bold)).lineLimit(2)
                    Text(song.artistNamesJoined).font(.system(size: 15)).foregroundStyle(.secondary).lineLimit(1)
                    if let d = song.durationSec { Text(formatClock(Double(d))).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
            }
        }
        .padding(16)
        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .onTapGesture { Task { await env.audio.playQueue(songs: [song], title: "Top result") } }
    }

    @ViewBuilder
    private func songsList(_ songs: [MediaSong]) -> some View {
        if !songs.isEmpty {
            let sorted = sortDescending ? Array(songs.reversed()) : songs
            ForEach(Array(sorted.enumerated()), id: \.element.id) { idx, song in
                SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                    Task { await env.audio.playQueue(songs: songs, startIndex: songs.firstIndex(of: song) ?? idx, title: query) }
                } onMenu: { env.songMenuRequest = song }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private func albumsGrid(_ albums: [AlbumRef]) -> some View {
        if !albums.isEmpty {
            SectionHeader("Albums")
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
    }

    @ViewBuilder
    private func artistsRow(_ artists: [ArtistRef]) -> some View {
        if !artists.isEmpty {
            SectionHeader("Artists")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(artists, id: \.id) { artist in
                        NavigationLink(value: AppRoute.artist(artist.id, artist.name)) {
                            VStack(spacing: 6) {
                                ArtworkImage(url: artist.thumbnailURL, size: 92, cornerRadius: 46, isCircle: true)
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

    @ViewBuilder
    private func playlistsList(_ playlists: [MediaPlaylist]) -> some View {
        if !playlists.isEmpty {
            SectionHeader("Playlists")
            ForEach(playlists, id: \.id) { pl in
                NavigationLink(value: AppRoute.onlinePlaylist(pl.id)) {
                    HStack(spacing: 12) {
                        ArtworkImage(url: pl.thumbnailURL, size: 56, cornerRadius: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pl.title).font(.system(size: 16, weight: .medium)).lineLimit(1)
                            if let a = pl.author { Text(a).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1) }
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

    @ViewBuilder
    private func podcastsGrid(_ podcasts: [PodcastMeta]) -> some View {
        if !podcasts.isEmpty {
            SectionHeader("Podcasts")
            ForEach(podcasts, id: \.id) { pod in
                NavigationLink(value: AppRoute.podcast(pod.id)) {
                    HStack(spacing: 12) {
                        ArtworkImage(url: pod.artworkURL, size: 56, cornerRadius: 12)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pod.title).font(.system(size: 16, weight: .medium)).lineLimit(1)
                            if let p = pod.publisher { Text(p).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1) }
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

    private func load() async {
        isLoading = true
        do {
            let r = try await env.innerTube.search(query: query, filter: filter)
            await MainActor.run { result = r; isLoading = false; loadError = nil }
        } catch {
            await MainActor.run { loadError = error.localizedDescription; isLoading = false }
        }
    }

    private func loadMore() async {
        guard !isLoadingMore, let cont = result?.continuation else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let more = try? await env.innerTube.search(query: query, filter: filter, continuation: cont) {
            await MainActor.run {
                result?.songs.append(contentsOf: more.songs)
                result?.albums.append(contentsOf: more.albums)
                result?.artists.append(contentsOf: more.artists)
                result?.playlists.append(contentsOf: more.playlists)
                result?.continuation = more.continuation
            }
        }
    }
}
