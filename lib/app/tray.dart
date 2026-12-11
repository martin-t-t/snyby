import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../data/repo/library_repository.dart';
import '../download/downloads.dart';

final _log = Logger('tray');

/// Windows: a tray icon, and closing the window keeps SnyBy running so
/// downloads and sync go on (R8). Tray menu: Open, Pause downloads, Quit.
class DesktopTray with TrayListener, WindowListener {
  DesktopTray._(this.repo, this.downloads);

  final LibraryRepository repo;
  final Downloads? downloads;

  /// Settings › "Keep running in the system tray" (off by default: the
  /// close button quits SnyBy).
  static const prefKey = 'keep_in_tray';

  static Future<bool> keepRunning(LibraryRepository repo) async =>
      await repo.pref(prefKey) == '1';

  static Future<void> setKeepRunning(LibraryRepository repo, bool on) =>
      repo.setPref(prefKey, on ? '1' : '0');

  /// Null outside Windows, or when the plugins fail (the app still runs).
  static Future<DesktopTray?> start(
      {required LibraryRepository repo, Downloads? downloads}) async {
    if (!Platform.isWindows) return null;
    try {
      await windowManager.ensureInitialized();
      final t = DesktopTray._(repo, downloads);
      await trayManager.setIcon('assets/tray/tray_icon.ico');
      await trayManager.setToolTip('SnyBy');
      await t._menu(paused: false);
      trayManager.addListener(t);
      windowManager.addListener(t);
      await windowManager.setPreventClose(true);
      downloads?.queue?.states.listen((s) => unawaited(t._menu(paused: s.userPaused)));
      return t;
    } on Object catch (e, st) {
      _log.warning('tray unavailable; closing the window quits', e, st);
      return null;
    }
  }

  bool? _shownPaused;

  /// Run before SnyBy quits (the queue saved, aria2 stopped), added once
  /// what they close exists. Each step gets at most a few seconds.
  final beforeQuit = <Future<void> Function()>[];

  Future<void> _menu({required bool paused}) async {
    if (_shownPaused == paused) return;
    _shownPaused = paused;
    await trayManager.setContextMenu(Menu(items: [
      MenuItem(key: 'open', label: 'Open SnyBy'),
      if (downloads?.queue != null)
        MenuItem(
            key: 'pause',
            label: paused ? 'Resume downloads' : 'Pause downloads'),
      MenuItem.separator(),
      MenuItem(key: 'quit', label: 'Quit'),
    ]));
  }

  Future<void> _show() async {
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _quit() async {
    // The window goes at once; what is left to stop stops behind it, all
    // together, for 3 s at most in all (it used to be one after the other,
    // 3 s each, with the window still there).
    await windowManager.hide();
    final d = downloads;
    await Future.wait([
      for (final step in [...beforeQuit, if (d != null) d.dispose])
        () async {
          try {
            await step().timeout(const Duration(seconds: 3));
          } on Object catch (e) {
            _log.info('did not stop cleanly: $e');
          }
        }(),
    ]);
    await trayManager.destroy();
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  @override
  void onWindowClose() {
    unawaited(() async {
      if (await keepRunning(repo)) {
        await windowManager.hide();
      } else {
        await _quit();
      }
    }());
  }

  @override
  void onTrayIconMouseDown() => unawaited(_show());

  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final q = downloads?.queue;
    switch (menuItem.key) {
      case 'open':
        unawaited(_show());
      case 'pause':
        if (q == null) return;
        if (q.state.userPaused) {
          q.resume();
        } else {
          q.pause();
        }
      case 'quit':
        unawaited(_quit());
    }
  }
}
