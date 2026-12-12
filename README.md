# Moodify for iOS

Native SwiftUI port of **[Moodify Android](https://github.com/Novencry/Moodify-Music-Streaming-plaform-Android)**
(local-first music player: YouTube Music / Spotify / Jamendo / Deezer catalogs,
downloads, synced lyrics, podcasts, mixes, DJ Sessions, Prompt playlists,
Together sessions, statistics, backup/restore).

**Current version: 3.5.0** (build 30500, aligned with the Android/PC
release line). Minimum iOS 17 (SwiftData, ShazamKit).

> Status: **compiles and builds green in CI.** Built from the Android
> codebase (GPL-3.0, base Metrolist/Rukamori — see `docs/PORTING_MAP.md` and
> `NOTICE.md`) for **sideloading to a personal device** via cloud-Mac CI
> (GitHub Actions `macos-15`, unsigned simulator build + `MoodifyiOS.app`
> artifact each run, `BUILD SUCCEEDED`), because iOS apps cannot be compiled
> on Windows. The app boots in the CI simulator (see screenshots below);
> on-device runtime behaviour (signing, actual playback, CarPlay) still
> needs a physical-device pass. Known partials are listed honestly under
> [Known partials](#known-partials).

**Contents**
- [Screenshots](#screenshots)
- [Features](#features)
- [Known partials](#known-partials)
- [Architecture & diagrams](#architecture--diagrams)
- [How the port maps](#how-the-port-maps)
- [Open & build](#open--build)

## Screenshots

Captured automatically in CI: the `screenshots` job in
`.github/workflows/ios-ci.yml` boots an iPhone simulator on the
`macos-15` runner, installs the app built by the `build` job, seeds
past the onboarding gate, and uploads PNGs as the
**`ios-screenshots` artifact** on each run. Committed captures live in
[`screenshots/`](screenshots/) — currently the Home screen right after
launch (dark theme, floating glass tab bar, Moodify action row). The
feed below the actions populates from YouTube Music once signed in /
network-permitted; deeper screens (player, lyrics, library, settings)
need a UI-test target for taps — planned next.

<p>
  <img src="screenshots/01-home.png" width="300" alt="Moodify iOS — Home screen (DJ Session, Deezer, Catalogs, RSS Podcasts, Prompt actions, floating Home/Search/Library tab bar)">
</p>

*Home — captured from the CI simulator build (run 49025200197). A second
capture (`screenshots/02-home-loaded.png`, ~10 s later) is near-identical
while the remote feed loads.*

App icons (the four bundled variants):

| | | | |
|---|---|---|---|
| <img src="MoodifyiOS/Assets.xcassets/AppIcon.appiconset/icon-1024.png" width="96" alt="Default app icon"> | <img src="MoodifyiOS/Assets.xcassets/AppIconGold.appiconset/icon-1024.png" width="96" alt="Gold app icon"> | <img src="MoodifyiOS/Assets.xcassets/AppIconMidnight.appiconset/icon-1024.png" width="96" alt="Midnight app icon"> | <img src="MoodifyiOS/Assets.xcassets/AppIconRed.appiconset/icon-1024.png" width="96" alt="Red app icon"> |
| *Default* | *Gold* | *Midnight* | *Red* |

*Default icon is generated from the desktop app's `assets/icons/m.ico`
(256 px source, flattened over black at 1024 px for the asset catalog).*

## Features

Same Moodify feature set as Android/PC, ported natively:

- **Playback** — dual `AVPlayer` engine with crossfade, background
  audio (`AVAudioSession`), lock-screen Now Playing + remote commands,
  CarPlay templates (capability-gated, see partials), per-track
  loudness normalization (WEB_REMIX metadata → volume factor),
  tempo via `AVPlayer.rate`, SponsorBlock chapter skips, next-track
  preload.
- **Catalogs & streaming** — YouTube Music via `InnerTubeClient`
  (WEB_REMIX) + `YouTubeDecipher` (JavaScriptCore), with a
  client-fallback chain; Deezer, Jamendo, iTunes and MusicBrainz
  catalogs and Radio Browser live stations resolved to playable
  streams; local/downloaded files and a streaming cache first,
  `.arch` JS module providers (JavaScriptCore, App Attest signing)
  before the network chain.
- **Downloads** — URLSession background downloads, 3 concurrent,
  cache quality tiers (70/128/160/320 kbps mapping kept from desktop).
- **Lyrics** — synced providers (BetterLyrics TTML, LRCLib, KuGou,
  SimpMusic, Unison/Binimum/LrcRed mirrors, Paxsenix, Megalobiz
  scrape, YouTube fallback) plus a plain-text lyrics.ovh last resort.
- **Library** — SwiftData store (playlists, liked songs, history,
  subscriptions, stats), local-media import (document picker,
  AVAsset tags, embedded lyrics), downloads view, offline listening.
- **DJ Session & Prompt playlists** — themed DJ sets with spoken
  intros (`AVSpeechSynthesizer`), vibe-to-playlist prompts via the
  configured AI provider (ChatGPT/OpenRouter/Gemini/Custom) or
  YouTube search fallback.
- **Podcasts** — RSS subscriptions (`XMLParser`), episode lists,
  per-episode downloads/resume positions.
- **Together sessions** — online rooms over WSS and LAN join via
  `NWListener`/`NWConnection`, same message types as Android/PC.
- **Integrations** — Discord Rich Presence (gateway token entered
  manually), Spotify import (official Web API + PKCE OAuth; needs a
  Spotify client id), Last.fm/ListenBrainz scrobbling (≥30 s rule),
  ShazamKit music recognition, verified ZIP backup/restore
  (byte-compatible `moodify-backup` v1 manifest, SHA-256 checked).
- **Look & feel** — Moodify defaults carried over: accent `#FA2D48`,
  dark glass (`.ultraThinMaterial` + specular stroke, floating glass
  tab bar), album-art dynamic color (CoreImage sampling), Poppins →
  system font (documented deviation), 11 player designs with
  DEFAULT/BLUR/GRADIENT/COLORING/BLUR_GRADIENT/GLOW backgrounds.

## Known partials

Honest list (full detail in [`docs/PORTING_MAP.md`](docs/PORTING_MAP.md)):

- **BotGuard PoTokens** — the `PoTokenProvider` seam exists but the
  provider currently returns nil; token-less playback works for a
  while, and a `WKWebView` BotGuard runner is the fix if YouTube
  starts returning 403s.
- **EQ / spatial / independent pitch** — profiles and settings are
  ported; audible DSP needs an `AVAudioEngine` graph (phase 2).
  Normalization + rate tempo work today.
- **Widgets / Live Activities** — phase 2 (no WidgetKit target yet);
  lock-screen Now Playing covers the core case.
- **CarPlay** — needs the CarPlay capability on the app ID (Apple
  approval); without it the scene simply never connects.
- **Cast & AOD** — not ported (no equivalent in a sideload build).
- **Deciphering** — signature/n-function extraction is heuristic
  against evolving player JS (same maintenance burden as NewPipe).

## Architecture & diagrams

SwiftUI surfaces → `AppEnvironment` hub → `AudioEngine` → resolver
chain → SwiftData/`UserDefaults`/files. The file-by-file Android→iOS
mapping is in [`docs/PORTING_MAP.md`](docs/PORTING_MAP.md).

```mermaid
flowchart TB
    subgraph UI["1 · Surfaces — SwiftUI (Features/)"]
        direction LR
        ROOT["RootView<br/>Home · Search · Library tabs<br/>floating glass tab bar"]
        SCR["Player · Queue · Lyrics<br/>Stats · Settings · Detail<br/>Login / Onboarding"]
        CP["CarPlay<br/>CarPlaySceneDelegate<br/>(entitlement-gated)"]
    end
    ENV["AppEnvironment<br/>@Observable composition hub<br/>mirrors Android PlayerConnection"]

    subgraph PLAY["2 · Playback engine — AudioEngine"]
        direction LR
        AE["AudioEngine<br/>AVPlayer ×2 (crossfade)<br/>AVAudioSession background<br/>MPNowPlaying + RemoteCommands"]
        DSP["Loudnorm (volume factor)<br/>tempo via rate · SponsorBlock skips<br/>EQ/spatial graph = phase 2"]
        AE --- DSP
    end

    subgraph RESOLVE["3 · Stream resolution — first hit wins"]
        direction LR
        R1["① Local / downloaded file<br/>DownloadManager (3 concurrent)"]
        R2["② Streaming cache"]
        R3["③ .arch JS modules<br/>JavaScriptCore + App Attest"]
        R4["④ Catalogs → YouTube Music<br/>Deezer · Jamendo · iTunes<br/>MusicBrainz · Radio Browser"]
        R5["⑤ InnerTube WEB_REMIX<br/>+ YouTubeDecipher (JS)<br/>⚠️ PoToken provider = stub"]
        R1 --> R2 --> R3 --> R4 --> R5
    end

    subgraph EXT["Fetched only on demand"]
        direction LR
        LYR["LyricsService<br/>10 providers + lyrics.ovh fallback"]
        AI["AI providers<br/>DJ intros / Prompt playlists"]
        TOG["Together<br/>WSS + LAN (Network.framework)"]
        DISC["Discord presence<br/>(manual gateway token)"]
        SPOT["Spotify PKCE import"]
        SCR2["Last.fm / ListenBrainz"]
        SHA["ShazamKit"]
    end

    subgraph STORE["4 · On-device storage (local-first)"]
        direction LR
        DB[("SwiftData — LibraryEntities<br/>songs · playlists · history · stats")]
        DS[("UserDefaults — AppSettings<br/>theme · audio · AI · accounts")]
        FILES[("Files<br/>downloads · cache · podcasts · backups<br/>ZIP manifest v1, SHA-256 verified")]
    end

    UI --> ENV
    ENV --> AE
    AE -->|"needs playable URL"| R1
    AE -.-> EXT
    R2 <-->|"cache read/write"| FILES
    AE <--> STORE
    CP --> AE
```

**Playing a song:** `AudioEngine` resolves through the chain above
(stream URLs expire, so only files/cache persist), plays on the
crossfading player pair, and publishes Now Playing state to the
mini-player, lock screen and CarPlay. Plays past the history
threshold (30 s default) land in SwiftData and feed stats,
scrobbling (≥30 s, min(50%, 180 s)) and the DJ/mix builders; the
next track preloads in the background.

**Privacy boundary:** library, history, settings and caches live
**on the device** (SwiftData + `UserDefaults` + files). Network
calls happen only for features you use — catalogs, lyrics, artwork,
Shazam, Spotify import, RSS podcasts, AI (user-configured endpoint),
scrobbling, Discord, Together, SponsorBlock, and update checks. See
[`PRIVACY.md`](PRIVACY.md).

## How the port maps

| Android | iOS |
|---|---|
| Jetpack Compose + Material 3 | SwiftUI + system materials (glass) |
| Media3 / ExoPlayer `MusicService` | `AVPlayer` engine + `MPNowPlayingInfoCenter` / `MPRemoteCommandCenter` (background audio) |
| Room DB | SwiftData models (same entities) |
| DataStore preferences | `AppSettings` (`@Observable`, `UserDefaults`) |
| InnerTube (`:core`) + NewPipe | `InnerTubeClient` (WEB_REMIX) + `YouTubeDecipher` (JavaScriptCore) |
| Coil | `AsyncImage` + `ArtworkCache` |
| DownloadUtil / ExoDownloadService | `DownloadManager` (URLSession background downloads) |
| Android Auto | CarPlay (`CarPlaySceneDelegate`, entitlement required from Apple) |
| QS tile / Shazam | ShazamKit music recognition |
| Glance widgets | WidgetKit (phase 2 target) |

See [`docs/PORTING_MAP.md`](docs/PORTING_MAP.md) for the file-by-file mapping, fidelity notes, and
the honest list of what is stubbed vs. fully implemented.

## Open & build

1. Open `MoodifyiOS.xcodeproj` in Xcode 15+ on macOS.
2. Select your (free personal) development team under *Signing & Capabilities*
   — bundle id defaults to `com.moodify.player`; change it if that id is taken
   for your team.
3. Pick an iPhone simulator or your device → ▶︎. Minimum iOS 17 (SwiftData,
   ShazamKit).

After adding/removing Swift files, regenerate the project file:

```bash
python3 tools/gen_xcodeproj.py
```

CI does this automatically (`.github/workflows/ios-ci.yml`, `macos-15`,
unsigned simulator build + unit tests when a test target exists).
Optional keys (`LASTFM_API_KEY`, `JAMENDO_CLIENT_ID`,
`TOGETHER_BEARER_TOKEN`, `DISCORD_APPLICATION_ID`, `SPOTIFY_CLIENT_ID`,
AI settings) come from `Config/Secrets.xcconfig` — copy
`Config/Secrets.example.xcconfig` — or the in-app settings fields at
runtime.

## License

GPL-3.0 (see [`LICENSE`](LICENSE)), same as Moodify Android. Based on an upstream
GPL-3.0 player (© Rukamori and contributors, itself based on Metrolist —
full credits in [`NOTICE.md`](NOTICE.md)).
This is an independent Moodify client, not affiliated with Apple, Google,
or YouTube. Please support artists through official channels.

## Privacy

Local-first like Android: library, history and settings live on device
(SwiftData + `UserDefaults`). Network calls happen only for the features
you use. See [`PRIVACY.md`](PRIVACY.md).
