// Moodify iOS — Integrations / Backup / Modules / Developer / About settings
// Mirrors Android settings/{integration,ai,moodify,internet,lastfm,discord,backup,modules,...}
// GPL-3.0 — see LICENSE / NOTICE.md

import SwiftUI
import UniformTypeIdentifiers
import SafariServices

// MARK: - Integrations hub

public struct IntegrationsSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment

    public var body: some View {
        Form {
            Section("Scrobbling") {
                NavigationLink("Last.fm") { LastFMSettingsView().environmentObject(env) }
                NavigationLink("ListenBrainz") { ListenBrainzSettingsView().environmentObject(env) }
            }
            Section("Presence & sync") {
                NavigationLink("Discord Rich Presence") { DiscordSettingsView().environmentObject(env) }
                NavigationLink("Spotify") { SpotifySettingsView().environmentObject(env) }
                Toggle("Show Spotify playlists in Library", isOn: Binding(get: { env.settings.showSpotifyPlaylists }, set: { env.settings.showSpotifyPlaylists = $0 }))
            }
            Section("Together") {
                NavigationLink("Music Together") { TogetherView().environmentObject(env) }
            }
        }
        .navigationTitle("Integrations")
    }
}

public struct ListenBrainzSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    public var body: some View {
        Form {
            SecureField("ListenBrainz token", text: Binding(get: { env.settings.listenBrainzToken }, set: { env.settings.listenBrainzToken = $0 }))
            Text("Get a token at listenbrainz.org/profile. Plays are submitted as playing_now + single listens, honoring paused history.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("ListenBrainz")
    }
}

// MARK: - Last.fm

public struct LastFMSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var authToken = ""
    @State private var isWorking = false
    @State private var message: String?

