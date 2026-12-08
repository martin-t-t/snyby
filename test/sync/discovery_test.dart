import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/discovery.dart';

import 'fake_discovery.dart';

void main() {
  group('sightingFromService', () {
    PeerSighting? from({
      Map<String, String>? attrs,
      List<String> addresses = const ['192.168.1.20'],
      int port = 4443,
    }) =>
        sightingFromService(
            name: 'SnyBy 1234abcd',
            port: port,
            attributes: attrs ?? {'id': 'dev-b', 'name': 'Office PC', 'v': '1'},
            hostAddresses: addresses,
            selfId: 'dev-a');

    test('reads id, name, address and port', () {
      expect(
          from(),
          const PeerSighting(
              deviceId: 'dev-b',
              name: 'Office PC',
              host: '192.168.1.20',
              port: 4443));
      expect(from()!.name, 'Office PC');
    });

    test('prefers IPv4 and strips IPv6 scope ids', () {
      expect(from(addresses: ['fe80::1', '192.168.1.20'])!.host, '192.168.1.20');
      expect(from(addresses: ['fe80::1%en0'])!.host, 'fe80::1');
    });

    test('ignores itself, other versions, and unusable services', () {
      expect(from(attrs: {'id': 'dev-a', 'v': '1'}), isNull);
      expect(from(attrs: {'id': 'dev-b', 'v': '2'}), isNull);
      expect(from(attrs: {'v': '1'}), isNull);
      expect(from(addresses: []), isNull);
      expect(from(addresses: ['not-an-ip']), isNull);
      expect(from(port: 0), isNull);
    });

    test('falls back to the service name without a name attribute', () {
      expect(from(attrs: {'id': 'dev-b', 'v': '1'})!.name, 'SnyBy 1234abcd');
    });
  });

  group('ManualPeers', () {
    late AppDatabase db;
    late ManualPeers manual;

    setUp(() {
      db = AppDatabase.memory();
      manual = ManualPeers(LibraryRepository(db, HlcClock('dev-a'),
          deviceId: 'dev-a'));
    });
    tearDown(() => db.close());

    test('normalizes IPv4 and IPv6 addresses with a port', () {
      expect(ManualPeers.normalize(' 192.168.1.20:4443 '), '192.168.1.20:4443');
      expect(ManualPeers.normalize('[fe80::1]:4443'), '[fe80::1]:4443');
      for (final bad in [
        '192.168.1.20',
        'office-pc.lan:4443',
        '192.168.1.20:0',
        '192.168.1.20:70000',
        '',
      ]) {
        expect(ManualPeers.normalize(bad), isNull, reason: bad);
      }
    });

    test('split gives back host and port', () {
      expect(ManualPeers.split('192.168.1.20:4443'), ('192.168.1.20', 4443));
      expect(ManualPeers.split('[fe80::1]:4443'), ('fe80::1', 4443));
    });

    test('add, list and remove persist in device prefs', () async {
      expect(await manual.add('10.0.0.5:4443'), '10.0.0.5:4443');
      expect(await manual.add('10.0.0.5:4443'), '10.0.0.5:4443'); // no dup
      expect(await manual.add('nope'), isNull);
      await manual.add('[fe80::2]:5000');
      expect(await manual.list(), ['10.0.0.5:4443', '[fe80::2]:5000']);
      await manual.remove('10.0.0.5:4443');
      expect(await manual.list(), ['[fe80::2]:5000']);
      // Local only: nothing for peers to pull.
      expect(await db.select(db.changes).get(), isEmpty);
    });
  });

  test('the fake discovery is a Discovery', () async {
    final Discovery d = FakeDiscovery();
    final seen = <PeerSighting>[];
    final sub = d.sightings.listen(seen.add);
    await d.start();
    await d.advertise(4443);
    (d as FakeDiscovery).see(const PeerSighting(
        deviceId: 'dev-b', name: 'PC', host: '10.0.0.5', port: 4443));
    await Future<void>.delayed(Duration.zero);
    expect(seen.single.deviceId, 'dev-b');
    expect(d.advertisedPorts, [4443]);
    await sub.cancel();
  });
}
