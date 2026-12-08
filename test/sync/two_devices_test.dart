import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/core/hashing.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/library/content_store.dart';
import 'package:snyby/library/importer.dart';
import 'package:snyby/library/tag_reader.dart';
import 'package:snyby/sync/credentials.dart';
import 'package:snyby/sync/file_sync.dart';
import 'package:snyby/sync/merger.dart';
import 'package:snyby/sync/peer_client.dart';
import 'package:snyby/sync/peer_server.dart';

const _fixture = 'test/fixtures/audio/tone.mp3';

/// One device: database, library, credentials and the sync pieces, wired
/// the way SyncService (Task 12) will wire them.
class Device {
  Device(this.id, String root, this.creds) {
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: () => now);
    repo = LibraryRepository(db, clock, deviceId: id, nowMillis: () => now);
    store = ContentStore(p.join(root, id));
    importer =
        Importer(db: db, repo: repo, store: store, tags: MetadataTagReader());
    library = LibraryService(db: db, repo: repo, store: store);
    merger = Merger(db, clock, nowMillis: () => now);
    files = FileSync(db: db, store: store);
    server = PeerServer(
        db: db,
        credentials: creds,
        resolvePath: library.resolvePath,
        address: InternetAddress.loopbackIPv4);
  }

  final String id;
  final DeviceCredentials creds;
  int now = 1000;
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final ContentStore store;
  late final Importer importer;
  late final LibraryService library;
  late final Merger merger;
  late final FileSync files;
  late final PeerServer server;

  Future<void> pairWith(Device other) async {
    await merger.peers.savePeer(
        deviceId: other.id,
        name: other.id,
        certDer: other.creds.certDer,
        certFingerprint: other.creds.fingerprint);
    await repo.trustDevice(
        deviceId: other.id,
        certFingerprint: other.creds.fingerprint,
        name: other.id);
    await server.reloadTrust();
  }

  /// Pulls metadata page by page, then files, from [other].
  Future<void> syncFrom(Device other) async {
    final client = PeerClient(
        credentials: creds,
        host: '127.0.0.1',
        port: other.server.port!,
        peerFingerprint: other.creds.fingerprint);
    try {
      while (true) {
        final after =
            (await merger.peers.peer(other.id))!.lastSyncedSeqFromThem;
        final page = await client.fetchChanges(after, nowMillis: now);
        final r = await merger.apply(page.changes, fromPeer: other.id);
        if (r.paused) return;
        await merger.peers.setLastSyncedSeq(other.id, page.nextAfter);
        if (!page.more) break;
      }
      await files.download(client.downloadFile);
      await files.removeDeleted();
    } finally {
      client.close();
    }
  }

  Future<void> dispose() async {
    await server.stop();
    await db.close();
  }
}

void main() {
  late DeviceCredentials credsA;
  late DeviceCredentials credsB;
  setUpAll(() {
    credsA = DeviceCredentials.generate('dev-a');
    credsB = DeviceCredentials.generate('dev-b');
  });

  late Directory tmp;
  late Device a;
  late Device b;
  late String hash;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('snyby_2dev_');
    a = Device('dev-a', tmp.path, credsA);
    b = Device('dev-b', tmp.path, credsB);
    await a.pairWith(b);
    await b.pairWith(a);
    hash = await sha256File(_fixture);
  });
  tearDown(() async {
    await a.dispose();
    await b.dispose();
    await tmp.delete(recursive: true);
  });

  Future<Track> importOnA() async {
    final src = p.join(tmp.path, 'song.mp3');
    await File(_fixture).copy(src);
    final r = await a.importer.importFile(src);
    return (await a.repo.trackById(r.trackId!))!;
  }

  test('a track imported on A arrives on B with its file', () async {
    final t = await importOnA();
    await b.syncFrom(a);
    final onB = (await b.repo.trackById(t.id))!;
    expect(onB.deleted, isFalse);
    expect(onB.title, t.title);
    final path = await b.library.resolvePath(hash);
    expect(path, isNotNull);
    expect(p.isWithin(b.store.root, path!), isTrue);
    expect(await File(path).readAsBytes(), await File(_fixture).readAsBytes());
  });

  test('a device says whether it has a file', () async {
    await importOnA();
    final client = PeerClient(
        credentials: b.creds,
        host: '127.0.0.1',
        port: a.server.port!,
        peerFingerprint: a.creds.fingerprint);
    try {
      expect(await client.hasFile(hash), isTrue);
      expect(await client.hasFile('f' * 64), isFalse);
    } finally {
      client.close();
    }
  });

  test('an interrupted download resumes with a Range request', () async {
    await importOnA();
    final bytes = await File(_fixture).readAsBytes();
    await Directory(b.files.partialDir).create(recursive: true);
    await File(p.join(b.files.partialDir, '$hash.part'))
        .writeAsBytes(bytes.sublist(0, bytes.length ~/ 3));
    await b.syncFrom(a);
    final path = (await b.library.resolvePath(hash))!;
    expect(await File(path).readAsBytes(), bytes);
  });

  test('a playlist renamed on B is renamed on A', () async {
    final pl = await a.repo.createPlaylist('Mix');
    await b.syncFrom(a);
    b.now = 3000;
    await b.repo.renamePlaylist(pl.id, 'Road trip');
    await a.syncFrom(b);
    final onA = await a.db.select(a.db.playlists).getSingle();
    expect(onA.name, 'Road trip');
  });

  test('a track deleted on A is deleted on B, store file included', () async {
    final t = await importOnA();
    await b.syncFrom(a);
    final path = (await b.library.resolvePath(hash))!;
    a.now = 2000;
    await a.library.deleteTrack(t.id);
    await b.syncFrom(a);
    expect((await b.repo.trackById(t.id))!.deleted, isTrue);
    expect(await File(path).exists(), isFalse);
    expect(await b.library.resolvePath(hash), isNull);
  });

  test('the same track edited on both: the newer edit wins on both',
      () async {
    final t = await importOnA();
    await b.syncFrom(a);
    a.now = 2000;
    await a.repo.updateTrackTags(t.id, title: 'Edited on A');
    b.now = 3000;
    await b.repo.updateTrackTags(t.id, title: 'Edited on B');
    await b.syncFrom(a);
    await a.syncFrom(b);
    expect((await a.repo.trackById(t.id))!.title, 'Edited on B');
    expect((await b.repo.trackById(t.id))!.title, 'Edited on B');
  });

  test('nothing new: a second sync changes nothing', () async {
    await importOnA();
    await b.syncFrom(a);
    final before = await b.db.select(b.db.changes).get();
    await b.syncFrom(a);
    await a.syncFrom(b);
    expect(await b.db.select(b.db.changes).get(), before);
  });
}
