import 'dart:async';

import 'package:snyby/sync/discovery.dart';

/// In-memory [Discovery] for tests: records what is advertised and lets the
/// test announce sightings.
class FakeDiscovery implements Discovery {
  final advertisedPorts = <int>[];
  bool running = false;
  final _sightings = StreamController<PeerSighting>.broadcast();
  final _lost = StreamController<String>.broadcast();

  @override
  Stream<PeerSighting> get sightings => _sightings.stream;

  @override
  Stream<String> get lost => _lost.stream;

  @override
  Future<void> advertise(int port) async => advertisedPorts.add(port);

  @override
  Future<void> start() async => running = true;

  @override
  Future<void> stop() async => running = false;

  void see(PeerSighting s) => _sightings.add(s);
  void lose(String deviceId) => _lost.add(deviceId);
}
