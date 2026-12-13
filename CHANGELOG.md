# Changelog

All notable changes to Moodify for iOS are documented here. The format is
based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and
versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
The current app version is 3.5.0 (build 30500).

## [Unreleased]

Work from 2026-12-13, tested in the iOS 27.2 simulator (iPhone 18 Pro).
Not released.

### Fixed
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

### Changed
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

### Removed
- Deezer, Catalogs and RSS Podcasts cards on Home. Deezer always failed to
  load, and none of the three are on the desktop Home.
- The search results "sort" menu, which only reversed the list, and the
  separate search results page it lived on.
