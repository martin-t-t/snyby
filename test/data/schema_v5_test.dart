import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/data/repo/peer_repository.dart';

import 'old_schema.dart';

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('snyby_v5_'));
  tearDown(() => tmp.delete(recursive: true));

  test('upgrading an M3 (v4) database adds the play history and pulls '
      'everything again from peers', () async {
    final file = File('${tmp.path}/library.db');
    var db = AppDatabase.file(file);
    final repo = LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a');
    final track = await repo.createTrack(NewTrack(
        contentHash: 'a' * 64, title: 'Song', fileExt: 'mp3', fileSize: 10));
    await repo.incrementPlayCount(track.id);
    final peers = PeerRepository(db);
    await peers.savePeer(
        deviceId: 'dev-b',
        name: 'Phone',
        certDer: Uint8List.fromList([1]),
        certFingerprint: 'b' * 64);
    await peers.setLastSyncedSeq('dev-b', 42);
    await downgradeToV4(db);
    await db.close();

    db = AppDatabase.file(file);
    try {
      expect(await db.select(db.plays).get(), isEmpty);
      expect((await db.select(db.tracks).getSingle()).id, track.id);
      expect(
          (await LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a')
              .playCount(track.id)),
          1);
      expect((await PeerRepository(db).peer('dev-b'))!.lastSyncedSeqFromThem,
          0);
      final v = await db.customSelect('PRAGMA user_version').getSingle();
      expect(v.data.values.single, db.schemaVersion);
      final idx = await db
          .customSelect("SELECT name FROM sqlite_master WHERE type='index' "
              "AND tbl_name='plays'")
          .get();
      expect(idx.map((r) => r.read<String>('name')),
          containsAll(['idx_plays_at', 'idx_plays_track']));
    } finally {
      await db.close();
    }
  });

  test('upgrading a 0.5 (v5) database keeps playlists, without colours',
      () async {
    final file = File('${tmp.path}/library.db');
    var db = AppDatabase.file(file);
    final pl = await LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a')
        .createPlaylist('Mix');
    await downgradeToV5(db);
    await db.close();

    db = AppDatabase.file(file);
    try {
      final row = await db.select(db.playlists).getSingle();
      expect(row.id, pl.id);
      expect(row.coverStyle, isNull);
      expect(row.coverHlc, isNull);
      await LibraryRepository(db, HlcClock('dev-a'), deviceId: 'dev-a')
          .setPlaylistCover(pl.id, 3);
      expect((await db.select(db.playlists).getSingle()).coverStyle, 3);
    } finally {
      await db.close();
    }
  });
}
