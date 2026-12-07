# SnyBy M1 (Foundation) Implementation Plan

> **For agentic workers:** implement task-by-task, in order. Each task follows TDD where code is testable: write the failing test, run it to see it fail, implement, run it to see it pass, commit. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Flutter app that installs on Windows (zip) and iPhone (unsigned IPA via SideStore), imports music into a sync-ready local library, and plays it offline with gapless playback, background audio and lock-screen/media-key controls.

**Architecture:** Single Flutter codebase. drift/SQLite holds entities with per-field-group HLC timestamps and a compacted change log (one row per entity, monotonically increasing `seq`) (so M2 sync needs no migration). Files are content-addressed by SHA-256. Playback uses media_kit behind an `AudioEngine` interface, with media-session integration behind `MediaSessionBridge` (audio_service on iOS, smtc_windows on Windows). CI on GitHub Actions builds both platforms.

**Tech stack:** Flutter (stable, ≥3.32) / Dart 3, flutter_riverpod, go_router, drift + sqlite3, media_kit, audio_service, audio_session, smtc_windows, audio_metadata_reader, crypto, uuid, path_provider, file_picker, logging.

**Spec:** `docs/specs/2026-12-07-snyby-design.md` (read §4.1–4.5 before starting).

**Conventions for every task (read once):**
- All tests import `package:flutter_test/flutter_test.dart` (never `package:test` — it conflicts with flutter_test's pinned `test_api`) and run with `flutter test`.
- After any change to `lib/data/db/tables.dart` or `database.dart`, run `dart run build_runner build --delete-conflicting-outputs` **before** `flutter analyze`/`flutter test`. A "run — expect FAIL" step must fail on the missing behaviour, not on missing generated code.
- Tests never import `lib/main.dart` (it calls `MediaKit.ensureInitialized()` and platform plugins); widgets are tested with overridden providers.
- `pubspec.lock` is committed.
- Test code must be lint-clean (`flutter analyze` fails on infos): use `const Hlc(...)` and `final` locals wherever the snippets allow; adjust snippets accordingly when implementing.
- Relative paths stored in the DB use POSIX separators (`p.posix`), converted with `p.joinAll(p.posix.split(rel))` on read.
- When mapping `audio_metadata_reader` results, check the actual field types of the resolved version (e.g. `year` may be `DateTime`).

**Out of scope for M1:** sync (M2), downloader (M3), crossfade/EQ UI/tag editing (M4). M1 *does* prove EQ/crossfade feasibility on iOS in the spike (Task 3).

---

## File structure (created over the plan)

```
pubspec.yaml
analysis_options.yaml
.github/workflows/ci.yml
.github/workflows/release.yml
ios/Runner/Info.plist                      (modified: background audio, file sharing)
lib/main.dart                              app bootstrap (MediaKit.ensureInitialized, providers)
lib/app/app.dart                           MaterialApp.router, theme
lib/app/router.dart                        go_router routes
lib/core/hlc.dart                          Hybrid Logical Clock
lib/core/ids.dart                          UUID helpers
lib/core/hashing.dart                      streamed SHA-256 (isolate-friendly)
lib/core/logging.dart                      ring-buffer logger + file sink + export
lib/core/platform_paths.dart               library root / app support dirs per platform
lib/data/db/tables.dart                    drift table definitions
lib/data/db/database.dart                  AppDatabase, migrations, indexes
lib/data/repo/library_repository.dart      synced writes = entity + change row in one txn
lib/data/repo/device_identity.dart         device id (cert/keys come in M2)
lib/library/content_store.dart             objects/ab/<hash>.<ext> layout, add/resolve
lib/library/tag_reader.dart                TagReader interface + audio_metadata_reader impl
lib/library/scanner.dart                   incremental folder scan → ImportCandidate stream
lib/library/importer.dart                  hash, dedup, store/reference, create track
lib/player/audio_engine.dart               AudioEngine interface
lib/player/media_kit_engine.dart           media_kit implementation
lib/player/play_queue.dart                 pure queue model (shuffle/repeat/next/prev)
lib/player/player_service.dart             glues queue + engine + stats + session
lib/player/media_session/media_session_bridge.dart
lib/player/media_session/audio_service_bridge.dart   (iOS)
lib/player/media_session/smtc_bridge.dart            (Windows)
lib/player/stats_recorder.dart             play count / position persistence rules
lib/ui/shell.dart                          scaffold + nav + mini player
lib/ui/library/tracks_page.dart
lib/ui/library/albums_page.dart
lib/ui/library/artists_page.dart
lib/ui/now_playing_page.dart
lib/ui/import_page.dart
lib/ui/settings_page.dart                  log viewer + export
lib/providers.dart                         Riverpod providers wiring
spike/                                     Task 3 throwaway spike app (deleted at end of Task 3)
test/core/hlc_test.dart
test/core/hashing_test.dart
test/data/database_test.dart
test/data/library_repository_test.dart
test/library/content_store_test.dart
test/library/tag_reader_test.dart
test/library/scanner_test.dart
test/library/importer_test.dart
test/player/play_queue_test.dart
test/player/player_service_test.dart
test/player/stats_recorder_test.dart
test/ui/tracks_page_test.dart
test/fixtures/audio/{tone.mp3,tone.flac,tone.m4a}   1 s files with known tags
tool/gen_fixtures.sh                       regenerates fixtures with ffmpeg
docs/install-ios.md
docs/install-windows.md
docs/m1-acceptance.md
```

---

## Task 1: Prerequisites and project scaffold

**Files:** create everything under project root via `flutter create`; `pubspec.yaml`, `analysis_options.yaml`, `.gitignore`.

- [ ] **Step 1: Verify/install toolchain (Windows).** Ask the user to run these if missing (Claude does not install system software unasked):

```powershell
winget install --id Git.Git -e
winget install --id Google.Flutter -e   # or manual: https://docs.flutter.dev/get-started/install/windows
winget install --id Microsoft.VisualStudio.2022.BuildTools -e --override "--add Microsoft.VisualStudio.Workload.VCTools --includeRecommended --passive"
winget install --id Rustlang.Rustup -e   # smtc_windows builds Rust code via flutter_rust_bridge
winget install --id Gyan.FFmpeg -e       # only to (re)generate test fixtures
flutter doctor
```

Expected: `flutter doctor` shows ✓ for Flutter and Visual Studio (Windows desktop). Xcode/Android lines may be ✗ — fine.

- [ ] **Step 2: User creates a public GitHub repo** named `snyby` (empty, no README). Record its URL.

- [ ] **Step 3: Scaffold in the existing project root.**

```powershell
flutter create --project-name snyby --org io.github.snyby --platforms=windows,ios .
git init -b main
```

- [ ] **Step 4: Set dependencies** in `pubspec.yaml` (use `flutter pub add` so the latest compatible versions resolve; do not hand-pin):

```powershell
flutter pub add flutter_riverpod go_router drift sqlite3_flutter_libs path_provider path crypto uuid logging media_kit media_kit_libs_audio audio_service audio_session smtc_windows audio_metadata_reader file_picker collection share_plus
flutter pub add --dev drift_dev build_runner mocktail flutter_lints
```

Expected: `flutter pub get` succeeds. Note the Rust requirement of `smtc_windows` in `docs/install-windows.md`; the Windows CI job installs Rust (Task 2).

- [ ] **Step 5: `analysis_options.yaml`**

```yaml
include: package:flutter_lints/flutter.yaml
analyzer:
  exclude: ["**/*.g.dart", "spike/**"]
  language:
    strict-casts: true
    strict-raw-types: true
linter:
  rules:
    - prefer_final_locals
    - avoid_print
    - unawaited_futures
```

- [ ] **Step 6: Replace `lib/main.dart`** with a minimal app that shows "SnyBy" and delete the default counter widget test; add `test/smoke_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/app/app.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  testWidgets('app boots', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: SnyByApp()));
    expect(find.text('SnyBy'), findsWidgets);
  });
}
```

`lib/app/app.dart`: `class SnyByApp extends StatelessWidget` returning `MaterialApp(title: 'SnyBy', home: Scaffold(appBar: AppBar(title: Text('SnyBy'))))` (router comes in Task 15).

- [ ] **Step 7: Run** `flutter analyze` (expect no issues) and `flutter test` (expect PASS).

- [ ] **Step 8: Commit and push**

```powershell
git add -A
git commit -m "chore: scaffold SnyBy Flutter app (windows, ios)"
git remote add origin <repo-url>
git push -u origin main
```

---

## Task 2: CI — tests, Windows zip, unsigned IPA

**Files:** create `.github/workflows/ci.yml`, `.github/workflows/release.yml`.

- [ ] **Step 1: `ci.yml`**

```yaml
name: ci
on:
  push: { branches: [main] }
  pull_request:
  workflow_dispatch:
permissions: { contents: read }
concurrency: { group: ci-${{ github.ref }}, cancel-in-progress: true }
# Supply chain: pin every third-party action to a full commit SHA (resolve current SHAs with
# `gh api repos/<owner>/<repo>/commits/<tag> --jq .sha` when writing the file); tags shown for readability.
# A SHA-pinned dtolnay/rust-toolchain needs `with: { toolchain: stable }`.
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with: { channel: stable, cache: true }
      - run: sudo apt-get update && sudo apt-get install -y libsqlite3-dev
      - run: flutter pub get
      - run: dart run build_runner build --delete-conflicting-outputs
      - run: flutter analyze
      - run: flutter test
  windows:
    needs: test
    runs-on: windows-latest
    steps:
      - uses: actions/checkout@v4
      - uses: dtolnay/rust-toolchain@stable
      - uses: subosito/flutter-action@v2
        with: { channel: stable, cache: true }
      - run: flutter pub get
      - run: dart run build_runner build --delete-conflicting-outputs
      - run: flutter build windows --release
      - run: Compress-Archive -Path build/windows/x64/runner/Release/* -DestinationPath SnyBy-windows.zip
        shell: pwsh
      - uses: actions/upload-artifact@v4
        with: { name: SnyBy-windows, path: SnyBy-windows.zip }
  ios:
    needs: test
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with: { channel: stable, cache: true }
      - run: flutter pub get
      - run: dart run build_runner build --delete-conflicting-outputs
      - run: flutter build ios --release --no-codesign
      - name: Package unsigned IPA
        run: |
          mkdir -p Payload
          cp -R build/ios/iphoneos/Runner.app Payload/
          zip -qry SnyBy.ipa Payload
      - uses: actions/upload-artifact@v4
        with: { name: SnyBy-ios, path: SnyBy.ipa }
```

- [ ] **Step 2: `release.yml`** — same `windows` and `ios` jobs, triggered `on: push: tags: ['v*']`, plus a final job using `softprops/action-gh-release@v2` attaching `SnyBy-windows.zip` and `SnyBy.ipa` (download both artifacts with `actions/download-artifact@v4`), plus a `SHA256SUMS.txt` (`sha256sum SnyBy-windows.zip SnyBy.ipa`) and `actions/attest-build-provenance` on both files. Top-level `permissions: contents: read`; only the publish job gets `contents: write, id-token: write, attestations: write`. Same SHA-pinning rule as ci.yml (write the resolved SHAs into the YAML; `dtolnay/rust-toolchain@<sha>` then needs `with: { toolchain: stable }`); release jobs use `cache: false` and a pinned `flutter-version`.

- [ ] **Step 3: Push and verify.** `git add .github && git commit -m "ci: test, windows zip, unsigned ipa" && git push`. Check the run with `gh run watch` (or the Actions page). Expected: all three jobs green; artifacts `SnyBy-windows` and `SnyBy-ios` downloadable.

- [ ] **Step 4: If the iOS job fails on CocoaPods/deployment target**, set `platform :ios, '15.0'` in `ios/Podfile` and `IPHONEOS_DEPLOYMENT_TARGET = 15.0` in `ios/Runner.xcodeproj/project.pbxproj` (all three build configs), commit, re-run.

---

## Task 3: iOS playback spike (go/no-go gate)

Purpose: prove on a real iPhone, before building on it, that media_kit gives **background audio, lock-screen controls (via audio_service), gapless, and an `af` equalizer filter**, and that two `Player`s can crossfade. No Mac means this is the only way to find out.

**Files:** temporary `spike/` (a separate tiny Flutter app in the repo), `docs/install-ios.md`.

- [ ] **Step 1: Write `docs/install-ios.md`**: installing SideStore with a free Apple ID from Windows (link to the official SideStore docs for the current procedure, which uses a pairing file generated on the PC once), downloading `SnyBy.ipa` from the Actions artifact / Release onto the iPhone, opening it in SideStore, enabling auto-refresh, and the 3-app / 7-day limits.

- [ ] **Step 2: Create the spike** (`flutter create --platforms=ios,windows spike`) with two bundled assets (`tone_a.mp3` 440 Hz, `tone_b.mp3` 660 Hz, 10 s each — generate with `ffmpeg -f lavfi -i "sine=frequency=440:duration=10" tone_a.mp3`, or use any royalty-free clip) and one screen with buttons:
  1. *Play playlist* — `Player.open(Playlist([a, b]))` after `(player.platform as NativePlayer).setProperty('gapless-audio', 'yes')`.
  2. *EQ bass boost* — `setProperty('af', 'lavfi=[equalizer=f=100:t=q:w=1:g=8]')`; *EQ off* — `setProperty('af', '')`.
  3. *Crossfade test* — second `Player` playing b; ramp `setVolume` 100→0 on A and 0→100 on B over 4 s with a `Timer.periodic(100ms)`.
  4. audio_service `BaseAudioHandler` forwarding play/pause/next to the player and publishing `MediaItem` + `PlaybackState`.
  `Info.plist`: `UIBackgroundModes = [audio]`. `AudioSession.instance` configured with `AudioSessionConfiguration.music()`.

- [ ] **Step 3: Add a temporary CI job** `spike-ios` (copy of the `ios` job with `working-directory: spike`) and push. Download `spike.ipa`.

- [ ] **Step 4: User runs the manual checklist on the iPhone** (via SideStore) and reports results:

| # | Check | Pass? |
|---|---|---|
| 1 | Playback continues with screen locked / app in background for 2 min | |
| 2 | Lock screen shows title + play/pause/next working | |
| 3 | No audible gap between tone A and tone B | |
| 4 | EQ bass boost audibly changes sound; EQ off restores | |
| 5 | Crossfade ramp is smooth | |
| 6 | Headphone unplug pauses playback | |

- [ ] **Step 5: Decide and record** in `docs/specs/2026-12-07-snyby-design.md` §8:
  - All pass → media_kit everywhere (default plan).
  - 1/2 fail → fix audio_service/session config and retry once; if still failing, iOS engine = `just_audio` (+ `just_audio_background`) behind `AudioEngine`, EQ on iOS deferred (just_audio has no iOS EQ).
  - 3–5 fail only → keep media_kit; record limitation for M4.

- [ ] **Step 6: Delete `spike/` and the `spike-ios` job;** commit `"spike: validate iOS playback stack (result: <summary>)"`.

---

## Task 4: Hybrid Logical Clock

**Files:** create `lib/core/hlc.dart`, `test/core/hlc_test.dart`.

- [ ] **Step 1: Write the failing tests**

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';

void main() {
  test('parse handles UUID device ids containing dashes', () {
    const id = '123e4567-e89b-12d3-a456-426614174000';
    final h = Hlc.parse('0000000000001-00000-$id');
    expect(h.deviceId, id);
    expect(h.millis, 1);
  });

  test('parse rejects malformed input', () {
    expect(() => Hlc.parse('garbage'), throwsFormatException);
  });

  test('counter never exceeds 99999: send() rolls into next millisecond', () {
    final clock = HlcClock('dev-a', nowMillis: () => 1000);
    clock.seed(const Hlc(1000, 99999, 'dev-a'));
    final h = clock.send();
    expect(h.millis, 1001);
    expect(h.counter, 0);
  });

  test('seed() with lower value is a no-op', () {
    final clock = HlcClock('dev-a', nowMillis: () => 0);
    clock.seed(const Hlc(5000, 3, 'x'));
    clock.seed(const Hlc(10, 0, 'x'));
    expect(clock.last.millis, 5000);
  });

  test('local wall clock jumping forward is accepted', () {
    var now = 1000;
    final clock = HlcClock('dev-a', nowMillis: () => now);
    clock.send();
    now = 1000 + 48 * 3600 * 1000;
    expect(clock.send().millis, now);
  });

  test('serialises sortably and round-trips', () {
    final h = Hlc(1700000000000, 3, 'dev-a');
    expect(h.toString(), '1700000000000-00003-dev-a');
    expect(Hlc.parse(h.toString()), h);
  });

  test('send() is monotonic even if wall clock goes backwards', () {
    var now = 1000;
    final clock = HlcClock('dev-a', nowMillis: () => now);
    final a = clock.send();
    now = 900; // clock skew backwards
    final b = clock.send();
    expect(b.compareTo(a), greaterThan(0));
    expect(b.millis, 1000);
    expect(b.counter, 1);
  });

  test('receive() advances past a remote timestamp', () {
    var now = 1000;
    final clock = HlcClock('dev-a', nowMillis: () => now);
    clock.receive(Hlc(5000, 7, 'dev-b'));
    final next = clock.send();
    expect(next.millis, 5000);
    expect(next.counter, 9);
  });

  test('receive() rejects remote drift beyond maxDrift', () {
    final clock = HlcClock('dev-a', nowMillis: () => 0, maxDriftMillis: 60000);
    expect(() => clock.receive(Hlc(120000, 0, 'dev-b')), throwsA(isA<ClockDriftException>()));
  });

  test('ties broken by device id', () {
    expect(Hlc(1, 0, 'a').compareTo(Hlc(1, 0, 'b')), lessThan(0));
  });

  test('string order equals compareTo order', () {
    final xs = [Hlc(10, 2, 'b'), Hlc(9, 99, 'z'), Hlc(10, 2, 'a'), Hlc(10, 10, 'a')];
    final byCmp = [...xs]..sort();
    final byStr = [...xs]..sort((x, y) => x.toString().compareTo(y.toString()));
    expect(byStr, byCmp);
  });
}
```

- [ ] **Step 2: Run** `flutter test test/core/hlc_test.dart` — expect FAIL (no file).

- [ ] **Step 3: Implement `lib/core/hlc.dart`**

```dart
class ClockDriftException implements Exception {
  ClockDriftException(this.message);
  final String message;
  @override
  String toString() => 'ClockDriftException: $message';
}

class Hlc implements Comparable<Hlc> {
  const Hlc(this.millis, this.counter, this.deviceId);
  final int millis;
  final int counter;
  final String deviceId;

  static const maxCounter = 99999;

  static Hlc parse(String s) {
    final first = s.indexOf('-');
    final second = first < 0 ? -1 : s.indexOf('-', first + 1);
    if (first != 13 || second != 19 || second == s.length - 1) {
      throw FormatException('bad HLC', s);
    }
    return Hlc(int.parse(s.substring(0, first)),
        int.parse(s.substring(first + 1, second)), s.substring(second + 1));
  }

  @override
  int compareTo(Hlc o) {
    if (millis != o.millis) return millis.compareTo(o.millis);
    if (counter != o.counter) return counter.compareTo(o.counter);
    return deviceId.compareTo(o.deviceId);
  }

  @override
  String toString() =>
      '${millis.toString().padLeft(13, '0')}-${counter.toString().padLeft(5, '0')}-$deviceId';

  @override
  bool operator ==(Object o) =>
      o is Hlc && o.millis == millis && o.counter == counter && o.deviceId == deviceId;
  @override
  int get hashCode => Object.hash(millis, counter, deviceId);
}

class HlcClock {
  HlcClock(this.deviceId, {int Function()? nowMillis, this.maxDriftMillis = 24 * 3600 * 1000})
      : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);
  final String deviceId;
  final int maxDriftMillis;
  final int Function() _now;
  int _millis = 0;
  int _counter = 0;

  Hlc get last => Hlc(_millis, _counter, deviceId);

  /// Restore after restart from the max HLC persisted in the change log.
  void seed(Hlc h) {
    if (h.compareTo(last) > 0) { _millis = h.millis; _counter = h.counter; }
  }

  Hlc send() {
    final wall = _now();
    if (wall > _millis) { _millis = wall; _counter = 0; } else { _bump(); }
    return last;
  }

  /// Increment counter; on overflow advance logical millis (keeps 5-digit string order valid).
  void _bump() {
    if (_counter >= Hlc.maxCounter) { _millis++; _counter = 0; } else { _counter++; }
  }

  Hlc receive(Hlc remote) {
    final wall = _now();
    if (remote.millis - wall > maxDriftMillis) {
      throw ClockDriftException('remote ${remote.millis} ahead of local $wall');
    }
    final maxMillis = [wall, _millis, remote.millis].reduce((a, b) => a > b ? a : b);
    if (maxMillis == _millis && maxMillis == remote.millis) {
      _counter = _counter > remote.counter ? _counter : remote.counter;
      _bump();
    } else if (maxMillis == _millis) {
      _bump();
    } else if (maxMillis == remote.millis) {
      _millis = remote.millis;
      _counter = remote.counter;
      _bump();
      return last;
    } else {
      _counter = 0;
    }
    if (_millis < maxMillis) _millis = maxMillis;
    return last;
  }
}
```

Note the test "receive() advances past a remote timestamp": after `receive(5000,7)` state = (5000, 8); `send()` with wall 1000 ≤ 5000 → counter 9. ✓

- [ ] **Step 4: Run** tests — expect PASS. (`parse` splits only on the first two dashes at fixed offsets 13 and 19, so UUID device ids are safe — covered by the first test.)

- [ ] **Step 5: Commit** `feat(core): hybrid logical clock`.

---

## Task 5: Streamed hashing and platform paths

**Files:** create `lib/core/hashing.dart`, `lib/core/platform_paths.dart`, `lib/core/ids.dart`, `test/core/hashing_test.dart`.

- [ ] **Step 1: Failing test**

```dart
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hashing.dart';

