# Plan — SnyBy on Android (phones) and on the AYN Thor

**Goal.** A third SnyBy app, for Android, built from the same Flutter code as the PC and the
iPhone. It does what the iPhone app does: it plays the library, syncs with the PC, downloads
music, anime episodes and torrents itself, and plays episodes. On the **AYN Thor**, a dual-screen
Android handheld, the app runs on the top screen and the **bottom screen shows the player
controls**. The handheld's buttons drive the whole app.

**Decisions taken with the user (2026-12-18).**
- **Thor bottom screen: player controls.** The top screen shows the normal app (library, anime,
  the episode video). The bottom screen shows what is playing, with its controls:
  - **For music:** the cover, the title, a seek bar, previous / play-pause / next, the volume and
    the next few songs of the queue.
  - **For an episode:** play-pause, ±10 s, audio and subtitle tracks, and the next episode.
- **Downloads: like the iPhone.** Android downloads by itself, with the same pure-Dart code the
  iPhone uses: YouTube (`dart_youtube`), Soulseek, quality upgrade, and anime torrents
  (`PhoneTorrentEngine`, the patched `dtorrent_task_v2`). The same opt-outs and Wi-Fi rules
  apply. Nothing new is downloaded from Spotify, Deezer or any DRM source.
- **Install: a signed APK and an in-app updater.** Each GitHub release carries a signed APK. The
  app checks releases the way the Windows app does, and offers to install the new APK. There is
  no Play Store.

**Out of scope.** Play Store publishing; Android TV; tablets' own layouts (they get the phone or
the wide layout the window size picks); other dual-screen devices beyond what the generic
"built-in second display" detection gives for free; a version bump or release (done separately
when the user asks).

**Facts this plan relies on.**
- The AYN Thor has a 6″ 1080×1920 120 Hz OLED top screen, used in landscape, and a 3.92″
  1240×1080 60 Hz OLED touch bottom screen. It runs on a Snapdragon 8 Gen 2 (the Lite model
  has a Snapdragon 865) under Android 13. It has a D-pad, ABXY, two sticks and L/R buttons.
- Android shows a second built-in panel as a second `Display`. An app draws on it with a
  `Presentation` window, or with an Activity launched on that display
  (`ActivityOptions.setLaunchDisplayId`). Android's developer options can **simulate a second
  display**, which is how this is tested without a Thor.
- The repo has no `android/` folder yet. Two lines already know Android: `pair_page.dart:22`
  `_canScan` and `sync_page.dart:114` `_isPhone`. 29 `Platform.isIOS` checks decide behaviour;
  Task 2 sorts them.

---

## Architecture

```
lib/core/device_kind.dart (new)    isPhone (iOS | Android), isApple, isAndroid, isDesktop, hereName
        │ replaces the "phone" meaning of Platform.isIOS everywhere (Task 2)
        ▼
AppServices (lib/app/services.dart)
  downloads  → Downloads.mobile(...)        (today's Downloads.iphone, renamed; Android too)
  device lib → AndroidMusicLibrary          (MediaStore, channel snyby/media_library, Kotlin)
  volume     → AndroidSystemVolume          (AudioManager STREAM_MUSIC, channel snyby/volume)
  background → MobileBackground             (iOS grace period | Android foreground service)
  updates    → UpdateService(apk)           (SnyBy-<v>-android.apk + SHA256SUMS, install intent)
main.dart
  media session → AudioServiceBridge on both phones (lock screen, notification, cover)
  second screen → SecondScreen.start() when a built-in second display exists (Thor)

android/ (new, Kotlin)
  MainActivity : AudioServiceActivity
  MediaLibraryChannel, VolumeChannel, BackgroundChannel (foreground service), InstallChannel,
  WifiChannel (Wi-Fi state + multicast lock), SecondScreenChannel (Presentation + 2nd engine)

Second screen (Thor bottom screen)
  main engine ── SecondScreenBridge.publish(state JSON, ≤ 4/s and on change) ──► Kotlin relay
  second engine (entry point secondScreenMain) ◄── state            ── commands ──► main engine
```

The native channels keep the **iOS names and methods** (`snyby/media_library`, `snyby/volume`,
`snyby/background`). That way the Dart side of the Music library, the volume and the background
work stays one class per feature, with an Android implementation behind the same calls.

---

# Phase A — Android phones

## Task 1 — The `android/` project

- Run `flutter create --platforms=android --org io.github.snyby --project-name snyby .` in a
  worktree, then keep only `android/` and the matching `.gitignore` lines.
