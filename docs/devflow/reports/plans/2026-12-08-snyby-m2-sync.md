# SnyBy M2 (Sync) Implementation Plan

> **For agentic workers:** implement task-by-task, in order. Each task follows TDD where code is testable: write the failing test, run it to see it fail, implement, run it to see it pass, commit. Steps use checkbox (`- [ ]`) syntax for tracking. Tick boxes as you go.

**Goal:** Adding, deleting or editing a track or playlist on any paired device propagates to every other paired device on the same Wi-Fi, files included, with no server (spec §6, M2 "Done when").

**Architecture:** A `SyncService` per device. Each device has an ECDSA P-256 key pair and a self-signed certificate; devices trust each other by pinned SHA-256 fingerprint after an in-person pairing (QR or typed code). A `PeerServer` (dart:io `HttpServer.bindSecure`, mutual TLS) serves `GET /changes?after=<seq>` and `GET /files/<hash>`. A `PeerClient` pulls changes by the peer's local `seq`, a `Merger` applies them per field group (last-writer-wins by HLC), then a `FileSync` fetches the files the library now references. Devices find each other with mDNS (`_snyby._tcp`), with "add by IP" as a fallback. iOS syncs only in the foreground (plus a short background grace period).

**Tech stack additions:** `basic_utils` (key pair + self-signed X.509), `flutter_secure_storage` (private key), `bonsoir` (mDNS on Windows + iOS), `mobile_scanner` (QR scanning on iPhone), `qr_flutter` (showing the QR). Versions resolved with `flutter pub add` (do not hand-pin), except where a task says otherwise.

**Spec:** `docs/specs/2026-12-07-snyby-design.md` — read §3, §4.1, §4.2, §4.4 and §4.7 before starting.

**Design:** `docs/design/ultraviolet/UV-D-Sync.html` and `UV-M-Sync.html` for the Sync screens.

**Conventions for every task (same as M1, read once):**
- Tests import `package:flutter_test/flutter_test.dart` (never `package:test`) and run with `flutter test`.
- After any change to `lib/data/db/tables.dart` or `database.dart`, run `dart run build_runner build --delete-conflicting-outputs` before `flutter analyze` / `flutter test`.
- Tests never import `lib/main.dart`; network tests bind to `127.0.0.1` on port 0.
- `flutter analyze` must be clean, infos included (CI fails on infos).
- Every synced write still goes through `LibraryRepository` (one transaction: entity row + compacted `changes` row). Merged remote changes go through a new `Merger` that follows the same rule.
- The repo is private on GitHub Free: the iOS CI job runs only when started by hand (Actions › ci › Run workflow), about 110 billed minutes each. Budget: at most one iOS build per task that touches iOS, and only where this plan asks for one.

---

## Before starting: decisions to confirm

These are gaps or ambiguities in the spec. Each has a proposed answer; the user confirms or changes it before the task that depends on it.

| # | Question | Proposed answer | Needed by |
|---|---|---|---|
| D1 | §4.4 says "tombstones are never revived by sync". But a user re-import on device A revives the track with a newer HLC, and the other devices must learn about it. | Sync applies plain per-group LWW to `deleted` too: a revival made by a user import (newer HLC) propagates. What sync must never do is revive a track **because a local file exists** (rescans and file sync never un-delete). | Task 5 |
| D2 | §4.4 asks M2 to define clock recovery. | Peers skip changes stamped >24 h in the future and report it. The affected device shows "Your clock was wrong". After the user fixes the clock, a "Repair sync clock" action re-stamps this device's rows whose HLC is in the future with a fresh HLC (they may lose a race against concurrent edits; acceptable). | Task 14 |
| D3 | "Per-device opt-out of playlists/folders": what does a folder opt-out mean? | M2 ships playlist opt-out only, behind the mockup's "Keep a full copy of all music" toggle. Toggle on (default): every live track is wanted. Toggle off: a track is not downloaded to this device when every live playlist containing it is opted out; tracks in no playlist stay wanted. Folder opt-out moves to M4. | Task 13 |
| D4 | Pairing from Windows to iPhone: most PCs have no camera. | The PC always shows the QR; the iPhone scans it. PC↔PC pairs with the typed code (fingerprint in base32) plus the 6-digit confirmation code shown on both screens. | Task 10 |
| D5 | Spec §2 assumes a public repo (free macOS minutes). The repo is private on GitHub Free. | Keep iOS builds manual; the spike (Task 1) and acceptance (Task 16) are the only planned iOS builds in M2. | All |

