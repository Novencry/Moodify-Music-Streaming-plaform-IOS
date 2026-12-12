# Moodify Android → iOS port map

Native SwiftUI rewrite of Moodify Android (`D:\MoodifyAndroid`, GPL-3.0).
Target: **sideload to a personal device**, built on a **cloud Mac / CI**
(`.github/workflows/ios-ci.yml`, macOS-14). Minimum iOS 17 (SwiftData,
ShazamKit). Bundle id `com.moodify.player` (changeable per signing team).

> Honest status: **compiles and builds green in CI** — GitHub Actions
> `macos-15` run 49016542455 (commit `716772d`) produced `BUILD SUCCEEDED`
> for the iOS Simulator target, with the built `MoodifyiOS.app` uploaded as
> the `MoodifyiOS-simulator-app` artifact. Device runtime behaviour (actual
> playback, signing, CarPlay) still needs a physical-device pass.
> Items marked ⚠️ below are knowingly partial.

## Architecture mapping

| Android | iOS | Where |
|---|---|---|
| `MainActivity` shell, 3 tabs | `RootView` + floating glass tab bar | `Features/Root/RootView.swift` |
| Onboarding gate | `OnboardingView` (Welcome→Permissions→Login→Community) | `Features/Auth/LoginOnboarding.swift` |
| Compose player sheet + mini-player | `PlayerView` (`fullScreenCover`) + `MiniPlayerView` | `Features/Player/PlayerView.swift` |
| Queue / Lyrics sheets | `QueueView` / `LyricsView` | `Features/Player/` |
| `MusicService` (Media3) | `AudioEngine` (AVPlayer ×2, MPNowPlaying/RemoteCommands, AVAudioSession) | `Core/Audio/AudioEngine.swift` |
| `PlayerConnection` flows | `@Published` state on `AudioEngine` | same |
| Room DB (22 tables) | SwiftData models (denormalized ID arrays) | `Core/Persistence/LibraryEntities.swift` |
| `DatabaseDao` | `LibraryStore` | `Core/Persistence/LibraryStore.swift` |
| DataStore (~250 keys) | `AppSettings` (UserDefaults, same keys/defaults subset) | `Core/Settings/AppSettings.swift` |
| InnerTube `:core` (WEB_REMIX) | `InnerTubeClient` + renderer parser | `Core/Networking/InnerTubeClient.swift` |
| NewPipe decipher | `YouTubeDecipher` (JavaScriptCore) | same file |
| BotGuard PoToken (WebView) | ⚠️ `PoTokenProvider` protocol + stub (see Risks) | same file |
| DownloadUtil (Media3, 3 parallel) | `DownloadManager` (URLSession background, 3 concurrent) | `Core/Audio/DownloadManager.swift` |
| LyricsHelper + 14 providers | `LyricsService` (BetterLyrics TTML, LRCLib, KuGou, SimpMusic, Unison/Binimum/LrcRed mirrors, Paxsenix, Lyrics.ovh, Megalobiz scrape, YouTube fallback) | `Core/Networking/LyricsProviders.swift` |
| Deezer / Catalog APIs | `CatalogClients` (+ best-match scoring 0.35) | `Core/Networking/CatalogClients.swift` |
| `lastfm/` + ListenBrainz | `ScrobblingService` + `ScrobbleTimer` (≥30s, min(50%,180s)) | `Core/Networking/Scrobbling.swift` |
| `ai/AiTextService` | `AIProviderService` (ChatGPT/OpenRouter/Gemini/Custom) | `Core/Networking/AIProvider.swift` |
| Discord gateway RPC | `DiscordPresenceService` (wss gateway.discord.gg v9) | `Core/Networking/DiscordPresence.swift` |
| Together LAN+online | `TogetherService` (online WSS + LAN NWListener/NWConnection) | `Core/Networking/TogetherClient.swift` |
| `dj/` + `moodify/PromptPlaylist` | `DJService` (TTS via AVSpeechSynthesizer) / `PromptPlaylistService` | `Core/Features/` |
| `rsspodcast/` | `RSSPodcastService` (XMLParser, positions, .part downloads) | same |
| `localmedia/` | `LocalMediaService` (document-picker import, AVAsset tags, embedded lyrics) | same |
| `.arch` modules (QuickJS) | `ModuleManager`/`ModuleRuntime` (JavaScriptCore, App Attest) | `Core/Features/Modules.swift` |
| Custom Shazam fingerprint | ShazamKit `SHSession` (native equivalent) | `Core/Features/MusicRecognition.swift` |
| Spotify cookie/TOTP client | ⚠️ Official Web API + PKCE OAuth (deviation, safer) | `Core/Features/SpotifyImport.swift` |
| Backup ZIP + manifest | `BackupManager` + `ZipArchive` (stored-write, deflate-read inflate) | `Core/Persistence/` |
| Android Auto | CarPlay templates (`CarPlaySceneDelegate`) | `App/CarPlaySceneDelegate.swift` |
| Glance widgets (12) | ⚠️ Not a WidgetKit target yet (phase 2) | — |
| Cast (GMS) | ❌ Not ported (no iOS equivalent in sideload build) | — |
| AOD player | ❌ Skipped (no iOS always-on equivalent) | — |
| Updater (in-app APK) | GitHub Releases screen only (reinstall to update) | Settings → Updates |

## Fidelity notes

- **Theme**: accent `#FA2D48`, dark-first, dynamic artwork color (CoreImage
  sampling ≈ Android Palette), glass bars (`.ultraThinMaterial` + specular
  stroke ≈ Haze glass), Poppins → system font (documented).
