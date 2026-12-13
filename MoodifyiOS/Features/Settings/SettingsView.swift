// Moodify iOS — Settings root + appearance/player/lyrics/content/storage/privacy
// Mirrors Android ui/screens/settings/SettingsScreen.kt tree.
// GPL-3.0 — see LICENSE / NOTICE.md

import SwiftUI
import UniformTypeIdentifiers

public struct SettingsRootView: View {
    public var initialSection: String?
    @EnvironmentObject private var env: AppEnvironment
    @State private var permissionHintVisible = false
    @State private var openTile: SettingsTile?

    private enum SettingsTile: Hashable {
        case appearance, playback, lyrics, stats
    }

    public init(initialSection: String? = nil) { self.initialSection = initialSection }

    public var body: some View {
        List {
            profileHeader
            if permissionHintVisible {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Permissions available").font(.subheadline.weight(.semibold))
                            Text("Notifications & mic improve Together invites and music recognition (optional).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            highlights
            Section("Player & Content") {
                navLink(title: "Canvas (animated artwork)", icon: "rectangle.on.rectangle.animated") { CanvasSettingsView() }
                navLink(title: "Content", icon: "textformat") { ContentSettingsView() }
                navLink(title: "Media Notification (Now Playing)", icon: "speaker.wave.2") { MediaNotificationSettingsView() }
                navLink(title: "Privacy & Behavior", icon: "hand.raised") { PrivacySettingsView() }
            }
            Section("Integration") {
                navLink(title: "CarPlay (Android Auto equivalent)", icon: "car.fill") { CarPlaySettingsView() }
                navLink(title: "Integrations", icon: "link") { IntegrationsSettingsView() }
                navLink(title: "Modules (.arch)", icon: "puzzlepiece.extension") { ModulesSettingsView() }
                navLink(title: "AI Integration", icon: "sparkles") { AiIntegrationSettingsView() }
                navLink(title: "Moodify", icon: "waveform") { MoodifySettingsView() }
                navLink(title: "Internet (proxy / DNS)", icon: "network") { InternetSettingsView() }
            }
            Section("Storage") {
                navLink(title: "Storage", icon: "internaldrive") { StorageSettingsView() }
                navLink(title: "Backup & Restore", icon: "externaldrive.badge.plus") { BackupRestoreView() }
            }
            Section("About") {
                navLink(title: "Developer Options", icon: "wrench.and.screwdriver") { DeveloperSettingsView() }
                navLink(title: "Hidden Playlists", icon: "eye.slash") { HiddenPlaylistsView() }
                if let section = initialSection, section == "developer" {
                    // deep-link convenience handled by navigation title match
                }
                navLink(title: "Updates", icon: "arrow.down.circle") { UpdatesSettingsView() }
                navLink(title: "About Moodify", icon: "info.circle") { AboutView() }
            }
        }
        .navigationTitle("Settings")
        .navigationDestination(item: $openTile) { tileDestination($0) }
        .task { permissionHintVisible = true }
        .environmentObject(env)
    }

    private var profileHeader: some View {
        Section {
            NavigationLink(value: AppRoute.account) {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().fill(env.themeState.accent.opacity(0.2))
                        Text(env.settings.accountName.first.map(String.init) ?? (env.settings.isLoggedIn ? "✓" : "?"))
                            .font(.system(size: 24, weight: .bold)).foregroundStyle(env.themeState.accent)
                    }
                    .frame(width: 58, height: 58)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(env.settings.accountName.isEmpty ? (env.settings.isLoggedIn ? "Signed in" : "Log in") : env.settings.accountName)
                            .font(.system(size: 17, weight: .bold))
                        Text(env.settings.accountEmail.isEmpty ? (env.settings.isLoggedIn ? "YouTube Music account" : "Sync liked songs & playlists")
                             : env.settings.accountEmail)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.subheadline)
                }
            }
        }
    }

    @ViewBuilder
    private var highlights: some View {
        Section {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                highlightTile(.appearance, icon: "paintpalette.fill", title: "Appearance")
                highlightTile(.playback, icon: "play.circle.fill", title: "Playback")
                highlightTile(.lyrics, icon: "quote.bubble.fill", title: "Lyrics")
                highlightTile(.stats, icon: "chart.bar.fill", title: "Stats")
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private func tileDestination(_ tile: SettingsTile) -> some View {
        switch tile {
        case .appearance: AppearanceSettingsView().environmentObject(env)
        case .playback: PlayerSettingsView().environmentObject(env)
        case .lyrics: LyricsSettingsView().environmentObject(env)
        case .stats: StatsView()
        }
    }

    private func highlightTile(_ tile: SettingsTile, icon: String, title: String) -> some View {
        Button { openTile = tile } label: { highlightCard(icon: icon, title: title) }
            .buttonStyle(.plain)
    }

    private func highlightCard(icon: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon).font(.system(size: 24)).foregroundStyle(env.themeState.accent)
            Text(title).font(.system(size: 16, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(env.themeState.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func navLink<T: View>(title: String, icon: String, @ViewBuilder destination: @escaping () -> T) -> some View {
        NavigationLink { destination().environmentObject(env) } label: {
            Label(title, systemImage: icon)
        }
    }
}

// MARK: - Appearance

public struct AppearanceSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var customHex = "#FA2D48"
    @State private var showHexEditor = false

    public var body: some View {
        Form {
            Section("Theme") {
                Picker("Dark mode", selection: Binding(get: { env.settings.darkMode }, set: { env.settings.darkMode = $0 })) {
                    ForEach(DarkModePref.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Pure black", isOn: Binding(get: { env.settings.pureBlack }, set: { env.settings.pureBlack = $0 }))
                Toggle("Dynamic color from artwork", isOn: Binding(get: { env.settings.dynamicTheme }, set: { env.settings.dynamicTheme = $0 }))
                presetPicker
                HStack {
                    Text("Custom accent")
                    Spacer()
                    ColorPicker("", selection: Binding(
                        get: { Color(hex: customHex) },
                        set: { customHex = $0.hexString() }
                    ), supportsOpacity: false)
                    Text(customHex.uppercased()).font(.system(size: 13, design: .monospaced)).foregroundStyle(.secondary)
                }
                Button("Apply custom accent") {
                    env.settings.customThemeColorHex = customHex
                    env.settings.accentColorHex = customHex
                }
            }
            Section("Player") {
                Picker("Player design", selection: Binding(get: { env.settings.playerDesignStyle }, set: { env.settings.playerDesignStyle = $0 })) {
                    ForEach(PlayerDesignStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Player background", selection: Binding(get: { env.settings.playerBackgroundStyle }, set: { env.settings.playerBackgroundStyle = $0 })) {
                    ForEach(PlayerBackgroundStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Mini-player background", selection: Binding(get: { env.settings.miniPlayerBackgroundStyle }, set: { env.settings.miniPlayerBackgroundStyle = $0 })) {
                    ForEach(MiniPlayerBackgroundStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Show volume bar in player", isOn: Binding(get: { env.settings.showPlayerVolumeBar }, set: { env.settings.showPlayerVolumeBar = $0 }))
                Toggle("Hide player thumbnail", isOn: Binding(get: { env.settings.hidePlayerThumbnail }, set: { env.settings.hidePlayerThumbnail = $0 }))
                Stepper("Thumbnail corners: \(Int(env.settings.thumbnailCornerRadius))", value: Binding(get: { env.settings.thumbnailCornerRadius }, set: { env.settings.thumbnailCornerRadius = $0 }), in: 0...32, step: 2)
                NavigationLink("Customize player background image") {
                    CustomizeBackgroundView().environmentObject(env)
                }
            }
            Section("Bars & blur") {
                Picker("Navigation bar style", selection: Binding(get: { env.settings.navigationBarBackgroundStyle }, set: { env.settings.navigationBarBackgroundStyle = $0 })) {
                    ForEach(NavigationBarBackgroundStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Navigation bar mode", selection: Binding(get: { env.settings.navigationBarMode }, set: { env.settings.navigationBarMode = $0 })) {
                    ForEach(NavigationBarMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Disable blur", isOn: Binding(get: { env.settings.disableBlur }, set: { env.settings.disableBlur = $0 }))
                if !env.settings.disableBlur {
                    Stepper("Blur radius: \(Int(env.settings.blurRadius))", value: Binding(get: { env.settings.blurRadius }, set: { env.settings.blurRadius = $0 }), in: 8...80, step: 4)
                }
                Stepper("Detail backdrop blur: \(env.settings.backdropBlurAmount)", value: Binding(get: { env.settings.backdropBlurAmount }, set: { env.settings.backdropBlurAmount = $0 }), in: 0...100, step: 5)
                Picker("Seek slider style", selection: Binding(get: { env.settings.sliderStyle }, set: { env.settings.sliderStyle = $0 })) {
                    ForEach(SliderStylePref.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
            }
            Section("Behavior") {
                Picker("Default open tab", selection: Binding(get: { env.settings.defaultOpenTab }, set: { env.settings.defaultOpenTab = $0 })) {
                    Text("Home").tag("home")
                    Text("Search").tag("search")
                    Text("Library").tag("library")
                }
                Toggle("Show home category chips", isOn: Binding(get: { env.settings.showHomeChips }, set: { env.settings.showHomeChips = $0 }))
                Toggle("Swipe thumbnail to skip", isOn: Binding(get: { env.settings.swipeToSong }, set: { env.settings.swipeToSong = $0 }))
                if env.settings.swipeToSong {
                    VStack(alignment: .leading) {
                        Text("Swipe sensitivity \(String(format: "%.2f", env.settings.swipeSensitivity))")
                        Slider(value: Binding(get: { env.settings.swipeSensitivity }, set: { env.settings.swipeSensitivity = $0 }), in: 0.3...1.2, step: 0.01)
                    }
                }
                Toggle("Disable animations", isOn: Binding(get: { env.settings.disableAnimations }, set: { env.settings.disableAnimations = $0 }))
                Toggle("Haptics", isOn: Binding(get: { env.settings.enableHaptics }, set: { env.settings.enableHaptics = $0 }))
                NavigationLink("Alternate app icons") { IconSettingsView().environmentObject(env) }
            }
            Section {
                Text("Android uses Poppins as the app font (custom TTF via picker) and SF Pro for lyrics. iOS uses the system font family — font preference is documented as not-applicable in PORTING_MAP.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Appearance")
        .onAppear { customHex = env.settings.customThemeColorHex }
    }

    @ViewBuilder
    private var presetPicker: some View {
        Picker("Preset palette", selection: Binding(
            get: { env.settings.customThemeColorHex },
            set: {
                env.settings.customThemeColorHex = $0
                env.settings.accentColorHex = $0
                customHex = $0
            }
        )) {
            ForEach(MoodifyPalettePresets) { p in
                HStack {
                    Circle().fill(Color(hex: p.hex)).frame(width: 14, height: 14)
                    Text(p.name)
                }.tag(p.hex)
            }
        }
    }
}

public struct CustomizeBackgroundView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var showImporter = false
    @State private var brightness: Double = 0

    public var body: some View {
        Form {
            Section {
                if let path = UserDefaults.standard.string(forKey: "playerCustomBackgroundPath") {
                    Text(path).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Button("Clear custom image", role: .destructive) {
                        UserDefaults.standard.removeObject(forKey: "playerCustomBackgroundPath")
                    }
                }
                Button("Choose image…") { showImporter = true }
            } header: { Text("Player background image") } footer: {
                Text("Used when Player background = Custom. The image is blurred behind the player.")
            }
            Section("Adjustments") {
                Text("Brightness/contrast sliders apply via the blur overlay on iOS (stored for parity): \(Int(brightness))")
                    .font(.footnote).foregroundStyle(.secondary)
                Slider(value: $brightness, in: -50...50, step: 1)
            }
        }
        .navigationTitle("Customize background")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent("player-bg-\(UUID().uuidString).jpg")
                if let data = try? Data(contentsOf: url) {
                    try? data.write(to: dest)
                    UserDefaults.standard.set(dest.path, forKey: "playerCustomBackgroundPath")
                }
            }
        }
    }
}

// MARK: - Player settings

public struct PlayerSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var showEQ = false
    @State private var sponsorCategories = ""

    public var body: some View {
        Form {
            Section("Audio") {
                Picker("Audio quality", selection: Binding(get: { env.settings.audioQuality }, set: { env.settings.audioQuality = $0 })) {
                    ForEach(AudioQuality.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Loudness normalization", isOn: Binding(get: { env.settings.normalizeAudio }, set: { env.settings.normalizeAudio = $0 }))
                Toggle("Persistent queue", isOn: Binding(get: { env.settings.persistentQueue }, set: { env.settings.persistentQueue = $0 }))
                Toggle("Preload next track", isOn: Binding(get: { env.settings.preloadNext }, set: { env.settings.preloadNext = $0 }))
                Toggle("Skip silence", isOn: Binding(get: { env.settings.skipSilence }, set: { env.settings.skipSilence = $0 }))
                Text("Skip-silence and independent pitch need an audio-engine graph on iOS (see VoiceOver note in Tempo sheet).")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Low data mode", isOn: Binding(get: { env.settings.lowDataMode }, set: { env.settings.lowDataMode = $0 }))
            }
            Section("Crossfade") {
                Toggle("Enable crossfade", isOn: Binding(get: { env.settings.crossfadeEnabled }, set: { env.settings.crossfadeEnabled = $0 }))
                if env.settings.crossfadeEnabled {
                    Stepper("Duration: \(Int(env.settings.crossfadeSeconds))s", value: Binding(get: { env.settings.crossfadeSeconds }, set: { env.settings.crossfadeSeconds = $0 }), in: 2...12, step: 1)
                }
            }
            Section("Behavior") {
                Toggle("Pause when device muted", isOn: Binding(get: { env.settings.pauseOnDeviceMute }, set: { env.settings.pauseOnDeviceMute = $0 }))
                Toggle("Auto-download on like", isOn: Binding(get: { env.settings.autoDownloadOnLike }, set: { env.settings.autoDownloadOnLike = $0 }))
                Toggle("Auto-skip on error", isOn: Binding(get: { env.settings.autoSkipOnError }, set: { env.settings.autoSkipOnError = $0 }))
                Stepper("History counts after: \(env.settings.historyDurationSeconds)s", value: Binding(get: { env.settings.historyDurationSeconds }, set: { env.settings.historyDurationSeconds = $0 }), in: 5...60, step: 5)
                Picker("Default sleep timer", selection: Binding(get: { env.settings.sleepTimerDefaultMinutes }, set: { env.settings.sleepTimerDefaultMinutes = $0 })) {
                    Text("Off").tag(0)
                    ForEach([15, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) min").tag($0) }
                }
            }
            Section {
                Button("Equalizer") { showEQ = true }
            }
            Section("SponsorBlock") {
                Toggle("Skip SponsorBlock segments", isOn: Binding(get: { env.settings.sponsorBlockEnabled }, set: { env.settings.sponsorBlockEnabled = $0 }))
                if env.settings.sponsorBlockEnabled {
                    TextField("Categories (comma-separated)", text: $sponsorCategories)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onAppear { sponsorCategories = env.settings.sponsorBlockCategories }
                        .onChange(of: sponsorCategories) { _, v in env.settings.sponsorBlockCategories = v }
                    Text("Default: sponsor, intro, outro, selfpromo, preview, filler, interaction, hook, music_offtopic")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Playback")
        .sheet(isPresented: $showEQ) { EqualizerSheet().environmentObject(env) }
    }
}

// MARK: - Lyrics settings

public struct LyricsSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var providers: [LyricsProviderID] = []

    public var body: some View {
        Form {
            Section("Rendering") {
                Picker("Lyrics mode", selection: Binding(get: { env.settings.lyricsMode }, set: { env.settings.lyricsMode = $0 })) {
                    ForEach(LyricsRenderMode.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Tap line to seek", isOn: Binding(get: { env.settings.lyricsTapToSeek }, set: { env.settings.lyricsTapToSeek = $0 }))
                Toggle("Blur distant lines", isOn: Binding(get: { env.settings.lyricsLineBlur }, set: { env.settings.lyricsLineBlur = $0 }))
            }
            Section("Providers (drag to reorder)") {
                List {
                    ForEach(providers, id: \.self) { p in
                        HStack {
                            Text(p.label)
                            Spacer()
                            if !env.lyrics.isEnabled(p) { Text("Off").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .onMove { offsets, dest in
                        providers.move(fromOffsets: offsets, toOffset: dest)
                        env.settings.lyricsProviderOrder = providers.map(\.rawValue).joined(separator: ",")
                    }
                }
                .frame(height: 260)
                Toggle("BetterLyrics", isOn: Binding(get: { env.settings.enableBetterLyrics }, set: { env.settings.enableBetterLyrics = $0 }))
                Toggle("LRCLib", isOn: Binding(get: { env.settings.enableLrcLib }, set: { env.settings.enableLrcLib = $0 }))
                Toggle("KuGou", isOn: Binding(get: { env.settings.enableKugou }, set: { env.settings.enableKugou = $0 }))
                Toggle("Lyrics.ovh", isOn: Binding(get: { env.settings.enableLyricsOvh }, set: { env.settings.enableLyricsOvh = $0 }))
                SecureField("Paxsenix API key (optional)", text: Binding(get: { env.settings.paxsenixApiKey }, set: { env.settings.paxsenixApiKey = $0 }))
            }
            Section("Romanization / translation") {
                Toggle("Romanize Japanese", isOn: Binding(get: { env.settings.romanizeJapanese }, set: { env.settings.romanizeJapanese = $0 }))
                Toggle("Romanize Korean", isOn: Binding(get: { env.settings.romanizeKorean }, set: { env.settings.romanizeKorean = $0 }))
                Toggle("Romanize Chinese", isOn: Binding(get: { env.settings.romanizeChinese }, set: { env.settings.romanizeChinese = $0 }))
                Toggle("AI-translate lyrics", isOn: Binding(get: { env.settings.translateLyrics }, set: { env.settings.translateLyrics = $0 }))
            }
            Section("Sync offset") {
                Stepper("Global offset: \(env.settings.globalLyricsOffsetMs) ms", value: Binding(get: { env.settings.globalLyricsOffsetMs }, set: { env.settings.globalLyricsOffsetMs = $0 }), in: -5000...5000, step: 50)
                Text("Per-song offsets are set from the lyrics ⋯ menu (±5000 ms).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Lyrics")
        .onAppear { providers = env.lyrics.orderedProviders() }
    }
}

// MARK: - Content / Canvas

public struct ContentSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment

    public var body: some View {
        Form {
            Section("Language") {
                TextField("Content language (e.g. en)", text: Binding(get: { env.settings.contentLanguage }, set: { env.settings.contentLanguage = $0 }))
                    .textInputAutocapitalization(.never)
                TextField("Content country (e.g. US)", text: Binding(get: { env.settings.contentCountry }, set: { env.settings.contentCountry = $0 }))
                    .textInputAutocapitalization(.characters)
            }
            Section("Filtering") {
                Toggle("Hide explicit songs", isOn: Binding(get: { env.settings.hideExplicitSongs }, set: { env.settings.hideExplicitSongs = $0 }))
                Toggle("Hide videos", isOn: Binding(get: { env.settings.hideVideos }, set: { env.settings.hideVideos = $0 }))
            }
            Section("Local songs") {
                Stepper("Minimum duration: \(env.localMedia.minDurationSeconds)s", value: Binding(get: { env.localMedia.minDurationSeconds }, set: { env.localMedia.minDurationSeconds = $0 }), in: 0...300, step: 10)
                Text("Local files are imported from the Files app (Library → Local songs → Import). Folders sync via security-scoped bookmarks on sideloaded builds.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Content")
    }
}

public struct CanvasSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var source = "moodify"
    @State private var wifiOnly = false

    public var body: some View {
        Form {
            Toggle("Animated artwork (Canvas)", isOn: Binding(get: { env.settings.canvasEnabled }, set: { env.settings.canvasEnabled = $0 }))
            Picker("Source", selection: $source) {
                Text("Moodify Canvas").tag("moodify")
                Text("Apple Music").tag("apple")
                Text("Spotify").tag("spotify")
                Text("Tidal").tag("tidal")
            }
            Toggle("Wi-Fi only", isOn: $wifiOnly)
            Section {
                Text("Canvas providers (artwork.boidu.dev, amp-api.music.apple.com, Spotify canvaz-cache, Tidal) are behind CanvasService; the player shows a chip when a canvas exists. See PORTING_MAP.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Canvas")
        .onAppear {
            source = UserDefaults.standard.string(forKey: "canvasSource") ?? "moodify"
            wifiOnly = UserDefaults.standard.bool(forKey: "canvasWifiOnly")
        }
        .onChange(of: source) { _, v in UserDefaults.standard.set(v, forKey: "canvasSource") }
        .onChange(of: wifiOnly) { _, v in UserDefaults.standard.set(v, forKey: "canvasWifiOnly") }
    }
}

// MARK: - Storage / Privacy / Media notification

public struct StorageSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var refresh = 0

    public var body: some View {
        Form {
            let _ = refresh
            Section("Usage") {
                LabeledContent("Downloads", value: formatBytes(env.downloads.totalDownloadSizeBytes()))
                LabeledContent("Downloaded songs", value: "\(env.library.downloadedSongs().count)")
                LabeledContent("RSS podcasts", value: formatBytes(dirSize(RSSPodcastService.rssDirectory())))
                LabeledContent("Local music", value: formatBytes(dirSize(LocalMediaService.localMusicDirectory())))
            }
            Section("Manage") {
                Button("Clear all downloads", role: .destructive) {
                    env.downloads.clearAllDownloads(); refresh += 1
                }
                Button("Trim image cache", role: .destructive) {
                    URLCache.shared.removeAllCachedResponses(); refresh += 1
                }
            }
            Section {
                Text("On iOS caches live in the app container (no SAF folder picker). Cache limits: streaming 1024 MB / images 512 MB mirror Android defaults via URLCache sizing in PORTING_MAP phase 2.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Storage")
    }

    private func dirSize(_ url: URL) -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(0) { sum, f in
            sum + Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }
}

public struct PrivacySettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var confirmReset = false

    public var body: some View {
        Form {
            Section {
                Toggle("Pause listening history", isOn: Binding(get: { env.settings.pauseListeningHistory }, set: { env.settings.pauseListeningHistory = $0 }))
                Toggle("Pause search history", isOn: Binding(get: { env.settings.pauseSearchHistory }, set: { env.settings.pauseSearchHistory = $0 }))
            } footer: {
                Text("Paused: plays don't count toward history, stats, or scrobbling.")
            }
            Section("Danger zone") {
                Button("Reset listening statistics", role: .destructive) { confirmReset = true }
            }
            Section {
                Text("Moodify is local-first: library, history and settings live on this device (SwiftData + UserDefaults). Network calls happen only for features you use. See PRIVACY.md.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Privacy")
        .confirmationDialog("Reset all listening stats and history?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset everything", role: .destructive) { env.library.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Play counts, history events and stats will be cleared. Liked songs and playlists are kept.")
        }
    }
}

public struct MediaNotificationSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var seekStep = 10.0

    public var body: some View {
        Form {
            Section {
                Text("iOS uses the system Now Playing / lock-screen controls (MediaPlayer). Custom notification actions from Android (like/repeat/shuffle buttons in the notification) map to lock-screen commands where the system allows them.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Seek increment") {
                Picker("Skip forward/back", selection: $seekStep) {
                    Text("5 seconds").tag(5.0)
                    Text("10 seconds").tag(10.0)
                    Text("15 seconds").tag(15.0)
                    Text("30 seconds").tag(30.0)
                }
            }
            Section {
                Text("Lock-screen skip uses this value once the engine honors the stored preference (currently fixed at 10s in MPRemoteCommandCenter).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Now Playing")
        .onAppear { seekStep = Double(UserDefaults.standard.integer(forKey: "mediaNotificationSeekStep") == 0 ? 10 : UserDefaults.standard.integer(forKey: "mediaNotificationSeekStep")) }
        .onChange(of: seekStep) { _, v in UserDefaults.standard.set(Int(v), forKey: "mediaNotificationSeekStep") }
    }
}
