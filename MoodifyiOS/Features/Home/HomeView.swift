// Moodify iOS — Home (mirrors Android ui/screens/HomeScreen.kt)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Sections: Moodify actions (DJ/Deezer/Catalogs/RSS/Prompt), category chips,
// Quick Picks, community featured, Speed Dial (+ Random tile), Keep
// Listening, Your playlists, Forgotten Favorites, generic YTM shelves.
// Offline: local shelves still render.

import SwiftUI

public struct HomeView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var sections: [BrowseSection] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var selectedChip: String?
    @State private var showPrompt = false
    @State private var fabExpanded = false
    @State private var djToast: String?
    @State private var continuation: String?
    @State private var isLoadingMore = false

    public init() {}

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    moodifyActions
                    if env.settings.showHomeChips {
                        chipRow
                    }
                    content
                    if isLoadingMore {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                }
                .padding(.top, 54)
                .padding(.bottom, 130)
            }
            .refreshable { await load(reset: true) }
            .onAppear { if isLoading { Task { await load() } } }

            if djToast != nil {
                Text(djToast ?? "")
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 140)
                    .frame(maxWidth: .infinity)
                    .onTapGesture { djToast = nil }
            }
            fab
                .padding(.trailing, 18)
                .padding(.bottom, env.audio.currentSong != nil ? 196 : 118)
        }
        .sheet(isPresented: $showPrompt) {
            PromptPlaylistSheet { songs, title in
                Task { await env.audio.playQueue(songs: songs, title: title) }
            }
            .environmentObject(env)
        }
        .task { await load() }
    }

    // MARK: Moodify actions (two rows, like Android)

    @ViewBuilder
    private var moodifyActions: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                actionButton(icon: env.dj.isLoading ? nil : "mic.fill", title: "DJ Session", isLoading: env.dj.isLoading) {
                    Task { await pressDJ() }
                }
                NavigationLink(value: AppRoute.deezer) { actionLabel(icon: "chart.bar.fill", title: "Deezer") }
                    .buttonStyle(.plain)
                NavigationLink(value: AppRoute.catalogs) { actionLabel(icon: "square.grid.2x2.fill", title: "Catalogs") }
                    .buttonStyle(.plain)
            }
            HStack(spacing: 10) {
                NavigationLink(value: AppRoute.rssPodcasts) { actionLabel(icon: "podcast.fill", title: "RSS Podcasts") }
                    .buttonStyle(.plain)
                Button { showPrompt = true } label: { actionLabel(icon: "wand.and.stars", title: "Prompt") }
                    .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private func actionButton(icon: String?, title: String, isLoading: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if isLoading { ProgressView().controlSize(.small) }
                else if let icon { Image(systemName: icon) }
                Text(title).font(.system(size: 14, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(env.themeState.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }
    private func actionLabel(icon: String, title: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
            Text(title).font(.system(size: 14, weight: .semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(env.themeState.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .foregroundStyle(.primary)
    }

    // MARK: Chips

    @ViewBuilder
    private var chipRow: some View {
        let chips = sections.compactMap(\.title)
        if !chips.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(title: "All", selected: selectedChip == nil) { selectedChip = nil }
                    ForEach(chips, id: \.self) { c in
                        chip(title: c, selected: selectedChip == c) { selectedChip = (selectedChip == c ? nil : c) }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func chip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(selected ? env.themeState.accent : Color.secondary.opacity(0.15), in: Capsule())
                .foregroundStyle(selected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if isLoading && sections.isEmpty {
            VStack(spacing: 0) {
                ForEach(0..<5, id: \.self) { _ in ShimmerRow() }
            }
            .padding(.top, 8)
        } else if sections.isEmpty && localEmpty && loadError != nil {
            EmptyStateView(icon: "wifi.exclamationmark", title: "Couldn't load Home",
                           message: loadError, retryTitle: "Retry") { Task { await load(reset: true) } }
        } else {
            localShelves
            remoteSections
        }
    }

    private var localEmpty: Bool {
        env.library.likedSongs().isEmpty && env.library.allSongs().isEmpty && env.library.allPlaylists().isEmpty
    }

    @ViewBuilder
    private var localShelves: some View {
        // Speed Dial (pinned liked/recent + Random tile)
        let speedDial = Array(env.library.likedSongs().prefix(5).map { $0.toMediaSong() } + env.library.quickPicksLocal(limit: 3))
        if !speedDial.isEmpty {
            SectionHeader("Speed Dial")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(speedDial, id: \.id) { song in
                    Button {
                        Task { await env.audio.playQueue(songs: speedDial, startIndex: speedDial.firstIndex(of: song) ?? 0, title: "Speed Dial") }
                    } label: {
                        HStack(spacing: 10) {
                            ArtworkImage(url: song.thumbnailURL, size: 46, cornerRadius: 8)
                            Text(song.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                // Random tile
                Button {
                    let pool = env.library.allSongs().map { $0.toMediaSong() }
                    guard !pool.isEmpty else { return }
                    let shuffled = pool.shuffled()
                    Task { await env.audio.playQueue(songs: shuffled, title: "Shuffle") }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 18))
                            .frame(width: 46, height: 46)
                            .background(env.themeState.accent.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(env.themeState.accent)
                        Text("Random").font(.system(size: 14, weight: .medium))
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
        }

        let keep = env.library.keepListening(limit: 12)
        if !keep.isEmpty {
            SectionHeader("Keep Listening") {
                // See-all → history
            }
            songCardsRow(songs: keep, title: "Keep Listening")
        }

        let forgotten = env.library.forgottenFavorites(limit: 12)
        if !forgotten.isEmpty {
            SectionHeader("Forgotten Favorites")
            songCardsRow(songs: forgotten, title: "Forgotten Favorites")
        }

        let playlists = env.library.allPlaylists()
        if !playlists.isEmpty {
            SectionHeader("Your playlists")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(playlists, id: \.id) { pl in
                        let songs = env.library.playlistSongs(playlistID: pl.id)
                        NavigationLink(value: AppRoute.localPlaylist(pl.id)) {
                            VStack(alignment: .leading, spacing: 6) {
                                PlaylistThumbGridView(playlistID: pl.id, size: 150)
                                Text(pl.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                Text("\(songs.count) songs").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(width: 150)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private var remoteSections: some View {
        let filtered = selectedChip == nil ? sections : sections.filter { $0.title == selectedChip }
        // Quick Picks: first section as cards
        if let first = filtered.first, !first.songs.isEmpty {
            SectionHeader(first.title ?? "Quick Picks")
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                ForEach(first.songs.prefix(6), id: \.id) { song in
                    songCard(song, queue: first.songs)
                }
            }
            .padding(.horizontal, 16)
        }
        ForEach(filtered.dropFirst(1), id: \.id) { section in
            VStack(alignment: .leading, spacing: 4) {
                SectionHeader(section.title ?? "", actionTitle: section.browseId != nil ? "See all" : nil) {
                    if let bid = section.browseId {
                        NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.browse(bid, section.title ?? "Browse"))
                    }
                }
                shelf(for: section)
            }
            .task {
                if section.id == filtered.last?.id { await loadMoreIfNeeded() }
            }
        }
        // Community featured playlists
        let community = filtered.flatMap(\.playlists)
        if !community.isEmpty {
            SectionHeader("Community featured")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(community.prefix(12), id: \.id) { pl in
                        NavigationLink(value: AppRoute.onlinePlaylist(pl.id)) {
                            VStack(alignment: .leading, spacing: 6) {
                                ArtworkImage(url: pl.thumbnailURL, size: 150, cornerRadius: 16)
                                Text(pl.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                if let a = pl.author { Text(a).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            .frame(width: 150)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private func shelf(for section: BrowseSection) -> some View {
        if !section.songs.isEmpty && section.albums.isEmpty && section.artists.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(section.songs.prefix(6).enumerated()), id: \.element.id) { idx, song in
                    SongRow(song: song, isCurrent: env.audio.currentSong?.id == song.id, isPlaying: env.audio.isPlaying) {
                        Task { await env.audio.playQueue(songs: section.songs, startIndex: idx, title: section.title) }
                    } onMenu: { env.songMenuRequest = song }
                    .padding(.horizontal, 16)
                }
            }
        } else if !section.songs.isEmpty {
            songCardsRow(songs: section.songs, title: section.title)
        }
        if !section.albums.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(section.albums, id: \.id) { album in
                        NavigationLink(value: AppRoute.album(album.id)) {
                            VStack(alignment: .leading, spacing: 6) {
                                ArtworkImage(url: album.thumbnailURL, size: 140, cornerRadius: 14)
                                Text(album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                Text(album.artists.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
                    ForEach(section.artists, id: \.id) { artist in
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
    private func songCardsRow(songs: [MediaSong], title: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                    songCard(song, queue: songs, index: idx, title: title)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func songCard(_ song: MediaSong, queue: [MediaSong], index: Int? = nil, title: String? = nil) -> some View {
        Button {
            let i = index ?? queue.firstIndex(of: song) ?? 0
            Task { await env.audio.playQueue(songs: queue, startIndex: i, title: title) }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ArtworkImage(url: song.thumbnailURL, size: 160, cornerRadius: 14)
                Text(song.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Text(song.artistNamesJoined).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 160, alignment: .leading)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Song menu") { env.songMenuRequest = song }
        }
    }

    // MARK: FAB (recognition / together / shuffle — library non-empty only)

    @ViewBuilder
    private var fab: some View {
        if !localEmpty {
            VStack(spacing: 10) {
                if fabExpanded {
                    fabItem(icon: "mic.fill", label: "Recognize") {
                        fabExpanded = false
                        NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.musicRecognition)
                    }
                    fabItem(icon: "person.2.fill", label: "Together") {
                        fabExpanded = false
                        NotificationCenter.default.post(name: .moodifyPushRoute, object: AppRoute.together)
                    }
                    fabItem(icon: "shuffle", label: "Shuffle") {
                        fabExpanded = false
                        let pool = (env.library.likedSongs().map { $0.toMediaSong() } + env.library.allSongs().map { $0.toMediaSong() })
                        if !pool.isEmpty {
                            Task { await env.audio.playQueue(songs: pool.shuffled(), title: "Shuffle") }
                        }
                    }
                }
                Button { withAnimation { fabExpanded.toggle() } } label: {
                    Image(systemName: fabExpanded ? "xmark" : "ellipsis")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(env.themeState.accent, in: Circle())
                        .shadow(radius: 8, y: 4)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func fabItem(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(label).font(.system(size: 13, weight: .semibold))
                Image(systemName: icon).font(.system(size: 16))
                    .frame(width: 44, height: 44)
                    .background(Color(uiColor: .secondarySystemBackground), in: Circle())
                    .shadow(radius: 4, y: 2)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: Actions

    private func pressDJ() async {
        if let set = await env.dj.buildNextSet() {
            djToast = set.intro
            await env.audio.playQueue(songs: set.songs, title: set.title)
            Task {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                await MainActor.run { djToast = nil }
            }
        }
    }

    private func load(reset: Bool = false) async {
        if reset { continuation = nil }
        do {
            let secs = try await env.innerTube.home()
            await MainActor.run {
                sections = secs
                loadError = nil
                isLoading = false
                continuation = nil
            }
        } catch {
            await MainActor.run {
                loadError = error.localizedDescription
                isLoading = false
            }
        }
    }

    private func loadMoreIfNeeded() async {
        guard !isLoadingMore, let token = continuation else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let (more, next) = try? await env.innerTube.homeContinuation(token) {
            sections.append(contentsOf: more)
            continuation = next
        }
    }
}

public struct PlaylistThumbGridView: View {
    public var playlistID: String
    public var size: CGFloat = 150
    @EnvironmentObject private var env: AppEnvironment
    public var body: some View {
        let songs = env.library.playlistSongs(playlistID: playlistID)
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let top = songs.prefix(2)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)], spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let url = songs.indices.contains(i) ? songs[i].thumbnailURL : nil
                    ArtworkImage(url: url, size: min(w, h) / 2 - 1, cornerRadius: 2)
                }
            }
            .frame(width: w, height: h)
            .clipped()
            _ = top
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

public struct PromptPlaylistSheet: View {
    public var onPlay: ([MediaSong], String) -> Void
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var promptText = ""
    @State private var isBuilding = false
    @State private var errorText: String?

    public init(onPlay: @escaping ([MediaSong], String) -> Void) { self.onPlay = onPlay }

    public var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. something for a rainy drive", text: $promptText, axis: .vertical)
                        .lineLimit(3...6)
                } header: { Text("Describe a vibe") } footer: {
                    Text(env.ai.isConfigured ? "Your AI provider will pick the songs." : "No AI provider configured — Moodify will search YouTube Music for your prompt.")
                        .font(.footnote)
                }
                if isBuilding {
                    Section { HStack { ProgressView(); Text("Building your playlist…") } }
                }
                if let errorText {
                    Section { Text(errorText).foregroundStyle(.red).font(.footnote) }
                }
                Section {
                    ForEach(["rainy night jazz", "90s throwback workout", "sunset road trip", "focus deep work"], id: \.self) { ex in
                        Button(ex) { promptText = ex }
                    }
                } header: { Text("Try") }
            }
            .navigationTitle("Prompt playlist")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Build") { Task { await build() } }
                        .disabled(promptText.trimmingCharacters(in: .whitespaces).isEmpty || isBuilding)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func build() async {
        isBuilding = true; errorText = nil
        defer { isBuilding = false }
        do {
            let songs = try await env.prompt.build(prompt: promptText)
            guard !songs.isEmpty else {
                errorText = "Couldn't build a playlist from that prompt. Try different words."
                return
            }
            let title = promptText.trimmingCharacters(in: .whitespaces)
            dismiss()
            onPlay(songs, title)
        } catch {
            errorText = error.localizedDescription
        }
    }
}