- Set the application id to `io.github.snyby.snyby`, the same as the iOS bundle id.
- `minSdk 29` (Android 10, scoped storage everywhere), `targetSdk 35`, Kotlin, Java 17.
- Add `media_kit_libs_android_video` (the mpv build for Android) next to the Windows and iOS
  libs. Check that `audio_service`, `audio_session`, `bonsoir`, `mobile_scanner`, `file_picker`,
  `flutter_secure_storage`, `share_plus` and `path_provider` need nothing else.
- In `AndroidManifest.xml`:
  - **Permissions:**
    - `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_WIFI_STATE`, `CHANGE_WIFI_MULTICAST_STATE`
      (mDNS sync discovery, torrent LSD);
    - `WAKE_LOCK`, `POST_NOTIFICATIONS`;
    - `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `FOREGROUND_SERVICE_DATA_SYNC`;
    - `CAMERA` (pairing QR);
    - `READ_MEDIA_AUDIO` (the phone's own music, Task 6);
    - `REQUEST_INSTALL_PACKAGES` (the updater).
  - The `audio_service` service and receiver.
  - `MainActivity` extends `AudioServiceActivity`.
- App icon and label from the existing icon set, plus the adaptive icon.

## Task 2 — One meaning per platform check (`lib/core/device_kind.dart`)

`DeviceKind` holds `isPhone` (iOS or Android), `isApple`, `isAndroid` and `isDesktop` (Windows).
`hereName` gives the words for this device: "this iPhone", "this phone", or "this PC". Each of the
29 `Platform.isIOS` checks becomes one of these:

| Where | Today | Becomes |
|---|---|---|
| `services.dart:147` device library | iOS Music library | `isPhone` (Android: Task 6) |
| `services.dart:186` downloads | `Downloads.iphone` | `isPhone` → `Downloads.mobile` |
| `platform_paths.dart:45` Inbox | iOS | `isPhone` |
| `device_identity.dart:34` default name | `'iPhone'` | iPhone / Android model name (`Build.MODEL`, "AYN Thor") |
| `downloads.dart:442` `isOnWifi` | `en0` | Apple: `en0`; Android: Wi-Fi channel (Task 3) |
| `device_music_library.dart:49` | `IosMusicLibrary` | Apple / Android implementation |
| `main.dart:85,102,128,178` | session, lifecycle | `isPhone` |
| `system_volume.dart:20` | iOS | phones (Task 4) |
| `ios_background.dart:12` | grace period | `MobileBackground` (Task 5) |
| `anime_settings.dart:66`, `show_page.dart:359,393,401`, `files_page.dart` | iPhone texts / rules | `isPhone` + `hereName` |
| `episode_player.dart:213,224,637,653,788` | Windows or iOS | Windows or `isPhone` (touch controls on phones) |
| `settings_page.dart:71,113`, `shell.dart:35`, `window_frame.dart:50` | iPhone words, lock screen covers, insets | `isPhone` + `hereName` |

Each line reviewed **by meaning**: what is about **Apple** (Music library access, the `en0`
interface, AAC preference, background grace) stays Apple-only or gets its Android counterpart.
What is about **a phone** (touch UI, hash store, Wi-Fi-only downloads, "let your PC download it")
uses `isPhone`. Pure rename, no behaviour change on iOS or Windows; CI's existing tests prove it.

## Task 3 — Services on Android

- **Downloads:** rename `Downloads.iphone` to `Downloads.mobile` and use it on Android too.
  Check `DartYoutubeDownloader` on Android: the IOS_PRODUCER then VISIONOS clients, and the 403
  refresh. On Android, mpv plays Opus, so `preferAac` is Apple-only. Check what the iPhone path
  does for tags (`catalogTags: true`, no ffmpeg) and covers (`DownloadCovers`) on Android.
- **Wi-Fi rule:** `WifiChannel.isOnWifi()` asks `ConnectivityManager` for the active network's
  `NetworkCapabilities.TRANSPORT_WIFI`. The same channel holds a `WifiManager.MulticastLock`
  while sync discovery or a torrent runs; `bonsoir` mDNS and LSD need it on many phones.
- **Library folder:** use the app-specific external folder (`getExternalStorageDirectory()`,
  `Android/data/io.github.snyby.snyby/files/SnyBy`), with the hash store like the iPhone
  (`readableNames: false`). It needs no storage permission. A visible "Music/SnyBy" folder
  through MediaStore is left for later.
- **Anime torrents:** `PhoneTorrentEngine` as on iOS. `TorrentTask.localNetworkDiscovery` is
  already `!Platform.isIOS`, so LSD and UPnP run on Android, under the multicast lock.

## Task 4 — Media session and volume

- `AudioServiceBridge` on Android too. It gives the notification with its controls, the lock
  screen, Bluetooth / headset buttons and audio focus (`audio_session`). Set the notification
  channel, small icon and `androidStopForegroundOnPause: false`, so a paused song keeps its
  notification.
- The lock-screen covers (`lockScreenCoversProvider`) on both phones: the `artUri` file works for
  the Android notification too.
- `AndroidSystemVolume`: the in-app volume is the phone's media volume, as on the iPhone. It
  reads and sets `AudioManager.STREAM_MUSIC`, and listens through a
  `ContentObserver(Settings.System)`. Channel `snyby/volume` and `snyby/volume/changes`, with
  the same methods as iOS.

## Task 5 — Work that goes on in the background

Downloads, torrents and a running sync go on when the app is in the background, which iOS does
not allow. `MobileBackground.run(body)`:
- On **iOS** it is the grace period, as today.
- On **Android** it starts a `dataSync` **foreground service**, with a quiet notification such
  as "Downloading 3 songs", and stops it when the queue and sync are idle. The service starts
  only while the app is visible (an Android 12+ rule); Android 14 caps it at 6 h per day.
- `Downloads.setForeground` and `sync.setForeground` keep their iOS meaning only on iOS. On
  Android, the opt-outs and the Wi-Fi rule decide.

**Done (2026-12-29), with these choices:** `BackgroundWork` (Dart) and
`BackgroundWorkService` (Kotlin), next to the iPhone's `MobileBackground`.
The service starts after 3 s of work, or at once when leaving the app. In the
background, episodes need Wi-Fi, and work that has not moved for 15 minutes
ends. Swiping SnyBy away stops the downloads; they go on at the next start.

## Task 6 — The phone's own music (MediaStore)

`AndroidMusicLibrary implements DeviceMusicLibrary`, through the Kotlin `MediaLibraryChannel`:
- `status` / `requestAccess` → `READ_MEDIA_AUDIO`.
- `songs` → a `MediaStore.Audio.Media` query:
  - columns: `_ID`, `TITLE`, `ARTIST`, `ALBUM`, `ALBUM_ARTIST`, `DURATION`, `DATE_MODIFIED`,
    `SIZE`, `MIME_TYPE`;
  - filter: `IS_MUSIC = 1`;
  - the id is `_ID` as a string.
- `lastModified` → `MediaStore.getGeneration(context, VOLUME_EXTERNAL)`.
- `export(id, dest)` → copies the `content://` stream to `dest`. A song is never re-encoded, and
  the file stays as it is in the phone's library.
