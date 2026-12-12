// Moodify iOS — settings (mirrors Android DataStore PreferenceKeys)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android uses ~200 DataStore keys; this store carries the same keys/defaults
// (subset that is meaningful on iOS) persisted to UserDefaults. Android-only
// keys (AOD QS tiles, USB bit-perfect, Android Auto metered…) are documented
// in docs/PORTING_MAP.md as not-applicable / CarPlay-equivalent.

import Foundation
import SwiftUI
import UIKit
#if canImport(CFNetwork)
import CFNetwork
#endif

public enum DarkModePref: String, CaseIterable, Sendable {
    case on, off, system
    public var label: String {
        switch self { case .on: return "On"; case .off: return "Off"; case .system: return "System" }
    }
    public var colorScheme: ColorScheme? {
        switch self { case .on: return .dark; case .off: return .light; case .system: return nil }
    }
}

public enum PlayerBackgroundStyle: String, CaseIterable, Sendable {
    case `default`, blur, gradient, coloring, blurGradient = "BLUR_GRADIENT", glow, glowAnimated = "GLOW_ANIMATED", custom
    public var label: String {
        switch self {
        case .default: return "Default (theme)"
        case .blur: return "Blurred artwork"
        case .gradient: return "Gradient"
        case .coloring: return "Single color"
        case .blurGradient: return "Blur + gradient"
        case .glow: return "Glow"
        case .glowAnimated: return "Glow (animated)"
        case .custom: return "Custom image"
        }
    }
}

public enum MiniPlayerBackgroundStyle: String, CaseIterable, Sendable {
    case theme, blur, acrylic, glass, gradient, glow
    public var label: String {
        switch self {
        case .theme: return "Theme"
        case .blur: return "Blur"
        case .acrylic: return "Acrylic"
        case .glass: return "Glass"
        case .gradient: return "Gradient"
        case .glow: return "Glow"
        }
    }
}

public enum NavigationBarBackgroundStyle: String, CaseIterable, Sendable {
    case theme, blur, acrylic, glass
    public var label: String {
        switch self {
        case .theme: return "Theme"
        case .blur: return "Blur"
        case .acrylic: return "Acrylic"
        case .glass: return "Glass"
        }
    }
}

public enum NavigationBarMode: String, CaseIterable, Sendable {
    case connected, standalone, appleMusic = "APPLE_MUSIC"
    public var label: String {
        switch self {
        case .connected: return "Connected (joined)"
        case .standalone: return "Standalone pill"
        case .appleMusic: return "App-group pill + search"
        }
    }
}

/// Player designs V1–V11 (Android `PlayerDesignStyleKey`, default V4).
/// V4/V8/V11 have first-class SwiftUI layouts; others map onto V1-style
/// layouts with different control chrome — see PlayerView.
public enum PlayerDesignStyle: String, CaseIterable, Sendable {
    case v1 = "V1", v2 = "V2", v3 = "V3", v4 = "V4", v5 = "V5_LITTLE"
    case v6 = "V6", v7 = "V7_IMMERSIVE", v8 = "V8", v9 = "V9", v10 = "V10", v11 = "V11"
    public var label: String { rawValue.replacingOccurrences(of: "_", with: " ") }
}

public enum SliderStylePref: String, CaseIterable, Sendable {
    case standard, wavy, thick, circular, simple
}

public enum SearchSourcePref: String, CaseIterable, Sendable {
    case online, local
}

public enum LyricsRenderMode: String, CaseIterable, Sendable {
    case enhanced, v2
    public var label: String { self == .enhanced ? "Enhanced (karaoke)" : "V2 (stacked)" }
}

public enum AIProviderKind: String, CaseIterable, Sendable {
    case none, openAICompatible = "custom", gemini, openRouter, chatGPT
    public var label: String {
        switch self {
        case .none: return "None"
        case .openAICompatible: return "Custom (OpenAI-compatible)"
        case .gemini: return "Gemini"
        case .openRouter: return "OpenRouter"
        case .chatGPT: return "ChatGPT"
        }
    }
    public var defaultBaseURL: String {
        switch self {
        case .openAICompatible: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .chatGPT: return "https://api.openai.com/v1"
        case .none: return ""
        }
    }
}

@MainActor
public final class AppSettings: ObservableObject {
    public static let shared = AppSettings()
    private let defaults: UserDefaults
    private var observers: [NSObjectKeyValueObservation] = []