void main() {
  test('sha256File matches known digest and handles >1 chunk', () async {
    final dir = await Directory.systemTemp.createTemp('hash');
    final f = File('${dir.path}/x.bin');
    await f.writeAsBytes(List.filled(3 * 1024 * 1024 + 7, 0x61)); // 'a' * (3MiB+7)
    final h = await sha256File(f.path);
    expect(h, hasLength(64));
    expect(h, await sha256File(f.path)); // deterministic
    await f.writeAsString('abc');
    expect(await sha256File(f.path),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    await dir.delete(recursive: true);
  });

  test('isHexSha256', () {
    expect(isHexSha256('a' * 64), isTrue);
    expect(isHexSha256('../etc/passwd'), isFalse);
    expect(isHexSha256('A' * 64), isFalse); // lowercase only
  });
}
```

- [ ] **Step 2: Run** — FAIL.

- [ ] **Step 3: Implement**

```dart
// lib/core/hashing.dart
import 'dart:io';
import 'package:crypto/crypto.dart';

final _hex64 = RegExp(r'^[0-9a-f]{64}$');
bool isHexSha256(String s) => _hex64.hasMatch(s);

/// Streams the file (File.openRead uses 64 KiB chunks) — constant memory.
Future<String> sha256File(String path) async {
  final digest = await sha256.bind(File(path).openRead()).first;
  return digest.toString();
}
```

```dart
// lib/core/ids.dart
import 'package:uuid/uuid.dart';
const _uuid = Uuid();
/// Fixed namespace — NEVER change after release: track ids derive from it.
const snybyNamespace = '6f1c2b7e-4a0d-5e8b-9c3f-2d1a0b9e8c7d';
String newId() => _uuid.v4();
/// Deterministic track id: same content on any device => same id (no duplicates before first sync).
String trackIdForHash(String contentHash) => _uuid.v5(snybyNamespace, contentHash);
```

Add to `hashing_test.dart`: `trackIdForHash('a'*64)` is stable across calls and differs for `'b'*64`.

```dart
// lib/core/platform_paths.dart
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class PlatformPaths {
  PlatformPaths({required this.libraryRoot, required this.appSupport});
  final String libraryRoot; // content store root
  final String appSupport;  // db, logs, identity

  static Future<PlatformPaths> resolve() async {
    final support = (await getApplicationSupportDirectory()).path;
    final String root;
    if (Platform.isWindows) {
      root = p.join(Platform.environment['USERPROFILE']!, 'Music', 'SnyBy');
    } else {
      root = p.join((await getApplicationDocumentsDirectory()).path, 'SnyBy');
    }
    await Directory(root).create(recursive: true);
    return PlatformPaths(libraryRoot: root, appSupport: support);
  }
}
```

- [ ] **Step 4: Run** — PASS. **Step 5: Commit** `feat(core): streamed sha256, ids, platform paths`.

---

## Task 6: Database schema (drift) with change log

**Files:** create `lib/data/db/tables.dart`, `lib/data/db/database.dart`, `test/data/database_test.dart`.

- [ ] **Step 1: Tables** (`lib/data/db/tables.dart`)

```dart
import 'package:drift/drift.dart';

/// `hlc` stamps the row's core group (creation fields + `deleted`). Tables with
/// several independently-edited field groups add one `<group>Hlc` column per group;
/// merges (M2) compare group by group, so concurrent edits to different groups never clobber.
mixin Synced on Table {
  TextColumn get id => text()();
  TextColumn get hlc => text()();
  BoolColumn get deleted => boolean().withDefault(const Constant(false))();
  @override
  Set<Column> get primaryKey => {id};
}

class Tracks extends Table with Synced {
  // id = trackIdForHash(contentHash) — deterministic (see lib/core/ids.dart)
  TextColumn get contentHash => text()();
  TextColumn get mediaKind => text().withDefault(const Constant('audio'))();
  TextColumn get fileExt => text()();
  IntColumn get fileSize => integer()();
  IntColumn get addedAt => integer()(); // epoch ms
  IntColumn get durationMs => integer().withDefault(const Constant(0))();
  // --- group "tags" ---
  TextColumn get tagsHlc => text()();
  TextColumn get title => text().customConstraint('NOT NULL COLLATE NOCASE')();
  TextColumn get artist => text().customConstraint("NOT NULL DEFAULT '' COLLATE NOCASE")();
  TextColumn get album => text().customConstraint("NOT NULL DEFAULT '' COLLATE NOCASE")();
  TextColumn get albumArtist => text().customConstraint("NOT NULL DEFAULT '' COLLATE NOCASE")();
  IntColumn get trackNo => integer().nullable()();
  IntColumn get discNo => integer().nullable()();
  IntColumn get year => integer().nullable()();
  TextColumn get genre => text().customConstraint("NOT NULL DEFAULT '' COLLATE NOCASE")();
  // --- group "mb" (written by M3 MusicBrainz lookup) ---
  TextColumn get mbHlc => text().nullable()();
  TextColumn get mbRecordingId => text().nullable()();
}

class Playlists extends Table with Synced {
  TextColumn get name => text()();
  IntColumn get createdAt => integer()();
}

class PlaylistItems extends Table with Synced {
  TextColumn get playlistId => text()();
  TextColumn get trackId => text()();
  TextColumn get position => text()(); // fractional index
}

class TrackStats extends Table with Synced { // id == trackId
  // --- group "favorite" ---
  TextColumn get favoriteHlc => text().nullable()();
  BoolColumn get favorite => boolean().withDefault(const Constant(false))();
  // --- group "playback" (position saves every 10 s must not clobber favorite) ---
  TextColumn get playbackHlc => text().nullable()();
  IntColumn get lastPlayedAt => integer().nullable()();
  IntColumn get positionMs => integer().withDefault(const Constant(0))();
}

class TrackPlayCounts extends Table { // per-device counter rows; synced via changes, summed on read
  TextColumn get trackId => text()();
  TextColumn get deviceId => text()();
  IntColumn get playCount => integer().withDefault(const Constant(0))();
  TextColumn get hlc => text()();
  @override
  Set<Column> get primaryKey => {trackId, deviceId};
}

/// One row per entity (compacted): every write deletes the entity's previous row and
/// inserts a new one, so `seq` always increases and peers pull by `seq` in M2.
class Changes extends Table {
  IntColumn get seq => integer().autoIncrement()();
  TextColumn get entity => text()();      // 'tracks' | 'playlists' | ...
  TextColumn get entityId => text()();
  TextColumn get hlc => text()();         // max of the row's group HLCs
  TextColumn get payload => text()();     // full row JSON (incl. group HLCs) after the write
  TextColumn get originDevice => text()();
}

class LocalFiles extends Table {
  /// 'store': path RELATIVE to libraryRoot (iOS container path changes across reinstalls/updates).
  /// 'external': absolute path (Windows referenced folders only).
  TextColumn get path => text()();
  TextColumn get contentHash => text()();
  TextColumn get source => text()(); // 'store' | 'external'
  IntColumn get size => integer()();
  IntColumn get mtime => integer()();
  BoolColumn get missing => boolean().withDefault(const Constant(false))();
  /// Track was deleted by the user: keep the row so rescans skip (never revive) it.
  BoolColumn get excluded => boolean().withDefault(const Constant(false))();
  @override
  Set<Column> get primaryKey => {path};
}

class DevicePrefs extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();
  @override
  Set<Column> get primaryKey => {key};
}
```

`LocalFiles` needs lookup by hash (playback, M2 file serving) → index `local_files(content_hash)`. **No foreign keys** are declared on synced tables (M2 may deliver a playlist item before its track); queries join only live rows instead.

- [ ] **Step 2: Database** (`lib/data/db/database.dart`)

```dart
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'dart:io';
import 'tables.dart';
part 'database.g.dart';

