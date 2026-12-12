# Privacy — Moodify for iOS

Local-first, like Moodify Android: your library, history, playlists and
settings live on this device (SwiftData + UserDefaults). Network calls happen
only for the features you use:

- **Music streaming/search** — YouTube Music (InnerTube), via the same
  endpoints the Android app uses. Playback telemetry (videostats) is sent
  best-effort, as on Android.
- **Catalogs** — Deezer charts/search, Jamendo (with your client id), iTunes
  previews, MusicBrainz metadata, RadioBrowser stations.
- **Lyrics** — the providers enabled in Settings → Lyrics (BetterLyrics,
  LRCLib, KuGou, SimpMusic, Unison, Binimum, LrcRed, Paxsenix with your key,
  Lyrics.ovh, Megalobiz, YouTube). Queries are "artist + title".
- **Scrobbling** (opt-in) — Last.fm / ListenBrainz with your own keys/tokens.
- **Discord presence** (opt-in, sideload/debug) — gateway WebSocket with a
  token you supply.
- **Together sessions** (opt-in) — room relay / LAN peers you invite.
- **AI features** (opt-in) — your configured provider receives prompts for
  playlists, DJ intros and lyric translation. API keys stay on-device.
- **Updates/news check** — GitHub Releases API (Novencry repositories).

No analytics, no ads, no third-party SDKs. Pausing history/search history in
Settings → Privacy stops local recording (and scrobbling/history registration).
