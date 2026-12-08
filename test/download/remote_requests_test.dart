import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/db/tables.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/download/download_queue.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';

import 'fake_queue_parts.dart';

/// A device in the M2 sync harness, optionally able to download.
class Device {
  Device(this.id, Directory tmp, {bool downloads = false}) {
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: () => now.millisecondsSinceEpoch);
    repo = LibraryRepository(db, clock,
        deviceId: id, nowMillis: () => now.millisecondsSinceEpoch);
    merger = Merger(db, clock);
    if (downloads) {
      dl = FakeDownloader();
      imp = FakeImporter(repo);
      queue = DownloadQueue(
        repo: repo,
        downloader: dl!,
        importer: imp!,
        jobsRoot: Directory(p.join(tmp.path, id)),
        startGap: Duration.zero,
        now: () => now,
      );
    }
  }

  static DateTime now = DateTime.utc(2026, 12, 8, 12);

  final String id;
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final Merger merger;
  FakeDownloader? dl;
  FakeImporter? imp;
  DownloadQueue? queue;
  final _seen = <String, int>{};

  Future<void> pull(Device from) async {
    final changes = (await from.db.select(from.db.changes).get())
      ..sort((a, b) => a.seq.compareTo(b.seq));
    final rows = [
      for (final c in changes)
        if (c.seq > (_seen[from.id] ?? 0)) ChangeRow.fromChange(c),
    ];
    if (rows.isEmpty) return;
    _seen[from.id] = rows.last.seq;
    final page = ChangeCodec.decodePage(
        ChangeCodec.encodePage(rows, nextAfter: 0, more: false),
        nowMillis: now.millisecondsSinceEpoch);
    expect(page.rejected, isEmpty);
    await merger.apply(page.changes, fromPeer: from.id);
  }

  Future<void> close() async {
    await queue?.dispose();
    await db.close();
  }
}

Future<void> until(FutureOr<bool> Function() ok) async {
  for (var i = 0; i < 300; i++) {
    if (await ok()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition never met');
}

void main() {
  late Directory tmp;
  late Device phone;
  late Device pc;
  late Device pc2;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_remote_');
    phone = Device('phone', tmp);
    pc = Device('pc', tmp, downloads: true);
    pc2 = Device('pc2', tmp, downloads: true);
  });
  tearDown(() async {
    await phone.close();
    await pc.close();
    await pc2.close();
    await tmp.delete(recursive: true);
  });

  const song = NewWanted(sourceKey: 'ytm:abcdefghijk', title: 'Get Lucky');

  test('a song added on the phone is downloaded by the PC and comes back',
      () async {
    final pl = await phone.repo.createPlaylist('Mix');
    final w = await phone.repo.addWanted(song);
    await phone.repo.addWantedToPlaylist(pl.id, w.id);
    final rows = await phone.repo.watchPlaylistRows(pl.id).first;
    expect(rows.single.pending, isTrue); // "Waiting for a device"

    await pc.queue!.start();
    await pc.pull(phone);
    await until(() async =>
        (await pc.repo.wantedById(w.id))!.state == WantedState.resolved);

    await phone.pull(pc);
    final tracks = await phone.repo.watchPlaylistTracks(pl.id).first;
    expect(tracks.single.track.title, 'Get Lucky');
    final item = tracks.single.item;
    expect(item.wantedId, isNull);
    expect((await phone.repo.wantedById(w.id))!.state, WantedState.resolved);
  });

  test('two PCs claiming the same song download it once', () async {
    final w = await phone.repo.addWanted(song);
    pc.dl!.autoOpen = false;
    pc2.dl!.autoOpen = false;
    await pc.pull(phone);
    await pc2.pull(phone);
    await pc.queue!.start();
    await pc2.queue!.start();
    await until(() =>
        pc.dl!.started.isNotEmpty && pc2.dl!.started.isNotEmpty);

    // Their claims meet through sync: the newer one wins on both.
    await pc.pull(pc2);
    await pc2.pull(pc);
    final a = (await pc.repo.wantedById(w.id))!.claimedBy;
    final b = (await pc2.repo.wantedById(w.id))!.claimedBy;
    expect(a, b);
    final winner = a == 'pc' ? pc : pc2;
    final loser = a == 'pc' ? pc2 : pc;

    loser.dl!.open('Get Lucky');
    winner.dl!.open('Get Lucky');
    await until(() async =>
        (await winner.repo.wantedById(w.id))!.state == WantedState.resolved);
    await until(() => loser.queue!.state.active.isEmpty);
    expect(winner.imp!.imported, hasLength(1));
    expect(loser.imp!.imported, isEmpty);

    await loser.pull(winner);
    expect((await loser.repo.wantedById(w.id))!.state, WantedState.resolved);
  });

  test('a claim held by a removed device is taken over', () async {
    final w = await phone.repo.addWanted(song);
    await phone.repo.setWantedState(w.id, WantedState.downloading,
        claimedBy: 'old-pc');
    await pc.pull(phone);
    await pc.queue!.start();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(pc.dl!.started, isEmpty);

    await pc.repo.revokeDevice('old-pc');
    await pc.queue!.pump();
    await until(() async =>
        (await pc.repo.wantedById(w.id))!.state == WantedState.resolved);
  });

  test('"download songs added on other devices" off: only its own',
      () async {
    final q = DownloadQueue(
      repo: pc.repo,
      downloader: pc.dl!,
      importer: pc.imp!,
      jobsRoot: Directory(p.join(tmp.path, 'own')),
      startGap: Duration.zero,
      downloadForOthers: () async => false,
      now: () => Device.now,
    );
    final theirs = await phone.repo.addWanted(song);
    await pc.pull(phone);
    final mine = await pc.repo.addWanted(
        const NewWanted(sourceKey: 'ytm:zyxwvutsrqp', title: 'Mine'));
    await q.start();
    await until(() async =>
        (await pc.repo.wantedById(mine.id))!.state == WantedState.resolved);
    expect((await pc.repo.wantedById(theirs.id))!.state, WantedState.wanted);
    expect(pc.dl!.started, ['Mine']);
    await q.dispose();
  });
}
