# SnyBy — Design Spec

**Date:** 2026-12-07
**Status:** Approved (brainstorming) — pending cross-review
**Owner:** project owner; implementation by Claude

## 1. Goal

A free, serverless music app for **Windows PCs and iPhone** that:

- stores music **on each device** and plays it fully offline;
- **synchronises** the library (files + metadata) between all of the user's devices, peer-to-peer over the local Wi-Fi, with no server;
- has a **Downloads** area (PC-side engine) to fetch music via yt-dlp (YouTube / YT Music / SoundCloud / Bandcamp…), torrents/magnets, direct URLs and local-folder import — requests can be queued from the iPhone and executed by a PC;
- costs nothing to run or distribute.

Video is **out of scope** for v1 (music only). The schema keeps a `media_kind` column so video can be added later without migration.

## 2. Constraints & decisions (from brainstorming)

| Topic | Decision |
|---|---|
| Platforms | Windows 10/11 (x64), iOS 15+ (iPhone). Several PCs + iPhone(s) in one sync group. |
| Mac | None. iOS is built on **GitHub Actions macOS runners** (public repo → free, unlimited). |
| iOS distribution | **Unsigned IPA** from CI, installed and auto-refreshed every 7 days by **SideStore/AltStore** with a free Apple ID. |
| Stack | **Flutter / Dart** (single codebase). |
| Sync transport | **Local Wi-Fi P2P**: mDNS/Bonjour discovery + mutual-TLS HTTPS between paired devices. No cloud. |
| Pairing | **QR code** (or typed code) carrying device id + certificate fingerprint; trust-on-pairing, pinned afterwards. |
| Sync policy | **Full mirror by default**, per-device opt-out of playlists/folders ("don't keep here"). |
| Synced data | Files, tracks/tags, playlists, deletions & edits, favorites/play counts/last played, playback position. |
| Downloader | **PC only**: yt-dlp, aria2c (BitTorrent/magnet + HTTP), ffmpeg, folder import. iOS can enqueue requests. |
| Metadata | Auto lookup via **MusicBrainz + Cover Art Archive** (free, no key) + manual tag editor. |
| Playback | Background + lock screen / media keys, gapless, crossfade, equalizer. |
| Scale | 5k–50k tracks. |
| UI language | English. |

## 3. Platform realities (accepted)

1. **iOS sync only runs while SnyBy is in the foreground** (plus a short grace period granted by `beginBackgroundTask`). PC↔PC sync runs continuously.
2. iOS shows a one-time **Local Network** permission prompt; Bonjour service type must be declared in `Info.plist`.
3. Free Apple ID: max **3 sideloaded apps**, re-sign every **7 days** (SideStore does this on-device). First SideStore setup requires the PC once.
4. Downloading from YouTube violates YouTube's ToS; torrent content is the user's responsibility. The app shows a one-time notice; no DRM circumvention beyond what yt-dlp does.
5. `audio_service` does not support Windows → media-session integration is abstracted (iOS: `audio_service`; Windows: `smtc_windows`).

## 4. Architecture

```
┌──────────────────────── Flutter app (same code on Windows & iOS) ────────────────────────┐
│ UI (Riverpod)  Library │ Player │ Playlists │ Downloads │ Devices/Sync │ Settings          │
├───────────────────────────────────────────────────────────────────────────────────────────┤
│ Domain services                                                                           │
│  LibraryService   PlayerService     SyncService (M2)    DownloadService (M3, PC only)     │
│  ├ Scanner/Importer ├ AudioEngine    ├ Discovery (mDNS)  ├ YtDlpRunner                    │
│  ├ TagReader        │  (media_kit)   ├ PeerServer (HTTPS)├ Aria2Runner (JSON-RPC)         │
│  └ ContentStore     └ MediaSession   ├ PeerClient        ├ ToolManager (fetch+verify bins)│
│                       (audio_service ├ ChangeLog merge   └ MetadataLookup (MusicBrainz)   │
│                        / smtc_windows)└ FileTransfer                                      │
├───────────────────────────────────────────────────────────────────────────────────────────┤
│ Data: SQLite via drift — entities + change log + local file index;  HLC clock             │
│ Files: content-addressed store (SHA-256) + referenced external folders (PC)               │
└───────────────────────────────────────────────────────────────────────────────────────────┘
```