---

## File structure (created over the plan)

```
lib/
  sync/
    credentials.dart        # key pair, self-signed cert, fingerprint, secure storage
    pairing.dart            # pairing payload (QR/typed), tokens, confirmation code, pairing listener
    discovery.dart          # mDNS advertise/browse (bonsoir) + manual peers
    change_codec.dart       # wire format + validation of incoming change rows
    merger.dart             # per-group LWW merge into the DB, trust sets, deletion guard
    peer_server.dart        # HTTPS mTLS server: /changes, /files/<hash>
    peer_client.dart        # HTTPS mTLS client
    file_sync.dart          # wanted set, parallel downloads with Range resume, hash check
    sync_service.dart       # orchestration, triggers, status stream
    ios_background.dart     # beginBackgroundTask bridge (method channel), no-op on Windows
  ui/sync/
    sync_page.dart          # devices, pair new device, activity, this device
    pair_page.dart          # show QR / typed code (PC), scan QR (iPhone)
test/sync/                  # one test file per lib/sync file + two-device integration test
```

---

## Task 1: Spike — mutual TLS + mDNS on iPhone and Windows (go/no-go gate)

**Why:** the whole design rests on dart:io mutual TLS with self-signed, fingerprint-pinned certificates and on Bonjour working on iOS. Prove both on real devices before building on them (spec §4.4, last bullets).

- [ ] **Step 1:** Create `spike_sync/` (`flutter create --platforms=ios,windows spike_sync`). One screen: this device's fingerprint, a "Serve" button, a "Browse" list, a "Connect" button per found peer, and a log view.
- [ ] **Step 2:** Generate an ECDSA P-256 key pair and self-signed cert at startup with `basic_utils` (`CryptoUtils.generateEcKeyPair`, `X509Utils.generateSelfSignedCertificate`); compute the SHA-256 fingerprint of the DER.
- [ ] **Step 3:** Server: `HttpServer.bindSecure(InternetAddress.anyIPv4, 0, ctx, requestClientCertificate: true)` where `ctx` uses the device cert + key and `setTrustedCertificatesBytes` with the peer cert. For the spike, exchange certs out of band: each device shows its cert PEM as a QR (`qr_flutter`) and the other scans it (`mobile_scanner`, iPhone) or pastes it (Windows). Reject requests whose `request.certificate` fingerprint is not the pinned one. Respond `GET /ping` → `{ "id": … }`.
- [ ] **Step 4:** Client: `SecurityContext(withTrustedRoots: false)` with the device cert + key, `HttpClient(context:)`, `badCertificateCallback` returning true only if the server cert fingerprint equals the pinned one.
- [ ] **Step 5:** mDNS with `bonsoir`: advertise `_snyby._tcp` with TXT `id=<deviceId>` and the server port; browse and resolve to an IP. iOS `Info.plist`: `NSLocalNetworkUsageDescription`, `NSBonjourServices = [_snyby._tcp]`, `NSCameraUsageDescription`.
- [ ] **Step 6:** Temporary CI job `spike-sync-ios` (copy of the `ios` job with `working-directory: spike_sync`, manual trigger only). Run it once; install the IPA with SideStore.
- [ ] **Step 7: User runs the checklist** and reports each result:
  1. iPhone shows the Local Network prompt once; after allowing, PC and iPhone each find the other by mDNS within 10 s.
  2. iPhone → PC `/ping` succeeds with both certs pinned (both directions: each side as server).
  3. With a **different** cert on the client (regenerate), the request is rejected on both sides.
  4. PC ↔ PC (second PC or a second Windows user account) works the same.
  5. With the iPhone app in the background for 20 s, the PC's request fails cleanly (no crash) and works again on return.
- [ ] **Step 8: Decide and record** in spec §8: go (as designed); or fallback for a failed point — mDNS fails → "add by IP" only plus QR carrying the IP (already in the payload); mutual TLS fails on iOS → server-only TLS with pinned server cert + an HMAC request signature using a key exchanged at pairing. Record the chosen package versions.
- [ ] **Step 9:** Delete `spike_sync/` and the `spike-sync-ios` job; commit `spike: validate mutual TLS and mDNS on iOS + Windows (result: <summary>)`.

