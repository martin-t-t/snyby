import 'dart:io';

import 'package:drift/drift.dart';

import '../../core/device_kind.dart';
import '../../core/ids.dart';
import '../db/database.dart';

/// Persistent identity of this install. Keys/certs are added in M2.
class DeviceIdentity {
  const DeviceIdentity(this.deviceId, this.deviceName);

  final String deviceId;
  final String deviceName;

  static Future<DeviceIdentity> loadOrCreate(AppDatabase db,
      {String? defaultName}) async {
    Future<String?> get(String k) async => (await (db.select(db.devicePrefs)
              ..where((p) => p.key.equals(k)))
            .getSingleOrNull())
        ?.value;
    Future<void> put(String k, String v) => db
        .into(db.devicePrefs)
        .insert(DevicePrefsCompanion.insert(key: k, value: v),
            mode: InsertMode.insertOrIgnore);

    var id = await get('device_id');
    if (id == null) {
      await put('device_id', newId());
      id = (await get('device_id'))!;
    }
    var name = await get('device_name');
    if (name == null) {
      await put('device_name',
          defaultName ??
              (DeviceKind.isApple
                  ? 'iPhone'
                  // Android's host name is "localhost".
                  : DeviceKind.isAndroid
                      ? 'Android'
                      : Platform.localHostname));
      name = (await get('device_name'))!;
    }
    return DeviceIdentity(id, name);
  }
}