    // MARK: - helpers
    private func bool(_ key: String, _ def: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? def : defaults.bool(forKey: key)
    }
    private func setBool(_ v: Bool, _ key: String) { defaults.set(v, forKey: key) }
    private func str(_ key: String, _ def: String) -> String {
        if let v = defaults.string(forKey: key) { return v }
        if let b = bundleValue(key), !b.isEmpty { return b }
        return def
    }
    /// Build-time secrets injected via Info.plist `$(VAR)` (xcconfig / CI secrets).
    /// Filters unexpanded `$(VAR)` literals and empties.
    public func bundleValue(_ key: String) -> String? {
        guard let v = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.hasPrefix("$(") { return nil }
        return t
    }
    private func setStr(_ v: String, _ key: String) { defaults.set(v, forKey: key) }
    private func num(_ key: String, _ def: Double) -> Double {
        defaults.object(forKey: key) == nil ? def : defaults.double(forKey: key)
    }
    private func setNum(_ v: Double, _ key: String) { defaults.set(v, forKey: key) }
    private func int(_ key: String, _ def: Int) -> Int {
        defaults.object(forKey: key) == nil ? def : defaults.integer(forKey: key)
    }
    private func setInt(_ v: Int, _ key: String) { defaults.set(v, forKey: key) }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Load eagerly so @Published initial values are correct.
        darkMode = DarkModePref(rawValue: str("darkMode", DarkModePref.on.rawValue)) ?? .on
        pureBlack = bool("pureBlack", false)
        dynamicTheme = bool("dynamicTheme", true)
        customThemeColorHex = str("customThemeColor", "#FA2D48")
        accentColorHex = str("accentColorHex", "#FA2D48")
        disableAnimations = bool("disableAnimations", false)
        enableHaptics = bool("enableHapticFeedback", true)
        showHomeChips = bool("showHomeChips", true)
        playerDesignStyle = PlayerDesignStyle(rawValue: str("playerDesignStyle", PlayerDesignStyle.v4.rawValue)) ?? .v4
        playerBackgroundStyle = PlayerBackgroundStyle(rawValue: str("playerBackgroundStyle", PlayerBackgroundStyle.blurGradient.rawValue)) ?? .blurGradient
        miniPlayerBackgroundStyle = MiniPlayerBackgroundStyle(rawValue: str("miniPlayerBackgroundStyle", MiniPlayerBackgroundStyle.glass.rawValue)) ?? .glass
        navigationBarBackgroundStyle = NavigationBarBackgroundStyle(rawValue: str("navigationBarBackgroundStyle", NavigationBarBackgroundStyle.glass.rawValue)) ?? .glass
        navigationBarMode = NavigationBarMode(rawValue: str("navigationBarMode", NavigationBarMode.connected.rawValue)) ?? .connected
        sliderStyle = SliderStylePref(rawValue: str("sliderStyle", SliderStylePref.standard.rawValue)) ?? .standard
        blurRadius = num("blurRadius", 48)
        backdropBlurAmount = int("backdropBlurAmount", 60)
        disableBlur = bool("disableBlur", false)
        showPlayerVolumeBar = bool("showPlayerVolumeBar", false)
        hidePlayerThumbnail = bool("hidePlayerThumbnail", false)
        cropThumbnailToSquare = bool("cropThumbnailToSquare", true)
        thumbnailCornerRadius = num("thumbnailCornerRadius", 16)
        swipeToSong = bool("SwipeToSong", true)
        swipeSensitivity = num("swipeSensitivity", 0.73)
        defaultOpenTab = str("defaultOpenTab", "home")
        gridItemSize = str("gridItemSize", "medium")

        audioQuality = AudioQuality(rawValue: str("audioQuality", AudioQuality.auto.rawValue)) ?? .auto
        persistentQueue = bool("persistentQueue", true)
        preloadNext = bool("preloadNext", true)
        skipSilence = bool("skipSilence", false)
        normalizeAudio = bool("normalizeAudio", true)     // loudnorm-equivalent toggle
        crossfadeEnabled = bool("crossfadeEnabled", false)
        crossfadeSeconds = num("crossfadeDuration", 5)
        pauseOnDeviceMute = bool("pauseOnDeviceMute", false)
        autoDownloadOnLike = bool("autoDownloadOnLike", false)
        autoSkipOnError = bool("autoSkipOnError", true)
        sleepTimerDefaultMinutes = int("sleepTimerDefaultMinutes", 0)
        historyDurationSeconds = int("historyDuration", 30)
        sponsorBlockEnabled = bool("sponsorBlockEnabled", true)
        sponsorBlockCategories = str("sponsorBlockCategories", "sponsor,intro,outro,selfpromo")
        lowDataMode = bool("lowDataMode", false)