@DriftDatabase(tables: [Tracks, Playlists, PlaylistItems, TrackStats, TrackPlayCounts,
    Changes, LocalFiles, DevicePrefs])
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);
  factory AppDatabase.file(File f) => AppDatabase(NativeDatabase.createInBackground(f));
  factory AppDatabase.memory() => AppDatabase(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await customStatement('CREATE INDEX idx_tracks_browse ON tracks(deleted, artist, album, disc_no, track_no)');
          await customStatement('CREATE INDEX idx_tracks_hash ON tracks(content_hash)');
          await customStatement('CREATE UNIQUE INDEX idx_changes_entity ON changes(entity, entity_id)');
          await customStatement('CREATE INDEX idx_pl_items ON playlist_items(playlist_id, position)');
          await customStatement('CREATE INDEX idx_local_files_hash ON local_files(content_hash)');
        },
        beforeOpen: (d) async {
          await customStatement('PRAGMA journal_mode=WAL');
          // Deliberately no foreign_keys: synced tables have no FK constraints (see tables.dart).
        },
      );
}
```

- [ ] **Step 3: Generate** `dart run build_runner build --delete-conflicting-outputs`. Add `*.g.dart` to `.gitignore`? **No** — commit generated files is optional; CI runs build_runner anyway. Decision: **do not commit** `*.g.dart` (add `*.g.dart` to `.gitignore`); CI generates (Task 2 already runs build_runner).

- [ ] **Step 4: Failing test** `test/data/database_test.dart`

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/data/db/database.dart';

void main() {
  test('creates schema with indexes', () async {
    final db = AppDatabase.memory();
    final rows = await db.customSelect(
        "SELECT name FROM sqlite_master WHERE type='index' AND name LIKE 'idx_%'").get();
    expect(rows.map((r) => r.read<String>('name')),
        containsAll(['idx_tracks_browse', 'idx_tracks_hash', 'idx_changes_entity',
            'idx_pl_items', 'idx_local_files_hash']));
    await db.close();
  });

  test('title collation is case-insensitive', () async {
    final db = AppDatabase.memory();
    final r = await db.customSelect("SELECT 'abc' = 'ABC' COLLATE NOCASE AS eq").getSingle();
    expect(r.read<bool>('eq'), isTrue);
    final sql = (await db.customSelect(
        "SELECT sql FROM sqlite_master WHERE name='tracks'").getSingle()).read<String>('sql');
    expect(sql, contains('COLLATE NOCASE'));
    await db.close();
  });
}
```