### 4.1 Identity & clocks

- Each install generates a **device id** (UUID v4) and a **device key pair** (ECDSA P-256) + self-signed X.509 cert on first launch, the private key stored with `flutter_secure_storage` (iOS Keychain, Windows DPAPI), the cert in the app support dir.
- **Hybrid Logical Clock (HLC)**: `(wallMillis, counter, deviceId)` serialised as a sortable string `"{millis:013}-{counter:05}-{deviceId}"`. Every synced write stamps an HLC; merges are last-writer-wins by HLC **per field group** — each group has its own `*_hlc` column (see 4.2), and a write only bumps the HLC of the groups it changes. `send()` refuses to exceed counter 99999 (waits for the next millisecond) so string order never breaks. Local wall clock is checked against the max HLC received from peers; a device more than 24 h ahead logs a warning and stamps with the peer-bounded time.
- **Track identity is deterministic**: `tracks.id = UUIDv5(SNYBY_NAMESPACE, content_hash)`. The same file imported independently on two devices before they ever sync is the *same* track (no duplicates, no ID remapping). Re-importing a tombstoned track revives the same row with a newer HLC.

### 4.2 Data model (drift / SQLite)

All **synced entities** have: `id TEXT PK (UUID)`, `hlc TEXT`, `deleted INTEGER (0/1)` tombstone. Local-only tables have no HLC.

