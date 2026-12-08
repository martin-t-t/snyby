import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:logging/logging.dart';

import '../data/repo/library_repository.dart';

final _log = Logger('sync.discovery');

/// mDNS service type (spec §4.4). Must match `NSBonjourServices` on iOS.
const kServiceType = '_snyby._tcp';

/// Protocol version advertised in TXT `v`; bumped on breaking wire changes.
const kProtocolVersion = '1';

/// Another SnyBy device seen on the network.
class PeerSighting {
  const PeerSighting({
    required this.deviceId,
    required this.name,
    required this.host,
    required this.port,
  });

  final String deviceId;
  final String name;
  final String host;
  final int port;

  @override
  bool operator ==(Object other) =>
      other is PeerSighting &&
      other.deviceId == deviceId &&
      other.host == host &&
      other.port == port;

  @override
  int get hashCode => Object.hash(deviceId, host, port);

  @override
  String toString() => 'PeerSighting($deviceId at $host:$port)';
}

/// Finds paired devices on the local network and lets them find this one.
/// Tests use a fake; the app uses [BonsoirPeerDiscovery].
abstract class Discovery {
  /// Starts (or updates) advertising this device's sync server on [port].
  Future<void> advertise(int port);

  /// Devices seen since [start]; a device that moves is reported again.
  Stream<PeerSighting> get sightings;

  /// Devices that went away.
  Stream<String> get lost;

  Future<void> start();
  Future<void> stop();
}

/// The sighting a resolved mDNS service stands for, or null when it is this
/// device, another protocol version, or has no usable address. Prefers an
/// IPv4 address, then IPv6.
PeerSighting? sightingFromService({
  required String name,
  required int port,
  required Map<String, String> attributes,
  required List<String> hostAddresses,
  required String selfId,
}) {
  final id = attributes['id'];
  if (id == null || id.isEmpty || id == selfId) return null;
  if (attributes['v'] != kProtocolVersion) return null;
  if (port <= 0 || port > 65535) return null;
  final addresses = [
    for (final a in hostAddresses) ?InternetAddress.tryParse(a.split('%').first),
  ];
  final pick = addresses
          .where((a) => a.type == InternetAddressType.IPv4)
          .firstOrNull ??
      addresses.firstOrNull;
  if (pick == null) return null;
  return PeerSighting(
      deviceId: id,
      name: attributes['name'] ?? name,
      host: pick.address,
      port: port);
}

/// Bonjour (iOS) / DNS-SD (Windows) through the bonsoir plugin.
class BonsoirPeerDiscovery implements Discovery {
  BonsoirPeerDiscovery({required this.deviceId, required this.deviceName});

  final String deviceId;
  final String deviceName;

  BonsoirBroadcast? _broadcast;
  int? _advertisedPort;
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _events;
  final _sightings = StreamController<PeerSighting>.broadcast();
  final _lost = StreamController<String>.broadcast();

  @override
  Stream<PeerSighting> get sightings => _sightings.stream;

  @override
  Stream<String> get lost => _lost.stream;

  @override
  Future<void> advertise(int port) async {
    if (_advertisedPort == port && _broadcast != null) return;
    await _broadcast?.stop();
    _broadcast = null;
    _advertisedPort = port;
    final b = BonsoirBroadcast(
      service: BonsoirService(
        // Instance names must be unique on the network; the id keeps them so.
        name: 'SnyBy ${deviceId.substring(0, 8)}',
        type: kServiceType,
        port: port,
        attributes: {'id': deviceId, 'name': deviceName, 'v': kProtocolVersion},
      ),
    );
    try {
      await b.initialize();
      await b.start();
      _broadcast = b;
      _log.info('advertising on port $port');
    } on Object catch (e) {
      _log.warning('mDNS advertise failed: $e');
    }
  }

  @override
  Future<void> start() async {
    if (_discovery != null) return;
    final d = BonsoirDiscovery(type: kServiceType);
    try {
      await d.initialize();
      _events = d.eventStream?.listen((event) {
        switch (event) {
          case BonsoirDiscoveryServiceFoundEvent(:final service):
            unawaited(Future<void>.sync(
                () => d.serviceResolver.resolveService(service)));
          case BonsoirDiscoveryServiceResolvedEvent(:final service):
          case BonsoirDiscoveryServiceUpdatedEvent(:final service):
            final s = sightingFromService(
                name: service.name,
                port: service.port,
                attributes: service.attributes,
                hostAddresses: service.hostAddresses,
                selfId: deviceId);
            if (s != null) _sightings.add(s);
          case BonsoirDiscoveryServiceLostEvent(:final service):
            final id = service.attributes['id'];
            if (id != null && id != deviceId) _lost.add(id);
          default:
            break;
        }
      });
      await d.start();
      _discovery = d;
      _log.info('browsing for $kServiceType');
    } on Object catch (e) {
      _log.warning('mDNS browse failed: $e');
    }
  }

  @override
  Future<void> stop() async {
    await _events?.cancel();
    _events = null;
    await _discovery?.stop();
    _discovery = null;
    await _broadcast?.stop();
    _broadcast = null;
    _advertisedPort = null;
  }
}

/// Addresses the user typed in ("add by IP"), for networks where mDNS is
/// blocked. Kept in device prefs (local, never synced).
class ManualPeers {
  ManualPeers(this.repo);

  final LibraryRepository repo;
  static const _key = 'manual_peers';

  Future<List<String>> list() async {
    final raw = await repo.pref(_key);
    return raw == null ? [] : (jsonDecode(raw) as List<dynamic>).cast<String>();
  }

  /// Adds `ip:port` (IPv6 as `[addr]:port`). Returns the normalized form, or
  /// null when [input] is not an IP address with a port.
  Future<String?> add(String input) async {
    final normalized = normalize(input);
    if (normalized == null) return null;
    final all = await list();
    if (!all.contains(normalized)) {
      await repo.setPref(_key, jsonEncode([...all, normalized]));
    }
    return normalized;
  }

  Future<void> remove(String address) async {
    final all = await list()..remove(address);
    await repo.setPref(_key, jsonEncode(all));
  }

  static String? normalize(String input) {
    final m = RegExp(r'^\[?([0-9A-Fa-f:.%a-z]+?)\]?:(\d{1,5})$')
        .firstMatch(input.trim());
    if (m == null) return null;
    final addr = InternetAddress.tryParse(m[1]!);
    final port = int.tryParse(m[2]!);
    if (addr == null || port == null || port == 0 || port > 65535) return null;
    return addr.type == InternetAddressType.IPv6
        ? '[${addr.address}]:$port'
        : '${addr.address}:$port';
  }

  /// Splits a normalized address back into host and port.
  static (String, int) split(String normalized) {
    final i = normalized.lastIndexOf(':');
    var host = normalized.substring(0, i);
    if (host.startsWith('[')) host = host.substring(1, host.length - 1);
    return (host, int.parse(normalized.substring(i + 1)));
  }
}
