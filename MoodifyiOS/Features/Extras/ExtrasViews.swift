// Moodify iOS — Deezer / Catalogs / RSS / Recognition / Together / News
// Mirrors Android deezer/, catalog/, rsspodcast/, musicrecognition/, together/, News screens.
// GPL-3.0 — see LICENSE / NOTICE.md

import SwiftUI
import AVFoundation

// MARK: - Deezer

public struct DeezerView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var seg = 0 // 0 tracks 1 albums 2 artists
    @State private var query = ""
    @State private var tracks: [CatalogTrack] = []
    @State private var albums: [AlbumRef] = []
    @State private var artists: [ArtistRef] = []
    @State private var isLoading = true
    @State private var errorText: String?

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Deezer", text: $query)
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                    .onChange(of: query) { _, v in
                        if v.isEmpty { Task { await loadCharts() } }
                    }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            .padding(.horizontal, 16).padding(.vertical, 8)

            Picker("", selection: $seg) {
                Text("Tracks").tag(0)
                Text("Albums").tag(1)
                Text("Artists").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if isLoading { ProgressView().frame(maxWidth: .infinity).padding(.top, 50) }
                    else if let errorText {
                        EmptyStateView(title: "Couldn't load Deezer", message: errorText,
                                       retryTitle: "Retry") { Task { await loadCharts() } }
                    } else if seg == 0 {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, track in
                            catalogRow(track: track) { queue in
                                Task { await env.audio.playQueue(songs: queue, startIndex: idx, title: "Deezer") }
                            }
                        }
                    } else if seg == 1 {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                            ForEach(albums, id: \.id) { album in
                                VStack(alignment: .leading, spacing: 6) {
                                    ArtworkImage(url: album.thumbnailURL, size: 160, cornerRadius: 14)
                                    Text(album.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                                    Text(album.artists.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture { Task { await loadAlbumTracks(album) } }
                            }
                        }
                        .padding(.horizontal, 16)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 14) {
                            ForEach(artists, id: \.id) { artist in
                                VStack(spacing: 6) {
                                    ArtworkImage(url: artist.thumbnailURL, size: 100, cornerRadius: 50, isCircle: true)
                                    Text(artist.name).font(.caption).lineLimit(1)
                                }
                                .onTapGesture { Task { await loadArtistTop(artist) } }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, 120)
            }
        }
        .navigationTitle("Deezer")
        .task { await loadCharts() }
        .refreshable { await loadCharts() }
    }

    private func catalogRow(track: CatalogTrack, play: @escaping ([MediaSong]) -> Void) -> some View {
        HStack(spacing: 12) {
            ArtworkImage(url: track.artworkURL, size: 54, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if track.explicit { Text("E").font(.system(size: 9, weight: .bold)).padding(.horizontal, 3).background(Color.secondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 3)) }
                    Text(track.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                }
                Text(track.artist).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let d = track.durationSec { Text(formatClock(Double(d))).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 16).padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture {
            Task {
                let song = await env.catalogs.resolveToSong(track)
                play([song])
            }
        }
    }

    private func loadCharts() async {
        isLoading = true
        do {
            tracks = try await env.catalogs.deezerCharts()
            errorText = nil
        } catch { errorText = error.localizedDescription }
        isLoading = false
    }
    private func search() async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isLoading = true
        let kind = seg == 1 ? "albums" : (seg == 2 ? "artists" : "tracks")
        do {
            let res = try await env.catalogs.deezerSearch(query: query, kind: kind)
            tracks = res.tracks; albums = res.albums; artists = res.artists
            errorText = nil
        } catch { errorText = error.localizedDescription }
        isLoading = false
    }
    private func loadArtistTop(_ artist: ArtistRef) async {
        tracks = (try? await env.catalogs.deezerArtistTop(id: artist.id)) ?? []
        seg = 0
    }
    private func loadAlbumTracks(_ album: AlbumRef) async {
        tracks = (try? await env.catalogs.deezerAlbumTracks(id: album.id)) ?? []
        seg = 0
    }
}

