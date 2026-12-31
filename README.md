# SnyBy

SnyBy is a free music player for **Windows** and **iPhone**. Your music lives on your own devices, plays offline, and syncs directly between your devices over local Wi-Fi. There is no server and no account.

## Status

| Milestone | Scope | State |
|---|---|---|
| M1 | Library, import, player (gapless, lock screen, media keys), playlists, logs | Released (v0.1.0) |
| M2 | Peer-to-peer Wi-Fi sync with QR pairing | Built (v0.2.0); device acceptance pending ([checklist](docs/m2-acceptance.md)) |
| M3a | Search and download (YouTube Music, Soulseek upgrades to FLAC / MP3 320), import from Spotify, Deezer, YouTube Music, Bandcamp, SoundCloud and CSV; the iPhone's songs are downloaded by the PC | Built (v0.3.0); device acceptance pending ([checklist](docs/m3-acceptance.md)) |
| M3b | The iPhone downloads by itself (YouTube Music in Dart, Soulseek upgrades on Wi-Fi), the PC takes what it cannot get | Built (v0.4.0); device acceptance pending ([checklist](docs/m3-acceptance.md#m3b-acceptance-checklist-iphone)) |
| M4 | EQ and crossfade, tag editor (written into the files on the PC) with MusicBrainz lookup and covers, stats, Windows installer with in-app updates, SideStore source for the iPhone | Built (v0.5.0); device acceptance pending ([checklist](docs/m4-acceptance.md)) |

The full design is in [docs/specs/2026-12-07-snyby-design.md](docs/specs/2026-12-07-snyby-design.md).

## Sync

Your devices sync with each other directly over your Wi-Fi network. Nothing goes through the internet.

- **Pairing:** on the PC open **Sync › Show pairing code**, then scan the QR code with the iPhone (or type the code on another PC). Both devices show the same 6-digit code: confirm it matches.
- **What syncs:** tracks, playlists, favorites and play counts, and the music files themselves. Edits made while a device is offline sync when it comes back; the latest edit wins.
- **Safety:** devices prove who they are with their own certificates (mutual TLS), so only devices you paired can connect. If another device deletes more than 50 items in a day, SnyBy asks you before applying the deletions. Unpairing a device removes it from all your devices.
- **Saving space:** turn off **Keep a full copy of all music** on a device, then mark playlists as **Don't keep on this device**. SnyBy asks before removing any copy.

If your network blocks device discovery, add the other device by its IP address (**Sync › Add device by IP**). See the install guides below for the firewall and permission prompts.

## Search and downloads

- **Search** (sidebar on the PC, tab on the iPhone) finds songs, albums and artists on YouTube Music. **+** adds a song to your library or a playlist; the PC downloads it (Opus from YouTube Music), and songs added on the iPhone are downloaded by the PC and arrive through sync.
- **Better quality:** with *Settings › Downloads › Quality* on FLAC or MP3 320, SnyBy looks for the same song on Soulseek and swaps the better file in, keeping playlists, favorites and play counts (the PC through slskd, the iPhone on Wi-Fi with its own client). SnyBy shares nothing on Soulseek.
- **On the iPhone:** songs you add download on the phone while SnyBy is open; what it cannot get, or does not keep, waits for the PC.
- **On Android:** the same, and downloads, torrents and syncs go on when you leave SnyBy. Songs of your library that are already in the device's own music folders play from there instead of being downloaded again (*Settings › Library*).
- **Import:** paste a Spotify, Deezer, YouTube Music, Bandcamp or SoundCloud link (or a CSV file), check the matches, and SnyBy creates the playlist and downloads it.

See [docs/install-windows.md](docs/install-windows.md#downloads-m3) for the tools SnyBy installs, the Soulseek port and how to import long Spotify playlists.

## Sound, tags and stats

- **Anime search:** *Anime › Search* finds any show on AniList, on your list or not, and opens it with its episodes and its music. AniList isn't told.
- **Automatic playlists:** *Most played this month*, *Not heard in 6 months* and *Added recently* come first in *Library › Playlists*. SnyBy fills them by itself, up to 100 songs each.
- **Sound:** a 10-band equalizer with presets and your own curves, and crossfade (1–12 s, albums stay gapless), in *Settings › Sound* or from Now Playing. *Even volume* (on by default) plays quiet and loud songs at about the same level: the PC measures them, sync brings the result to the other devices. All are per device.
- **Edit tags:** *Edit tags* on a song, several songs or an album. Edits sync to every device; on the PC they are also written into the music file (files in your own folders only if you turn that on). *Find on MusicBrainz* fills in the details, and the PC can change covers.
- **Stats:** top songs, artists and albums for this week, month, year and all time, listening time and recently played, from every device.

## Install

- Windows (installer with automatic updates, or a portable zip): [docs/install-windows.md](docs/install-windows.md)
- iPhone (sideloaded with SideStore, no Mac needed; add the SnyBy source for updates): [docs/install-ios.md](docs/install-ios.md)

Builds come from the GitHub Actions `release` workflow and are attached to each GitHub Release.

## Legal

SnyBy plays files you already own, and its downloads use third-party tools (yt-dlp, FFmpeg, Deno and slskd on the PC; youtube_explode_dart on the iPhone). Downloading from YouTube breaks YouTube's Terms of Service, and downloading copyrighted music without permission may be illegal where you live: you are responsible for what you download. SnyBy never downloads from Spotify, Deezer, Apple Music or Tidal; it only reads their public playlist pages to know which songs to look for.

## Build from source

```powershell
flutter pub get
flutter analyze
flutter test
flutter build windows --release
```

The iOS app is built on GitHub Actions (`flutter build ios --no-codesign`) and packed into an unsigned IPA; see `.github/workflows/release.yml`.
