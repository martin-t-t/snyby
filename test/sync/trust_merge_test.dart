import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';
import 'package:snyby/sync/peer_server.dart';

final _fpC = 'c' * 64;

class Device {
  Device(this.id) {
    db = AppDatabase.memory();
    clock = HlcClock(id, nowMillis: () => now);
    repo = LibraryRepository(db, clock, deviceId: id, nowMillis: () => now);
    merger = Merger(db, clock, nowMillis: () => now, onRevoked: revoked.add);
  }

  final String id;
  int now = 1000;
  late final AppDatabase db;
  late final HlcClock clock;
  late final LibraryRepository repo;
  late final Merger merger;
  final revoked = <String>[];

  Future<List<ChangeRow>> changes() async => [
        for (final c in await db.select(db.changes).get()
          ..sort((x, y) => x.seq.compareTo(y.seq)))
          ChangeRow.fromChange(c),
      ];

  Future<MergeResult> pull(Device from) async =>
      merger.apply(await from.changes(), fromPeer: from.id);

  Future<bool> trust(String deviceId, {String? fp, String name = 'Dev'}) =>
      repo.trustDevice(
          deviceId: deviceId, certFingerprint: fp ?? 'd' * 64, name: name);
}

void main() {
  late Device a;
  late Device b;

  setUp(() async {
    a = Device('dev-a');
    b = Device('dev-b');
    // A and B are paired with each other.
    await a.trust('dev-b');
    await b.trust('dev-a');
  });
  tearDown(() async {
    await a.db.close();
    await b.db.close();
  });

  test('a device A trusts reaches B and relays from there', () async {
    await a.trust('dev-c', fp: _fpC, name: 'iPhone');
    final r = await b.pull(a);
    // dev-c, plus A's entry for B itself (B only had dev-a).
    expect(r.applied, 2);
    expect(await b.repo.isTrusted('dev-c', _fpC), isTrue);
    final change = (await b.changes()).firstWhere((c) => c.entityId == 'dev-c');
    expect(change.originDevice, 'dev-a');
    expect(change.payload['addedBy'], 'dev-a');
  });

  test('a newer entry with the same certificate wins; a new certificate '
      'never replaces a member silently', () async {
    await b.trust('dev-c', fp: _fpC, name: 'Name on B');
    a.now = 5000;
    await a.trust('dev-c', fp: _fpC, name: 'Name on A');
    await b.pull(a);
    var rows = await b.repo.activeTrustedDevices();
    expect(rows.firstWhere((d) => d.deviceId == 'dev-c').name, 'Name on A');

    // A forged newer entry with another certificate is refused.
    final forged = ChangeRow(
      seq: 99,
      entity: SyncEntity.trustedDevices,
      entityId: 'dev-c',
      hlc: Hlc(9000, 0, 'dev-a').toString(),
      originDevice: 'dev-a',
      payload: {
        'deviceId': 'dev-c',
        'certFingerprint': 'f' * 64,
        'name': 'Impostor',
        'addedBy': 'dev-a',
        'hlc': Hlc(9000, 0, 'dev-a').toString(),
      },
    );
    expect((await b.merger.apply([forged], fromPeer: 'dev-a')).unchanged, 1);
    rows = await b.repo.activeTrustedDevices();
    expect(rows.firstWhere((d) => d.deviceId == 'dev-c').certFingerprint,
        _fpC);
  });

  test('a device unpaired, then paired again in person, is back everywhere',
      () async {
    await b.merger.peers.savePeer(
        deviceId: 'dev-c',
        name: 'iPhone',
        certDer: Uint8List(0),
        certFingerprint: _fpC);
    await a.trust('dev-c', fp: _fpC);
    await b.pull(a);
    a.now = 2000;
    await a.repo.revokeDevice('dev-c');
    await b.pull(a);
    expect(await b.repo.isRevoked('dev-c'), isTrue);
    expect((await b.merger.peers.peer('dev-c'))!.pausedReason,
        PauseReason.revoked);

    // Paired again on A: trusted again there at once...
    a.now = 3000;
    expect(await a.trust('dev-c', fp: _fpC), isTrue);
    expect(await a.repo.isRevoked('dev-c'), isFalse);
    expect(await a.repo.isTrusted('dev-c', _fpC), isTrue);
    // ...and on B once it syncs, which resumes sync with it.
    b.revoked.clear();
    await b.pull(a);
    expect(await b.repo.isTrusted('dev-c', _fpC), isTrue);
    expect((await b.merger.peers.peer('dev-c'))!.pausedReason, isNull);
    expect(b.revoked, ['dev-c'], reason: 'the server reloads its trust');

    // Unpaired again later: revoked again everywhere.
    a.now = 4000;
    expect(await a.repo.revokeDevice('dev-c'), isTrue);
    await b.pull(a);
    expect(await b.repo.isRevoked('dev-c'), isTrue);
  });

  test('trusting again comes after a revocation stamped by a clock '
      'running ahead', () async {
    // B's clock was 2 h ahead when it revoked dev-c; A's is right.
    await a.trust('dev-c', fp: _fpC);
    await b.pull(a);
    b.now = 1000 + 2 * 3600 * 1000;
    await b.repo.revokeDevice('dev-c');
    b.now = 1000;
    // A has not received anything from B since: only the revoked row.
    final revoked = (await b.changes())
        .where((r) => r.entity == SyncEntity.revokedDevices)
        .toList();
    await a.db.into(a.db.revokedDevices).insertOnConflictUpdate(
        RevokedDevice.fromJson(revoked.single.payload));
    expect(await a.repo.isRevoked('dev-c'), isTrue);
    // Paired again in person on A: its new trusted row must win.
    expect(await a.trust('dev-c', fp: _fpC), isTrue);
    expect(await a.repo.isRevoked('dev-c'), isFalse);
    expect(await a.repo.isTrusted('dev-c', _fpC), isTrue);
  });

  test('a revoked device cannot trust itself back', () async {
    await a.trust('dev-c', fp: _fpC);
    await b.pull(a);
    a.now = 2000;
    await a.repo.revokeDevice('dev-c');
    await b.pull(a);
    final self = ChangeRow(
      seq: 50,
      entity: SyncEntity.trustedDevices,
      entityId: 'dev-c',
      hlc: Hlc(8000, 0, 'dev-c').toString(),
      originDevice: 'dev-c',
      payload: {
        'deviceId': 'dev-c',
        'certFingerprint': _fpC,
        'name': 'iPhone',
        'addedBy': 'dev-c',
        'hlc': Hlc(8000, 0, 'dev-c').toString(),
      },
    );
    expect((await b.merger.apply([self], fromPeer: 'dev-a')).skipped, 1);
    expect(await b.repo.isRevoked('dev-c'), isTrue);
  });

  test('revoked beats trusted, and a merge never removes an entry', () async {
    await a.trust('dev-c', fp: _fpC);
    await b.pull(a);
    a.now = 2000;
    await a.repo.revokeDevice('dev-c');
    await b.pull(a);
    expect(await b.repo.isRevoked('dev-c'), isTrue);
    expect(await b.repo.isTrusted('dev-c', _fpC), isFalse);
    // The trusted entry itself is still there.
    final trusted = await b.db.select(b.db.trustedDevices).get();
    expect(trusted.map((t) => t.deviceId), contains('dev-c'));
  });

  test('a revocation made by a revoked device is ignored', () async {
    await b.repo.revokeDevice('dev-r');
    final forged = ChangeRow(
      seq: 1,
      entity: SyncEntity.revokedDevices,
      entityId: 'dev-a',
      hlc: Hlc(1500, 0, 'dev-r').toString(),
      originDevice: 'dev-r',
      payload: {
        'deviceId': 'dev-a',
        'revokedBy': 'dev-r',
        'hlc': Hlc(1500, 0, 'dev-r').toString(),
      },
    );
    final r = await b.merger.apply([forged], fromPeer: 'dev-a');
    expect(r.skipped, 1);
    expect(await b.repo.isRevoked('dev-a'), isFalse);
  });

  test('a revocation credited to a device outside the group is ignored',
      () async {
    final forged = ChangeRow(
      seq: 1,
      entity: SyncEntity.revokedDevices,
      entityId: 'dev-x',
      hlc: Hlc(1500, 0, 'dev-a').toString(),
      originDevice: 'dev-a',
      payload: {
        'deviceId': 'dev-x',
        'revokedBy': 'dev-unknown',
        'hlc': Hlc(1500, 0, 'dev-a').toString(),
      },
    );
    final r = await b.merger.apply([forged], fromPeer: 'dev-a');
    expect(r.skipped, 1);
    expect(await b.repo.isRevoked('dev-x'), isFalse);

    // Relayed from a group member it is accepted.
    await a.trust('dev-c', fp: _fpC);
    await b.pull(a);
    final relayed = ChangeRow(
      seq: 2,
      entity: SyncEntity.revokedDevices,
      entityId: 'dev-x',
      hlc: Hlc(1600, 0, 'dev-c').toString(),
      originDevice: 'dev-c',
      payload: {
        'deviceId': 'dev-x',
        'revokedBy': 'dev-c',
        'hlc': Hlc(1600, 0, 'dev-c').toString(),
      },
    );
    expect((await b.merger.apply([relayed], fromPeer: 'dev-a')).applied, 1);
    expect(await b.repo.isRevoked('dev-x'), isTrue);
  });

  test('entries are accepted only from a currently trusted peer', () async {
    final stranger = Device('dev-z');
    addTearDown(stranger.db.close);
    await stranger.trust('dev-evil', fp: 'e' * 64);
    await stranger.repo.revokeDevice('dev-a');
    final r = await b.pull(stranger);
    expect(r.applied, 0);
    expect(r.skipped, 2);
    expect(await b.repo.isRevoked('dev-a'), isFalse);

    // A peer that has since been revoked is refused the same way.
    await b.repo.revokeDevice('dev-a');
    await a.trust('dev-c', fp: _fpC);
    final r2 = await b.pull(a);
    expect(r2.applied, 0);
    expect(await b.repo.isTrusted('dev-c', _fpC), isFalse);
  });

  test('revoking a paired peer marks it and tells the server', () async {
    await b.merger.peers.savePeer(
        deviceId: 'dev-c',
        name: 'iPhone',
        certDer: Uint8List(0),
        certFingerprint: _fpC);
    await a.repo.revokeDevice('dev-c');
    await b.pull(a);
    expect(b.revoked, ['dev-c']);
    final peer = (await b.merger.peers.peer('dev-c'))!;
    expect(peer.pausedReason, PauseReason.revoked);

    // Nothing more is merged from it, and a second copy fires nothing.
    expect((await b.merger.apply([], fromPeer: 'dev-c')).paused, isTrue);
    await b.pull(a);
    expect(b.revoked, ['dev-c']);
  });

  test('a device trusted again with a new certificate stays paused here '
      'until paired again in person', () async {
    // B paired dev-c itself and pins its certificate.
    await b.merger.peers.savePeer(
        deviceId: 'dev-c',
        name: 'iPhone',
        certDer: Uint8List(0),
        certFingerprint: _fpC);
    await a.trust('dev-c', fp: _fpC);
    await b.pull(a);
    expect((await authorizedPeers(b.db)).map((p) => p.deviceId),
        contains('dev-c'));

    // dev-c is stolen and unpaired, then paired again on A with a new
    // certificate.
    a.now = 2000;
    await a.repo.revokeDevice('dev-c');
    await b.pull(a);
    a.now = 3000;
    final fpNew = 'e' * 64;
    expect(await a.trust('dev-c', fp: fpNew), isTrue);
    await b.pull(a);

    // B trusts the new certificate, but its pairing still pins the stolen
    // one: sync stays paused, the server and the client refuse it.
    expect(await b.repo.isTrusted('dev-c', fpNew), isTrue);
    final peer = (await b.merger.peers.peer('dev-c'))!;
    expect(peer.certFingerprint, _fpC);
    expect(peer.pausedReason, PauseReason.revoked);
    expect((await authorizedPeers(b.db)).map((p) => p.deviceId),
        isNot(contains('dev-c')));

    // Paired again in person on B: the new certificate is pinned.
    await b.merger.peers.savePeer(
        deviceId: 'dev-c',
        name: 'iPhone',
        certDer: Uint8List(0),
        certFingerprint: fpNew);
    await b.merger.peers.resume('dev-c');
    final back = (await authorizedPeers(b.db)).single;
    expect(back.deviceId, 'dev-c');
    expect(back.certFingerprint, fpNew);
  });

  test('a pinned certificate other than the trusted one is never '
      'authorised', () async {
    await b.merger.peers.savePeer(
        deviceId: 'dev-c',
        name: 'iPhone',
        certDer: Uint8List(0),
        certFingerprint: _fpC);
    // A pairing from before the trust sets (no trusted row) still counts.
    expect((await authorizedPeers(b.db)).single.deviceId, 'dev-c');
    await b.trust('dev-c', fp: 'e' * 64);
    expect(await authorizedPeers(b.db), isEmpty);
  });
}
