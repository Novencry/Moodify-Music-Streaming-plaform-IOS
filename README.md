# Moodify for iOS

Native SwiftUI port of **[Moodify Android](https://github.com/Novencry/Moodify-Music-Streaming-plaform-Android)**
(local-first music player: YouTube Music / Spotify / Jamendo / Deezer catalogs,
downloads, synced lyrics, podcasts, mixes, DJ Sessions, Prompt playlists,
Together sessions, statistics, backup/restore).

> Status: **in-progress port.** This repository is being built from the Android
> codebase (`D:\MoodifyAndroid`, GPL-3.0, base Metrolist/Rukamori — see
> `docs/PORTING_MAP.md` and `NOTICE.md`). It targets **sideloading to a personal
> device** and **cloud-Mac CI** (GitHub Actions `macos-14`), because iOS apps
> cannot be compiled on Windows.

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

CI does this automatically.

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

See `docs/PORTING_MAP.md` for the file-by-file mapping, fidelity notes, and
the honest list of what is stubbed vs. fully implemented.

## License

GPL-3.0 (see `LICENSE`), same as Moodify Android. Based on an upstream
GPL-3.0 player (© Rukamori and contributors, itself based on Metrolist).
This is an independent Moodify client, not affiliated with Apple, Google,
or YouTube. Please support artists through official channels.

## Privacy

Local-first like Android: library, history and settings live on device
(SwiftData + `UserDefaults`). Network calls happen only for the features
you use. See `PRIVACY.md`.
