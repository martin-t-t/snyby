import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/sync/sync_service.dart';

void main() {
  test('a PC with WSL, Hyper-V and a VPN: its Ethernet comes first', () {
    final ranked = SyncService.rankLanAddresses(const [
      ('vEthernet (WSL)', '172.22.176.1'),
      ('Ethernet 2', '169.254.6.21'),
      ('vEthernet (Default Switch)', '172.25.192.1'),
      ('Ethernet', '192.168.1.95'),
      ('Wintun', '10.0.7.228'),
    ]);
    expect(ranked.first, '192.168.1.95');
    // Self-assigned addresses are left out; the virtual ones come last.
    expect(ranked, ['192.168.1.95', '10.0.7.228', '172.22.176.1', '172.25.192.1']);
  });

  test('an iPhone with a VPN on: its Wi-Fi comes first', () {
    expect(
        SyncService.rankLanAddresses(const [
          ('utun4', '10.7.0.10'),
          ('en0', '10.0.0.12'),
        ]),
        ['10.0.0.12', '10.7.0.10']);
  });

  test('nothing but self-assigned addresses: none', () {
    expect(SyncService.rankLanAddresses(const [('Ethernet', '169.254.1.2')]),
        isEmpty);
  });
}
