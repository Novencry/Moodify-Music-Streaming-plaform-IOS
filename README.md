# Moodify for iOS

Native SwiftUI client for Moodify: YouTube Music streaming, a local library,
synced lyrics, downloads and DJ sessions. Version 3.5.0 (build 30500),
iOS 17 or later.

This `azu` branch holds the UI rework from 2026-12-13. Every screen below was
captured in the iOS 27.2 simulator (iPhone 18 Pro) after the changes in the
changelog.

**Contents**
- [Screenshots](#screenshots)
- [Changelog](#changelog)
- [Build](#build)
- [License](#license)

## Screenshots

### Onboarding

| Welcome | Permissions | Sign in | Community |
|---|---|---|---|
| <img src="screenshots/01-onboarding-welcome.png" width="200" alt="Welcome"> | <img src="screenshots/02-onboarding-permissions.png" width="200" alt="Permissions"> | <img src="screenshots/03-onboarding-sign-in.png" width="200" alt="Sign in"> | <img src="screenshots/04-onboarding-community.png" width="200" alt="Community"> |

### Home

| Home | Make a playlist | Menu | Updates |
|---|---|---|---|
| <img src="screenshots/10-home.png" width="200" alt="Home"> | <img src="screenshots/11-make-a-playlist.png" width="200" alt="Make a playlist"> | <img src="screenshots/12-home-menu.png" width="200" alt="Menu"> | <img src="screenshots/13-updates.png" width="200" alt="Updates"> |

### Search

| Explore | Category | Results | Albums filter |
|---|---|---|---|
| <img src="screenshots/20-search-explore.png" width="200" alt="Explore"> | <img src="screenshots/21-search-category.png" width="200" alt="Category"> | <img src="screenshots/22-search-results.png" width="200" alt="Results"> | <img src="screenshots/23-search-albums.png" width="200" alt="Albums filter"> |

### Library

| Library | New playlist | Liked Songs | Playlist |
|---|---|---|---|
| <img src="screenshots/30-library.png" width="200" alt="Library"> | <img src="screenshots/31-library-new-playlist.png" width="200" alt="New playlist"> | <img src="screenshots/32-library-liked.png" width="200" alt="Liked Songs"> | <img src="screenshots/33-library-playlist.png" width="200" alt="Playlist"> |

### Settings

| Settings | Settings, scrolled | Playback |
|---|---|---|
| <img src="screenshots/40-settings.png" width="200" alt="Settings"> | <img src="screenshots/41-settings-scrolled.png" width="200" alt="Settings, scrolled"> | <img src="screenshots/42-settings-playback.png" width="200" alt="Playback"> |

## Changelog

The same notes live in [`CHANGELOG.md`](CHANGELOG.md).

### [Unreleased]

Work from 2026-12-13, tested in the iOS 27.2 simulator (iPhone 18 Pro).
Not released.

#### Fixed
- **YouTube Music content was always empty.** The response walker never
  passed list items to the item parser, so Home, Search, Explore and New
  Releases showed nothing. All four now load real content.
- **Settings did nothing until the app was relaunched.** `AppSettings`
  changes were not forwarded to `AppEnvironment`, so screens never
  refreshed. This also left new users stuck on the last onboarding page
  after tapping "Start listening".
- **The bottom tab bar could not be tapped.** A tint layer drawn over the
  Home, Search and Library tabs caught every touch.
- **Settings cards opened the wrong page.** Tapping Appearance could open
  Lyrics, and one tap pushed all four pages. Each card now opens only its
  own page.
- Artwork in YouTube Music lists did not load, and loaded blurry once it
  did. Thumbnails are now found in their nested location and requested at
  544 px.
- Artist names included separators, the item type, durations and play
  counts (for example "Mariah Carey, •, 2.5B plays").
- Search results for albums, artists and playlists were dropped, so the
  Albums filter always showed "No results".
- Moods and genres did not open, because each category needs a `params`
  token that was never passed on.
- Home loaded its feed three to four times at once.
- The Home top bar had no background, so scrolled content showed through
  it.
- **Library and theme changes did not refresh the screen.** Like settings,
  library and theme changes were not forwarded to `AppEnvironment`, so a new
  playlist did not appear until the screen was reopened.
- Play counts were saved as album names (for example an album called
  "2.5M plays"), which filled the Library with fake albums.
- Detail page headers were left aligned in some places (Downloaded) and
  centered in others. They are now always centered.
- The "Import files" button on Local files was cut off at the left edge.
- The floating tab bar rose above the keyboard while typing.

#### Changed
- **Onboarding**: one smooth page animation instead of two stacked ones,
  and all four pages share the same top-aligned layout. Copy no longer
  uses em dashes or "Install-granted", the missing sign-in icon is back,
  and the community page lists the iOS repo first. The microphone prompt
  no longer mentions Android.
- **Home** now matches the desktop app: a DJ pill, a "Make a playlist"
  pill and the YouTube Music shelves. The prompt playlist sheet is a plain
  composer with a text box, a few ideas and one "Create playlist" button.
- **News is now Updates** and lists releases of the iOS app. The release
  fetcher can only read this app's own repo.
- **Search**: the search bar sits at the top of the screen with Cancel
  beside it. Results show in place under the bar, so you can edit the
  query and search again without leaving the screen, and Back from an
  album returns to the results. Filter chips are text only, and Explore
  shows the real "Browse all" categories.
- **Empty states** across the app are plain text with a quiet, centered
  button instead of a large icon in a rounded box.
- **Library** is one plain list, like the desktop Library: pinned Liked
  Songs, Downloaded and Local files, then your playlists (newest first),
  albums and artists. One row holds the Playlists, Albums and Artists chips
  and a + that names a new playlist in a standard alert. Pinned rows use
  neutral gray tiles, and subtitles are just the song count.
- **Settings** is a plain grouped list. The four tinted cards are now
  ordinary rows, the duplicate arrow on the Log in row is gone, and the
  pages are grouped as General, Connections, Storage and About. Footnotes
  that described Android or internal porting notes were rewritten or
  removed, along with their em dashes.
- Playlist pages lost a stray menu icon that repeated the Shuffle button and
  the top-right menu. "Downloads" is now "Downloaded" to match the Library
  row, and "Clear all downloads" only shows when something is downloaded.

#### Removed
- Deezer, Catalogs and RSS Podcasts cards on Home. Deezer always failed to
  load, and none of the three are on the desktop Home.
- The search results "sort" menu, which only reversed the list, and the
  separate search results page it lived on.
- Library Podcasts and Spotify chips, the Songs chip, the Cached and My Top
  pages, the "Most played album" spotlight and the "Top mixes" list. None of
  them are in the desktop Library; listening stats stay under Settings >
  Stats.
- Library search, sort and playlist tag filters, plus the tag manager. A tag
  could only be created from the tag row, which only appeared once a tag
  existed, so on a new install tags could never be made.
- Settings controls that nothing in the app reads, or that did nothing:
  - Whole pages: Canvas, CarPlay settings, Media Notification, Spotify,
    Alternate app icons (no alternate icons are registered) and Changelog
    (it repeated Updates).
  - Appearance: seek slider style, haptics, and the background brightness
    slider.
  - Playback: skip silence, pause when muted, default sleep timer, and the
    Equalizer button (its bands never reach the audio).
  - Content: hide explicit songs and hide videos.
  - Integrations: "Show Spotify playlists in Library"; Discord's activity
    name, details and state fields and its "Authorize in browser" button
    (the redirect was never handled).
  - Proxy (was Internet): the DNS over HTTPS field.
  - Developer: "View diagnostics log", which showed a fixed sentence.
  - The always-on "Permissions available" banner.
- The Deezer, Catalogs and RSS Podcasts pages, the settings that only fed
  them (Jamendo client ID, RSS auto-download, Together bearer token) and the
  RSS podcasts storage row. "Moodify" settings is now "DJ".

## Build

1. Open `MoodifyiOS.xcodeproj` in Xcode on macOS.
2. Pick your development team under *Signing & Capabilities* (bundle id
   `com.moodify.player`).
3. Choose an iPhone simulator or device and run.

Optional API keys come from `Config/Secrets.xcconfig` (copy
`Config/Secrets.example.xcconfig`) or from the in-app settings fields.

## License

GPL-3.0, see [`LICENSE`](LICENSE) and [`NOTICE.md`](NOTICE.md) for credits.
Not affiliated with Apple, Google or YouTube. Please support artists through
official channels. Privacy notes are in [`PRIVACY.md`](PRIVACY.md).
