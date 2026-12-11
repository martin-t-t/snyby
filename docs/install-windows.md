# Installing SnyBy on Windows

## With the installer (recommended)

1. Open the repository's **Releases** page and download `SnyBy-setup-<version>.exe` from the latest release.
2. Run it. The installer is not code-signed, so Windows SmartScreen may show *"Windows protected your PC"* the first time: click **More info → Run anyway**.
3. No administrator rights are needed: SnyBy installs for your user in `%LOCALAPPDATA%\Programs\SnyBy`, with a Start menu entry (and a desktop shortcut if you tick it).
4. If SnyBy is running, the installer closes it first, including the tray icon.

**Uninstall** from *Settings › Apps › SnyBy*. It removes the program only: your library, music and settings stay, so reinstalling finds them again.

## Portable zip

1. Download `SnyBy-windows.zip` from the latest release.
2. Extract it anywhere you like, for example `C:\Apps\SnyBy`. Keep all files together; `snyby.exe` needs the DLLs next to it.
3. Run `snyby.exe` (SmartScreen: **More info → Run anyway**, once per version).

Moving from the zip to the installer keeps everything: both use the same library and settings.

## Where your data lives

| What | Location |
|---|---|
| Music copied into the library | `%USERPROFILE%\Music\SnyBy\objects\…` |
| Database, logs, settings | `%APPDATA%\snyby` (Flutter application support folder) |

Folders you add with **Add folder (keep files in place)** are only referenced: SnyBy never moves or deletes those files. If you delete a track that lives in a referenced folder, SnyBy only hides it. Use **Rescan** after adding files to the folder.

## Syncing with your other devices

The first time SnyBy syncs, Windows Defender Firewall asks whether to allow **snyby.exe** on networks. Tick **Private networks** (your home Wi-Fi) and click **Allow access**. SnyBy only talks to devices you paired, and only on the local network, so **Public networks** can stay unticked.

If you clicked **Cancel** by mistake: open **Windows Security › Firewall & network protection › Allow an app through firewall**, click **Change settings**, and tick **Private** next to *snyby.exe*.

Your PC's network must be set to **Private** for other devices to find it: **Settings › Network & internet › Wi-Fi (or Ethernet) › your network › Network profile type › Private**.

If your devices still can't see each other (some routers block device discovery), add the other device by address: **Sync › Add device by IP**. Each device shows its own address under **Sync › This device › Address for other devices** (for example `192.168.1.20:47321`). SnyBy uses port 47321 when it is free.

## Downloads (M3)

Search finds songs, albums and artists on YouTube Music; **+** adds a song to your library or a playlist, and the PC downloads it.

### Tools SnyBy installs by itself

The first download fetches these programs into `%APPDATA%\snyby\tools` and checks each one's SHA-256 before use:

| Tool | What for |
|---|---|
| yt-dlp | Downloads the audio from YouTube Music. Updated with **Settings › Downloads › Tools › Update** (checked against the release's `SHA2-256SUMS`) |
| Deno | Lets yt-dlp solve YouTube's JavaScript challenge |
| FFmpeg | Extracts the audio and writes the tags and cover |
| slskd | The Soulseek client used to find better copies (FLAC or MP3 320) |

Some antivirus programs flag yt-dlp or slskd because they download files. If yours quarantines one, restore it and add `%APPDATA%\snyby\tools` to its exclusions; SnyBy re-checks the file's SHA-256 anyway.

### Quality and Soulseek

Songs first download from YouTube Music (Opus, about 160 kbps). With **Settings › Downloads › Quality** on **FLAC** (or **MP3 320**), SnyBy then looks for the same song on Soulseek and swaps the better file in, keeping the song's playlists, favorite and play count. Each song is tried at most once a day.

- **Account:** SnyBy creates a Soulseek account the first time (`snyby-` and six letters, with a long random password kept in Windows Credential Manager). **Use my own** lets you enter yours instead.
- **Sharing:** SnyBy shares nothing and allows no uploads.
- **Port 2234:** Windows Firewall asks about **slskd.exe**: allow it on **Private networks**. Downloads work without opening a port on your router, but some peers can only send to you if TCP port **2234** is forwarded to this PC in your router's settings (slskd has no UPnP).

### Running in the background

The close button quits SnyBy. To keep it running in the system tray instead, so downloads and sync go on, turn on **Settings › Downloads › Keep running in the system tray**; then right-click the tray icon for **Open**, **Pause downloads** and **Quit**.

### Importing a playlist from another site

**Import › Paste a link** reads a playlist, album or song from Spotify, Deezer, YouTube Music, Bandcamp or SoundCloud, or a CSV file, finds each song on YouTube Music and shows you the matches before creating the playlist.

- **Whole Spotify playlists:** Spotify only shows the first 100 songs of a playlist link to apps without an account. To import all of them, open the playlist in the Spotify app on the PC, click a song, press **Ctrl+A** then **Ctrl+C**, and paste into SnyBy: each song link is read on its own. A CSV export (for example from Exportify) works too.
- **Update from Spotify** (or Deezer…) in an imported playlist adds the songs that were added there since.

## Updating

SnyBy checks GitHub for a new version when it starts, at most once a day. When there is one, a banner says *"SnyBy 0.5.1 is available"*:

- **Install** (installer version): SnyBy downloads the new setup file, checks it against the release's `SHA256SUMS.txt`, installs it silently and restarts with your queue as it was. If the check fails, the download is deleted and SnyBy says so.
- **Download** (zip version): opens the release page. Extract the new zip over the old folder.

*Settings › About* shows your version, has **Check now**, and an **Automatic update check** switch. The check is one anonymous request to GitHub: nothing about you or your library is sent. Pre-releases are never offered.

## Building from source

You need Flutter 3.50+, Visual Studio 2022 with **Desktop development with C++** (including the C++ CMake tools and a Windows 10/11 SDK), and Windows **Developer Mode** turned on (Flutter plugins need symlinks).

```powershell
flutter pub get
flutter build windows --release
```

The build output is in `build\windows\x64\runner\Release\`.
