// Moodify iOS — root shell (mirrors Android MainActivity shell)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: 3 bottom tabs (Home/Search/Library) in a floating glass pill,
// mini-player joined to the nav bar, full player as a bottom sheet,
// top app bar with overflow menu, global song menu sheet, onboarding gate.
// iOS: same layout with SwiftUI materials; player presented full-screen.

import SwiftUI
import Network
import UIKit

public enum MainTab: String, CaseIterable, Sendable {
    case home, search, library
    public var title: String {
        switch self {
        case .home: return "Home"
        case .search: return "Search"
        case .library: return "Library"
        }
    }
    public var icon: String {
        switch self {
        case .home: return "house"
        case .search: return "magnifyingglass"
        case .library: return "music.note.list"
        }
    }
    public var iconFilled: String {
        switch self {
        case .home: return "house.fill"
        case .search: return "magnifyingglass"
        case .library: return "music.note.list"
        }
    }
}

public enum AppRoute: Hashable {
    case settings(String?)
    case history, stats
    case yearInMusic(Int?)
    case news, viewNews(String)
    case moodAndGenres, account, newReleases, charts
    case album(String)
    case artist(String, String)              // id, name
    case artistSongs(String, String)
    case artistAlbums(String, String)
    case localPlaylist(String)               // DB playlist id
    case onlinePlaylist(String)              // browseId
    case podcast(String)                     // browseId
    case browse(String, String)              // browseId, title
    case youTubeBrowse(id: String, title: String, params: String? = nil)
    case localSongs, downloads
    case personalMix(String)
    case autoPlaylist(String)                // liked | downloaded
    case musicRecognition, login, together
    case historyDetail(String)
}