| Table | Synced | Key columns |
|---|---|---|
| `tracks` | yes | id (UUIDv5 of hash), content_hash (SHA-256 hex), media_kind ('audio'), file_ext, file_size, added_at, duration_ms — **group `tags`** (`tags_hlc`): title, artist, album, album_artist, track_no, disc_no, year, genre — **group `mb`** (`mb_hlc`): mb_recording_id |
| `playlists` | yes | id, name, created_at |
| `playlist_items` | yes | id, playlist_id, track_id, position (fractional index string, for conflict-free reordering) |
| `track_stats` | yes | id (= track_id) — **group `favorite`** (`favorite_hlc`): favorite — **group `playback`** (`playback_hlc`): last_played_at, position_ms |
| `track_play_counts` | yes | (track_id, device_id) PK, play_count, hlc — per-device counter rows, effective value = SUM |
| `wanted_songs` | yes (M3) | id (from source_key), source_key (`ytm:<videoId>`), title, artist, album, duration_ms, cover_url, added_at, added_by — **group `state`** (`state_hlc`): state (wanted/downloading/resolved/not_found, forward only), claimed_by, claimed_at, resolved_track_id. Pending `playlist_items` point at it through `wanted_id`; `tracks.original_hash` (v4) keeps an upgraded track's id |
| `changes` | log | seq (autoinc, local), entity, entity_id, hlc (max of row's group HLCs), payload JSON (full row incl. per-group HLCs), origin_device — **one row per entity**: a write upserts it with a fresh `seq` (compaction; the payload is full state so older rows are redundant) |
| `peers` | local | device_id, name, cert_fingerprint, last_seen, last_synced_seq_from_them |
| `local_files` | local | path PK, content_hash (indexed), source ('store'/'external'), size, mtime, missing (bool), excluded (bool). `store` paths are **relative to libraryRoot** (iOS container paths change on reinstall/update); `external` paths are absolute (Windows only) |
| `device_prefs` | local | key, value — includes opted-out playlist ids/folders |

Indexes: `tracks(artist, album, disc_no, track_no)`, `tracks(content_hash)`, `changes(entity, entity_id)` UNIQUE, `changes(seq)`, `playlist_items(playlist_id, position)`, `local_files(content_hash)`. Text columns used for browsing/search use `COLLATE NOCASE`.

**No foreign-key constraints** on synced tables: in M2 a playlist item can legitimately arrive before its track. Queries join on live (non-tombstoned) rows instead.

**Every synced write goes through a repository that, in one transaction, writes the entity row and upserts its `changes` row.** This exists from M1 so libraries built before M2 sync without migration.

### 4.3 Files

- **Content store**: `<root>/objects/ab/abcdef…<ext>` where `<root>` is `%USERPROFILE%\Music\SnyBy` (Windows) or app `Documents/SnyBy` (iOS, exposed in the Files app via `UIFileSharingEnabled`).
- **External roots (PC)**: imported folders can be *referenced in place* (no copy). `local_files` maps `content_hash → path`.
- Dedup: importing a file whose hash already exists links to the existing track (each path still gets its own `local_files` row, so duplicates are not re-hashed on every scan).
- Incremental scan: skip files whose `(path, size, mtime)` is unchanged in `local_files`; paths no longer on disk are marked `missing` (unplugged drive ≠ deletion). Hashing runs in background isolates (max 4 concurrent), streamed.
- iOS: files the user drops into `Files › SnyBy › Inbox` are moved into the store on "Scan inbox"; `objects/` is never scanned.
- Deleting a track removes its store object when no other live track uses it; external files are never deleted — their `local_files` row is kept with `excluded=true` so rescans don't re-import (and revive) them.

### 4.4 Sync protocol (M2)

- **Discovery**: mDNS service `_snyby._tcp` advertising `deviceId` + port (TXT record). Manual "add by IP" fallback.
- **Transport**: HTTPS (dart:io `HttpServer.bindSecure`) with **mutual TLS**; each side checks the peer cert's SHA-256 fingerprint against `peers`. Unpaired → rejected.
- **Pairing**: device A shows QR `snyby://pair?d=<id>&f=<fp>&h=<ip:port>&t=<one-time token>`; device B scans, connects, presents its own cert + token; both store each other. 2-minute token expiry.
- **Metadata sync (pull)**: `GET /changes?after=<seq>` returns change rows with a **local `seq`** greater than the watermark recorded for that peer (`peers.last_synced_seq_from_them`). Pulling by `seq` (not HLC) guarantees relayed changes that carry an older HLC still propagate. The receiver merges **per field group** (keeps each group whose incoming `*_hlc` is newer), then upserts its own `changes` row (new local `seq`, origin HLCs kept) so changes propagate transitively (PC1→PC2→iPhone).
- **Merge rules**: a null incoming group HLC is lower than any value; the receiver rewrites its own change row **only if at least one group actually changed** (prevents ping-pong between peers); `origin_device` on a merged row = the device whose HLC won the row's max.
- **Validation of incoming changes**: entity must be in a fixed allow-list (never interpolated into SQL); payload is schema-checked; `content_hash` must be 64 lowercase hex and `tracks.id` must equal `UUIDv5(NS, content_hash)`; `file_ext` must pass the content-store whitelist; a change whose HLC is >24 h in the future is skipped individually (not the whole batch). `GET /files/<hash>` validates the hash and serves only hashes of live tracks via `local_files`.
- **Tombstones are never revived by sync or rescans** — only by an explicit user import (M1 `ImportOrigin.userImport`).
- **Clock recovery**: a device whose HLC has been contaminated by a far-future wall clock is detected by peers (>24 h ahead) and shown a "fix your clock" error; M2 defines the recovery.
- **Counters** (play_count): per-device rows in `track_play_counts`; effective value = sum. Favorite and playback groups use LWW.
- **Bulk-deletion guard**: tombstones received from a peer are counted over a rolling 24 h window (tracks + playlists); above 50 the user is asked before applying. If declined, the peer's watermark is held and sync with that peer pauses until the user decides.
- **mTLS on dart:io**: the server `SecurityContext` trusts exactly the paired peers' certs (`setTrustedCertificatesBytes`) and is rebuilt + the listener restarted whenever pairings change; fingerprints are re-checked after the handshake. Pairing uses a **separate short-lived listener** that does not require a client cert and is protected by the one-time token. Cert generation uses `basic_utils`/`pointycastle`. M2 starts with a spike validating this on iOS + Windows.
- **Pairing code**: the typed fallback carries the cert fingerprint (base32) or both screens show a 6-digit confirmation code derived from both fingerprints. Tokens are single-use, voided after the first failed attempt.
- **Group trust & revocation**: `trusted_devices` and `revoked_devices` are synced **add-only sets** (exempt from LWW/un-tombstoning), accepted only from authenticated peers; **revoked always beats trusted**. Pairing A↔B adds B to the trusted set, which then reaches every group member through normal sync. "Unpair device" adds to the revoked set; every device drops that cert from its trust store on receipt. Revocations signed/sent by a device that is itself revoked are ignored; a revoked device can only come back by re-pairing in person (new key pair), which limits a compromised peer to a recoverable denial of service.
- **File sync**: after metadata, receiver computes `wanted = live tracks − local_files − opted-out`; `GET /files/<hash>` with HTTP Range resume; verify hash before moving into store. Tombstoned tracks → delete local store file; external-root files are never deleted, their `local_files` rows are marked `excluded=true`.
- **Concurrency**: ≤3 parallel file transfers; iOS wraps sync in `beginBackgroundTask`.

### 4.5 Playback

- **Engine**: `media_kit` (libmpv) on both platforms (`media_kit_libs_windows_audio`, `media_kit_libs_ios_audio`).
- **Gapless**: mpv `gapless-audio=yes` with media_kit `Playlist`.
- **Crossfade (M4, built)**: off by default; 1–12 s, per device, not synced. A `SwitchingEngine` uses the gapless engine when crossfade is off, and otherwise a `CrossfadeEngine` with two `Player` instances ("voices") and equal-power volume ramps. Two tracks in a row of the same album stay gapless ("Keep albums gapless", on). Skip, previous and picking a song fade in 0.3 s; repeat-one never crossfades.
- **EQ (M4, built)**: 10 bands (31 Hz–16 kHz), ±12 dB, through mpv's `af` property (`lavfi=[volume=-<max boost>dB,equalizer=…]`), so the curve never clips. 12 built-in presets plus named custom curves; per device, not synced.
- **Tag editor (M4, built)**: edits go to the library and sync (per-group LWW). On the PC they are also written into the file with FFmpeg (`-c copy`, cover as `attached_pic`); a rewritten file keeps the track's identity through `replaceTrackFile` / `originalHash`. Files in referenced folders are only rewritten when the user turns that on. "Find on MusicBrainz" (1 request/s, no personal data in the User-Agent) and Cover Art Archive covers.
- **Stats (M4, built)**: a synced play history; top songs, artists and albums by week (Monday start, local time), month, year and all time, listening time, the last 100 plays with device names.
- **Media session**: `MediaSessionBridge` interface → `AudioServiceBridge` (iOS: lock screen, Control Center, remote commands; `UIBackgroundModes: audio`) and `SmtcBridge` (Windows SMTC + media keys).
- Playback position saved every 10 s and on pause → `track_stats.position_ms` (synced).

### 4.6 Downloader (M3)

*Rewritten at the end of M3 to match what was built. The plan is `docs/devflow/reports/plans/2026-12-08-snyby-m3-downloader.md`; its decisions D1–D8 are referenced below.*

- **Catalog**: search, album and artist pages come from YouTube Music's InnerTube API (`lib/catalog/ytmusic.dart`, pure Dart, every device). Only playable songs are shown. A song is identified by `ytm:<videoId>`.
- **Wanted songs** (schema v3): "+" adds a `wanted_songs` row (id derived from the source key, so the same song added twice is one row) and, for a playlist, a pending `playlist_items` row pointing at it. Wanted songs sync like everything else. State only moves forward: wanted → downloading → resolved / not found. Resolving re-points every playlist item to the new track, in place.
- **Queue** (D2, D5): a device claims a song by writing `claimed_by` (LWW; a stale claim, or one held by a removed device, can be taken over). Downloads run two at a time on the PC and one on the iPhone, a few seconds apart. YouTube's bot check pauses everything with growing back-off (10 min, 30 min, 2 h), then asks the user. Three failures make a song "Not found".
- **PC (Windows)**:
  - *Tools*: `ToolManager` fetches yt-dlp, Deno, FFmpeg and slskd into the app's `tools` folder. yt-dlp is checked against its release's `SHA2-256SUMS` over HTTPS; the others against SHA-256 values pinned in the source. A failed check keeps the previous version. yt-dlp is never run with `-U`.
  - *YouTube*: `yt-dlp --ignore-config --no-plugin-dirs --js-runtimes deno:<path> -f bestaudio -x --sleep-requests 1 --embed-metadata -o <job dir>/%(id)s.%(ext)s -- https://music.youtube.com/watch?v=<id>`. Commands are argv lists, never a shell, and the output must lie inside the job dir. FFmpeg then writes the catalog's tags and cover.
  - *Soulseek*: slskd, with SnyBy's config: no shared folders, listen port 2234 (no UPnP: Settings explains port forwarding), and the web API bound to localhost with a random key kept out of logs.
  - Downloads continue from the system tray when the window is closed.
- **iPhone (M3b)**:
  - *YouTube*: stream URLs come from youtube_explode_dart with YouTube's iOS and Android VR player clients, which return direct URLs. No JavaScript challenge is solved and there is no JS engine on the phone. AAC is preferred (native playback and tags), then Opus. The file is downloaded in resumable 10 MB ranges. The catalog's title, artist and album are written into the library after import, because there is no FFmpeg on the phone.
  - *Soulseek*: a Dart client (`lib/download/slsk/`).
    - It logs in and searches. Peers are reached directly, or through the server when either side is firewalled (ConnectToPeer / PierceFirewall).
    - Downloads use QueueUpload → TransferRequest → F connection with resume.
    - It shares nothing and answers every browse request with 0 files.
    - It runs only while SnyBy is in the foreground and, by default, only on Wi-Fi.
  - *What it downloads* (D6): only songs added on the iPhone that it keeps under M2's opt-out rules. Imports of more than 25 songs default to the PC, with a *Download on this iPhone* switch. A song the iPhone cannot get is left to the PC: it shows *Waiting for a device* and is never marked *Not found* by the phone. *Download songs added on other devices* is off on the iPhone and on on the PC.
- **Quality upgrade** (D3, schema v4):
  - *Settings*: each device has its own setting (FLAC / MP3 320 / off).
  - *Which songs*: songs from a search that are not upgraded yet, each tried at most once a day.
  - *Matching*: a Soulseek result must be within ±3 s, have the same title and first artist, contain no blocked words (live, remix, karaoke…), and be FLAC 16/24-bit or MP3 320 CBR / V0. Results are ranked by format, then free slot, then speed, then queue length.
  - *Swap*: the verified file replaces the YouTube copy. `tracks.originalHash` keeps the first file's hash, so the track id `v5(originalHash ?? contentHash)` does not change: playlists, favorite and play counts stay on every device.
  - *Who runs it*: slskd on the PC, the Dart client on the iPhone, both through one `SoulseekSource` interface.
- **Import from a link** (Task 11):
  - Spotify: the public embed page, which gives at most 100 songs. Spotify refuses the web player's anonymous token to other apps, and SnyBy does not work around that. Longer playlists come from pasted song links or a CSV file.
  - Deezer: the public API.
  - YouTube Music: the catalog client.
  - Bandcamp and SoundCloud: `yt-dlp --flat-playlist`, PC only.
  - CSV: Exportify's columns or simple ones.
  - Every song is matched in the catalog (title without version noise, first artist, length within 7 s, blocked words), then reviewed before the playlist is created. "Update from …" adds songs the source has gained since.
- **Never**: downloading from Spotify, Deezer, Apple Music or Tidal, or circumventing DRM. The legal line (D8) is shown on the search pages, the Downloads page and in Settings.
- **Dropped from the first draft**: aria2/torrents and the Lidarr connection. Neither was needed for M3's goals, and both can come back as their own milestone.

### 4.7 Security

- Mutual-TLS pinned certs are **the** security boundary; no listening without at least one pairing except during an active pairing window.
- Defense in depth only: server listens on the active Wi-Fi interface, accepts private IPv4, IPv6 link-local and same-prefix IPv6 sources.
- Device private key stored with `flutter_secure_storage` (iOS Keychain, Windows DPAPI-backed), never as a plain file.
- Logs never contain pairing tokens, keys, RPC secrets or full URLs with credentials (redaction in the logger from M1), since logs get exported and shared.
- CI: third-party actions pinned to commit SHAs, top-level `permissions: contents: read` (write only in the release job), `pubspec.lock` committed, release assets accompanied by SHA-256 sums (build provenance attestation dropped: it needs a paid plan on a private repo).
- Path traversal: files are only served by validated hex hash lookups via `local_files`.
- External binaries: checksum-verified, argv-only invocation, tmp dirs per job.
- Lidarr (M3, optional): API key in secure storage, header-only, redacted from logs; only loopback/private-LAN hosts over plain http; responses treated as untrusted input (paths from Lidarr are never opened directly, only files found by scanning the referenced root folder).

## 5. Distribution

- **Windows**: CI builds `flutter build windows` → portable zip (M1) and `SnyBy-setup-<version>.exe` (M4): Inno Setup 6.7.4, fetched from its GitHub release and checked by SHA-256 and Authenticode signature; per-user install in `%LOCALAPPDATA%\Programs\SnyBy`, no admin rights; uninstall keeps the library. CI installs and uninstalls it silently on every run. Not code-signed: SmartScreen warns the first time.
- **Windows updates (M4)**: at start (at most daily, switchable) and from *Settings › About › Check now*, one anonymous request to the GitHub "latest release" API. Install downloads the setup file, checks it against the release's `SHA256SUMS.txt`, runs it with `/SILENT /SUPPRESSMSGBOXES /NORESTART /RESTART=1` and quits; the installer restarts SnyBy. Pre-releases are ignored; the zip version opens the release page instead.
- **iOS**: CI `flutter build ios --release --no-codesign` → package `Payload/Runner.app` → `SnyBy.ipa`. User installs via SideStore. M4: each release publishes a SideStore/AltStore **source** (`apps.json`, newest version first, earlier ones kept) on GitHub Pages; it works while the repository is public.
- Tags `v*` create a GitHub Release with the zip, the installer, the IPA and `SHA256SUMS.txt`.

## 6. Milestones

| M | Scope | Done when |
|---|---|---|
| **M1 Foundation** | Repo + CI (tests, Windows zip, unsigned IPA), iOS playback spike, HLC, DB schema with change log, content store, scanner/import (Windows folders, iOS Files picker), library UI, player with gapless + background + lock screen/SMTC, queue. | User installs on PC and iPhone, imports music, plays it offline with lock-screen controls. |
| **M2 Sync** | Identity/certs, pairing QR, mDNS, mTLS server/client, change-log merge, file transfer, opt-out, sync status UI. | Adding/deleting/editing a track or playlist on any device propagates to all others on the same Wi-Fi. |
| **M3 Downloader** | ToolManager, yt-dlp search/download, aria2 torrents/URLs, folder watch, MusicBrainz lookup, remote queue from iOS, optional Lidarr connection (search/add, queue view, auto-import of its root folder). | User searches/downloads on PC or queues from phone; track appears everywhere after sync. |
| **M4 Polish** | Crossfade, EQ presets, tag editor (writes tags via `metadata_god`/`audiotags`), stats views, installer, SideStore source. | Feature-complete v1. |

Each milestone gets its own detailed implementation plan when it starts.

## 7. Testing strategy

- Pure Dart unit tests (HLC, hashing, path layout, merge rules, protocol codecs) — run on CI Linux.
- drift tests with in-memory SQLite.
- Scanner tests with committed tiny fixture files (1 s silent MP3/FLAC/M4A with known tags).
- Widget tests for main screens.
- M2: two in-process `SyncService` instances over loopback TLS (integration test).
- Manual device checklist per milestone (iPhone via SideStore), since no Mac/simulator is available.

## 8. Risks

| Risk | Mitigation |
|---|---|
| media_kit iOS background/gapless/af filters misbehave | **M1 Task 2 spike** on a real iPhone before building on it; fallback: `just_audio` on iOS behind the `AudioEngine` interface. |
| No local iOS debugging | Keep iOS-specific code tiny; in-app log viewer + "export logs" from M1. |
| Mutual TLS and Bonjour on iPhone not validated before M2 was built: the M2 Task 1 spike (draft PR #5) was never run on a device, to save iOS build minutes | Sync code sits behind small interfaces (`Discovery`, `PeerLink`) and is tested on CI with real TLS over loopback. The first iOS build and acceptance checks 1, 3 and 10 (`docs/m2-acceptance.md`) are the go/no-go. Fallbacks: manual IP peers if Bonjour is blocked; if dart:io client certificates fail on iOS, move to a token-authenticated channel pinned by server fingerprint. |
| SideStore setup friction | Step-by-step doc in `docs/install-ios.md`. |
| yt-dlp breakage when YouTube changes | One-click yt-dlp update in ToolManager. |
| 50k-track scan time | Isolate hashing, incremental scan, progress UI. |
| Lidarr API changes or instance offline | Optional feature behind a connection test; versioned `/api/v1` calls; failures shown on the Lidarr source only. |