- `artwork(id, maxSize)` → `ContentResolver.loadThumbnail(uri, Size(maxSize, maxSize))`, as
  JPEG.

`DeviceLibrary`, the matching (tags plus duration), "already on this phone" in sync and the
playback cache stay as they are. Their tests run on the fake.

**Done (2026-12-31), with these choices:** `MediaLibrary.kt`, on the iPhone's channel
(`SystemMusicLibrary` in Dart serves both). A song's id is `<row>-<size>-<modified>`, so a
renumbered MediaStore never gives another song. Android 12 and older use
`READ_EXTERNAL_STORAGE`. Access is asked at the first music sync that has songs to download,
only while SnyBy is on screen. Copies keep their own format.

## Task 7 — Episodes and the player on Android

- `episode_player.dart`: Android plays episodes, with the touch controls and safe-area insets of
  the iPhone. Hardware decoding through mpv `hwdec=mediacodec` (media_kit's default on Android).
  Log `hwdec-current` as on Windows.
- Downloaded / Files / show page: the texts use `hereName`, and "Copy here" and "Get it here"
  work on Android as on the iPhone.
- Landscape: phones show the episode player full screen in landscape and lock the rest of the
  app to portrait, except on the Thor (Phase B, Task 13).

## Task 8 — Updates on Android (`lib/app/updates.dart`)

- `UpdateService` finds the `SnyBy-<version>-android.apk` asset next to `SnyBy-setup-…exe` and
  checks its hash in `SHA256SUMS.txt`, as for Windows.
- `install()` downloads the APK into the cache folder, then calls `InstallChannel.install(path)`.
  That runs `Intent.ACTION_VIEW` on a `FileProvider` URI, of type
  `application/vnd.android.package-archive`.
- The first time, Android asks to allow **Install unknown apps** for SnyBy. When it is off
  (`canRequestPackageInstalls()`), the banner explains it and opens the setting.
- Every APK is signed with the same key. Android refuses an update signed with another key (Task 9).
- The one-at-a-time guard and the cleaning of old downloads, as on Windows.

## Task 9 — CI and release

- **Signing key (the user, once):** create it with `keytool -genkeypair -v -keystore
  snyby-release.jks -alias snyby -keyalg RSA -keysize 4096 -validity 10000`. Back it up
  somewhere safe: **losing it means no SnyBy update can ever install over the old one.** Add
  four GitHub secrets: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`,
  `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. Claude never handles these values.
- **`android/app/build.gradle.kts`:** the release signing config reads `key.properties`, which
  CI writes from the secrets; with no `key.properties`, a local build is a debug build.
  `versionName` and `versionCode` come from `pubspec.yaml` (`0.9.0+46` gives code 46).
- **`ci.yml`:** add an `android` job on `ubuntu-latest` (Java 17, Flutter 3.50.2,
  `pub get --enforce-lockfile`, `flutter build apk --debug`) for every PR, like `windows`. The
  lockfile is regenerated in CI, as was done in #180, because local Flutter is too old.
- **`release.yml`:**
  - An `android` job that decodes the keystore, runs
    `flutter build apk --release --target-platform android-arm64`, renames the APK to
    `SnyBy-<v>-android.apk` and uploads it.
  - `publish` waits for it and adds the APK to the release and to `SHA256SUMS.txt`.
  - arm64 only: the Thor and current phones are arm64, and the APK stays smaller.

## Task 10 — Tests (CI runs them; do not run locally)

- **`device_kind`:** `hereName` and the classification, with platform overrides.
- **`AndroidMusicLibrary`:** decoding of the channel answers, against a mocked
  `MethodChannel`: songs, generation, refusal.
- **`AndroidSystemVolume`, `WifiChannel`, `MobileBackground`:** channel calls in order, and
  errors that don't break playback or downloads.
- **`UpdateService`:**
  - the APK is chosen on Android and the setup on Windows;
  - a wrong hash is refused;
  - the "unknown apps" state is reported.
- **Existing iOS and Windows tests:** stay green, which proves Task 2 is a pure rename.

---

# Phase B — AYN Thor

## Task 11 — Finding the second screen

`SecondScreenChannel.displays()` lists `DisplayManager.getDisplays(DISPLAY_CATEGORY_PRESENTATION)`.
A **built-in** second display, one that is not `FLAG_PRESENTATION` from a cast or HDMI, turns
the feature on. `Build.MANUFACTURER == "AYN"` and a model containing "Thor" only choose the
default layout and the device name. Settings › Playback gets **Second screen: Player controls /
Off**, on by default where a built-in second display exists. A second screen plugged in or
removed is followed (`DisplayListener`).

## Task 12 — The bottom screen: player controls

**Native side (`SecondScreenChannel`, Kotlin, about 200 lines, no third-party plugin):**
- It starts a second Flutter engine from a `FlutterEngineGroup`, so both engines share the VM,
  at the entry point `secondScreenMain`, marked `@pragma('vm:entry-point')` in
  `lib/second_screen/main.dart`.
- It shows that engine in a `Presentation` on the bottom display. **Fallback, if the Thor's
  Presentation doesn't take touch:** an Activity launched on that display with
  `ActivityOptions.setLaunchDisplayId`.
- It relays messages between the two engines through a `BasicMessageChannel<String>`, a
  `snyby/second_screen` relay; neither engine sees the other's objects.

**Main engine (`lib/second_screen/bridge.dart`):** `SecondScreenBridge` listens to
`PlayerService.states`, the episode player and the cover cache, and publishes one small JSON
state on each change, at most 4 per second while playing:
- the mode: `music`, `episode` or `idle`;
- the title, the artist or show and episode, and the cover file path;
- the position, the duration, whether it is playing, and the volume;
- the next 5 songs of the queue;
- for episodes, the audio and subtitle tracks and whether there is a next episode.

It receives commands and calls the same methods the main screen's buttons call: `play`, `pause`,
`next`, `previous`, `seek(ms)`, `jumpTo(i)`, `volume(v)`, `seekBy(±10 s)`, `audioTrack(id)`,
`subtitleTrack(id)`, `nextEpisode`. The state and command formats are a tested Dart class used
on both sides.

**Second engine UI (`lib/second_screen/`):** about 1240×1080 px, nearly square, OLED, touch;
no Riverpod or database, only the state stream.
- **Music:** the cover (large, left), the title and artist, a seek bar, and big buttons for
  previous, play-pause and next. Then the volume slider, and on the right the next songs, tap
  to jump.
- **Episode:** the show, the episode number, the seek bar, then ±10 s and play-pause, the Audio
  and Subtitles pickers, and Next episode.
- **Idle:** the SnyBy logo and the last played song, with tap to resume.
- The same colours and fonts as the app (`Uv`, Inter and Cormorant Garamond). Black stays black
  on OLED, and buttons are at least 64 px.
- Reconnect: when the main engine restarts, the bottom screen shows "Waiting for SnyBy…" until
  the first state arrives.

## Task 13 — The handheld's buttons, and landscape

- **Gamepad as keys:** Flutter receives the D-pad as the arrow keys and ABXY / L1 / R1 /
  Start / Select as `LogicalKeyboardKey.gameButton*`. App-wide `Shortcuts`:
  - A activates;
  - B goes back;
  - X plays or pauses;
  - Y opens the queue;
  - L1 / R1 go to the previous / next song (or −10 s / +10 s in the episode player);
  - Start opens Now playing.

  The same works with any controller on an Android phone.
- **Focus:** every list, tab and button must be reachable with the D-pad. Run a focus traversal
  pass over the shell, the library, search, anime and settings, with a visible focus ring
  (`Uv.pink` outline) when the last input was a key.
- **Top screen in landscape:** 1920×1080 at a density of about 2.6 is about 740×415 dp, so wide
  but short. The shell's wide layout applies; check that Now playing, the queue sheet, search and
  the episode player fit 415 dp in height. Now playing's two-pane layout needs 1200 px, so it
  falls back to one column; with the second screen on, the top screen's Now playing can show
  the cover and lyrics/queue only.

## Task 14 — Tests

- `SecondScreenState` encode / decode, with every field and old or missing fields tolerated.
- `SecondScreenBridge`:
  - player states give the published state, throttled to 4 per second;
  - each command calls the matching `PlayerService` or episode-player method, on fakes.
- The second-screen widgets, against a fake state stream: music, episode, idle and waiting.
- Gamepad shortcuts: key events give the expected player calls.
- **Not covered by CI:** the real Presentation and the second engine. Covered by Task 15.

---

## Task 15 — Checks on devices (the user)

Claude cannot run Android hardware. The user checks, on an Android phone:
1. install the APK and open it;
2. pair with the PC by QR, and sync;
3. play music, with the lock screen, the notification and a headset;
4. download a song and an episode on Wi-Fi, with the app in the background;
5. run a torrent;
6. use the phone's own music;
7. install the next release from the in-app updater.

Then on the Thor:
1. the bottom screen shows the controls, which follow the music and episodes;
2. its buttons work;
3. the whole app works with the D-pad and ABXY;
4. the top screen is laid out right in landscape.

Before a Thor is at hand, Task 12 can be checked on any phone or emulator with *Developer
options › Simulate secondary displays*.

## Order and milestones

**Changed with the user (2026-12-18): the Thor first.** The order is now
1 → 2 → 7 → 11–13, with the test APK from CI (`SnyBy-android` artifact,
debug key), then 3, 4, 5, 6, 8, 9. Done: 1 (#215), 2 and 7 (#216), 11–13
(the second screen and the buttons). The rest of this section is the
original order.

1. **0.9.0 "Android":** Tasks 1–10. One PR per task where possible, each green in CI, in this
   order: 1 → 2 → (3, 4, 6 in parallel) → 5 → 7 → 8 → 9 → 10. Release when the user has run the
   phone checklist.
2. **0.9.x "Thor":** Tasks 11–14, then the Thor checklist.

## Risks

- **YouTube on Android:** the iPhone's clients may behave differently from an Android device.
  Mitigation: the same 403-refresh and back-off. A short live probe in CI, as was done for the
  iPhone, before release.
- **Android kills background work** (battery savers, some brands more than others). The
  foreground service covers it; the settings page links to "Battery › Unrestricted" when
  downloads stop.
- **The Thor's bottom screen** may not be a plain Presentation display, for example if AYN's
  dual-screen mode reserves it. Then use the Activity-on-display fallback (Task 12); if neither
  works, the feature stays off and the normal app still works.
- **Signing key loss** blocks all updates. The user keeps a backup; it never goes in the repo.
- **Play Protect** may warn on a sideloaded APK. That is expected without the Play Store.
- **Lockfile:** adding `media_kit_libs_android_video` needs a lockfile regenerated in CI
  (`--enforce-lockfile`), as in #180.