---

## Task 2: Schema v2 — peers and trust sets

- [x] **Step 1: Tables** (`lib/data/db/tables.dart`):
  - `Peers` (local): `deviceId` PK, `name`, `certDer` (blob), `certFingerprint` (text, unique), `lastSeen` (int?), `lastHost` (text?, `ip:port`), `lastSyncedSeqFromThem` (int, default 0), `pausedReason` (text?, e.g. `bulk_delete`), `pendingDeletes` (int, default 0).
  - `TrustedDevices` (synced, **add-only**): `deviceId` PK, `certFingerprint`, `name`, `addedBy`, `hlc`.
  - `RevokedDevices` (synced, **add-only**): `deviceId` PK, `revokedBy`, `hlc`.
  - `SyncLog` (local): `id` autoinc, `at` (int), `kind` (`sent`/`received`/`deleted`/`paired`/`error`), `peerId`, `summary` (text). Keep the last 500 rows.
- [x] **Step 2: Migration:** `schemaVersion` 1 → 2 with `MigrationStrategy.onUpgrade` creating the four tables. Test: open a v1 database file (create it with the M1 schema in the test via raw SQL), upgrade, existing tracks and changes intact, new tables empty.
- [x] **Step 3:** Repository methods for trust sets that write the `changes` row like other synced entities (`entity = 'trusted_device' | 'revoked_device'`), and `peers` CRUD (local, no change rows).
- [x] **Step 4:** Run — PASS. Commit `feat(data): schema v2 with peers and trust sets`.

## Task 3: Device credentials

- [x] **Step 1: Failing tests** (`test/sync/credentials_test.dart`), with an injected in-memory `KeyStore`:
  - first `loadOrCreate` generates key + cert, stores the private key PEM through `KeyStore`, the cert PEM in `<appSupport>/device_cert.pem`; second call returns the same fingerprint;
  - fingerprint = lowercase hex SHA-256 of the cert DER, 64 chars; base32 form round-trips;
  - the cert's CN is the device id; validity 20 years;
  - a missing private key with an existing cert regenerates both (and logs a warning: peers must re-pair).
- [x] **Step 2: Implement** `DeviceCredentials` (`lib/sync/credentials.dart`) with `KeyStore` backed by `flutter_secure_storage` in production. `securityContext({required List<Uint8List> trustedCertsDer})` builds a `SecurityContext(withTrustedRoots: false)`.
- [x] **Step 3:** Load credentials in `AppServices.create` after `DeviceIdentity`. Commit `feat(sync): device key pair and certificate`.

## Task 4: Change codec and validation

- [x] **Step 1: Failing tests** (`test/sync/change_codec_test.dart`): encode/decode a page `{ "changes": [...], "nextAfter": <seq>, "more": bool }`; and validation rejects **individually**: unknown entity; wrong payload types; `content_hash` not 64 lowercase hex; `tracks.id != UUIDv5(NS, content_hash)`; `file_ext` outside the content-store whitelist; HLC unparsable; HLC > now + 24 h (rejected with reason `future`). A bad row never fails the whole page.
- [x] **Step 2: Implement** `lib/sync/change_codec.dart`. Entity allow-list: `track`, `playlist`, `playlist_item`, `track_stats`, `track_play_count`, `trusted_device`, `revoked_device` (constants; never interpolated into SQL). Page size 500.
- [x] **Step 3:** Commit `feat(sync): change wire format with validation`.

## Task 5: Merger (per-group last-writer-wins)

Depends on **D1**.