- [ ] **Step 5: Run** `flutter test test/data/database_test.dart` — PASS (if sqlite3 native lib is missing on the local Windows test runner, install via `sqlite3_flutter_libs` or set `open.overrideFor` in a `test/flutter_test_config.dart`; document the fix in `docs/install-windows.md`).

- [ ] **Step 6: Commit** `feat(data): drift schema with sync-ready tables and change log`.

---

## Task 7: Library repository (entity write + change row, atomically)

**Files:** create `lib/data/repo/library_repository.dart`, `lib/data/repo/device_identity.dart`, `test/data/library_repository_test.dart`.

- [ ] **Step 1: Failing tests**

```dart
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/core/ids.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  var now = 1000;
  setUp(() {
    now = 1000; // no state leaks between tests
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('dev-a', nowMillis: () => now), deviceId: 'dev-a');
  });
  tearDown(() => db.close());

  NewTrack sample() => NewTrack(contentHash: 'a' * 64, title: 'Song', artist: 'Art',
      album: 'Alb', fileExt: 'mp3', fileSize: 10, durationMs: 1000);

  test('createTrack uses deterministic id and writes one change', () async {
    final t = await repo.createTrack(sample());
    expect(t.id, trackIdForHash('a' * 64));
    final changes = await db.select(db.changes).get();
    expect(changes, hasLength(1));
    expect(changes.single.entity, 'tracks');
    expect(changes.single.entityId, t.id);
    expect(changes.single.hlc, t.hlc);
    expect(changes.single.originDevice, 'dev-a');
  });

  test('same content on two devices yields the same track id', () async {
    final db2 = AppDatabase.memory();
    final repo2 = LibraryRepository(db2, HlcClock('dev-b', nowMillis: () => now), deviceId: 'dev-b');
    expect((await repo.createTrack(sample())).id, (await repo2.createTrack(sample())).id);
    await db2.close();
  });

  test('updateTrackTags bumps only tagsHlc; change row compacted with higher seq', () async {
    final t = await repo.createTrack(sample());
    final seq1 = (await db.select(db.changes).getSingle()).seq;
    now = 2000;
    final u = await repo.updateTrackTags(t.id, title: 'New');
    expect(u.title, 'New');
    expect(Hlc.parse(u.tagsHlc).compareTo(Hlc.parse(t.tagsHlc)), greaterThan(0));
    expect(u.hlc, t.hlc); // core group untouched
    final changes = await db.select(db.changes).get();
    expect(changes, hasLength(1)); // one row per entity
    expect(changes.single.seq, greaterThan(seq1));
  });

  test('saving position does not touch favorite group', () async {
    final t = await repo.createTrack(sample());
    await repo.setFavorite(t.id, true);
    final fav1 = (await repo.statsFor(t.id))!.favoriteHlc;
    now = 5000;
    await repo.savePosition(t.id, 42000);
    final s = (await repo.statsFor(t.id))!;
    expect(s.favorite, isTrue);
    expect(s.favoriteHlc, fav1);
    expect(s.positionMs, 42000);
  });

  test('re-creating a tombstoned track revives the same row', () async {
    final t = await repo.createTrack(sample());
    await repo.deleteTrack(t.id);
    now = 3000;
    final r = await repo.createTrack(sample());
    expect(r.id, t.id);
    expect(r.deleted, isFalse);
    expect(Hlc.parse(r.hlc).compareTo(Hlc.parse(t.hlc)), greaterThan(0));
  });

  test('50k tracks: browse and search stay within budget', () async {
    // rows i=0..n-1: title "Title $i", artist "Artist ${i % 1000}", album "Album ${i % 5000}"
    await repo.debugBulkInsertTracks(50000);
    final ci = Platform.environment['CI'] == 'true'; // shared runners are slower
    final sw = Stopwatch()..start();
    final all = await repo.watchTracks().first;
    expect(all, hasLength(50000));
    expect(sw.elapsedMilliseconds, lessThan(ci ? 4000 : 1500));
    sw.reset();
    final hits = await repo.watchTracks(search: 'artist 123').first; // NOCASE match
    expect(hits, isNotEmpty);
    expect(sw.elapsedMilliseconds, lessThan(ci ? 1500 : 500));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('deleteTrack tombstones (row kept, deleted=true) and hides from queries', () async {
    final t = await repo.createTrack(sample());
    await repo.deleteTrack(t.id);
    expect((await repo.trackById(t.id))!.deleted, isTrue);
    expect(await repo.watchTracks().first, isEmpty);
  });

  test('findTrackByHash ignores tombstones', () async {
    final t = await repo.createTrack(sample());
    expect((await repo.findLiveTrackByHash('a' * 64))!.id, t.id);
    await repo.deleteTrack(t.id);
    expect(await repo.findLiveTrackByHash('a' * 64), isNull);
  });

  test('incrementPlayCount sums per-device rows', () async {
    final t = await repo.createTrack(sample());
    await repo.incrementPlayCount(t.id);
    await repo.incrementPlayCount(t.id);
    expect(await repo.playCount(t.id), 2);
  });

  test('missing track throws and writes nothing', () async {
    await expectLater(repo.updateTrackTags('missing', title: 'x'), throwsA(isA<StateError>()));
    expect(await db.select(db.changes).get(), isEmpty);
  });

  test('failure after entity write rolls back both (atomicity)', () async {
    final t = await repo.createTrack(sample());
    repo.debugFailNextChangeInsert = true; // @visibleForTesting hook: throws inside _recordChange
    await expectLater(repo.updateTrackTags(t.id, title: 'Boom'), throwsA(anything));
    expect((await repo.trackById(t.id))!.title, 'Song');
    expect(await db.select(db.changes).get(), hasLength(1));
  });

  test('clock is seeded from max persisted hlc (strictly greater after restart)', () async {
    final t = await repo.createTrack(sample());
    final clock2 = HlcClock('dev-a', nowMillis: () => 1);
    await LibraryRepository.seedClock(db, clock2);
    expect(clock2.send().compareTo(Hlc.parse(t.tagsHlc)), greaterThan(0));
  });
}
```

