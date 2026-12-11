import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';

void main() {
  late AppDatabase db;
  late LibraryRepository repo;

  setUp(() {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('dev-a', nowMillis: () => 1000),
        deviceId: 'dev-a');
  });
  tearDown(() => db.close());

  Future<bool> trustB() =>
      repo.trustDevice(deviceId: 'dev-b', certFingerprint: 'fp-b', name: 'PC');

  test('trusting a device writes the row and one change', () async {
    expect(await trustB(), isTrue);
    final row = (await db.select(db.trustedDevices).get()).single;
    expect(row.addedBy, 'dev-a');
    expect(row.certFingerprint, 'fp-b');
    final change = (await db.select(db.changes).get()).single;
    expect(change.entity, 'trusted_devices');
    expect(change.entityId, 'dev-b');
    expect(change.hlc, row.hlc);
    expect(change.originDevice, 'dev-a');
    expect(await repo.isTrusted('dev-b', 'fp-b'), isTrue);
    expect(await repo.isTrusted('dev-b', 'other-fp'), isFalse);
  });

  test('the trusted set is add-only: a second trust changes nothing',
      () async {
    await trustB();
    final before = (await db.select(db.trustedDevices).get()).single;
    expect(
        await repo.trustDevice(
            deviceId: 'dev-b', certFingerprint: 'fp-new', name: 'Renamed'),
        isFalse);
    expect((await db.select(db.trustedDevices).get()).single, before);
    expect(await db.select(db.changes).get(), hasLength(1));
  });

  test('revocation wins over the older trust; pairing again wins over it',
      () async {
    await trustB();
    expect(await repo.revokeDevice('dev-b'), isTrue);
    expect(await repo.revokeDevice('dev-b'), isFalse);
    expect(await repo.isRevoked('dev-b'), isTrue);
    expect(await repo.isTrusted('dev-b', 'fp-b'), isFalse);
    expect(await repo.activeTrustedDevices(), isEmpty);
    // Paired again: a newer trusted entry, active again.
    expect(await trustB(), isTrue);
    expect(await repo.isRevoked('dev-b'), isFalse);
    expect(await repo.isTrusted('dev-b', 'fp-b'), isTrue);
    expect(await repo.activeTrustedDevices(), hasLength(1));
    final changes = await db.select(db.changes).get();
    expect(changes.map((c) => c.entity),
        unorderedEquals(['trusted_devices', 'revoked_devices']));
  });

  test('activeTrustedDevices lists trusted, non-revoked devices', () async {
    await trustB();
    await repo.trustDevice(
        deviceId: 'dev-c', certFingerprint: 'fp-c', name: 'iPhone');
    await repo.revokeDevice('dev-c');
    final active = await repo.activeTrustedDevices();
    expect(active.map((d) => d.deviceId), ['dev-b']);
  });
}
