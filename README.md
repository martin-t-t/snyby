# SnyBy

SnyBy is a free music player for **Windows** and **iPhone**. Your music lives on your own devices, plays offline, and syncs directly between your devices over local Wi-Fi. There is no server and no account.

## Status

| Milestone | Scope | State |
|---|---|---|
| M1 | Library, import, player (gapless, lock screen, media keys), playlists, logs | In progress |
| M2 | Peer-to-peer Wi-Fi sync with QR pairing | Built (v0.2.0); device acceptance pending ([checklist](docs/m2-acceptance.md)) |
| M3 | PC downloader (yt-dlp, torrents, direct URLs), iPhone request queue | Planned |
| M4 | EQ, crossfade, MusicBrainz metadata lookup | Planned |

The full design is in [docs/specs/2026-12-07-snyby-design.md](docs/specs/2026-12-07-snyby-design.md).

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