- **Player designs**: V4 default fully; V5 Little, V7 Immersive, V8, V11 have
  dedicated bodies; V1–V3/V6/V9/V10 map onto V1-style chrome (Android itself
  mostly varies buttons/slider). Backgrounds: DEFAULT/BLUR/GRADIENT/COLORING/
  BLUR_GRADIENT/GLOW/GLOW_ANIMATED/CUSTOM implemented in `PlayerView`.
- **Loudnorm**: per-track factor `10^(−dB/20)` clamped [0.25, 1.414] applied
  to `AVPlayer.volume` (WEB_REMIX loudness metadata as on Android).
- **Crossfade**: second `AVPlayer`, volume ramps, suppressed for podcasts/
  radio (Android rules). **Tempo**: `AVPlayer.rate` (pitch coupled) ⚠️ —
  independent pitch/EQ/silence-skip need an `AVAudioUnitTimePitch` +
  `AVAudioUnitEQ` engine graph (phase 2; settings/profiles already stored).
- **History threshold**: 30s default (5–60), `historyDuration` key kept.
- **Cache tiers**: 70/128/160/320 kbps → AUTO/HIGH/HIGHEST/LOW mapping kept.
- **SponsorBlock**: `sponsor.ajay.app` skipSegments, 150ms end tolerance.
- **Backup**: byte-compatible manifest (`moodify-backup` v1, SHA-256,
  verified before applying). Deviation: library payload is `library.json`
  (SwiftData has no portable `.db`); Android `song.db` import unsupported.
  `settings.xml` shape matches Android (secrets excluded unless ACCOUNT).
- **Together**: same message types; LAN join links `moodify://together/join`,
  online rooms via `KoiverseServer.txt` + `/v1` REST (bearer from settings).
- **Modules**: package validation identical (sha256, limits, capability
  probe); JS host API subset (sync fetch bridge). Attestation via App Attest
  instead of Android Keystore; canonical 8-line signing string preserved.

## Risks / known partials ⚠️

1. **BotGuard PoTokens** — WEB/WEB_REMIX playback may require GVS/Player
   PoTokens minted by YouTube's BotGuard JS. Android runs it in a hidden
   WebView. iOS needs a `WKWebView` BotGuard runner implementing the
   (versioned, encrypted) challenge protocol; `PoTokenProviding` is the
   seam, `BotGuardPoTokenProvider` currently returns nil. Fallback chain
   (VISIONOS → ANDROID_VR → WEB_REMIX → WEB → MWEB) is implemented, and
   signed-in cookie playback often works token-less for a while — verify on
   device first; if 403s appear, this is the fix to build.
2. **JS deciphering** — n-function/signature extraction is heuristic
   (NewPipe does this against evolving player JS). Expect maintenance as
   YouTube rotates player versions; failures surface as resolve errors.
3. **EQ/spatial/tempo-pitch independence** — profiles/settings ported; audible
   DSP needs the engine-graph phase (AVAudioEngine + remote-file path or
   audio taps on AVPlayerItem). Until then: normalization + rate only.
4. **Spotify** — requires a Spotify app client id + redirect registration;
   without it the feature shows its setup state. Android's cookie/TOTP path
   was deliberately not reproduced.
5. **Discord** — gateway protocol implemented, but iOS has no first-party
   RPC; token entry is manual (sideload/debug). Presence templates stored.
6. **CarPlay** — needs the CarPlay capability on the app ID (Apple approval
   for distribution; development provisioning may allow it). Without the
   entitlement the scene never connects and the app is unaffected.
7. **Widgets/Live Activities** — Android has 12 Glance widgets; iOS WidgetKit
   target is phase 2 (sources can reuse `AudioEngine.syncState` via
   App Groups). Now Playing on the lock screen covers the core use case.
8. **ZIP deflate** — reader uses a pure-Swift inflate (no Compression
   dependency quirks); writer is stored-only. Covered by unit-test plan below.

## Building

- macOS + Xcode 15+, open `MoodifyiOS.xcodeproj`, pick your team, run on
  iOS 17+ simulator/device. After adding/removing Swift files run
  `python3 tools/gen_xcodeproj.py` (CI does this too).
- CI: `.github/workflows/ios-ci.yml` (macos-14, unsigned simulator build).
- Secrets: copy `Config/Secrets.example.xcconfig` → `Config/Secrets.xcconfig`
  (git-ignored) for Last.fm/Jamendo/Together keys; runtime settings fields in
  the app override these.

## Validated offline (authoring machine, no Swift compiler)

- **Inflate**: the Swift decoder's algorithm was transliterated to Python and
  verified byte-for-byte against zlib raw-deflate streams for empty, random,
  repetitive and 59 KB inputs (`tools/test_inflate.py` — all OK).
- **ZIP writer**: header/offset/CRC layout verified by reading the generated
  archive back with Python's `zipfile` and `testzip()` (`tools/test_zipwriter.py`).
- **Balance/structure**: brace/paren balance + binding/keypath static checks
  (`tools/check_swift.py`); all 40 Swift files referenced by the generated
  `project.pbxproj`.
- XCTest sources for these + LRC/TTML/prompt/similarity/loudness are in
  `Tests/MoodifyCoreTests.swift` — add them as a test target on the Mac.

## Suggested first-Mac checklist

1. Fix any compile errors from CI logs (authored without a Swift compiler).
2. Test playback resolution per client; watch for 403/bot-check → PoToken work.
3. Verify ZIP backup round-trip (export → import) incl. manifest tamper case.
4. Verify decipher against current player JS; pin a fixture in tests.
5. Enable CarPlay capability if your team allows; test on CarPlay simulator.
