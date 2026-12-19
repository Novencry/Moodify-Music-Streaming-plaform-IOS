# Moodify for iOS

Native SwiftUI client for Moodify: YouTube Music streaming, a local library,
synced lyrics, downloads and DJ sessions. Version 3.6.3 (build 30603),
iOS 17 or later.

Every screen below was captured in the iOS 27.2 simulator (iPhone 18 Pro)
after the changes in the changelog.

**Contents**
- [Install](#install)
- [Screenshots](#screenshots)
- [Changelog](#changelog)
- [Build](#build)
- [License](#license)

## Install

Moodify for iOS is not on the App Store. It ships as an unsigned `.ipa` file
that you install yourself with [Sideloadly](https://sideloadly.io), which signs
it with your own Apple ID.

### What you need

- An iPhone or iPad on iOS 17 or later.
- A Mac or Windows PC with [Sideloadly](https://sideloadly.io) installed. On
  Windows, also install iTunes and iCloud from Apple's website (not the
  Microsoft Store versions), because Sideloadly uses their device drivers.
- An Apple ID. A free one works; a paid developer account removes the
  7-day limit described below. A secondary Apple ID is fine.
- A USB cable for the first install.

### First install

1. Download `Moodify-<version>.ipa` from the
   [latest release](https://github.com/Novencry/Moodify-Music-Streaming-plaform-IOS/releases/latest).
2. Connect the iPhone to the computer with the cable, unlock it, and tap
   **Trust** if it asks whether to trust this computer.
3. Open Sideloadly. Check that your iPhone is selected in the **iDevice**
   list.
4. Drag the `.ipa` onto the Sideloadly window (or click the IPA icon and pick
   the file).
5. Type your Apple ID email in the **Apple account** field and click
   **Start**. Enter your Apple ID password, and the two-factor code if asked.
   Sideloadly sends these only to Apple to create the signing certificate.
6. Wait for **Done.** in the Sideloadly log. Moodify now appears on the
   iPhone home screen.
7. On the iPhone, open **Settings > General > VPN & Device Management**, tap
   your Apple ID under Developer App, and tap **Trust**.
8. If iOS shows "Developer Mode required", open **Settings > Privacy &
   Security > Developer Mode**, turn it on, and restart the iPhone when asked.
9. Open Moodify. You can sign in to YouTube Music from the onboarding screens
   or later from Settings.

### Keeping it working (free Apple ID)

Apps signed with a free Apple ID stop opening after **7 days**. To refresh
before then, either:

- connect the iPhone and install the same `.ipa` again with Sideloadly, or
- in Sideloadly, turn on **Auto Refresh** (in the advanced options) and keep
  the computer on with Sideloadly running and the iPhone on the same Wi-Fi.

A free Apple ID can also only have 3 sideloaded apps installed at a time.

Your library, playlists, downloads and settings stay on the phone when you
refresh or update, as long as you use the same Apple ID.

### Updating

Moodify checks GitHub once a day and shows "Moodify X is available" when a
new release is out. You can also check in **Settings > Updates**. To update,
download the new `.ipa` from the release page and install it with Sideloadly
over the current app, with the same Apple ID, exactly as in the first install.
Do not delete the old app first, or your library is lost.

### Common problems

| Message | Fix |
|---|---|
| "Untrusted Developer" when opening the app | Settings > General > VPN & Device Management, trust your Apple ID (step 7). |
| "Developer Mode required" | Settings > Privacy & Security > Developer Mode, turn it on, restart (step 8). |
| App opens and closes right away after a week | The 7-day signature expired. Install the `.ipa` again with Sideloadly. |
| Sideloadly: "maximum number of apps" | A free Apple ID allows 3 sideloaded apps. Delete one, or use another Apple ID. |
| Sideloadly does not see the iPhone (Windows) | Install iTunes and iCloud from apple.com, reconnect the cable, and tap Trust on the iPhone. |

Other sideloading tools such as AltStore or SideStore can install the same
`.ipa`.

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

### [3.6.3] - 2026-12-18

#### Fixed
- **Every screen was letterboxed on iPhone.** The app had no launch screen,
  so iOS ran it at an old, smaller screen size and scaled it up: black bars
  above and below, oversized text and cut-off labels. The app now has a
  launch screen and fills the display. CI and the release build fail if the
  launch screen goes missing.

### [3.6.2] - 2026-12-18

#### Fixed
- **The app could not be installed on any iPhone or iPad.** Info.plist
  listed "iPhone" and "iPad" under UISupportedDevices, which expects exact
  model codes, so iOS rejected every device with
  DeviceNotSupportedByThinning. The key is removed, and the release build
  now fails if it comes back.

### [3.6.1] - 2026-12-16

#### Fixed
- In 3.6.0, empty API key fields were built into the app as two quote
  marks, so the app treated the Last.fm key, AI key and Together token as
  set. The app now ignores surrounding quotes, and the release build writes
  empty values. Web addresses in build settings are no longer cut off at
  "//".

### [3.6.0] - 2026-12-16

Unsigned `.ipa` for sideloading with Sideloadly. Tested in the iOS 27.2
simulator (iPhone 18 Pro); not yet tested on a physical iPhone.

#### Added
- **Update check** for sideloaded installs. Once a day the app asks GitHub
  Releases for a newer version and offers it once ("Get update" opens the
  release page). Settings > Updates shows the installed version and a "Check
  for updates" button. An iPhone app installed with Sideloadly cannot replace
  itself, so the update is still installed with Sideloadly.
- **Made for You** on Home: Discover Weekly, Daily Mix and a Daylist named
  for the time of day, ported from the desktop app's mix builders. They are
  built from your history, likes and playlists plus YouTube Music radio,
  refresh weekly, daily and per time block, and fall back to Quick Picks on
  a new install.
- **Release Radar** on Home: recent albums and singles from artists you
  follow or play most, with a local notification for new ones when
  notifications are already allowed.
- **Playlist import** from the Library "+" menu: a Spotify playlist link (no
  Spotify account needed), a Moodify share link or `moodify://playlist/`
  link from the desktop app, or a `.m3u`, `.m3u8` or `.moodify-playlist.json`
  file. Each song is matched to YouTube Music by title, artist and length,
  with progress, Cancel and an "Imported N of M songs" summary.
- Following an artist is saved on the phone, shows them in Library and feeds
  Release Radar. When signed in, likes and follows also reach your YouTube
  Music account.

#### Fixed
- **Downloads ran at playback speed** (about 107 seconds for one song)
  because YouTube slows plain full-file requests. Downloads now ask for a
  byte range and finish in a second or two.
- A download that finished while the app was closed was dropped. Each
  download now records its song and file name, so iOS can hand it over after
  a relaunch. A server error page is no longer saved as a song, and failures
  show on the Downloaded page.
- Imported audio files did not appear in Local files until the app was
  reopened, and a rescan after reinstalling the app would have deleted them.
- Word-by-word lyrics split words into syllables ("real i zed") and long
  lines ran off the left edge. Wide cover art could push the lyrics, player
  and playlist backgrounds off screen; all of them now use one bounded image
  view.
- Spotify imports keep the playlist cover. Playlists without a cover show
  their first song's artwork in Library and on Home.
- The player showed "Playing from" twice, and several screens still used
  em dashes.
- **Radio and "Up next" were always empty.** The YouTube Music response
  walker skipped dictionaries stored in lists, so Start radio, the endless
  queue, album headers and YouTube's own lyrics found nothing. Radio now
  returns 50 songs for a test track instead of 0.
- Album pages showed a generic "Album" with no artwork or artist.
- Opening an album saved its songs and artists into the Library, and
  importing a playlist filled Library with every artist in it. Library now
  lists albums of liked songs and artists you follow or like songs by.
- A network blip benched a YouTube client for 10 minutes, and an unplayable
  video was reported as a bot check.
- Make a playlist could queue an unrelated first search result when nothing
  matched.
- Playback speed changed pitch too; pitch now stays the same.
- "Go to artist" in the queue did nothing.
- A wide cover image pushed playlist headers off center.
- The scheduled backup was never allowed to run (missing background task
  registration), and finished background downloads could be dropped after
  the app was relaunched.
- The sign-in cookie is stored in the Keychain instead of plain settings.
- **YouTube songs could not play.** Stream selection picked the bitrate
  closest to the quality setting without checking the format, so every
  setting chose WebM/Opus, which AVPlayer cannot open. Only AAC in MP4 is
  now eligible, with muxed MP4 as a fallback. Downloads used the same
  choice and now save playable `.m4a` files.
- A stream that failed to open left the player stuck. Track load failures
  are now observed, so the error shows and "Auto-skip on error" moves on.
- Imported local songs lost their file location when reloaded from the
  library, so they were sent to YouTube and failed.
- BetterLyrics never returned lyrics because the app called the service's
  index page instead of `/getLyrics`.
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
- The Equalizer (its bands never reached the audio), the unreachable Live
  radio, Jamendo, Deezer and iTunes catalog code, the RSS podcast service,
  the old Spotify sign-in screens, and settings nothing read (skip silence,
  haptics, seek slider style, default sleep timer, hide explicit, hide
  videos, DNS over HTTPS, Jamendo ID).
- Discord Rich Presence that signed in with a pasted Discord account token.
  It broke Discord's rules on automating personal accounts and sent cover
  art Discord rejects. Presence will return through Discord's official
  Social SDK.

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
