import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/device_identity.dart';

void main() {
  test('device id is created once and persisted', () async {
    final db = AppDatabase.memory();
    final a = await DeviceIdentity.loadOrCreate(db, defaultName: 'PC');
    final b = await DeviceIdentity.loadOrCreate(db);
    expect(a.deviceId, b.deviceId);
    expect(b.deviceName, 'PC');
    await db.close();
  });
}