        lyricsMode = LyricsRenderMode(rawValue: str("lyricsMode", LyricsRenderMode.enhanced.rawValue)) ?? .enhanced
        lyricsProviderOrder = str("lyricsProviderOrder", "betterlyrics,lrclib,kugou,simpmusic,unison,paxsenix,binimum,megalobiz,youlyplus,lrcred,lyricsovh")
        enableBetterLyrics = bool("enableBetterLyrics", true)
        enableLrcLib = bool("enableLrclib", true)
        enableKugou = bool("enableKugou", true)
        enableLyricsOvh = bool("enableLyricsOvhLyrics", true)
        lyricsTapToSeek = bool("lyricsTapToSeek", true)
        lyricsLineBlur = bool("lyricsLineBlur", true)
        romanizeJapanese = bool("romanizeJapanese", false)
        romanizeKorean = bool("romanizeKorean", false)
        romanizeChinese = bool("romanizeChinese", false)
        translateLyrics = bool("translateLyrics", false)
        globalLyricsOffsetMs = int("globalLyricsOffsetMs", 0)
        paxsenixApiKey = str("paxsenixApiKey", "")

        pauseListeningHistory = bool("pauseListeningHistory", false)
        pauseSearchHistory = bool("pauseSearchHistory", false)
        hideExplicitSongs = bool("hideExplicitSongs", false)
        hideVideos = bool("hideVideos", false)
        contentLanguage = str("contentLanguage", "en")
        contentCountry = str("contentCountry", "US")
        searchSource = SearchSourcePref(rawValue: str("searchSource", SearchSourcePref.online.rawValue)) ?? .online
        showSpotifyPlaylists = bool("showSpotifyPlaylists", false)
        onboardingCompleted = bool("onboardingCompleted", false)

        // Integrations / Moodify
        lastFmEnabled = bool("lastFmEnabled", false)
        lastFmApiKey = str("LASTFM_API_KEY", "")
        lastFmSecret = str("LASTFM_SECRET", "")
        listenBrainzToken = str("listenBrainzToken", "")
        discordEnabled = bool("discordEnabled", false)
        discordAccessToken = str("discordAccessToken", "")
        discordShowWhenPaused = bool("discordShowWhenPaused", true)
        jamendoClientID = str("JAMENDO_CLIENT_ID", "")
        togetherBearerToken = str("TOGETHER_BEARER_TOKEN", "moodify-together")
        aiProvider = AIProviderKind(rawValue: str("aiProvider", AIProviderKind.none.rawValue)) ?? .none
        aiEndpoint = str("aiEndpoint", "")
        aiApiKey = str("aiApiKey", "")
        aiModel = str("aiModel", "")
        djTTSEnabled = bool("djTTSEnabled", true)
        podcastAutoDownload = bool("podcastAutoDownload", false)
        canvasEnabled = bool("moodifyCanvas", true)   // looping artwork videos (Android Canvas)
        proxyHost = str("proxyHost", "")
        proxyPort = int("proxyPort", 0)
        dohURL = str("dohURL", "")
        youtubeCookie = str("youtubeCookie", "")
        visitorData = str("visitorData", "")
        dataSyncID = str("dataSyncID", "")
        accountName = str("accountName", "")
        accountEmail = str("accountEmail", "")
        lastBackupDateISO = str("lastBackupDate", "")
        scheduledBackupEnabled = bool("scheduledBackupEnabled", false)