// MARK: - Catalogs (iTunes / Jamendo / MusicBrainz / Radio)

public struct CatalogsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var source: CatalogSource = .itunes
    @State private var query = ""
    @State private var results: [CatalogTrack] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var generation = 0

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $source) {
                ForEach(CatalogSource.allCases, id: \.self) { s in
                    Text(s.label).tag(s)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12).padding(.vertical, 8)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search \(source.label)", text: $query)
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            .padding(.horizontal, 16)

            if source == .jamendo && !env.catalogs.jamendoEnabled {
                EmptyStateView(title: "Jamendo needs a client ID",
                               message: "Get a free client ID from jamendo.com and add it in Settings → Moodify / Integrations.")
            } else if isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorText, results.isEmpty {
                EmptyStateView(title: "Search failed", message: errorText,
                               retryTitle: "Retry") { Task { await search() } }
            } else if results.isEmpty {
                EmptyStateView(title: "Search \(source.label)",
                               message: "Try an artist or song title.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { idx, track in
                            catalogResultRow(track, index: idx)
                        }
                    }
                    .padding(.bottom, 120)
                }
            }
        }
        .navigationTitle("Catalogs")
    }

    private func catalogResultRow(_ track: CatalogTrack, index: Int) -> some View {
        HStack(spacing: 12) {
            ArtworkImage(url: track.artworkURL, size: 54, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if track.explicit { Text("E").font(.system(size: 9, weight: .bold)).padding(.horizontal, 3).background(Color.secondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 3)) }
                    Text(track.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                }
                Text([track.artist, track.album ?? ""].filter { !$0.isEmpty }.joined(separator: " • "))
                    .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let d = track.durationSec { Text(formatClock(Double(d))).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 16).padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture {
            Task {
                let song = await env.catalogs.resolveToSong(track)
                await env.audio.playQueue(songs: [song], title: source.label)
                _ = index
            }
        }
    }

    private func search() async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        generation += 1
        let gen = generation
        isLoading = true
        defer { if gen == generation { isLoading = false } }
        do {
            let out: [CatalogTrack]
            switch source {
            case .itunes: out = try await env.catalogs.iTunesSearch(query: query)
            case .jamendo: out = try await env.catalogs.jamendoSearch(query: query)
            case .musicBrainz: out = try await env.catalogs.musicBrainzSearch(query: query)
            case .radioBrowser: out = try await env.catalogs.radioSearch(query: query)
            case .deezer: out = []
            }
            guard gen == generation else { return } // generation-guarded (Android parity)
            results = out
            errorText = nil
        } catch {
            guard gen == generation else { return }
            errorText = error.localizedDescription
        }
    }
}

// MARK: - RSS Podcasts

