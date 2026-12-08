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
| `download_requests` | yes (M3) | id, kind (ytdlp/torrent/url/lidarr), query_or_url, status, requested_by_device, claimed_by_device, error, result_track_ids |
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
- **Crossfade (M4)**: two `Player` instances with timed volume ramps; when crossfade > 0 gapless is bypassed.
- **EQ (M4)**: mpv `af` property with lavfi `equalizer`/`superequalizer` (10 bands); presets stored locally.
- **Media session**: `MediaSessionBridge` interface → `AudioServiceBridge` (iOS: lock screen, Control Center, remote commands; `UIBackgroundModes: audio`) and `SmtcBridge` (Windows SMTC + media keys).
- Playback position saved every 10 s and on pause → `track_stats.position_ms` (synced).

### 4.6 Downloader (M3, PC only)

- **ToolManager** fetches `yt-dlp.exe`, `aria2c.exe`, `ffmpeg.exe` into `%LOCALAPPDATA%\SnyBy\tools`. Verification: **yt-dlp** — GPG signature of `SHA2-256SUMS` checked against the yt-dlp public key embedded in the app; **aria2c** and **ffmpeg** (BtbN builds) — version pinned with SHA-256 hard-coded in the app source, updated via app releases. yt-dlp updates only through ToolManager (never `yt-dlp -U`). Exact sources are re-verified at the start of M3.
- **YouTube search**: `yt-dlp --ignore-config --no-plugin-dirs --flat-playlist -J -- "ytsearch20:<query>"`. Download: `--ignore-config --no-plugin-dirs -x --audio-format best --embed-metadata --embed-thumbnail -o <per-job tmp>/%(id)s.%(ext)s -- <url>`. Argv list only, never a shell; the `--` separator plus a URL scheme allow-list (`https`, `http`, `magnet`) prevent option injection from remotely queued requests. After download, the resolved output path must lie inside the job's tmp dir.
- **Torrent / URL**: `aria2c --enable-rpc --rpc-listen-all=false` (no `--rpc-allow-origin-all`) on a random localhost port; RPC secret passed via a temp `--conf-path` file, not argv; magnets/torrents added paused (metadata first), then `select-file` set to the **indexes** of audio files only; `--follow-torrent=false` for plain http URLs; magnets go only to aria2, never yt-dlp; file names confined to the job dir; seeding off (`--seed-time=0`); aria2 stopped when the queue is empty.
- **Pipeline**: finished file → importer (hash, store, tags) → MetadataLookup (MusicBrainz, rate-limited 1 req/s, proper User-Agent `SnyBy/<ver> (+repo url)`) → track created → syncs out.
- **Remote queue**: iOS creates `download_requests`; a PC claims one by writing `claimed_by_device` (LWW, lowest HLC wins on conflict — losers release).
- **Lidarr connection (optional)**: for users who already run [Lidarr](https://lidarr.audio/docs/api/) on their PC or LAN. SnyBy never installs or configures Lidarr, its indexers or its download client; it only talks to an existing instance.
  - *Setup*: Settings › Downloads › Lidarr: base URL (default `http://localhost:8686`) and API key. "Test connection" calls `GET /api/v1/system/status`. The key is stored with `flutter_secure_storage`, sent only in the `X-Api-Key` header, never in a URL, and redacted from logs. Plain `http` is accepted only for loopback and private LAN addresses.
  - *Search & add*: the Downloads screen gains a "Lidarr" source. Artist/album search uses Lidarr's lookup endpoints; adding an artist or album posts it with the quality profile, metadata profile and root folder chosen once in setup (read from `/api/v1/qualityprofile`, `/metadataprofile`, `/rootfolder`), then triggers a search command.
  - *Progress*: `GET /api/v1/queue` is polled every 10 s while the Downloads screen is open (60 s otherwise, off when idle) and shown next to yt-dlp/aria2 jobs, labelled "via Lidarr".
  - *Import*: Lidarr's root folder is added to SnyBy as a referenced folder (reference mode, §4.3). Finished albums are picked up by a rescan triggered when a Lidarr queue item disappears, so they enter the normal import → MusicBrainz → sync pipeline. SnyBy never moves or deletes files inside that folder.
  - *iOS*: requests queued from the iPhone can target Lidarr (`kind = lidarr`, query = artist or album); the claiming PC forwards them if it has a Lidarr connection, else leaves them unclaimed.
  - Exact endpoints and payloads are re-checked against Lidarr's API docs at the start of M3. Lidarr's own metadata relies on Lidarr's online service; if Lidarr is unreachable the source is shown as unavailable and nothing else is affected.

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

- **Windows**: CI builds `flutter build windows` → zip (M1), Inno Setup installer (M4).
- **iOS**: CI `flutter build ios --release --no-codesign` → package `Payload/Runner.app` → `SnyBy.ipa`. User installs via SideStore. M4: publish a SideStore **source JSON** on GitHub Pages for in-app updates.
- Tags `v*` create a GitHub Release with both artifacts.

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