- [x] **Step 1: Failing tests** (`test/sync/merger_test.dart`, two in-memory DBs A and B with their own repos and clocks):
  - track created on A, merged into B: identical row; B's `changes` row has a new local `seq`, the same HLCs, `origin_device = A`;
  - concurrent tag edits: the newer `tags_hlc` wins on both sides whatever the merge order; `mb` group independent of `tags`;
  - null incoming group HLC loses to any value;
  - merging the same change twice changes nothing and does **not** rewrite B's change row (no ping-pong);
  - transitive: A → B → C, C ends with A's values and `origin_device = A`;
  - tombstone on A (newer) deletes on B; an older tombstone does not; a revival (newer, `deleted = false`) propagates (D1);
  - `track_play_counts`: rows per device, effective count = sum on every device;
  - `clock.receive(hlc)` is called for every accepted row (B's next local write sorts after it);
  - `playlist_items` arriving before their track or playlist are stored (no FK) and hidden until both are live.
- [x] **Step 2: Implement** `Merger.apply(List<ChangeRow>, {required String fromPeer})` → `MergeResult { applied, skipped, tombstones }`, one transaction per page.
- [x] **Step 3:** Commit `feat(sync): per-group LWW merge`.

## Task 6: Bulk-deletion guard

- [x] **Step 1: Failing tests:** tombstones (tracks + playlists) received from a peer are counted over a rolling 24 h window; the page that would take the count above 50 is not applied, the peer's watermark stays put, `peers.pausedReason = 'bulk_delete'` and `pendingDeletes` is set; `approveDeletes(peer)` applies and resumes; `rejectDeletes(peer)` keeps sync with that peer paused (spec §4.4).
- [x] **Step 2: Implement** in `Merger` + `SyncService`; the UI prompt comes in Task 15. Commit `feat(sync): bulk-deletion guard`.

## Task 7: Trust and revocation sets

- [x] **Step 1: Failing tests:** trusted/revoked sets are add-only (a merge never removes an entry); revoked beats trusted; a revocation whose `revokedBy` is itself revoked is ignored; entries are accepted only from a peer that is currently trusted; receiving a revocation of a paired peer removes it from the server trust store (callback fired) and marks the `peers` row.
- [x] **Step 2: Implement** in `Merger` (special-cased entities). Commit `feat(sync): add-only trust and revocation sets`.

## Task 8: Peer server

- [x] **Step 1: Failing tests** (`test/sync/peer_server_test.dart`, loopback TLS with test certs):
  - client with a trusted cert: `GET /changes?after=0` returns pages in `seq` order until `more = false`;
  - client with an untrusted or revoked cert: handshake or request rejected (403), nothing served;
  - `GET /files/<hash>`: serves a live track's file, supports `Range: bytes=n-` (206); rejects non-hex hashes and hashes of tombstoned or unknown tracks (404); never reads paths from the request;
  - the server is not listening when there are no pairings (except during a pairing window, Task 10);
  - source address filter: private IPv4, IPv6 link-local and same-prefix IPv6 only (unit-test the predicate).
- [x] **Step 2: Implement** `PeerServer` with `start()`, `stop()`, `reloadTrust()` (rebuilds the `SecurityContext` and restarts the listener when pairings change, spec §4.4). Fingerprints are re-checked on every request.
- [x] **Step 3:** Commit `feat(sync): mutual-TLS peer server`.

## Task 9: Peer client, file sync and the two-device integration test

- [x] **Step 1: `PeerClient`**: pinned-cert `HttpClient`, `fetchChanges(after)`, `downloadFile(hash, dest, {resumeFrom})`, timeouts (connect 5 s, idle 30 s).
- [x] **Step 2: `FileSync` failing tests:** `wanted = live tracks − hashes with a usable local_files row − opted-out` (opt-out from Task 13; empty for now); at most 3 parallel downloads; a partial `.part` file resumes with `Range`; a hash mismatch deletes the file and logs an error (no retry loop within the same sync); a verified file is moved into the store with `ContentStore.addMove` and gets a `store` `local_files` row; a tombstoned track's store file is deleted when no live track uses it, and an `external` row becomes `excluded = true` (file never deleted).
- [x] **Step 3: Implement** `FileSync`.
- [x] **Step 4: Integration test** (`test/sync/two_devices_test.dart`): two full `AppServices`-like stacks (in-memory DBs, temp library roots, test certs), paired programmatically, over loopback TLS:
  - import a fixture on A → sync B: track row + file present on B, playable path resolves;
  - rename a playlist on B → sync A: renamed;
  - delete on A → sync B: tombstoned on B, store file removed;
  - edit the same track's tags on both, sync both ways: the newer edit wins on both.
- [x] **Step 5:** Commit `feat(sync): peer client and file sync`.

## Task 10: Pairing

Depends on **D4**.

- [x] **Step 1: Failing tests** (`test/sync/pairing_test.dart`):
  - payload `snyby://pair?d=<id>&f=<fp>&h=<ip:port>&t=<token>` round-trips; typed code = fingerprint base32 + host + token, grouped for reading;
  - token: random 128-bit, single-use, expires after 2 minutes, voided after the first failed attempt;
  - 6-digit confirmation code derived from both fingerprints (same on both sides, order-independent);
  - pairing listener: TLS **without** client-cert requirement, accepts only `POST /pair` with a valid token, receives the joiner's cert + name, returns its own; then closes. Wrong token → 403 and the token is voided.
  - after pairing both sides have a `peers` row and a `trusted_devices` entry for the other; the main server's trust store is reloaded.
- [x] **Step 2: Implement** `lib/sync/pairing.dart`. Logs never contain the token or the full URL (already redacted by M1 logging; add a test for the new log lines).
- [x] **Step 3:** Commit `feat(sync): QR and typed-code pairing`.

## Task 11: Discovery

- [x] **Step 1:** `Discovery` interface: `advertise(port)`, `stop()`, `Stream<PeerSighting>` (`deviceId`, `host`, `port`). `BonsoirDiscovery` implements it (`_snyby._tcp`, TXT `id`); `ManualPeers` lets the user add `ip:port`. Tests use a fake.
- [x] **Step 2:** iOS `Info.plist`: `NSLocalNetworkUsageDescription` ("SnyBy finds your other devices on this Wi-Fi to sync your music."), `NSBonjourServices = [_snyby._tcp]`, `NSCameraUsageDescription` ("SnyBy scans the pairing code shown on your other device."). Windows: no manifest change; document the firewall prompt in `docs/install-windows.md`.
- [x] **Step 3:** Commit `feat(sync): mDNS discovery and manual peers`.

## Task 12: SyncService orchestration

- [x] **Step 1: Failing tests** with fakes for discovery, client and clock:
  - a sighting of a paired peer triggers a sync (pull changes, merge, file sync), at most one sync per peer at a time;
  - a local change triggers a sync with every reachable peer after a 2 s debounce;
  - PC: periodic sync every 60 s while peers are reachable; iOS: only while the app is in the foreground, wrapped in `IosBackground.run` (Task 12 Step 3);
  - status stream per peer: `idle`, `syncing (n/m files)`, `upToDate`, `offline`, `paused(reason)`, `error(message)`; activity rows written to `SyncLog`;
  - a peer that serves changes >24 h in the future: those rows skipped, status `error(clock)` for that peer.
- [x] **Step 2: Implement** `SyncService`; wire it in `AppServices` and `main.dart` (start after the library is ready; stop on dispose). The server listens only when at least one pairing exists.
- [x] **Step 3: `IosBackground`**: a method channel `snyby/background` with `begin`/`end` calling `UIApplication.beginBackgroundTask`/`endBackgroundTask` in `AppDelegate.swift` (about 20 lines); no-op on Windows. App lifecycle: pause sync on `AppLifecycleState.paused` (iOS) after the grace task ends.
- [x] **Step 4:** Commit `feat(sync): sync service`.

## Task 13: Opt-out

Depends on **D3**.

- [x] **Step 1: Failing tests:** with "Keep a full copy of all music" on (default), every live track is wanted; with it off, tracks whose every playlist is opted out are not wanted and their store files are removed after confirmation; tracks in no playlist stay wanted. Preferences live in `device_prefs` (local, not synced).
- [x] **Step 2: Implement** in `FileSync` + repository prefs; UI in Task 15 (playlist menu "Don't keep on this device"; Sync › This device toggle).
- [x] **Step 3:** Commit `feat(sync): per-device playlist opt-out`.

## Task 14: Clock recovery

Depends on **D2**.

- [x] **Step 1: Failing tests:** wall clock >24 h behind the max persisted HLC → banner (already in M1) plus Settings action "Repair sync clock" enabled; repair re-stamps this device's rows whose group HLC is in the future (relative to the corrected wall clock) through the repository, so peers accept them; repair is refused while the wall clock still looks wrong.
- [x] **Step 2: Implement.** Commit `feat(sync): clock recovery`.

## Task 15: Sync UI

- [x] **Step 1: Sync page** (`lib/ui/sync/sync_page.dart`, mockups `UV-D-Sync` / `UV-M-Sync`): "Sync now"; paired devices with status dot and text, last sync, track count, "Unpair" in the device menu (confirm dialog: the device must re-pair in person); "Pair a new device" card; "Recent activity" from `SyncLog`; "This device": name (editable), "Keep a full copy of all music" toggle, storage bar (library size / free space).
- [x] **Step 2: Pair page:** Windows shows the QR + typed code + 6-digit confirmation and a countdown; iPhone has "Scan QR code" (`mobile_scanner`) and "Enter code"; both show the confirmation code and ask the user to check it matches before finishing.
- [x] **Step 3:** Navigation: add **Sync** to the sidebar and the phone tab bar (between Import and Settings); sidebar footer "Synced · n devices" with a status dot (mockup). Bulk-delete prompt dialog (Task 6) shown on any page. Playlist menu "Don't keep on this device" (Task 13).
- [x] **Step 4: Widget tests:** Sync page renders paired peers from a fake `SyncService`; Unpair asks for confirmation then calls `unpair`; bulk-delete dialog approve/reject call the service.
- [x] **Step 5:** Commit `feat(ui): sync screens`.

## Task 16: Docs, acceptance, release

- [x] **Step 1:** `docs/install-ios.md`: Local Network and Camera prompts. `docs/install-windows.md`: firewall prompt on first sync (allow on private networks).
- [x] **Step 2: `docs/m2-acceptance.md`**, run by the user:

| # | Devices | Check |
|---|---|---|
| 1 | PC + iPhone | Pair by QR; both list each other as paired within 10 s; confirmation codes match |
| 2 | PC + PC | Pair with the typed code |
| 3 | PC → iPhone | Import 20 tracks on the PC; with SnyBy open on the iPhone they arrive and play offline |
| 4 | iPhone → PC | Create a playlist and reorder it on the iPhone; same order on the PC |
| 5 | Any | Edit the same track's favorite on two devices while one is offline; after reconnecting the later edit wins everywhere |
| 6 | Any | Delete a track on one device; gone on the others, file removed from their store (not from referenced PC folders) |
| 7 | PC → others | Delete 60 tracks at once; the other devices ask before applying |
| 8 | 3 devices | A change made on device A reaches device C through B when A and C are never online together |
| 9 | Any | Unpair a device; it can no longer sync with any member of the group |
| 10 | iPhone | Lock the phone during a large sync; it resumes when SnyBy is reopened, with no corrupt files |
| 11 | PC | A device with the wrong cert (reinstalled app) is refused until re-paired |
| 12 | Both | Exported logs contain no pairing tokens or keys |

- [ ] **Step 3:** README milestone table (M2 → done), tick this plan's boxes, run `ci` by hand once (iOS build), then tag `v0.2.0` with `version: 0.2.0+2` in `pubspec.yaml`.
- [ ] **Step 4:** User runs the checklist; failures filed as issues and fixed before declaring M2 done.

---

## Order and dependencies

```
1 Spike ──► (go) ──► 3 Credentials ──► 8 Server ──► 9 Client + files ──► 12 Service ──► 15 UI ──► 16 Release
2 Schema v2 ─┬────────────────────────► 7 Trust ─┘                       ▲
4 Codec ─────┴─► 5 Merger ─► 6 Guard ──────────────────────────────────────┤
10 Pairing (after 3, 8) ── 11 Discovery ── 13 Opt-out ── 14 Clock ─────────┘
```

Tasks 2, 4 and 5 are pure Dart + drift and can start while the user runs the Task 1 checklist.

## Self-review notes

- Every spec §4.4 bullet maps to a task: discovery (11), transport (8, 9), pairing (10), pull by seq (5, 9), merge rules (5), validation (4, 8), tombstones (5, D1), clock recovery (14, D2), counters (5), bulk guard (6), mTLS reload (8), pairing code (10), trust/revocation (7), file sync (9), concurrency + iOS background (9, 12). Security §4.7: listening only with pairings (8, 12), interface/source filter (8), secure key storage (3), log redaction (10).
- Not in M2: folder opt-out (D3), download requests (M3), any cloud relay.
- Risk: iOS suspends sockets in the background; acceptance check 10 covers a sync interrupted by locking.
