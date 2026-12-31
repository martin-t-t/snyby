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

import 'anime/anime_downloads.dart';
import 'anime/anime_providers.dart';
import 'anime/aria2.dart';
import 'anime/episodes_folder.dart';
import 'anime/feeds.dart';
import 'anime/phone_background.dart';
import 'anime/phone_torrent_engine.dart';
import 'app/part.dart';
import 'app/app.dart';
import 'app/background_work.dart';
import 'app/font_licenses.dart';
import 'app/services.dart';
import 'app/tray.dart';
import 'core/device_kind.dart';
import 'core/logging.dart';
import 'core/platform_paths.dart';
import 'data/repo/anime_repository.dart';
import 'data/repo/episode_repository.dart';
import 'download/background_songs.dart';
import 'download/downloads.dart';
import 'download/tool_manager.dart';
import 'second_screen/remote_app.dart';
import 'ui/setup/database_recovery.dart';
import 'ui/setup/library_setup.dart';
import 'ui/window_frame.dart';
import 'player/crossfade.dart';
import 'player/media_kit_engine.dart';
import 'player/media_session/audio_service_bridge.dart';
import 'player/media_session/media_session_bridge.dart';
import 'player/media_session/smtc_bridge.dart';
import 'providers.dart';
import 'sync/mobile_background.dart';

/// The second screen's own app (the AYN Thor's bottom screen, 0.9): the
/// second Flutter engine starts here (`SecondScreen.kt`).
@pragma('vm:entry-point')
void secondScreenMain() => runSecondScreen();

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

  // A database that cannot open shows a way out instead of a blank window.
  final db = await openDatabaseOrRecover(paths.appSupport);

  // Gapless when crossfade is off, two voices when on (M4).
  final crossfade = CrossfadeSettings();
  final services = await AppServices.create(
      paths: paths,
      database: db,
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
    } else if (DeviceKind.isPhone) {
      // Lock screen and notification, headset buttons (Android: 0.9).
      session = AudioServiceBridge();
    }
    await session.init(services.player);
  } catch (e, st) {
    Logger('session').severe('media session init failed; continuing without it', e, st);
  }
  await services.player.restore();
  Logger('app').info('SnyBy started on ${Platform.operatingSystem}');

  // Android: downloads, torrents and syncs go on when SnyBy leaves the
  // screen. Set before any of them starts.
  final background = DeviceKind.isAndroid ? BackgroundWork() : null;
  if (background != null) {
    MobileBackground.work = background;
    services.sync?.statusStream.listen((_) => background.runsMoved());
    final songs = services.downloads?.queue;
    if (songs != null) reportSongs(songs, background);
  }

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

  if (Platform.isWindows) {
    // The library folder is the user's music folder: songs put there by
    // hand (or by another app) since the last start join the library.
    unawaited(() async {
      try {
        await services.scanLibraryFolder();
      } on Object catch (e, st) {
        Logger('importer').warning('library folder scan failed', e, st);
      }
    }());
  }

  // Even volume: the PC measures the songs, for every device.
  services.loudness?.start();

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

  final tray =
      await DesktopTray.start(repo: services.repo, downloads: downloads);
  // Quitting saves the queue first.
  tray?.beforeQuit['player'] = services.player.dispose;
  final loudness = services.loudness;
  if (loudness != null) tray?.beforeQuit['loudness'] = loudness.stop;
  if (Platform.isWindows) await WindowFrame.hideSystemTitleBar();

  if (Platform.isWindows) {
    // Episodes folder: chosen in Settings, else decided once (the old
    // `<library>\Anime` when episodes are there, else Videos\Anime).
    try {
      paths.animeRoot = await EpisodesFolder.resolve(
          EpisodeRepository(services.repo),
          libraryRoot: paths.libraryRoot,
          userProfile: Platform.environment['USERPROFILE'] ?? '');
    } on Object catch (e, st) {
      Logger('anime').warning('episodes folder unreadable', e, st);
    }
  }

  // Anime downloads (0.7.1): aria2 starts when a download needs it; the
  // queue also runs requests from the iPhone.
  AnimeTorrents? torrents;
  final tools = downloads?.tools;
  if (Platform.isWindows && tools != null) {
    final incoming = p.join(paths.appSupport, 'anime_incoming');
    final daemon = Aria2Daemon(
      exe: () => tools.ensure(ToolId.aria2),
      dir: incoming,
      sessionDir: p.join(paths.appSupport, 'aria2'),
      settings: () => TorrentPrefs.load(services.repo.pref),
    );
    final anime = AnimeRepository(services.repo);
    torrents = AnimeTorrents(
      daemon,
      AnimeDownloads(
        episodes: EpisodeRepository(services.repo),
        aria2: daemon.client,
        animeRoot: paths.animeRoot,
        incomingRoot: incoming,
        showTitle: (id) async => (await anime.watchShow(id).first)?.title,
      )..start(),
    );
  } else if (DeviceKind.isPhone) {
    // A phone downloads the episodes meant for it itself (0.7.10): the
    // iPhone while SnyBy is open, Android in the background too. The PC
    // still takes the others.
    final phone = PhoneTorrents(
        metadataCache: p.join(paths.appSupport, 'torrent_metadata'));
    final anime = AnimeRepository(services.repo);
    final queue = AnimeDownloads(
      episodes: EpisodeRepository(services.repo),
      aria2: phone.client,
      animeRoot: paths.animeRoot,
      incomingRoot: p.join(paths.appSupport, 'anime_incoming'),
      showTitle: (id) async => (await anime.watchShow(id).first)?.title,
      takeUnclaimed: false,
      maxActive: 1,
    )..start();
    torrents = AnimeTorrents(null, queue);
    final episodes = PhoneEpisodesInBackground(
      hold: (h) => queue.hold = h,
      resume: queue.tick,
      suspend: phone.suspend,
      onWifi: isOnWifi,
      work: background,
    );
    if (background != null) {
      PhoneEpisodesInBackground.report(queue, background);
      background.onEnded = episodes.ended;
    }
    AppLifecycleListener(
      onStateChange: (state) {
        switch (state) {
          case AppLifecycleState.resumed:
            background?.setVisible(true);
            episodes.shown();
          case AppLifecycleState.inactive:
            background?.leaving();
          case AppLifecycleState.hidden || AppLifecycleState.paused:
            background?.setVisible(false);
            unawaited(episodes.hidden());
          case AppLifecycleState.detached:
            break;
        }
      },
    );
  }
  final aria2 = torrents?.daemon;
  if (aria2 != null) {
    tray?.beforeQuit['aria2'] = aria2.stop;
    services.quitSteps['aria2'] = aria2.stop;
  }
  // Anime release feeds (0.7.1): checked every 30 min on the PC.
  final feeds = Platform.isWindows
      ? (FeedService(
          episodes: EpisodeRepository(services.repo),
          anime: AnimeRepository(services.repo),
        )..start())
      : null;

  final part = await loadPart(services.repo.pref);
  runApp(ProviderScope(
    overrides: [
      servicesProvider.overrideWithValue(services),
      initialPartProvider.overrideWithValue(part),
      animeTorrentsProvider.overrideWithValue(torrents),
      feedServiceProvider.overrideWithValue(feeds),
    ],
    child: const SnyByApp(),
  ));
}
