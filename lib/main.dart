import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:smtc_windows/smtc_windows.dart';

import 'app/part.dart';
import 'app/app.dart';
import 'app/font_licenses.dart';
import 'app/services.dart';
import 'app/tray.dart';
import 'core/logging.dart';
import 'core/platform_paths.dart';
import 'ui/setup/library_setup.dart';
import 'ui/window_frame.dart';
import 'player/crossfade.dart';
import 'player/media_kit_engine.dart';
import 'player/media_session/audio_service_bridge.dart';
import 'player/media_session/media_session_bridge.dart';
import 'player/media_session/smtc_bridge.dart';
import 'providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  registerFontLicenses();

  if (Platform.isWindows) {
    // Where the music lives: asked once, and files moved after a change,
    // before anything opens the library.
    await runLibrarySetupIfNeeded(
        (await getApplicationSupportDirectory()).path);
  }
  final paths = await PlatformPaths.resolve();
  final log = AppLog(dir: p.join(paths.appSupport, 'logs'))..attach();
  unawaited(log.prune());
  FlutterError.onError = (d) {
    Logger('flutter').severe(d.exceptionAsString(), d.exception, d.stack);
    FlutterError.presentError(d);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    Logger('uncaught').severe('$e', e, st);
    return true;
  };

  // Gapless when crossfade is off, two voices when on (M4).
  final crossfade = CrossfadeSettings();
  final services = await AppServices.create(
      paths: paths,
      engine: SwitchingEngine(
          gapless: MediaKitEngine(),
          crossfade: CrossfadeEngine(MediaKitVoice(), MediaKitVoice(),
              settings: crossfade),
          settings: crossfade),
      crossfade: crossfade,
      log: log);

  // Media keys / lock screen are optional: if the plugin fails, the app
  // must still start.
  MediaSessionBridge session = NoopMediaSession();
  try {
    if (Platform.isWindows) {
      await SMTCWindows.initialize();
      session = SmtcBridge();
    } else if (Platform.isIOS) {
      session = AudioServiceBridge();
    }
    await session.init(services.player);
  } catch (e, st) {
    Logger('session').severe('media session init failed; continuing without it', e, st);
  }
  await services.player.restore();
  Logger('app').info('SnyBy started on ${Platform.operatingSystem}');

  // Sync starts once the library is ready. On iOS it runs only in the
  // foreground (plus the background grace period of a running sync).
  final sync = services.sync;
  if (sync != null) {
    unawaited(sync.start().catchError((Object e, StackTrace st) {
      Logger('sync').severe('sync failed to start', e, st);
    }));
    if (Platform.isIOS) {
      // Registers itself with the binding for the app's lifetime.
      AppLifecycleListener(
        onStateChange: (state) =>
            sync.setForeground(state == AppLifecycleState.resumed),
      );
    }
  }

  final downloads = services.downloads;
  if (downloads != null) {
    unawaited(downloads.start().catchError((Object e, StackTrace st) {
      Logger('downloads').severe('downloads failed to start', e, st);
    }));
    if (Platform.isIOS) {
      AppLifecycleListener(
        onStateChange: (state) => unawaited(
            downloads.setForeground(state == AppLifecycleState.resumed)),
      );
    }
  }

  await DesktopTray.start(repo: services.repo, downloads: downloads);
  if (Platform.isWindows) await WindowFrame.hideSystemTitleBar();

  final part = await loadPart(services.repo.pref);
  runApp(ProviderScope(
    overrides: [
      servicesProvider.overrideWithValue(services),
      initialPartProvider.overrideWithValue(part),
    ],
    child: const SnyByApp(),
  ));
}
