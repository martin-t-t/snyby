import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/app/tray.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';

void main() {
  test('the close button quits unless the tray is turned on', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final repo = LibraryRepository(db, HlcClock('d'), deviceId: 'd');
    expect(await DesktopTray.keepRunning(repo), isFalse);
    await DesktopTray.setKeepRunning(repo, true);
    expect(await DesktopTray.keepRunning(repo), isTrue);
    await DesktopTray.setKeepRunning(repo, false);
    expect(await DesktopTray.keepRunning(repo), isFalse);
  });
}