    public var body: some View {
        Form {
            Section {
                Toggle("Enable Last.fm scrobbling", isOn: Binding(get: { env.settings.lastFmEnabled }, set: { env.settings.lastFmEnabled = $0 }))
                TextField("API key (blank = moodify fallback)", text: Binding(get: { env.settings.lastFmApiKey }, set: { env.settings.lastFmApiKey = $0 }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("API secret", text: Binding(get: { env.settings.lastFmSecret }, set: { env.settings.lastFmSecret = $0 }))
            }
            Section("Connect") {
                if env.scrobbling.lastFmReady {
                    LabeledContent("Connected as", value: env.scrobbling.lastFmUsername)
                    Button("Disconnect", role: .destructive) { env.scrobbling.disconnectLastFm() }
                } else {
                    Button {
                        Task { await startAuth() }
                    } label: {
                        if isWorking { ProgressView() } else { Text("Authorize on Last.fm") }
                    }
                    .disabled(isWorking)
                    if !authToken.isEmpty {
                        TextField("Paste token here if the redirect didn't return", text: $authToken)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Complete authorization") {
                            Task { await complete() }
                        }
                    }
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Text("Scrobble rule (Android ScrobbleManager): songs ≥30s scrobble at min(50% × duration, 180s). Now Playing updates on track start.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Last.fm")
        .onOpenURL { url in
            // last.fm redirects to the API key page with ?token=… in some flows; handle paste manually.
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let token = comps.queryItems?.first(where: { $0.name == "token" })?.value {
                authToken = token
                Task { await complete() }
            }
        }
    }

    private func startAuth() async {
        isWorking = true
        defer { isWorking = false }
        do {
            let res = try await env.scrobbling.fetchAuthURL()
            authToken = res.token
            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
                let safari = SFSafariViewController(url: res.url)
                root.present(safari, animated: true)
            }
            message = "After approving, tap “Complete authorization”."
        } catch {
            message = error.localizedDescription
        }
    }
    private func complete() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await env.scrobbling.completeAuth(token: authToken)
            message = "Connected as \(env.scrobbling.lastFmUsername)"
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - Discord

public struct DiscordSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var name = "Moodify"
    @State private var details = ""
    @State private var state = ""
    @State private var message: String?

    public var body: some View {
        Form {
            Section {
                Toggle("Enable Discord Rich Presence", isOn: Binding(get: { env.settings.discordEnabled }, set: { env.settings.discordEnabled = $0 }))
                SecureField("Discord access token (sideload)", text: Binding(get: { env.settings.discordAccessToken }, set: { env.settings.discordAccessToken = $0 }))
                Text("Android uses OAuth → gateway WebSocket with app id 1471077862894207160. On iOS paste a user OAuth token (identify scope) in the debug build, or leave blank to disable.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Authorize in browser") {
                    if let url = URL(string: "https://discord.com/oauth2/authorize?client_id=1471077862894207160&redirect_uri=discord-1471077862894207160%3A%2F%2Fauth&response_type=code&scope=identify") {
                        UIApplication.shared.open(url)
                    }
                }
                Toggle("Show when paused", isOn: Binding(get: { env.settings.discordShowWhenPaused }, set: { env.settings.discordShowWhenPaused = $0 }))
            }
            Section("Activity template") {
                TextField("Activity name", text: $name)
                TextField("Details (default: song title)", text: $details)
                TextField("State (default: artist)", text: $state)
            }
            Section {
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                Button("Reconnect presence") {
                    env.disconnectDiscord()
                    env.connectDiscordIfEnabled()
                    message = "Reconnecting…"
                }
                .disabled(!env.discord.isEnabled)
            }
        }
        .navigationTitle("Discord")
        .onAppear {
            name = UserDefaults.standard.string(forKey: "discordActivityName") ?? "Moodify"
            details = UserDefaults.standard.string(forKey: "discordActivityDetails") ?? ""
            state = UserDefaults.standard.string(forKey: "discordActivityState") ?? ""
        }
        .onChange(of: name) { _, v in UserDefaults.standard.set(v, forKey: "discordActivityName") }
        .onChange(of: details) { _, v in UserDefaults.standard.set(v, forKey: "discordActivityDetails") }
        .onChange(of: state) { _, v in UserDefaults.standard.set(v, forKey: "discordActivityState") }
    }
}

// MARK: - Spotify settings

public struct SpotifySettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var showWebAuth = false
    @State private var message: String?

    public var body: some View {
        Form {
            Section {
                if env.spotify.isConnected {
                    LabeledContent("Connected as", value: env.spotify.accountName ?? "Spotify user")
                    Button("Disconnect Spotify", role: .destructive) { env.spotify.disconnect() }
                } else if env.spotify.hasClientID {
                    Button("Connect Spotify") {
                        if let url = env.spotify.authorizeURL() {
                            UIApplication.shared.open(url)
                            message = "Complete sign-in in the browser; you'll return here via the moodify-spotify:// redirect."
                        }
                    }
                } else {
                    Text("Add SPOTIFY_CLIENT_ID (and register the moodify-spotify://callback redirect) in Info.plist / Config to enable Spotify. See docs/PORTING_MAP.md.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Text("Android scrapes sp_dc cookies into a reverse-engineered client; iOS uses the official Web API + PKCE OAuth (documented deviation). Playlists resolve to YouTube Music streams via the shared matcher.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Spotify")
        .onOpenURL { url in
            if url.scheme == "moodify-spotify" {
                Task {
                    do {
                        try await env.spotify.handleRedirect(url: url)
                        message = "Connected ✓"
                    } catch { message = error.localizedDescription }
                }
            }
        }
    }
}

// MARK: - AI integration

public struct AiIntegrationSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var isValidating = false
    @State private var validationMessage: String?

    public var body: some View {
        Form {
            Picker("Provider", selection: Binding(get: { env.settings.aiProvider }, set: { env.settings.aiProvider = $0 })) {
                ForEach(AIProviderKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if env.settings.aiProvider != .none {
                TextField("Endpoint base URL", text: Binding(get: { env.settings.aiEndpoint }, set: { env.settings.aiEndpoint = $0 }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("API key", text: Binding(get: { env.settings.aiApiKey }, set: { env.settings.aiApiKey = $0 }))
                TextField("Model (blank = provider default)", text: Binding(get: { env.settings.aiModel }, set: { env.settings.aiModel = $0 }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("Default endpoint: \(env.settings.aiProvider.defaultBaseURL.isEmpty ? "—" : env.settings.aiProvider.defaultBaseURL)")
                    .font(.caption).foregroundStyle(.secondary)
                Button {
                    isValidating = true
                    Task {
                        let ok = await env.ai.validate()
                        validationMessage = ok ? "✓ Provider responded" : "✗ Couldn't reach provider — check endpoint/key/model"
                        isValidating = false
                    }
                } label: {
                    if isValidating { ProgressView() } else { Text("Validate") }
                }
                if let validationMessage {
                    Text(validationMessage).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Text("Powers Prompt playlists, DJ intros, lyric translation and the AI content filter. Groq works as Custom: endpoint https://api.groq.com/openai/v1, model openai/gpt-oss-120b.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("AI Integration")
    }
}

// MARK: - Moodify settings

public struct MoodifySettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var showClearDJ = false

    public var body: some View {
        Form {
            Section("DJ Session") {
                Toggle("Speak DJ intros (TTS)", isOn: Binding(get: { env.settings.djTTSEnabled }, set: { env.settings.djTTSEnabled = $0 }))
                Button("Clear DJ history", role: .destructive) { showClearDJ = true }
            }
            Section("Podcasts") {
                Toggle("Auto-download latest RSS episode", isOn: Binding(get: { env.settings.podcastAutoDownload }, set: { env.settings.podcastAutoDownload = $0 }))
            }
            Section("Catalogs") {
                TextField("Jamendo client ID (free at jamendo.com)", text: Binding(get: { env.settings.jamendoClientID }, set: { env.settings.jamendoClientID = $0 }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Together bearer token", text: Binding(get: { env.settings.togetherBearerToken }, set: { env.settings.togetherBearerToken = $0 }))
            }
            Section {
                NavigationLink(value: AppRoute.deezer) { Label("Open Deezer", systemImage: "chart.bar.fill") }
                NavigationLink(value: AppRoute.catalogs) { Label("Open Catalogs", systemImage: "square.grid.2x2.fill") }
                NavigationLink(value: AppRoute.rssPodcasts) { Label("Open RSS Podcasts", systemImage: "rss") }
            }
        }
        .navigationTitle("Moodify")
        .confirmationDialog("Clear DJ skip history?", isPresented: $showClearDJ, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { env.dj.clearDJHistory() }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - Internet

public struct InternetSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment

    public var body: some View {
        Form {
            Section("Proxy") {
                TextField("Proxy host", text: Binding(get: { env.settings.proxyHost }, set: { env.settings.proxyHost = $0 }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Stepper("Proxy port: \(env.settings.proxyPort)", value: Binding(get: { env.settings.proxyPort }, set: { env.settings.proxyPort = $0 }), in: 0...65535, step: 1)
            }
            Section("DNS over HTTPS") {
                TextField("Custom DoH URL (optional)", text: Binding(get: { env.settings.dohURL }, set: { env.settings.dohURL = $0 }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Section {
                Text("URLSession honors system proxies; a per-app proxy/DoH override is limited on iOS (documented in PORTING_MAP). Stream bypass for googlevideo is the default.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Internet")
    }
}

// MARK: - CarPlay settings

public struct CarPlaySettingsView: View {
    @State private var onlineRecs = true
    @State private var voiceSearch = true
    @State private var localSongs = true
    @State private var primaryAction = "like"
    @State private var secondaryAction = "radio"

    public var body: some View {
        Form {
            Section {
                Toggle("Online recommendations", isOn: $onlineRecs)
                Toggle("Voice search", isOn: $voiceSearch)
                Toggle("Local songs", isOn: $localSongs)
            }
            Section("Primary / secondary actions") {
                Picker("Primary", selection: $primaryAction) {
                    Text("Like").tag("like"); Text("Start radio").tag("radio"); Text("Shuffle").tag("shuffle"); Text("Repeat").tag("repeat"); Text("None").tag("none")
                }
                Picker("Secondary", selection: $secondaryAction) {
                    Text("Like").tag("like"); Text("Start radio").tag("radio"); Text("Shuffle").tag("shuffle"); Text("Repeat").tag("repeat"); Text("None").tag("none")
                }
            }
            Section {
                Text("CarPlay mirrors the Android Auto tree (Home quick picks, Library playlists, Liked, Downloaded, Recent, Search). The CarPlay capability/entitlement must be enabled for your app ID in Xcode (Apple approval for distribution; sideload/personal teams can request it for development).")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("CarPlay")
        .onAppear {
            onlineRecs = UserDefaults.standard.object(forKey: "carOnlineRecommendations") as? Bool ?? true
            voiceSearch = UserDefaults.standard.object(forKey: "carVoiceSearch") as? Bool ?? true
            localSongs = UserDefaults.standard.object(forKey: "carLocalSongs") as? Bool ?? true
        }
        .onChange(of: onlineRecs) { _, v in UserDefaults.standard.set(v, forKey: "carOnlineRecommendations") }
        .onChange(of: voiceSearch) { _, v in UserDefaults.standard.set(v, forKey: "carVoiceSearch") }
        .onChange(of: localSongs) { _, v in UserDefaults.standard.set(v, forKey: "carLocalSongs") }
    }
}

// MARK: - Backup & restore

public struct BackupRestoreView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var categories: Set<BackupCategory> = [.library, .settings]
    @State private var isWorking = false
    @State private var message: String?
    @State private var showImporter = false
    @State private var pendingPlan: BackupManager.RestorePlan?
    @State private var progressText: String?
    @State private var shareURL: URL?

    public var body: some View {
        Form {
            Section("Create backup") {
                ForEach(BackupCategory.allCases, id: \.self) { cat in
                    Toggle(cat.label, isOn: Binding(
                        get: { categories.contains(cat) },
                        set: { on in if on { categories.insert(cat) } else { categories.remove(cat) } }
                    ))
                }
                Button {
                    Task { await createBackup() }
                } label: {
                    if isWorking { ProgressView() } else { Text("Create .backup file") }
                }
                .disabled(categories.isEmpty || isWorking)
                if let path = shareURL {
                    ShareLink(item: URL(fileURLWithPath: path.path)) {
                        Label("Share backup", systemImage: "square.and.arrow.up")
                    }
                }
            }
            Section("Restore") {
                Button("Choose backup file…") { showImporter = true }
                if let plan = pendingPlan {
                    Text(plan.hasManifest ? "✓ Manifest verified (\(plan.manifest?.entries.count ?? 0) entries)" : "Legacy backup (no manifest) — will restore without verification")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Restore library + settings now") {
                        Task { await applyRestore() }
                    }
                    .buttonStyle(.borderedProminent).tint(env.themeState.accent)
                }
                if let progressText { Text(progressText).font(.footnote).foregroundStyle(.secondary) }
            }
            Section("Scheduled backups") {
                Toggle("Scheduled daily backup", isOn: Binding(get: { env.settings.scheduledBackupEnabled }, set: { env.settings.scheduledBackupEnabled = $0 }))
                if !env.settings.lastBackupDateISO.isEmpty {
                    LabeledContent("Last backup", value: env.settings.lastBackupDateISO)
                }
                Button("Run scheduled backup now") {
                    Task {
                        do {
                            let url = try env.backup.runScheduledBackup(to: env.backupScheduledDirectory())
                            message = "Saved \(url.lastPathComponent)"
                        } catch { message = error.localizedDescription }
                    }
                }
            }
            if let message {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            Section {
                Text("Verified format: ZIP + manifest.json (SHA-256 per entry, verified before anything is applied — same as Android). Legacy backups without a manifest still restore.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Backup & Restore")
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .zip]) { result in
            if case .success(let url) = result {
                Task { await planRestore(url: url) }
            }
        }
    }

    private func createBackup() async {
        isWorking = true
        defer { isWorking = false }
        do {
            let data = try env.backup.createBackup(categories: categories)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("moodify-backup-\(BackupManager.dateStamp()).backup")
            try data.write(to: url, options: .atomic)
            shareURL = url
            UserDefaults.standard.set(Date(), forKey: "lastBackupDate")
            env.settings.lastBackupDateISO = ISO8601DateFormatter().string(from: Date())
            message = "Backup created (\(formatBytes(Int64(data.count)))). Tap Share to save it."
        } catch {
            message = error.localizedDescription
        }
    }

    private func planRestore(url: URL) async {
        isWorking = true
        defer { isWorking = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            pendingPlan = try env.backup.planRestore(data: data)
            progressText = "Ready to restore."
        } catch {
            pendingPlan = nil
            progressText = nil
            message = error.localizedDescription
        }
    }

    private func applyRestore() async {
        guard let plan = pendingPlan else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            progressText = "Applying…"
            try env.backup.applyRestore(plan: plan, categories: categories.isEmpty ? [.library, .settings] : categories)
            progressText = "Restore complete. Restart the app for settings to fully reload."
            pendingPlan = nil
        } catch {
            progressText = nil
            message = error.localizedDescription
        }
    }
}

// MARK: - Modules settings

public struct ModulesSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var showImporter = false
    @State private var installMessage: String?
    @State private var editingModule: InstalledModule?

    public var body: some View {
        List {
            Section {
                Text("Modules are .arch ZIP packages (manifest.json + provider.js). Enabled modules are tried before YouTube for playback, search and lyrics.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if env.modules.modules.isEmpty {
                Section {
                    EmptyStateView(icon: "puzzlepiece.extension", title: "No modules installed",
                                   message: "Install a Moodify module package to extend playback, search and lyrics.")
                }
            }
            Section("Installed") {
                ForEach(env.modules.modules, id: \.id) { module in
                    HStack(spacing: 12) {
                        Image(module.directory.appendingPathComponent("icon.png").path.isEmpty ? "puzzlepiece.extension" : "puzzlepiece.extension.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(env.themeState.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(module.manifest.name).font(.system(size: 16, weight: .semibold))
                            Text("v\(module.manifest.version) · \(module.id)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { module.enabled },
                            set: { env.modules.setEnabled(module.id, $0) }
                        ))
                        .labelsHidden()
                        Button { editingModule = module } label: { Image(systemName: "gearshape") }
                    }
                    .contextMenu {
                        Button("Remove module", role: .destructive) { env.modules.remove(module.id) }
                    }
                }
                .onMove { offsets, dest in env.modules.move(fromOffsets: offsets, toOffset: dest) }
            }
            Section {
                Button("Install module (.zip)…") { showImporter = true }
                if let installMessage {
                    Text(installMessage).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Text("Package limits: ≤4 MiB total, provider.js ≤3 MiB, manifest ≤128 KiB; SHA-256 of provider.js must match manifest. Secret settings are stored in the iOS Keychain.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Modules")
        .toolbar { EditButton() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.zip, .data]) { result in
            if case .success(let url) = result {
                Task { await install(url: url) }
            }
        }
        .sheet(item: Binding<InstalledModule?>(get: { editingModule }, set: { editingModule = $0 })) { module in
            ModuleDetailSheet(module: module).environmentObject(env)
        }
    }

    private func install(url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let installed = try env.modules.install(zipData: data)
            installMessage = "Installed \(installed.manifest.name) v\(installed.manifest.version)"
        } catch {
            installMessage = error.localizedDescription
        }
    }
}

public struct ModuleDetailSheet: View {
    public var module: InstalledModule
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]

    public init(module: InstalledModule) { self.module = module }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Module") {
                    LabeledContent("ID", value: module.id)
                    LabeledContent("Version", value: module.manifest.version)
                    if let caps = module.manifest.capabilities {
                        ForEach(caps.keys.sorted(), id: \.self) { cap in
                            Toggle(cap, isOn: .constant(caps[cap] ?? false)).disabled(true)
                        }
                    }
                }
                if let defs = module.manifest.settings, !defs.isEmpty {
                    Section("Settings") {
                        ForEach(defs, id: \.key) { def in
                            settingField(def)
                        }
                    }
                }
            }
            .navigationTitle(module.manifest.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        for (k, v) in values { env.modules.setModuleSetting(module, key: k, value: v) }
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            values = env.modules.moduleSettingsJSON(module).mapValues { "\($0)" }
        }
    }

    @ViewBuilder
    private func settingField(_ def: ModuleManifest.ModuleSettingDef) -> some View {
        let key = def.key ?? ""
        let label = def.label ?? key
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline.weight(.semibold))
            if def.type == "boolean" {
                Toggle(label, isOn: Binding(
                    get: { values[key] == "true" },
                    set: { values[key] = $0 ? "true" : "false" }
                ))
                .labelsHidden()
            } else if def.type == "select", let options = def.options {
                Picker(label, selection: Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
            } else if def.secret == true {
                SecureField(label, text: Binding(get: { values[key] ?? "" }, set: { values[key] = $0 }))
            } else {
                TextField(label, text: Binding(get: { values[key] ?? "" }, set: { values[key] = $0 }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
    }
}

// MARK: - Developer / Updates / About / Hidden / Icons

public struct DeveloperSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var showLog = false

    public var body: some View {
        Form {
            Section {
                Button("View diagnostics log") { showLog = true }
                Button("Export diagnostics JSON") {
                    let payload: [String: Any] = [
                        "app": "Moodify iOS", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
                        "os": UIDevice.current.systemVersion,
                        "songs": env.library.allSongs().count,
                        "playlists": env.library.allPlaylists().count,
                        "exportedAt": ISO8601DateFormatter().string(from: Date()),
                    ]
                    if let data = try? JSONSerialization.data(withJSONObject: payload),
                       let text = String(data: data, encoding: .utf8) {
                        UIPasteboard.general.string = text
                    }
                }
                Button("Clear URL cache", role: .destructive) { URLCache.shared.removeAllCachedResponses() }
            }
            Section {
                Text("The Android in-app logcat/log viewer has no iOS equivalent; diagnostics JSON above covers support needs. Nerd-stats overlays are not ported.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Developer")
        .sheet(isPresented: $showLog) {
            NavigationStack {
                Text("Logs are written to the system console (os_log, subsystem com.moodify.player) and visible in Xcode's console during sideload debugging.")
                    .padding()
                    .navigationTitle("Diagnostics")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showLog = false } } }
            }
            .presentationDetents([.medium])
        }
    }
}

public struct UpdatesSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var releases: [GitHubRelease] = []
    @State private var isLoading = true
    @State private var errorText: String?

    public var body: some View {
        Form {
            Section {
                Text("iOS has no sideload APK updater — updates ship by reinstalling the new build (TestFlight/sideload). This screen mirrors Android's release check for reference.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if isLoading {
                Section { ProgressView().frame(maxWidth: .infinity) }
            } else if let errorText {
                Section { Text(errorText).font(.footnote).foregroundStyle(.red) }
            } else {
                Section("Latest releases") {
                    ForEach(releases, id: \.tagName) { rel in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(rel.name ?? rel.tagName).font(.system(size: 15, weight: .semibold))
                                if rel.prerelease == true {
                                    Text("Pre").font(.caption2.weight(.bold)).padding(.horizontal, 5).padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.25), in: Capsule())
                                }
                                Spacer()
                                Text(rel.tagName).font(.caption).foregroundStyle(.secondary)
                            }
                            if let pub = rel.publishedAt { Text(pub).font(.caption2).foregroundStyle(.secondary) }
                            if let body = rel.body {
                                Text(String(body.prefix(220))).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                            if let html = rel.htmlURL, let url = URL(string: html) {
                                Link("View on GitHub", destination: url).font(.caption.weight(.semibold))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            Section {
                NavigationLink("Changelog") { ChangelogView().environmentObject(env) }
            }
        }
        .navigationTitle("Updates")
        .task {
            isLoading = true
            if let r = try? await GitHubReleases.fetch(owner: "Novencry", repo: "Moodify-Music-Streaming-plaform-Android", limit: 10) {
                releases = r
            } else { errorText = "Couldn't reach GitHub." }
            isLoading = false
        }
    }
}

public struct ChangelogView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var releases: [GitHubRelease] = []

    public var body: some View {
        List {
            ForEach(releases, id: \.tagName) { rel in
                Section(rel.name ?? rel.tagName) {
                    Text(rel.body ?? "No release notes.").font(.system(size: 14))
                    if let pub = rel.publishedAt {
                        Text(pub).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Changelog")
        .task {
            releases = (try? await GitHubReleases.fetch(owner: "Novencry", repo: "Moodify-Music-Streaming-plaform-Android", limit: 20)) ?? []
        }
    }
}

public struct AboutView: View {
    @EnvironmentObject private var env: AppEnvironment

    public var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16).fill(Color(hex: "#FA2D48"))
                        Image(systemName: "waveform").font(.system(size: 30, weight: .bold)).foregroundStyle(.white)
                    }
                    .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Moodify").font(.system(size: 22, weight: .bold))
                        Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.5.0")")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text("iOS client · GPL-3.0").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Links") {
                Link("Moodify Android (GitHub)", destination: URL(string: "https://github.com/Novencry/Moodify-Music-Streaming-plaform-Android")!)
                Link("Moodify Desktop (GitHub)", destination: URL(string: "https://github.com/Novencry/Moodify-Music-Streaming-plaform")!)
            }
            Section("Credits") {
                Text("Based on an upstream GPL-3.0 player (© Rukamori and contributors), itself based on Metrolist. Full legal credits in NOTICE.md. This is an independent Moodify client, not affiliated with Google, YouTube, or Apple. Please support artists through official channels when you can.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Licenses") {
                Text("GPL-3.0 (see LICENSE). Bundled components: AVFoundation, JavaScriptCore, ShazamKit, SwiftData — all Apple frameworks. No third-party SDKs are linked in the iOS build.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("About")
    }
}

public struct HiddenPlaylistsView: View {
    @EnvironmentObject private var env: AppEnvironment

    public var body: some View {
        Group {
            let hidden = env.library.allPlaylists(includeHidden: true).filter(\.hidden)
            if hidden.isEmpty {
                EmptyStateView(icon: "eye.slash", title: "No hidden playlists")
            } else {
                List {
                    ForEach(hidden, id: \.id) { pl in
                        HStack(spacing: 12) {
                            PlaylistThumbGridView(playlistID: pl.id, size: 48)
                            Text(pl.title)
                            Spacer()
                            Button("Unhide") {
                                pl.hidden = false
                                env.library.save()
                            }
                            .font(.system(size: 14, weight: .semibold))
                        }
                    }
                }
            }
        }
        .navigationTitle("Hidden Playlists")
    }
}

public struct IconSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var selectedIcon: String?

    private let icons: [(String, String)] = [
        ("Default", ""),
        ("Moodify Red", "AppIconRed"),
        ("Midnight", "AppIconMidnight"),
        ("Gold Wave", "AppIconGold"),
    ]

    public var body: some View {
        Form {
            Section {
                Text("Alternate icons mirror Android's icon packs. Add matching icon sets to Assets.xcassets (AppIconRed, AppIconMidnight, AppIconGold) — missing sets fall back to the default icon.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Icons") {
                ForEach(icons, id: \.1) { label, name in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(iconColor(name))
                            .frame(width: 48, height: 48)
                            .overlay(Image(systemName: "waveform").foregroundStyle(.white))
                        Text(label)
                        Spacer()
                        if (selectedIcon ?? "") == name {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(env.themeState.accent)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { apply(name) }
                }
            }
        }
        .navigationTitle("App Icons")
        .onAppear {
            selectedIcon = UIApplication.shared.alternateIconName
        }
    }

    private func iconColor(_ name: String) -> Color {
        switch name {
        case "AppIconMidnight": return Color(hex: "#2C3E50")
        case "AppIconGold": return Color(hex: "#F5B544")
        default: return Color(hex: "#FA2D48")
        }
    }

    private func apply(_ name: String) {
        // nil resets to primary icon
        UIApplication.shared.setAlternateIconName(name.isEmpty ? nil : name) { error in
            if let error {
                print("[MoodifyIcon] \(error.localizedDescription)")
            }
        }
        selectedIcon = name
    }
}