public struct RootView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.openURL) private var openURL
    @State private var selectedTab: MainTab = .home
    @State private var homePath: [AppRoute] = []
    @State private var searchPath: [AppRoute] = []
    @State private var libraryPath: [AppRoute] = []
    @State private var showPlayer = false
    @State private var showSearchOverlay = false
    @State private var isOffline = false
    @State private var newsBadge = false

    public init() {}

    private var currentPath: [AppRoute] {
        switch selectedTab {
        case .home: return homePath
        case .search: return searchPath
        case .library: return libraryPath
        }
    }
    private var currentPathBinding: Binding<[AppRoute]> {
        switch selectedTab {
        case .home: return $homePath
        case .search: return $searchPath
        case .library: return $libraryPath
        }
    }

    public var body: some View {
        Group {
            if !env.settings.onboardingCompleted {
                OnboardingView()
            } else {
                shell
            }
        }
        .preferredColorScheme(env.settings.darkMode.colorScheme)
        .tint(env.themeState.accent)
    }

    private var shell: some View {
        ZStack(alignment: .bottom) {
            // Tab stacks (only active one interactive)
            ZStack {
                tabStack(tab: .home, path: $homePath) { HomeView() }
                    .opacity(selectedTab == .home ? 1 : 0)
                    .allowsHitTesting(selectedTab == .home)
                tabStack(tab: .search, path: $searchPath) { SearchTabView() }
                    .opacity(selectedTab == .search ? 1 : 0)
                    .allowsHitTesting(selectedTab == .search)
                tabStack(tab: .library, path: $libraryPath) { LibraryTabView() }
                    .opacity(selectedTab == .library ? 1 : 0)
                    .allowsHitTesting(selectedTab == .library)
            }
            .ignoresSafeArea(edges: .bottom)

            // Top app bar (top-level tabs only) + offline banner
            VStack(spacing: 0) {
                if currentPath.isEmpty {
                    TopAppBarView(newsBadge: newsBadge)
                        .transition(.move(edge: .top))
                }
                if isOffline {
                    offlineBanner
                        .padding(.top, 8)
                }
                Spacer()
            }
            .animation(env.settings.disableAnimations ? nil : .easeInOut(duration: 0.25), value: currentPath.isEmpty)

            // Floating bottom: mini-player + tab bar (Android morphing pill)
            VStack(spacing: 8) {
                if env.audio.currentSong != nil, !showPlayer {
                    MiniPlayerView(onTapPlayer: { showPlayer = true })
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if currentPath.isEmpty && !showSearchOverlay {
                    FloatingTabBar(selectedTab: $selectedTab, onReselectSearch: { showSearchOverlay = true })
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .animation(env.settings.disableAnimations ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: env.audio.currentSong?.id)
            .animation(env.settings.disableAnimations ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: currentPath.isEmpty)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .background(backgroundForTab)
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView(onDismiss: { showPlayer = false })
                .environmentObject(env)
                .environmentObject(env.settings)
                .environmentObject(env.audio)
                .environmentObject(env.library)
                .environmentObject(env.themeState)
        }
        .fullScreenCover(isPresented: $showSearchOverlay) {
            SearchOverlayView()
                .environmentObject(env)
        }
        .sheet(item: $env.songMenuRequest) { song in
            SongMenuSheet(song: song)
                .environmentObject(env)
                .presentationDetents([.medium, .large])
        }
        .task {
            if let def = MainTab(rawValue: env.settings.defaultOpenTab) { selectedTab = def }
            monitorNetwork()
        }
        .onChange(of: selectedTab) { _, newTab in
            // Re-tapping Search while on Search opens the shell search overlay (Android).
            _ = newTab
        }
        .task { await env.updates.checkIfDue() }
        .alert(env.updates.prompt.map { "Moodify \($0.version) is available" } ?? "", isPresented: Binding(
            get: { env.updates.prompt != nil },
            set: { if !$0, let shown = env.updates.prompt { env.updates.dismiss(shown) } }
        ), presenting: env.updates.prompt) { update in
            Button("Get update") { openURL(update.pageURL); env.updates.dismiss(update) }
            Button("Later", role: .cancel) { env.updates.dismiss(update) }
        } message: { _ in
            Text("Download the new .ipa from the release page and install it with Sideloadly over this version. Your library stays on the phone.")
        }
        .onReceive(NotificationCenter.default.publisher(for: .moodifyPushRoute)) { note in
            if let route = note.object as? AppRoute {
                showPlayer = false
                currentPathBinding.wrappedValue.append(route)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .moodifyPushAccount)) { _ in
            currentPathBinding.wrappedValue.append(.account)
        }
        .onReceive(NotificationCenter.default.publisher(for: .moodifyOpenSearch)) { _ in
            showSearchOverlay = true
        }
    }

    private var backgroundForTab: some View {
        ZStack {
            Color(uiColor: env.settings.pureBlack && env.settings.darkMode == .on ? .black : .systemBackground)
            if !env.settings.disableBlur {
                LinearGradient(colors: [env.themeState.accent.opacity(0.16), Color.clear],
                               startPoint: .top, endPoint: .bottom)
                .frame(height: 430)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .ignoresSafeArea()
    }

    private var offlineBanner: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi.slash")
            Text("You're offline. Downloads still play.")
                .font(.system(size: 13, weight: .medium))
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.horizontal, 16)
    }

    private func monitorNetwork() {
        let monitor = NWPathMonitor()
        let queue = DispatchQueue(label: "moodify.network")
        monitor.pathUpdateHandler = { path in
            DispatchQueue.main.async { isOffline = path.status != .satisfied }
        }
        monitor.start(queue: queue)
    }

    @ViewBuilder
    private func tabStack(tab: MainTab, path: Binding<[AppRoute]>, @ViewBuilder root: @escaping () -> some View) -> some View {
        NavigationStack(path: path) {
            root()
                .navigationDestination(for: AppRoute.self) { route in
                    destinationView(route)
                }
        }
    }

    @ViewBuilder
    private func destinationView(_ route: AppRoute) -> some View {
        RootDestinationView(route: route)
    }
}

public struct RootDestinationView: View {
    public var route: AppRoute
    @EnvironmentObject private var env: AppEnvironment
    public var body: some View {
        switch route {
        case .settings(let section):
            SettingsRootView(initialSection: section)
        case .history:
            HistoryView()
        case .stats:
            StatsView()
        case .yearInMusic(let year):
            YearInMusicView(filterYear: year)
        case .news:
            NewsListView()
        case .viewNews(let id):
            NewsArticleView(newsID: id)
        case .moodAndGenres:
            MoodAndGenresView()
        case .account:
            AccountView()
        case .newReleases:
            NewReleasesView()
        case .charts:
            ChartsView()
        case .album(let id):
            AlbumDetailView(albumID: id)
        case .artist(let id, let name):
            ArtistDetailView(artistID: id, artistName: name)
        case .artistSongs(let id, let name):
            ArtistItemsListView(artistID: id, artistName: name, kind: "songs")
        case .artistAlbums(let id, let name):
            ArtistItemsListView(artistID: id, artistName: name, kind: "albums")
        case .localPlaylist(let id):
            LocalPlaylistDetailView(playlistID: id)
        case .personalMix(let id):
            PersonalMixDetailView(mixID: id)
        case .onlinePlaylist(let id):
            OnlinePlaylistDetailView(browseID: id)
        case .podcast(let id):
            PodcastDetailView(podcastID: id)
        case .browse(let id, let title):
            BrowseGridView(browseID: id, title: title)
        case .youTubeBrowse(let id, let title, let params):
            YouTubeBrowseView(browseID: id, title: title, params: params)
        case .localSongs:
            LocalSongsView()
        case .downloads:
            DownloadsView()
        case .autoPlaylist(let kind):
            AutoPlaylistView(kind: kind)
        case .musicRecognition:
            MusicRecognitionView()
        case .login:
            LoginView()
        case .together:
            TogetherView()
        case .historyDetail(let id):
            HistoryDetailView(songID: id)
        }
    }
}

public struct TopAppBarView: View {
    public var newsBadge: Bool = false
    @EnvironmentObject private var env: AppEnvironment

    public var body: some View {
        HStack(spacing: 10) {
            // Morphing badge (Circle → accent while playing)
            ZStack {
                Circle()
                    .fill(env.audio.isPlaying ? env.themeState.accent : Color(uiColor: .secondarySystemBackground))
                    .frame(width: 34, height: 34)
                Image(systemName: "waveform")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(env.audio.isPlaying ? .white : env.themeState.accent)
            }
            Text("Moodify")
                .font(.system(size: 19, weight: .bold))
            Spacer()
            Menu {
                Section {
                    Button {
                        // Profile header → Account (pushed by shell via route)
                        NotificationCenter.default.post(name: .moodifyPushAccount, object: nil)
                    } label: {
                        Label(env.settings.isLoggedIn ? (env.settings.accountName.isEmpty ? "Account" : env.settings.accountName) : "Log in", systemImage: "person.crop.circle")
                    }
                }
                Button { nav(.newReleases) } label: { Label("New Releases", systemImage: "music.note.list") }
                Button { nav(.news) } label: {
                    Label(newsBadge ? "Updates •" : "Updates", systemImage: "arrow.down.circle")
                }
                Button { nav(.history) } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                Button { nav(.settings(nil)) } label: { Label("Settings", systemImage: "gearshape") }
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial, in: Circle())
                    if newsBadge {
                        Circle().fill(env.themeState.accent).frame(width: 9, height: 9)
                            .offset(x: 2, y: -2)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar, ignoresSafeAreaEdges: .top)
    }

    private func nav(_ route: AppRoute) {
        NotificationCenter.default.post(name: .moodifyPushRoute, object: route)
    }
}

public extension Notification.Name {
    static let moodifyPushRoute = Notification.Name("moodify.pushRoute")
    static let moodifyPushAccount = Notification.Name("moodify.pushAccount")
    static let moodifyOpenSearch = Notification.Name("moodify.openSearch")
}

public struct FloatingTabBar: View {
    @Binding public var selectedTab: MainTab
    public var onReselectSearch: () -> Void

    @EnvironmentObject private var env: AppEnvironment

    public init(selectedTab: Binding<MainTab>, onReselectSearch: @escaping () -> Void = {}) {
        self._selectedTab = selectedTab
        self.onReselectSearch = onReselectSearch
    }

    public var body: some View {
        Group {
            if env.settings.navigationBarMode == .appleMusic {
                appleMusicBar
            } else {
                pillBar
            }
        }
        .frame(maxWidth: env.audio.currentSong != nil ? .infinity : 420)
    }

    private var pillBar: some View {
        HStack(spacing: 0) {
            ForEach(MainTab.allCases, id: \.self) { tab in
                Button {
                    if selectedTab == tab, tab == .search {
                        onReselectSearch()
                    }
                    withAnimation(env.settings.disableAnimations ? nil : .spring(response: 0.3, dampingFraction: 0.8)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: selectedTab == tab ? tab.iconFilled : tab.icon)
                            .font(.system(size: 21, weight: selectedTab == tab ? .semibold : .regular))
                            .frame(height: 24)
                        Text(tab.title)
                            .font(.system(size: 11, weight: selectedTab == tab ? .semibold : .regular))
                    }
                    .foregroundStyle(selectedTab == tab ? env.themeState.accent : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .moodifyGlass(style: env.settings.navigationBarBackgroundStyle == .glass ? .glass : (env.settings.navigationBarBackgroundStyle == .blur ? .blur : (env.settings.navigationBarBackgroundStyle == .acrylic ? .acrylic : .theme)))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(env.themeState.accent.opacity(0.10))
                .allowsHitTesting(false)
        )
    }

    private var appleMusicBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                ForEach([MainTab.home, .library], id: \.self) { tab in
                    Button {
                        withAnimation(env.settings.disableAnimations ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { selectedTab = tab }
                    } label: {
                        Image(systemName: selectedTab == tab ? tab.iconFilled : tab.icon)
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(selectedTab == tab ? env.themeState.accent : Color.secondary)
                            .scaleEffect(selectedTab == tab ? 1.08 : 1.0)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                }
            }
            .moodifyGlass(style: .glass)
            Button {
                selectedTab = .search
                onReselectSearch()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 52, height: 52)
                    .moodifyGlass(style: .glass)
            }
            .buttonStyle(.plain)
        }
    }
}