public struct RSSPodcastsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var feedURLText = ""
    @State private var isAdding = false
    @State private var errorText: String?
    @State private var selectedFeedURL: URL?

    public init() {}

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Subscribe by feed URL").font(.headline)
                    HStack(spacing: 8) {
                        TextField("https://example.com/feed.xml", text: $feedURLText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                        Button {
                            Task { await addFeed() }
                        } label: {
                            if isAdding { ProgressView().controlSize(.small) } else { Text("Add") }
                        }
                        .buttonStyle(.borderedProminent).tint(env.themeState.accent)
                        .disabled(feedURLText.trimmingCharacters(in: .whitespaces).isEmpty || isAdding)
                    }
                    if let errorText {
                        Text(errorText).font(.caption).foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 16)

                if env.rss.subscriptions.isEmpty {
                    EmptyStateView(title: "No RSS podcasts yet",
                                   message: "Paste any podcast RSS feed URL above.")
                } else if let selected = env.rss.subscriptions.first(where: { $0.feedURL == selectedFeedURL }) {
                    feedDetail(selected)
                } else {
                    SectionHeader("Subscriptions")
                    ForEach(env.rss.subscriptions, id: \.feedURL) { feed in
                        HStack(spacing: 12) {
                            ArtworkImage(url: feed.artworkURL, size: 56, cornerRadius: 12)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feed.title).font(.system(size: 16, weight: .medium)).lineLimit(1)
                                Text("\(feed.episodes.count) episodes").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Menu {
                                Button("Refresh") { Task { _ = try? await env.rss.subscribe(feedURL: feed.feedURL) } }
                                Button("Unsubscribe", role: .destructive) { env.rss.unsubscribe(feedURL: feed.feedURL) }
                            } label: { Image(systemName: "ellipsis") }
                        }
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                        .onTapGesture { selectedFeedURL = feed.feedURL }
                    }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("RSS Podcasts")
        .toolbar {
            if selectedFeedURL != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Subscriptions") { selectedFeedURL = nil }
                }
            }
        }
        .refreshable { await env.rss.refreshAll() }
    }

    @ViewBuilder
    private func feedDetail(_ feed: RSSFeed) -> some View {
        HStack(spacing: 12) {
            ArtworkImage(url: feed.artworkURL, size: 64, cornerRadius: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(feed.title).font(.system(size: 18, weight: .bold)).lineLimit(2)
                Text(feed.feedURL.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        PlaybackActionRow(songs: feed.episodes.map { env.rss.song(for: $0) }, title: feed.title)
        ForEach(feed.episodes, id: \.id) { ep in
            episodeRow(ep, in: feed)
        }
    }

    @ViewBuilder
    private func episodeRow(_ ep: PodcastEpisode, in feed: RSSFeed) -> some View {
        let song = env.rss.song(for: ep)
        let resume = env.rss.position(for: ep)
        let downloaded = env.rss.localFileURL(for: ep) != nil
        let downloading = env.rss.downloadingEpisodes[ep.id]
        HStack(spacing: 12) {
            ArtworkImage(url: ep.artworkURL ?? feed.artworkURL, size: 56, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 3) {
                Text(ep.title).font(.system(size: 15, weight: .medium)).lineLimit(2)
                HStack(spacing: 6) {
                    if let d = ep.publishedDate {
                        Text(d.formatted(date: .abbreviated, time: .omitted))
                    }
                    if let dur = ep.durationSec { Text("· \(formatClock(Double(dur)))") }
                    if resume > 5 { Text("· \(formatClock(resume))") }
                }
                .font(.caption).foregroundStyle(.secondary)
                if let dur = ep.durationSec, dur > 0, resume > 5 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.25))
                            Capsule().fill(env.themeState.accent)
                                .frame(width: geo.size.width * CGFloat(min(1, resume / Double(dur))))
                        }
                    }
                    .frame(height: 3)
                }
                if let downloading {
                    ProgressView(value: downloading).tint(env.themeState.accent)
                }
            }
            Spacer()
            Button {
                if downloaded {
                    Task { await env.audio.playQueue(songs: [song], title: feed.title) }
                } else {
                    Task { await env.audio.playQueue(songs: [song], title: feed.title) }
                }
            } label: {
                Image(systemName: env.audio.currentSong?.id == song.id && env.audio.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 40, height: 40)
                    .background(env.themeState.accent.opacity(0.18), in: Circle())
                    .foregroundStyle(env.themeState.accent)
            }
            .buttonStyle(.plain)
            Button {
                Task { _ = await env.rss.downloadEpisode(ep) }
            } label: {
                Image(systemName: downloaded ? "checkmark.circle.fill" : "arrow.down.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(downloaded ? env.themeState.accent : .secondary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(downloaded)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private func addFeed() async {
        let raw = feedURLText.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: raw) else {
            errorText = "Enter a valid feed URL (starting with https://)."
            return
        }
        isAdding = true
        defer { isAdding = false }
        do {
            let feed = try await env.rss.subscribe(feedURL: url)
            selectedFeedURL = feed.feedURL
            feedURLText = ""
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Music recognition

public struct MusicRecognitionView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var query = ""
    @State private var showHistory = false
    @State private var floatingEnabled = UserDefaults.standard.bool(forKey: "musicRecognitionFloatingEnabled")

    public init() {}

    private var filteredHistory: [RecognitionResult] {
        if query.isEmpty { return env.recognition.history }
        let q = query.lowercased()
        return env.recognition.history.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                listeningArea
                if case .matched(let result) = env.recognition.state {
                    matchedCard(result)
                }
                historySection
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("Music Recognition")
        .onDisappear { if case .processing = env.recognition.state { env.recognition.stop() } }
    }

    @ViewBuilder
    private var listeningArea: some View {
        VStack(spacing: 18) {
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .stroke(env.themeState.accent.opacity(isActive ? 0.35 : 0.12), lineWidth: 2)
                        .frame(width: CGFloat(130 + i * 52), height: CGFloat(130 + i * 52))
                        .scaleEffect(isActive ? 1.0 + pulseOffset(i) : 1.0)
                }
                Button {
                    if isActive { env.recognition.stop() }
                    else { Task { await env.recognition.startListening() } }
                } label: {
                    Image(systemName: isActive ? "stop.fill" : "mic.fill")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 110, height: 110)
                        .background(env.themeState.accent, in: Circle())
                        .shadow(radius: 18, y: 8)
                }
                .buttonStyle(.plain)
            }
            .frame(height: 240)
            Text(statusText)
                .font(.system(size: 17, weight: .semibold))
            if case .failed(let msg) = env.recognition.state {
                Text(msg).font(.caption).foregroundStyle(.red)
            }
            if case .permissionDenied = env.recognition.state {
                Text("Microphone permission denied — enable it in iOS Settings to recognize music.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Toggle("Floating recognition bubble", isOn: $floatingEnabled)
                .onChange(of: floatingEnabled) { _, v in
                    UserDefaults.standard.set(v, forKey: "musicRecognitionFloatingEnabled")
                }
                .padding(.horizontal, 16)
            Text("Floating bubble is an Android QS-tile equivalent (home-screen shortcut); on iOS use the Home FAB or Shortcuts.")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 16)
        }
        .padding(.horizontal, 16)
    }

    private var isActive: Bool {
        switch env.recognition.state {
        case .listening, .processing: return true
        default: return false
        }
    }
    private func pulseOffset(_ i: Int) -> CGFloat {
        // Simple static expansion; animation driven by view lifecycle is unnecessary here.
        CGFloat(i) * 0.04
    }
    private var statusText: String {
        switch env.recognition.state {
        case .idle: return "Tap to listen"
        case .listening: return "Listening…"
        case .processing: return "Processing…"
        case .matched: return "Found it!"
        case .noMatch: return "No match — try again closer to the source"
        case .failed: return "Something went wrong"
        case .permissionDenied: return "Microphone needed"
        }
    }

    private func matchedCard(_ result: RecognitionResult) -> some View {
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                ArtworkImage(url: result.artworkURL, size: 92, cornerRadius: 14)
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.title).font(.system(size: 20, weight: .bold)).lineLimit(2)
                    Text(result.artist).font(.system(size: 16)).foregroundStyle(.secondary)
                    if let album = result.album { Text(album).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            HStack(spacing: 10) {
                Button {
                    Task { await playRecognized(result) }
                } label: {
                    Label("Play", systemImage: "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(env.themeState.accent, in: Capsule()).foregroundStyle(.white)
                }
                Button { env.library.setLiked(songID: result.asSong().id, liked: true, media: result.asSong()) } label: {
                    Label("Like", systemImage: "heart")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                }
                Spacer()
            }
        }
        .padding(16)
        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 16)
    }

    private func playRecognized(_ result: RecognitionResult) async {
        let query = "\(result.artist) \(result.title)"
        if let songs = try? await env.innerTube.search(query: query, filter: .song).songs, !songs.isEmpty {
            if let best = CatalogClients.bestMatch(track: CatalogTrack(id: result.id, title: result.title, artist: result.artist, source: .musicBrainz), candidates: songs) {
                await env.audio.playQueue(songs: [best], title: "Recognized")
                return
            }
            await env.audio.playQueue(songs: [songs[0]], title: "Recognized")
        }
    }

    @ViewBuilder
    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("History").font(.system(size: 19, weight: .bold))
                Spacer()
                if !env.recognition.history.isEmpty {
                    Button("Clear", role: .destructive) { env.recognition.clearHistory() }
                        .font(.system(size: 14))
                }
            }
            .padding(.horizontal, 16)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search recognition history", text: $query)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            .padding(.horizontal, 16)

            if filteredHistory.isEmpty {
                EmptyStateView(title: "Nothing recognized yet",
                               message: "Recognized songs will show up here.")
            } else {
                ForEach(filteredHistory, id: \.id) { item in
                    HStack(spacing: 12) {
                        ArtworkImage(url: item.artworkURL, size: 50, cornerRadius: 10)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                            Text(item.artist).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                            Text(item.recognizedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { Task { await playRecognized(item) } } label: {
                            Image(systemName: "play.fill").foregroundStyle(env.themeState.accent).frame(width: 38, height: 38)
                        }
                        .buttonStyle(.plain)
                        Button(role: .destructive) { env.recognition.deleteHistoryItem(item) } label: {
                            Image(systemName: "trash").foregroundStyle(.secondary).frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4)
                }
            }
        }
    }
}

