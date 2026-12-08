# SnyBy

SnyBy is a free music player for **Windows** and **iPhone**. Your music lives on your own devices, plays offline, and syncs directly between your devices over local Wi-Fi. There is no server and no account.

## Status

| Milestone | Scope | State |
|---|---|---|
| M1 | Library, import, player (gapless, lock screen, media keys), playlists, logs | Released (v0.1.0) |
| M2 | Peer-to-peer Wi-Fi sync with QR pairing | Built (v0.2.0); device acceptance pending ([checklist](docs/m2-acceptance.md)) |
| M3 | PC downloader (yt-dlp, torrents, direct URLs), iPhone request queue | Planned |
| M4 | EQ, crossfade, MusicBrainz metadata lookup | Planned |

The full design is in [docs/specs/2026-12-07-snyby-design.md](docs/specs/2026-12-07-snyby-design.md).

## Sync

Your devices sync with each other directly over your Wi-Fi network. Nothing goes through the internet.

- **Pairing:** on the PC open **Sync › Show pairing code**, then scan the QR code with the iPhone (or type the code on another PC). Both devices show the same 6-digit code: confirm it matches.
- **What syncs:** tracks, playlists, favorites and play counts, and the music files themselves. Edits made while a device is offline sync when it comes back; the latest edit wins.
- **Safety:** devices prove who they are with their own certificates (mutual TLS), so only devices you paired can connect. If another device deletes more than 50 items in a day, SnyBy asks you before applying the deletions. Unpairing a device removes it from all your devices.
- **Saving space:** turn off **Keep a full copy of all music** on a device, then mark playlists as **Don't keep on this device**. SnyBy asks before removing any copy.

If your network blocks device discovery, add the other device by its IP address (**Sync › Add device by IP**). See the install guides below for the firewall and permission prompts.

## Install

- Windows: [docs/install-windows.md](docs/install-windows.md)
- iPhone (sideloaded with SideStore, no Mac needed): [docs/install-ios.md](docs/install-ios.md)

Builds come from the GitHub Actions `release` workflow and are attached to each GitHub Release. The repository is private: log in to GitHub to download them.

## Legal

SnyBy plays files you already own. The planned download features use third-party tools. Downloading from YouTube breaks YouTube's Terms of Service, and you are responsible for respecting copyright on anything you download.

## Build from source

```powershell
flutter pub get
flutter analyze
flutter test
flutter build windows --release
```

The iOS app is built on GitHub Actions (`flutter build ios --no-codesign`) and packed into an unsigned IPA; see `.github/workflows/release.yml`.
