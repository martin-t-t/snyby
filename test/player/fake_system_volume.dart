import 'dart:async';

import 'package:snyby/player/system_volume.dart';

/// The iPhone's media volume in memory: what the app sets comes back as a
/// change, as it does from the device; [press] is the volume buttons.
class FakeSystemVolume implements SystemVolume {
  FakeSystemVolume([this.level = 0.5]);

  double level;
  final writes = <double>[];
  final _changes = StreamController<double>.broadcast(sync: true);

  /// The volume buttons, Control Center.
  void press(double to) {
    level = to;
    _changes.add(to);
  }

  @override
  Future<double> read() async => level;

  @override
  Future<void> write(double to) async {
    writes.add(to);
    press(to);
  }

  @override
  Stream<double> get changes => _changes.stream;
}
