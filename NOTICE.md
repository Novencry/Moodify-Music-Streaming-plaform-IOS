# Notice

Moodify for Android is a modified version of
[ArchiveTune](https://github.com/rukamori/ArchiveTune)
(© Rukamori and the ArchiveTune contributors), itself based on
[Metrolist](https://github.com/mostafaalagamy/Metrolist) by Mostafa
Alagamy and the ViMusic/OuterTune lineage. The full GPL-3.0 license
text is in [LICENSE](LICENSE); upstream copyright notices in source
file headers are preserved.

## Changes made for Moodify (GPL-3.0 §5 prominent-notice requirement)

- Renamed the application to **Moodify** end to end: app name,
  `applicationId`/`namespace`/packages
  (`moe.rukamori.archivetune` → `com.moodify.player`, other
  `moe.rukamori.*` modules → `com.moodify.*`), launcher/icon assets
  (new note-on-`#FA2D48` artwork), root project and module names.
- Discord Rich Presence now uses the Moodify Discord application
  (`1471077862894207160`, the same app as the desktop client) and
  Moodify texts/assets hosted from this repository; the in-app
  updater checks this repository's Releases
  (`Novencry/Moodify-Music-Streaming-plaform-Android`).
- Removed upstream branding links/hosts (website, donate, admin/
  gatekeeper data server, store-listing metadata); the Together
  server list is now read from `KoiverseServer.txt` in this repo.
- Moodify UI-style defaults: dark mode on, dynamic artwork color
  with `#FA2D48` default accent, `BLUR_GRADIENT` player background,
  glass mini-player/navigation-bar backgrounds.
- Version aligned with the desktop release line (`3.4.9`).

ArchiveTune™ name, logo and official branding are trademarks of
their respective owners and are not used in this project. This is
an independent client, not affiliated with Google LLC, YouTube, or
the ArchiveTune project.