// MARK: - Together

public struct TogetherView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var joinCode = ""
    @State private var joinLinkText = ""
    @State private var isWorking = false
    @State private var errorText: String?

    public init() {}

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                headerCard
                if env.together.isInRoom {
                    roomCard
                } else {
                    hostCard
                    joinCard
                }
                if let errorText {
                    Text(errorText).font(.footnote).foregroundStyle(.red).padding(.horizontal, 16)
                }
                activityLog
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("Music Together")
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "person.2.fill").font(.system(size: 26))
                    .frame(width: 54, height: 54)
                    .background(env.themeState.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(env.themeState.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listen together, in sync").font(.system(size: 18, weight: .bold))
                    Text("Host a room and share the code/link — everyone hears the same queue at the same time.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var hostCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Host a room").font(.headline)
            TextField("Display name", text: Binding(get: { env.together.displayName }, set: { env.together.setDisplayName($0) }))
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            Toggle("Guests can add tracks", isOn: Binding(get: { env.together.allowGuestsAddTracks }, set: { env.together.allowGuestsAddTracks = $0 }))
            Toggle("Guests can control playback", isOn: Binding(get: { env.together.allowGuestsControl }, set: { env.together.allowGuestsControl = $0 }))
            Toggle("Require host approval to join", isOn: Binding(get: { env.together.requireApproval }, set: { env.together.requireApproval = $0 }))
            HStack(spacing: 10) {
                Button {
                    Task { await hostOnline() }
                } label: {
                    Group {
                        if isWorking { ProgressView().controlSize(.small) } else { Text("Host online room") }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(env.themeState.accent)
                .disabled(isWorking)
                Button {
                    Task { await hostLAN() }
                } label: { Text("Host on this network").frame(maxWidth: .infinity) }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
            }
        }
        .padding(16)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var joinCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Join a room").font(.headline)
            TextField("6-character room code", text: $joinCode)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            Button {
                Task { await join(code: joinCode) }
            } label: {
                Group {
                    if isWorking { ProgressView().controlSize(.small) } else { Text("Join with code") }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(env.themeState.accent)
            .disabled(joinCode.isEmpty || isWorking)
            TextField("…or paste a moodify:// join link", text: $joinLinkText)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            Button {
                Task { await join(link: joinLinkText) }
            } label: { Text("Join with link").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered)
                .disabled(joinLinkText.isEmpty || isWorking)
        }
        .padding(16)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var roomCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(env.together.isHosting ? "You're hosting" : "You're a guest")
                    .font(.headline)
                Spacer()
                Button("Leave", role: .destructive) { env.together.leave() }
                    .font(.system(size: 14, weight: .semibold))
            }
            if let code = env.together.roomCode {
                HStack {
                    Text("Code: ").font(.subheadline).foregroundStyle(.secondary)
                    Text(code).font(.system(size: 20, weight: .bold, design: .monospaced))
                    Spacer()
                    if let link = env.together.joinLink {
                        ShareLink(item: link) {
                            Label("Share invite", systemImage: "square.and.arrow.up").font(.system(size: 14, weight: .semibold))
                        }
                        Button { UIPasteboard.general.string = link } label: {
                            Image(systemName: "doc.on.doc")
                        }
                    }
                }
            }
            if let link = env.together.joinLink {
                Text(link).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Text("Participants (\(env.together.participants.count))").font(.subheadline.weight(.semibold))
            ForEach(env.together.participants, id: \.id) { p in
                HStack(spacing: 10) {
                    Image(systemName: p.isHost ? "star.fill" : "person.fill")
                        .foregroundStyle(p.isHost ? env.themeState.accent : .secondary)
                    Text(p.name).font(.system(size: 15))
                    if p.isHost { Text("Host").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    if env.together.isHosting && !p.isHost {
                        Menu {
                            Button("Make host") { env.together.transferHost(to: p.id) }
                            Button("Kick") { env.together.kick(p.id) }
                            Button("Ban", role: .destructive) { env.together.ban(p.id) }
                        } label: { Image(systemName: "ellipsis") }
                    }
                }
            }
            if env.together.isGuest {
                HStack(spacing: 10) {
                    Button("Play") { env.together.guestControl("play") }.buttonStyle(.bordered)
                    Button("Pause") { env.together.guestControl("pause") }.buttonStyle(.bordered)
                    Button("Next") { env.together.guestControl("next") }.buttonStyle(.bordered)
                    Button("Previous") { env.together.guestControl("previous") }.buttonStyle(.bordered)
                }
                Button("Add current song to room queue") {
                    if let cur = env.audio.currentSong {
                        env.together.guestAddTracks(songIDs: [cur.id])
                    }
                }
                .buttonStyle(.borderedProminent).tint(env.themeState.accent)
                .disabled(env.audio.currentSong == nil)
            }
        }
        .padding(16)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var activityLog: some View {
        if !env.together.activityLog.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Activity").font(.headline)
                ForEach(Array(env.together.activityLog.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func hostOnline() async {
        isWorking = true; errorText = nil
        defer { isWorking = false }
        do { try await env.together.hostOnline() }
        catch { errorText = error.localizedDescription }
    }
    private func hostLAN() async {
        isWorking = true; errorText = nil
        defer { isWorking = false }
        do { try env.together.hostLAN() }
        catch { errorText = error.localizedDescription }
    }
    private func join(code: String) async {
        isWorking = true; errorText = nil
        defer { isWorking = false }
        do { try await env.together.joinOnline(code: code.trimmingCharacters(in: .whitespaces)) }
        catch { errorText = error.localizedDescription }
    }
    private func join(link: String) async {
        if let url = URL(string: link) {
            env.handleOpenURL(url)
        } else {
            errorText = "That doesn't look like a Together link."
        }
    }
}

// MARK: - News

public struct NewsItemModel: Codable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var bodyText: String
    public var dateISO: String
    public var imageURL: String?
    public var isRead: Bool = false

    public static func displayDate(_ iso: String) -> String {
        guard let date = ISO8601DateFormatter().date(from: iso) else { return iso }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

public struct NewsListView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.openURL) private var openURL
    @State private var items: [NewsItemModel] = []
    @State private var isLoading = true
    @State private var query = ""

    private var filtered: [NewsItemModel] {
        query.isEmpty ? items : items.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if items.count > 3 {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search updates", text: $query)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                    .padding(.horizontal, 16)
                }

                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 50)
                } else if filtered.isEmpty {
                    EmptyStateView(title: "No iOS updates yet",
                                   message: "Release notes for new versions of Moodify for iOS will show up here.",
                                   retryTitle: "View on GitHub") { openURL(GitHubReleases.repoURL) }
                } else {
                    ForEach(filtered, id: \.id) { item in
                        NavigationLink(value: AppRoute.viewNews(item.id)) {
                            VStack(alignment: .leading, spacing: 8) {
                                if let u = item.imageURL.flatMap(URL.init(string:)) {
                                    ArtworkImage(url: u, size: 360, cornerRadius: 16)
                                        .frame(height: 160)
                                }
                                HStack(spacing: 8) {
                                    Text(item.title).font(.system(size: 17, weight: .bold)).lineLimit(2)
                                    Spacer()
                                    if !item.isRead { Circle().fill(env.themeState.accent).frame(width: 9, height: 9) }
                                }
                                Text(NewsItemModel.displayDate(item.dateISO)).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(16)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                            .padding(.horizontal, 16)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.bottom, 120)
        }
        .navigationTitle("Updates")
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        if let releases = try? await GitHubReleases.fetch(limit: 15) {
            items = releases.map {
                NewsItemModel(id: $0.tagName, title: $0.name ?? $0.tagName, bodyText: $0.body ?? "",
                              dateISO: $0.publishedAt ?? "", imageURL: nil,
                              isRead: UserDefaults.standard.bool(forKey: "newsRead.\($0.tagName)"))
            }
        }
        isLoading = false
    }
}

public struct NewsArticleView: View {
    public var newsID: String
    @EnvironmentObject private var env: AppEnvironment
    @State private var item: NewsItemModel?

    public var body: some View {
        ScrollView {
            if let item {
                VStack(alignment: .leading, spacing: 14) {
                    Text(item.title).font(.system(size: 26, weight: .bold))
                    Text(NewsItemModel.displayDate(item.dateISO)).font(.caption).foregroundStyle(.secondary)
                    Text(item.bodyText).font(.system(size: 16)).lineSpacing(5)
                }
                .padding(20)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Updates")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let releases = try? await GitHubReleases.fetch(limit: 30) {
                if let r = releases.first(where: { $0.tagName == newsID }) {
                    item = NewsItemModel(id: r.tagName, title: r.name ?? r.tagName, bodyText: r.body ?? "",
                                         dateISO: r.publishedAt ?? "", imageURL: nil, isRead: true)
                    UserDefaults.standard.set(true, forKey: "newsRead.\(newsID)")
                }
            }
        }
    }
}

// MARK: - GitHub releases (shared by News / Updates / Changelog)

public struct GitHubRelease: Decodable, Sendable {
    public var tagName: String
    public var name: String?
    public var body: String?
    public var publishedAt: String?
    public var htmlURL: String?
    public var prerelease: Bool?
    public var assets: [Asset]?
    public struct Asset: Decodable, Sendable {
        public var name: String?
        public var browserDownloadURL: String?
        enum CodingKeys: String, CodingKey {
            case name, browserDownloadURL = "browser_download_url"
        }
    }
    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name", name, body, publishedAt = "published_at", htmlURL = "html_url", prerelease, assets
    }
}

public enum GitHubReleases {
    public static let repoURL = URL(string: "https://github.com/Novencry/Moodify-Music-Streaming-plaform-IOS")!
    private static let cacheKey = "Novencry/Moodify-Music-Streaming-plaform-IOS"

    public static func fetch(limit: Int = 20) async throws -> [GitHubRelease] {
        guard let url = URL(string: "https://api.github.com/repos/Novencry/Moodify-Music-Streaming-plaform-IOS/releases?per_page=\(limit)") else { return [] }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let etag = UserDefaults.standard.string(forKey: "githubReleasesETag.\(cacheKey)") {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse {
            if http.statusCode == 304, let cached = UserDefaults.standard.data(forKey: "githubReleasesCache.\(cacheKey)") {
                return (try? JSONDecoder().decode([GitHubRelease].self, from: cached)) ?? []
            }
            if http.value(forHTTPHeaderField: "ETag") != nil {
                UserDefaults.standard.set(http.value(forHTTPHeaderField: "ETag"), forKey: "githubReleasesETag.\(cacheKey)")
                UserDefaults.standard.set(data, forKey: "githubReleasesCache.\(cacheKey)")
            }
        }
        return (try? JSONDecoder().decode([GitHubRelease].self, from: data)) ?? []
    }
}
