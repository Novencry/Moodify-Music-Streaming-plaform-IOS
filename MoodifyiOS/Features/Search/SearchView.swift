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
    @State private var genres: [MoodCategory] = []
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
                Text("What do you want to play?").foregroundStyle(.secondary)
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
            EmptyStateView(title: "Nothing to explore", message: loadError,
                           retryTitle: "Retry") { Task { await load() } }
        } else {
            Text("Browse all")
                .font(.system(size: 20, weight: .bold))
                .padding(.horizontal, 16)
            MoodCategoryGrid(categories: genres)
        }
    }

    @ViewBuilder
    private var suggestionsContent: some View {
        if suggestions.isEmpty {
            EmptyStateView(title: "No suggestions yet", message: loadError,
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
            async let g = env.innerTube.moodCategories()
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
    @State private var submittedQuery: String?

    public init() {}

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    private var source: Binding<SearchSourcePref> {
        Binding(get: { env.settings.searchSource }, set: { env.settings.searchSource = $0 })
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchBar
                if query.isEmpty {
                    recentList
                } else if source.wrappedValue == .local {
                    localList
                } else if let submittedQuery, submittedQuery == trimmedQuery {
                    OnlineSearchResultView(query: submittedQuery)
                        .id(submittedQuery)
                } else {
                    suggestionsList
                }
                Spacer(minLength: 0)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: AppRoute.self) { RootDestinationView(route: $0) }
        }
        .onAppear {
            focused = true
            history = env.library.searchHistory()
        }
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(source.wrappedValue == .online ? "What do you want to play?" : "Search your library", text: $query)
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit { submit() }
                    .onChange(of: query) { _, v in onQueryChange(v) }
                if !query.isEmpty {
                    Button { query = ""; suggestions = []; submittedQuery = nil; focused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                Menu {
                    Picker("Search in", selection: source) {
                        Text("YouTube Music").tag(SearchSourcePref.online)
                        Text("Your library").tag(SearchSourcePref.local)
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button("Cancel") { dismiss() }
                .foregroundStyle(env.themeState.accent)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var recentList: some View {
        if history.isEmpty {
            EmptyStateView(title: "Recent searches will appear here")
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
            EmptyStateView(title: "No local matches",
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
            EmptyStateView(title: "Press Search to see results",
                           message: "Results for “\(trimmedQuery)” will show here.")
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
        if v.trimmingCharacters(in: .whitespaces) != submittedQuery { submittedQuery = nil }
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
        history = env.library.searchHistory()
        if source.wrappedValue == .online {
            debounceTask?.cancel()
            submittedQuery = q
            focused = false
        }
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
    @State private var isLoadingMore = false

    public init(query: String) { self.query = query }

    private var filterChips: [(YTSearchFilter, String)] {
        [(.all, "All"), (.song, "Songs"), (.video, "Videos"), (.album, "Albums"),
         (.artist, "Artists"), (.featuredPlaylist, "Playlists"), (.podcast, "Podcasts")]
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(filterChips.enumerated()), id: \.offset) { _, chip in
                        let (f, title) = chip
                        Button {
                            filter = f
                            Task { await load() }
                        } label: {
                            Text(title)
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
        .task { await load() }
        .refreshable { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            ScrollView { VStack(spacing: 0) { ForEach(0..<6, id: \.self) { _ in ShimmerRow() } } }
        } else if let loadError, result == nil {
            EmptyStateView(title: "Search failed", message: loadError,
                           retryTitle: "Retry") { Task { await load() } }
        } else if let result, result.isEmpty {
            EmptyStateView(title: "No results for “\(query)”",
                           message: "Check the spelling or try different words.")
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
            ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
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

public struct MoodCategoryGrid: View {
    public var categories: [MoodCategory]

    public var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(categories) { category in
                NavigationLink(value: AppRoute.youTubeBrowse(id: category.browseId, title: category.title, params: category.params)) {
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(stripeColor(category))
                            .frame(width: 5)
                        Text(category.title)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 12)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 52)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
    }

    private func stripeColor(_ category: MoodCategory) -> Color {
        guard let argb = category.stripeARGB else { return .secondary }
        return Color(red: Double((argb >> 16) & 0xFF) / 255,
                     green: Double((argb >> 8) & 0xFF) / 255,
                     blue: Double(argb & 0xFF) / 255)
    }
}