- [ ] **Step 2: Run** — FAIL.

- [ ] **Step 3: Implement** `LibraryRepository` with:
  - `NewTrack` value class (fields as in `Tracks`, minus id/hlc/deleted/addedAt).
  - private `_recordChange(entity, id, Map json)` called inside the same `db.transaction` as the entity write: `DELETE FROM changes WHERE entity=? AND entity_id=?` then insert `Changes(entity, entityId, hlc: max(group hlcs), payload: jsonEncode(json), originDevice: deviceId)` (compaction keeps one row per entity with a fresh `seq`). Each mutator calls `clock.send()` **exactly once** and writes that same value into every group HLC it changes, and only those (null group HLCs are ignored when computing the change row's max) (`hlc` for create/delete, `tagsHlc` for tag edits, `favoriteHlc`, `playbackHlc`).
  - `createTrack` (id = `trackIdForHash`; if a row exists and is tombstoned → revive with new `hlc`/`tagsHlc`; if live → return it unchanged), `updateTrackTags({title, artist, album, albumArtist, trackNo, discNo, year, genre})` (throws `StateError` if missing — inside the transaction so nothing is written), `deleteTrack` (tombstone row only; file removal is `LibraryService`'s job, Task 10), `trackById`, `findLiveTrackByHash`, `watchTracks({String? search})` (non-deleted, ordered `artist, album, disc_no, track_no, title`; search uses `LIKE` on title/artist/album with escaped wildcards — columns are NOCASE; a full scan of 50k rows is within budget, FTS5 is an M4 option if the scale test says otherwise), `watchAlbums()`, `watchArtists()` (GROUP BY over live tracks), `debugBulkInsertTracks(n)` (`@visibleForTesting`, drift `batch`; row i gets `contentHash = i.toRadixString(16).padLeft(64, '0')`, `id = trackIdForHash(contentHash)`, names as in the 50k test comment).
  - Playlists: `createPlaylist(name)`, `renamePlaylist`, `deletePlaylist` (tombstones items too), `addToPlaylist(playlistId, trackId)` (position = fractional index after last; use a small `lib/core/fractional_index.dart` with `between(a, b)` over base-62 strings + unit tests), `movePlaylistItem`, `removePlaylistItem`, `watchPlaylistTracks` (joins only live items **and** live tracks).
  - Stats: `statsFor`, `setFavorite` (stamps `favoriteHlc`), `savePosition(trackId, ms)` and `markPlayed` (stamp `playbackHlc`; change entity `track_stats`), `incrementPlayCount` (upsert own-device row in `TrackPlayCounts`, change entity `track_play_counts` with id `"$trackId|$deviceId"`), `playCount` (SUM).
  - `static Future<void> seedClock(AppDatabase, HlcClock)` reading `SELECT MAX(hlc) FROM changes`.
  - `toJson` for each row via drift's generated `toJson()`.

- [ ] **Step 4: Add `test/core/fractional_index_test.dart`** (between(null,null), between(a,null) > a, between(a,b) strictly between, 1000 sequential appends stay sorted and length grows slowly) and implement `lib/core/fractional_index.dart`.

- [ ] **Step 5: `DeviceIdentity`** — `loadOrCreate(AppDatabase)` returns a persisted `deviceId` (stored in `device_prefs` key `device_id`) and `deviceName` (Windows: `Platform.localHostname`; iOS: `"iPhone"`, editable later). Test: second call returns same id.

- [ ] **Step 6: Run** all tests — PASS. **Step 7: Commit** `feat(data): library repository with atomic change log`.

---

## Task 8: Tag reader and test fixtures

**Files:** create `tool/gen_fixtures.sh`, `test/fixtures/audio/*`, `lib/library/tag_reader.dart`, `test/library/tag_reader_test.dart`.

- [ ] **Step 1: Fixture generator** (`tool/gen_fixtures.sh`, run once by anyone with ffmpeg, outputs committed — each file < 20 KB):

```bash
#!/usr/bin/env bash
set -euo pipefail
out="test/fixtures/audio"; mkdir -p "$out"
meta=(-metadata title="Tone" -metadata artist="Fixture Artist" -metadata album="Fixture Album" -metadata track=3 -metadata date=2020 -metadata genre=Test)
ffmpeg -y -f lavfi -i "sine=frequency=440:duration=1" -ac 1 -ar 22050 -b:a 32k "${meta[@]}" "$out/tone.mp3"
ffmpeg -y -f lavfi -i "sine=frequency=440:duration=1" -ac 1 -ar 22050 "${meta[@]}" "$out/tone.flac"
ffmpeg -y -f lavfi -i "sine=frequency=440:duration=1" -ac 1 -ar 22050 -c:a aac -b:a 32k "${meta[@]}" "$out/tone.m4a"
ffmpeg -y -f lavfi -i "sine=frequency=440:duration=1" -ac 1 -ar 22050 -b:a 32k "$out/untagged.mp3"
```

If ffmpeg is not installed locally, ask the user to `winget install Gyan.FFmpeg`, or generate fixtures in a one-off CI job and download them.

- [ ] **Step 2: Failing test**

```dart
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/library/tag_reader.dart';

void main() {
  final reader = MetadataTagReader();
  for (final ext in ['mp3', 'flac', 'm4a']) {
    test('reads tags from $ext', () async {
      final t = await reader.read('test/fixtures/audio/tone.$ext');
      expect(t.title, 'Tone');
      expect(t.artist, 'Fixture Artist');
      expect(t.album, 'Fixture Album');
      expect(t.trackNo, 3);
      expect(t.year, 2020);
      expect(t.durationMs, inInclusiveRange(800, 1500)); // encoder padding varies
    });
  }
  test('untagged falls back to filename as title', () async {
    final t = await reader.read('test/fixtures/audio/untagged.mp3');
    expect(t.title, 'untagged');
    expect(t.artist, '');
  });
  test('corrupt file returns fallback, does not throw', () async {
    final dir = await Directory.systemTemp.createTemp('tags');
    final f = File('${dir.path}/broken.mp3')..writeAsBytesSync(List.filled(512, 7));
    final t = await reader.read(f.path);
    expect(t.title, 'broken');
    await dir.delete(recursive: true);
  });
}
```

- [ ] **Step 3: Implement** `TagReader` interface `Future<TrackTags> read(String path)`, `TrackTags` value class, `MetadataTagReader` using `audio_metadata_reader`'s `readMetadata(File(path), getImage: false)`; catch all exceptions → fallback `TrackTags(title: basenameWithoutExtension(path))`.

- [ ] **Step 4: Run** — PASS. **Step 5: Commit** `feat(library): tag reader with fixtures`.

---

## Task 9: Content store

**Files:** create `lib/library/content_store.dart`, `test/library/content_store_test.dart`.

- [ ] **Step 1: Failing tests** — (a) `objectPath('ab12…', 'mp3')` == `<root>/objects/ab/ab12….mp3`; (b) `objectPath` throws `ArgumentError` for non-hex hash or ext containing path separators/`..`; (c) `addCopy(src, hash, ext)` copies to a temp name in the same dir then renames (atomic), returns final path, is idempotent when target exists; (d) `addMove` moves (used later by downloader); (e) `remove(hash, ext)` deletes only within root.

- [ ] **Step 2: Run** — FAIL. **Step 3: Implement** with `package:path` joins and `isHexSha256`; extension whitelist `{mp3, flac, m4a, aac, ogg, opus, wav, aiff, wma, alac}` (lowercased). **Step 4: Run** — PASS. **Step 5: Commit** `feat(library): content-addressed store`.

---

## Task 10: Scanner and importer

**Files:** create `lib/library/scanner.dart`, `lib/library/importer.dart`, `test/library/scanner_test.dart`, `test/library/importer_test.dart`.

- [ ] **Step 1: Scanner failing tests** (temp dir with copies of fixtures + `cover.jpg` + nested folder + `.hidden.mp3`):
  - lists only audio extensions, recursive, skips hidden files/dirs;
  - `changedSince(knownFiles)` emits only files whose `(path, size, mtime)` differ from the `LocalFiles` snapshot passed in;
  - reports `ScanProgress(found, processed)`.

- [ ] **Step 2: Implement `Scanner`** — `Stream<FileCandidate> scan(String root, {required Map<String,(int size,int mtime)> known})` using `Directory.list(recursive: true, followLinks: false)`; catch and log `FileSystemException` per entry (permission denied) and continue.

- [ ] **Step 3: Importer failing tests** (in-memory DB, real `ContentStore` in temp dir, real `MetadataTagReader`; the hasher is **injected** as `Future<String> Function(String path)` — production default `(p) => Isolate.run(() => sha256File(p))`):
  - `importFile(path, mode: copy)` → track created with tags, file at `objectPath`, `LocalFiles` row `source='store'` with path **relative** to libraryRoot (assert `!p.isAbsolute(row.path)`), and `resolvePath(hash)` returns the absolute path under the current root;
  - `mode: reference` → no copy, `LocalFiles.path` = original absolute path, `source='external'`;
  - same content twice (different paths) → one track, `ImportResult.duplicate`, **two** `LocalFiles` rows (second path not re-hashed on rescan);
  - **explicit user import** (`importFile`/`importFiles` from the Import page) of a file matching a **tombstoned** track → same track id revived (live again);
  - **rescan never revives** (ARCH-13): delete a track that lives in a referenced folder → rescan the folder → track still deleted, hasher not called for that path (its `LocalFiles` row is kept with `excluded=true`); the same holds for a store file arriving later for a tombstoned hash;
  - zero-byte / unreadable file, or file deleted between scan and hash (`FileSystemException`) → `ImportResult.failed(reason)`, nothing written;
  - copy succeeded but `createTrack` throws (inject a failing repo) → copied object removed, no `LocalFiles` row;
  - `importFolder(root, mode)` emits progress; with a fake hasher that records in-flight calls (Completer-gated), **max in-flight == 4**; incremental re-run imports 0 new files and calls the hasher 0 times;
  - rescan after a referenced file is deleted → its `LocalFiles` row is marked `missing=true`; rescan when the whole root folder is absent (unplugged drive) → all its rows `missing=true`, no tracks deleted;
  - iOS inbox: `scanInbox()` imports files from `<root>/Inbox` with `addMove` (inbox emptied), never walks `<root>/objects`.

- [ ] **Step 4: Implement `Importer`** depending on `LibraryRepository`, `ContentStore`, `TagReader`, `AppDatabase` (for `LocalFiles`), injected hasher, and `maxConcurrentHashes = 4` (simple semaphore via `package:pool` or a counter + queue). Order per file: hash → dedup check → (copy if mode copy) → tags → `createTrack` → upsert `LocalFiles`. If `createTrack` fails after copy, delete the copied object (unless another track references it). Every import entry point takes `ImportOrigin { userImport, rescan }`: for `rescan`, a hash matching a tombstoned track is recorded as an `excluded` `LocalFiles` row and **not** revived; only `userImport` calls `createTrack` on a tombstoned hash. Rules: `scanInbox()` and Import-page picks are `userImport`; folder rescans (and later M3 watchers) are `rescan`. A `userImport` that revives a track (or imports an excluded path) sets `excluded=false` on **every** `LocalFiles` row with that hash. `resolvePath` ignores `excluded` and `missing` rows. A rescan that skips an excluded/tombstoned file returns `ImportResult.skipped` (not duplicate/failed). An excluded external file that is later edited gets a new hash and is imported as a new track (accepted behaviour). Extra tests: inbox file revives a tombstoned track; delete → user re-import → `resolvePath` returns the file and it is playable.

- [ ] **Step 4b: `LibraryService.deleteTrack(id)`** (in `lib/library/importer.dart` or its own file) — tombstones via the repo, then deletes the store object and its `LocalFiles` rows if no other live track has that hash; for `external` files the file is never deleted from disk and the row is **kept with `excluded=true`** (so the incremental scan skips it). Add `BoolColumn excluded` (default false) to `LocalFiles` in Task 6. Test both branches.

- [ ] **Step 5: Run** — PASS. **Step 6: Commit** `feat(library): incremental scanner and importer`.

---

## Task 11: Play queue (pure model)

**Files:** create `lib/player/play_queue.dart`, `test/player/play_queue_test.dart`.

- [ ] **Step 1: Failing tests** for `PlayQueue` (immutable, operations return new instance):
  - `PlayQueue.from(ids, startIndex)`; `current`, `hasNext`, `hasPrevious`;
  - `next()` / `previous()` with `RepeatMode.off|all|one` (one: `next()` on track end stays; explicit skip still advances — expose `next({bool userInitiated})`);
  - `shuffle(seed)` keeps current track first, deterministic with seed; `unshuffle()` restores original order with current preserved;
  - `playNext(ids)` inserts after current; `append(ids)`; `removeAt(i)` adjusting current index; `move(from, to)`;
  - empty queue: `current == null`, `next()` returns same.

- [ ] **Step 2–4:** implement, run PASS, commit `feat(player): play queue model`.

---

## Task 12: Audio engine + player service + stats

**Files:** create `lib/player/audio_engine.dart`, `lib/player/media_kit_engine.dart`, `lib/player/stats_recorder.dart`, `lib/player/player_service.dart`, `test/player/stats_recorder_test.dart`, `test/player/player_service_test.dart`.

- [ ] **Step 1: `AudioEngine` interface**

```dart
abstract class AudioEngine {
  Stream<Duration> get position;
  Stream<Duration?> get duration;
  Stream<bool> get playing;
  Stream<void> get completed;        // current item finished naturally
  Stream<int> get indexChanged;      // gapless advance inside engine playlist
  Future<void> setPlaylist(List<String> filePaths, {int startIndex = 0, Duration start = Duration.zero});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration d);
  Future<void> jump(int index);
  Future<void> setVolume(double v); // 0..1
  Future<void> setAudioFilter(String? lavfi); // EQ, used in M4
  Future<void> dispose();
}
```

- [ ] **Step 2: `MediaKitEngine`** — wraps `Player`; on create sets `gapless-audio=yes` via `NativePlayer.setProperty`; `setPlaylist` → `player.open(Playlist(paths.map(Media.new).toList(), index: startIndex), play: false)` then seek; `indexChanged` from `player.stream.playlist.map((p) => p.index).distinct()`; `setAudioFilter` → `setProperty('af', lavfi ?? '')`. (Engine choice on iOS follows Task 3's decision; if `just_audio` was chosen, add `JustAudioEngine` with `ConcatenatingAudioSource` and select by `Platform.isIOS`.) `MediaKitEngine` has **no automated test** (libmpv is not on the CI runner); it stays a thin adapter and is covered by the Task 3 spike and the Task 16 manual checklist. All logic lives in `PlayerService`, tested against `FakeAudioEngine`.

- [ ] **Step 3: `StatsRecorder` failing tests** (fake clock, fake repo):
  - play counted once when listened ≥ 50 % of duration **or** ≥ 4 min, whichever first; seeking does not double count;
  - position saved every 10 s while playing and on pause/stop; position reset to 0 when track counted and ended;
  - `lastPlayedAt` set when counted.

- [ ] **Step 4: Implement `StatsRecorder`**, run PASS.

- [ ] **Step 5: `PlayerService` failing tests** with a `FakeAudioEngine` and in-memory repo:
  - `playTracks(trackIds, start)` resolves paths through `LocalFiles` (relative store paths joined with the current libraryRoot) and calls `engine.setPlaylist`; tracks with no `LocalFiles` row, a `missing` row, **or a row whose file no longer exists on disk** are skipped and reported via the `missing` stream (start index adjusted);
  - engine `indexChanged` updates `queue.current` and the `nowPlaying` stream (`Track`);
  - repeat-one: on `completed`, seeks to 0 and plays;
  - shuffle toggle rebuilds the engine playlist preserving current position;
  - resume: on app start, `restore()` reloads the last queue (persisted in `device_prefs` as JSON `{ids, index, positionMs}`) paused.

- [ ] **Step 6: Implement `PlayerService`** (exposes `Stream<PlayerState>` combining queue, nowPlaying, playing, position, duration, repeat, shuffle). Run PASS. **Commit** `feat(player): engine abstraction, player service, stats`.

---

## Task 13: Media session bridges (lock screen / media keys)

**Files:** create `lib/player/media_session/media_session_bridge.dart`, `audio_service_bridge.dart`, `smtc_bridge.dart`; modify `lib/main.dart`, `ios/Runner/Info.plist`.

- [ ] **Step 1: Interface**

```dart
abstract class MediaSessionBridge {
  Future<void> init(PlayerService player); // subscribe to state, route remote commands
  Future<void> dispose();
}
```

- [ ] **Step 2: `AudioServiceBridge` (iOS)** — `AudioService.init(builder: () => _Handler(player), config: AudioServiceConfig(androidNotificationChannelId: 'io.github.snyby.audio'))`; `_Handler extends BaseAudioHandler with SeekHandler` maps `play/pause/skipToNext/skipToPrevious/seek` to `PlayerService`; pushes `mediaItem` (title, artist, album, duration, `artUri` = file URI of extracted cover cached in app support, or null) and `playbackState` (controls, `processingState`, `updatePosition`). Configure `AudioSession` with `AudioSessionConfiguration.music()`; on `becomingNoisyEventStream` → pause; on interruption begin → pause, end with `shouldResume` → play.

- [ ] **Step 3: `SmtcBridge` (Windows)** — `SMTCWindows(config: SMTCConfig(playEnabled: true, pauseEnabled: true, nextEnabled: true, prevEnabled: true, stopEnabled: true, fastForwardEnabled: false, rewindEnabled: false))`; update metadata/timeline/status on state changes; listen `buttonPressStream` → PlayerService. Call `SMTCWindows.initialize()` in `main` when `Platform.isWindows`.

- [ ] **Step 4: `Info.plist`** — add `UIBackgroundModes` → `audio`; `UIFileSharingEnabled` = true; `LSSupportsOpeningDocumentsInPlace` = true; `CFBundleDisplayName` = SnyBy.

- [ ] **Step 5: Unit test** `_Handler` command routing with a fake PlayerService by constructing `_Handler` directly (expose it as `@visibleForTesting SnyByAudioHandler`); never call `AudioService.init` in tests. Manual verification happens in Task 16.

- [ ] **Step 6: Commit** `feat(player): lock screen (iOS) and SMTC media keys (Windows)`.

---

## Task 14: Logging

**Files:** create `lib/core/logging.dart`, `test/core/logging_test.dart`.

- [ ] **Step 1: Failing test** — `AppLog` keeps last 2000 records in memory (ring buffer); writes to `<appSupport>/logs/snyby-YYYY-MM-DD.log`, keeping 7 files; `export()` returns a zip/concatenated text path; a `redact()` filter applied to every record masks values for keys `token`, `secret`, `key`, `password`, `fp`/fingerprint, the query string of URLs and URL userinfo (tests: logging `snyby://pair?t=abc123&f=xyz` stores neither `abc123` nor `xyz`; `https://user:pass@host/x` stores neither `user` nor `pass`). Also on startup log a warning (and show a banner) if the wall clock is >24 h earlier than the max persisted HLC or later than build date + 1 year (ARCH-17). **Step 2–4:** implement with `package:logging` root listener; `FlutterError.onError` and `PlatformDispatcher.instance.onError` forward to it. **Commit** `feat(core): logging with export`.

---

## Task 15: UI

**Files:** create `lib/providers.dart`, `lib/app/router.dart`, `lib/ui/*`; modify `lib/app/app.dart`, `lib/main.dart`; tests `test/ui/tracks_page_test.dart`.

- [ ] **Step 1: Bootstrap (`main.dart`)**: `WidgetsFlutterBinding.ensureInitialized(); MediaKit.ensureInitialized();` resolve `PlatformPaths`, open `AppDatabase.file(<appSupport>/snyby.db)`, `DeviceIdentity.loadOrCreate`, `HlcClock` + `LibraryRepository.seedClock`, build `PlayerService`, init the right `MediaSessionBridge`, then `runApp(ProviderScope(overrides: [...], child: SnyByApp()))`.

- [ ] **Step 2: Providers** — `dbProvider`, `repoProvider`, `importerProvider`, `playerProvider`, `tracksProvider(search)` (StreamProvider over `watchTracks`), `albumsProvider`, `artistsProvider`, `playlistsProvider`, `playerStateProvider`.

- [ ] **Step 3: Router & shell** — `ShellRoute` with: adaptive navigation (NavigationRail when width ≥ 720, NavigationBar otherwise): **Library** (tabs Tracks / Albums / Artists / Playlists), **Import**, **Settings**; persistent `MiniPlayer` bar above nav; `/now-playing` full screen.

- [ ] **Step 4: Tracks page** — search field (debounced 250 ms), `ListView.builder` with `itemExtent: 56` (50k rows must scroll smoothly), tap = play the filtered list from that index; long-press/context menu: Play next, Add to queue, Add to playlist, Favorite, Delete (confirm dialog; deletes from all devices once sync exists — say so in the dialog).

- [ ] **Step 5: Albums / Artists / Playlists pages** — grouped lists; album detail sorted by disc/track; playlist detail with reorder (`ReorderableListView` → `movePlaylistItem`), create/rename/delete playlist.

- [ ] **Step 6: Now playing** — title/artist/album, cover (from embedded art via `audio_metadata_reader` getImage: true, cached), seek slider, play/pause/prev/next, shuffle, repeat, favorite, queue sheet (reorder/remove).

- [ ] **Step 7: Import page** — Windows: "Add folder…" (`FilePicker.platform.getDirectoryPath()`) with choice *Reference in place* (default) / *Copy into library*; list of referenced folders with "Rescan". iOS: "Import files…" (`FilePicker.platform.pickFiles(allowMultiple: true, type: FileType.audio)`) → copy mode always; also "Scan inbox" (`Importer.scanInbox`) to pick up files the user dropped into `Files › SnyBy › Inbox` (created on first launch). Progress bar + summary (imported / duplicates / failed, with failure list).

- [ ] **Step 8: Settings page** — device name, library root path, track count, app version, "View logs", "Export logs" (share sheet on iOS via `share_plus` — add dependency; open folder on Windows), one-time legal notice about downloads (shown here and again in M3).

- [ ] **Step 9: Widget test** `tracks_page_test.dart` — override `tracksProvider` with 3 fake tracks; verify rendering, search filters list, tap calls `PlayerService.playTracks` (mocktail) with correct index. Plus smoke test updated to boot with overridden providers.

- [ ] **Step 10: Run** `flutter analyze && flutter test` — PASS. **Commit** `feat(ui): library, now playing, import, settings`.

---

## Task 16: Windows docs, acceptance, first release

**Files:** create `docs/install-windows.md`, `docs/m1-acceptance.md`, `README.md`.

- [ ] **Step 1: `docs/install-windows.md`** — download zip from Releases, extract, run `snyby.exe`; SmartScreen "More info → Run anyway" (unsigned); where the library lives.

- [ ] **Step 2: `docs/m1-acceptance.md`** — manual checklist, run by the user on PC and iPhone:

| # | Platform | Check |
|---|---|---|
| 1 | Win | Reference a folder of ≥1,000 tracks; import completes with progress; rescan imports 0 new |
| 1b | Win | Largest available library (target 10k–50k tracks): first import finishes without crash, UI stays responsive during import; note duration |
| 2 | Win | Search (case-insensitive) finds by title/artist/album; scrolling the full ≥10k list is smooth |
| 2b | Win | Unplug/rename a referenced folder, rescan: tracks shown as unavailable, nothing deleted; restore and rescan recovers |
| 3 | Win | Album plays gaplessly (test with a live/continuous album) |
| 4 | Win | Media keys + Windows volume flyout show title and control playback |
| 5 | Win | Close and reopen app: last queue restored, paused at saved position |
| 6 | iOS | Import 20 files from Files app; they play offline in airplane mode |
| 6b | iOS | Install a newer IPA over the old one via SideStore: library and playback still work (relative store paths) |
| 7 | iOS | Lock screen controls work; playback continues in background 10 min |
| 8 | iOS | Phone call / Siri interruption pauses and resumes |
| 9 | Both | Create playlist, reorder, delete track (tombstone), favorite |
| 10 | Both | Logs export works |

- [ ] **Step 3: `README.md`** — what SnyBy is, milestones, install links, legal note, build-from-source steps.

- [ ] **Step 4: Release** — `git tag v0.1.0 && git push origin v0.1.0`; verify the `release` workflow publishes `SnyBy-windows.zip` and `SnyBy.ipa`.

- [ ] **Step 5: User runs the acceptance checklist;** file failures as issues and fix before declaring M1 done. **Commit** `docs: install guides and M1 acceptance`.

---

## Self-review notes

- Spec coverage (M1 row of spec §6): repo/CI → T1–2; iOS spike → T3; HLC → T4; schema + change log → T6–7; content store → T9; scan/import (Win folders, iOS picker) → T10, T15; library UI → T15; player gapless/background/lock screen/SMTC/queue → T11–13; logs → T14; acceptance → T16.
- Sync-readiness: every synced write goes through `LibraryRepository._recordChange` in the same transaction as the entity write (T7) so M2 only adds transport + merge.
- Known deferrals: cover-art extraction caching is minimal in M1; EQ/crossfade UI is M4 (engine hooks exist: `setAudioFilter`, `setVolume`).