        // Build-time secrets (xcconfig / GitHub Actions secrets via Info.plist)
        // fill in only where the user hasn't set a value in-app. This is how the
        // same keys as Moodify PC/Android (e.g. Groq) reach the iOS build.
        if aiApiKey.isEmpty { aiApiKey = bundleValue("AI_API_KEY") ?? "" }
        if aiEndpoint.isEmpty { aiEndpoint = bundleValue("AI_ENDPOINT") ?? "" }
        if aiModel.isEmpty { aiModel = bundleValue("AI_MODEL") ?? "" }
        if defaults.object(forKey: "aiProvider") == nil, let p = bundleValue("AI_PROVIDER") {
            switch p.lowercased() {
            case "groq", "custom": aiProvider = .openAICompatible
            case "gemini": aiProvider = .gemini
            case "openrouter": aiProvider = .openRouter
            case "chatgpt", "openai": aiProvider = .chatGPT
            case "none": aiProvider = .none
            default: break
            }
        }
    }

    // MARK: - Appearance
    @Published public var darkMode: DarkModePref { didSet { setStr(darkMode.rawValue, "darkMode") } }
    @Published public var pureBlack: Bool { didSet { setBool(pureBlack, "pureBlack") } }
    @Published public var dynamicTheme: Bool { didSet { setBool(dynamicTheme, "dynamicTheme") } }       // artwork-derived color, default ON
    @Published public var customThemeColorHex: String { didSet { setStr(customThemeColorHex, "customThemeColor") } }
    @Published public var accentColorHex: String { didSet { setStr(accentColorHex, "accentColorHex") } }
    @Published public var disableAnimations: Bool { didSet { setBool(disableAnimations, "disableAnimations") } }
    @Published public var enableHaptics: Bool { didSet { setBool(enableHaptics, "enableHapticFeedback") } }
    @Published public var showHomeChips: Bool { didSet { setBool(showHomeChips, "showHomeChips") } }
    @Published public var playerDesignStyle: PlayerDesignStyle { didSet { setStr(playerDesignStyle.rawValue, "playerDesignStyle") } }
    @Published public var playerBackgroundStyle: PlayerBackgroundStyle { didSet { setStr(playerBackgroundStyle.rawValue, "playerBackgroundStyle") } }
    @Published public var miniPlayerBackgroundStyle: MiniPlayerBackgroundStyle { didSet { setStr(miniPlayerBackgroundStyle.rawValue, "miniPlayerBackgroundStyle") } }
    @Published public var navigationBarBackgroundStyle: NavigationBarBackgroundStyle { didSet { setStr(navigationBarBackgroundStyle.rawValue, "navigationBarBackgroundStyle") } }
    @Published public var navigationBarMode: NavigationBarMode { didSet { setStr(navigationBarMode.rawValue, "navigationBarMode") } }
    @Published public var sliderStyle: SliderStylePref { didSet { setStr(sliderStyle.rawValue, "sliderStyle") } }
    @Published public var blurRadius: Double { didSet { setNum(blurRadius, "blurRadius") } }
    @Published public var backdropBlurAmount: Int { didSet { setInt(backdropBlurAmount, "backdropBlurAmount") } }
    @Published public var disableBlur: Bool { didSet { setBool(disableBlur, "disableBlur") } }
    @Published public var showPlayerVolumeBar: Bool { didSet { setBool(showPlayerVolumeBar, "showPlayerVolumeBar") } }
    @Published public var hidePlayerThumbnail: Bool { didSet { setBool(hidePlayerThumbnail, "hidePlayerThumbnail") } }
    @Published public var cropThumbnailToSquare: Bool { didSet { setStr(cropThumbnailToSquare ? "1" : "0", "cropThumbnailToSquareBool"); setBoolInt(cropThumbnailToSquare, "cropThumbnailToSquare") } }
    @Published public var thumbnailCornerRadius: Double { didSet { setNum(thumbnailCornerRadius, "thumbnailCornerRadius") } }
    @Published public var swipeToSong: Bool { didSet { setBool(swipeToSong, "SwipeToSong") } }
    @Published public var swipeSensitivity: Double { didSet { setNum(swipeSensitivity, "swipeSensitivity") } }
    @Published public var defaultOpenTab: String { didSet { setStr(defaultOpenTab, "defaultOpenTab") } }
    @Published public var gridItemSize: String { didSet { setStr(gridItemSize, "gridItemSize") } }
    private func setBoolInt(_ v: Bool, _ k: String) { setBool(v, k) }

    // MARK: - Playback
    @Published public var audioQuality: AudioQuality { didSet { setStr(audioQuality.rawValue, "audioQuality") } }
    @Published public var persistentQueue: Bool { didSet { setBool(persistentQueue, "persistentQueue") } }
    @Published public var preloadNext: Bool { didSet { setBool(preloadNext, "preloadNext") } }
    @Published public var skipSilence: Bool { didSet { setBool(skipSilence, "skipSilence") } }
    @Published public var normalizeAudio: Bool { didSet { setBool(normalizeAudio, "normalizeAudio") } }
    @Published public var crossfadeEnabled: Bool { didSet { setBool(crossfadeEnabled, "crossfadeEnabled") } }
    @Published public var crossfadeSeconds: Double { didSet { setNum(crossfadeSeconds, "crossfadeDuration") } }
    @Published public var pauseOnDeviceMute: Bool { didSet { setBool(pauseOnDeviceMute, "pauseOnDeviceMute") } }
    @Published public var autoDownloadOnLike: Bool { didSet { setBool(autoDownloadOnLike, "autoDownloadOnLike") } }
    @Published public var autoSkipOnError: Bool { didSet { setBool(autoSkipOnError, "autoSkipOnError") } }
    @Published public var sleepTimerDefaultMinutes: Int { didSet { setInt(sleepTimerDefaultMinutes, "sleepTimerDefaultMinutes") } }
    /// Android `historyDuration` (default 30s, range 5–60): a play counts only after this many seconds.
    @Published public var historyDurationSeconds: Int { didSet { setInt(historyDurationSeconds, "historyDuration") } }
    @Published public var sponsorBlockEnabled: Bool { didSet { setBool(sponsorBlockEnabled, "sponsorBlockEnabled") } }
    @Published public var sponsorBlockCategories: String { didSet { setStr(sponsorBlockCategories, "sponsorBlockCategories") } }
    @Published public var lowDataMode: Bool { didSet { setBool(lowDataMode, "lowDataMode") } }

    // MARK: - Lyrics
    @Published public var lyricsMode: LyricsRenderMode { didSet { setStr(lyricsMode.rawValue, "lyricsMode") } }
    @Published public var lyricsProviderOrder: String { didSet { setStr(lyricsProviderOrder, "lyricsProviderOrder") } }
    @Published public var enableBetterLyrics: Bool { didSet { setBool(enableBetterLyrics, "enableBetterLyrics") } }
    @Published public var enableLrcLib: Bool { didSet { setBool(enableLrcLib, "enableLrclib") } }
    @Published public var enableKugou: Bool { didSet { setBool(enableKugou, "enableKugou") } }
    @Published public var enableLyricsOvh: Bool { didSet { setBool(enableLyricsOvh, "enableLyricsOvhLyrics") } }
    @Published public var lyricsTapToSeek: Bool { didSet { setBool(lyricsTapToSeek, "lyricsTapToSeek") } }
    @Published public var lyricsLineBlur: Bool { didSet { setBool(lyricsLineBlur, "lyricsLineBlur") } }
    @Published public var romanizeJapanese: Bool { didSet { setBool(romanizeJapanese, "romanizeJapanese") } }
    @Published public var romanizeKorean: Bool { didSet { setBool(romanizeKorean, "romanizeKorean") } }
    @Published public var romanizeChinese: Bool { didSet { setBool(romanizeChinese, "romanizeChinese") } }
    @Published public var translateLyrics: Bool { didSet { setBool(translateLyrics, "translateLyrics") } }
    @Published public var globalLyricsOffsetMs: Int { didSet { setInt(globalLyricsOffsetMs, "globalLyricsOffsetMs") } }
    @Published public var paxsenixApiKey: String { didSet { setStr(paxsenixApiKey, "paxsenixApiKey") } }

    // MARK: - Content / privacy
    @Published public var pauseListeningHistory: Bool { didSet { setBool(pauseListeningHistory, "pauseListeningHistory") } }
    @Published public var pauseSearchHistory: Bool { didSet { setBool(pauseSearchHistory, "pauseSearchHistory") } }
    @Published public var hideExplicitSongs: Bool { didSet { setBool(hideExplicitSongs, "hideExplicitSongs") } }
    @Published public var hideVideos: Bool { didSet { setBool(hideVideos, "hideVideos") } }
    @Published public var contentLanguage: String { didSet { setStr(contentLanguage, "contentLanguage") } }
    @Published public var contentCountry: String { didSet { setStr(contentCountry, "contentCountry") } }
    @Published public var searchSource: SearchSourcePref { didSet { setStr(searchSource.rawValue, "searchSource") } }
    @Published public var showSpotifyPlaylists: Bool { didSet { setBool(showSpotifyPlaylists, "showSpotifyPlaylists") } }
    @Published public var onboardingCompleted: Bool { didSet { setBool(onboardingCompleted, "onboardingCompleted") } }

    // MARK: - Integrations / Moodify / account
    @Published public var lastFmEnabled: Bool { didSet { setBool(lastFmEnabled, "lastFmEnabled") } }
    @Published public var lastFmApiKey: String { didSet { setStr(lastFmApiKey, "LASTFM_API_KEY") } }
    @Published public var lastFmSecret: String { didSet { setStr(lastFmSecret, "LASTFM_SECRET") } }
    @Published public var listenBrainzToken: String { didSet { setBoolLike(listenBrainzToken, "listenBrainzToken") } }
    @Published public var discordEnabled: Bool { didSet { setBool(discordEnabled, "discordEnabled") } }
    @Published public var discordAccessToken: String { didSet { setStr(discordAccessToken, "discordAccessToken") } }
    @Published public var discordShowWhenPaused: Bool { didSet { setBool(discordShowWhenPaused, "discordShowWhenPaused") } }
    @Published public var jamendoClientID: String { didSet { setStr(jamendoClientID, "JAMENDO_CLIENT_ID") } }
    @Published public var togetherBearerToken: String { didSet { setStr(togetherBearerToken, "TOGETHER_BEARER_TOKEN") } }
    @Published public var aiProvider: AIProviderKind { didSet { setStr(aiProvider.rawValue, "aiProvider") } }
    @Published public var aiEndpoint: String { didSet { setStr(aiEndpoint, "aiEndpoint") } }
    @Published public var aiApiKey: String { didSet { setStr(aiApiKey, "aiApiKey") } }
    @Published public var aiModel: String { didSet { setStr(aiModel, "aiModel") } }
    @Published public var djTTSEnabled: Bool { didSet { setBool(djTTSEnabled, "djTTSEnabled") } }
    @Published public var podcastAutoDownload: Bool { didSet { setBool(podcastAutoDownload, "podcastAutoDownload") } }
    @Published public var canvasEnabled: Bool { didSet { setBool(canvasEnabled, "moodifyCanvas") } }
    @Published public var proxyHost: String { didSet { setStr(proxyHost, "proxyHost") } }
    @Published public var proxyPort: Int { didSet { setInt(proxyPort, "proxyPort") } }
    @Published public var dohURL: String { didSet { setStr(dohURL, "dohURL") } }
    @Published public var youtubeCookie: String { didSet { setStr(youtubeCookie, "youtubeCookie") } }
    @Published public var visitorData: String { didSet { setStr(visitorData, "visitorData") } }
    @Published public var dataSyncID: String { didSet { setStr(dataSyncID, "dataSyncID") } }
    @Published public var accountName: String { didSet { setStr(accountName, "accountName") } }
    @Published public var accountEmail: String { didSet { setStr(accountEmail, "accountEmail") } }
    @Published public var lastBackupDateISO: String { didSet { setStr(lastBackupDateISO, "lastBackupDate") } }
    @Published public var scheduledBackupEnabled: Bool { didSet { setBool(scheduledBackupEnabled, "scheduledBackupEnabled") } }
    private func setBoolLike(_ v: String, _ k: String) { setStr(v, k) }

    public var isLoggedIn: Bool { !youtubeCookie.isEmpty }

    /// Session configuration handed to URLSession / InnerTube.
    public var proxyDictionary: [AnyHashable: Any]? {
        guard !proxyHost.isEmpty, proxyPort > 0 else { return nil }
        return [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: proxyHost,
            kCFNetworkProxiesHTTPPort as String: proxyPort,
            kCFNetworkProxiesHTTPSEnable as String: true,
            kCFNetworkProxiesHTTPSProxy as String: proxyHost,
            kCFNetworkProxiesHTTPSPort as String: proxyPort,
        ]
    }
}

public extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 8 { // AARRGGBB
            s.removeFirst(2)
        }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r = Double((v >> 16) & 0xFF) / 255.0
        let g = Double((v >> 8) & 0xFF) / 255.0
        let b = Double(v & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
    func hexString() -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}
