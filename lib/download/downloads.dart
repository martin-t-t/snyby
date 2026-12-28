import 'dart:async';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../catalog/ytmusic.dart';
import '../core/device_kind.dart';
import '../core/ids.dart';
import '../data/db/database.dart';
import '../data/db/tables.dart';
import '../data/repo/library_repository.dart';
import '../import/import_service.dart';
import '../import/sources.dart';
import '../library/file_tag_writer.dart';
import '../library/importer.dart';
import '../sync/opt_out.dart';
import 'dart_youtube.dart';
import 'download_queue.dart';
import 'fetcher.dart';
import 'process_runner.dart';
import 'slsk/client.dart';
import 'soulseek.dart';
import 'tagger.dart';
import 'tool_manager.dart';
import 'upgrade.dart';
import 'youtube_downloader.dart';

final _log = Logger('downloads');

/// Soulseek's secrets in the platform's secure storage.
class SecureSecretStore implements SecretStore {
  const SecureSecretStore();
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device),
  );
  @override
  Future<String?> read(String key) => _storage.read(key: key);
  @override
  Future<void> write(String key, String? value) => value == null
      ? _storage.delete(key: key)
      : _storage.write(key: key, value: value);
}

/// Where a song stands, as search and playlists show it.
enum SongStatus { none, inLibrary, downloading, waiting, notFound }

/// Search, add and download, in one place for the UI (plan Task 10).
///
/// Search and adding work on every device. The PC downloads with yt-dlp
/// and slskd ([Downloads.windows]); the iPhone with Dart code, only songs
/// it keeps, leaving the rest to the PC ([Downloads.iphone]). Without a
/// [queue], added songs wait for another device.
class Downloads {
  Downloads({
    required this.repo,
    required this.catalog,
    this.queue,
    this.tools,
    this.soulseek,
    this.upgrade,
    this.replacer,
    this.listReader,
    this.dartSoulseek,
    this.soulseekAccount,
    this.fileTags,
    Fetcher? fetcher,
    this.mobile = false,
    Future<bool> Function()? onWifi,
  })  : fetcher = fetcher ?? IoFetcher(),
        _onWifi = onWifi ?? isOnWifi;

  final LibraryRepository repo;
  final Catalog catalog;
  final DownloadQueue? queue;
  final ToolManager? tools;
  final SoulseekService? soulseek;
  final UpgradeService? upgrade;

  /// Writes library tags into the music files (PC only, M4 Task 5).
  final FileTagWriter? fileTags;

  /// Fetches a chosen catalog song for "Pick another" (D7).
  final Future<void> Function(Track track, CatalogSong song)? replacer;

  /// Bandcamp and SoundCloud lists (PC).
  final YtDlpListReader? listReader;

  /// Public pages and APIs read by imports.
  final Fetcher fetcher;

  /// The iPhone's own Soulseek client (M3b), for upgrades.
  final SoulseekClient? dartSoulseek;
  final SoulseekAccount? soulseekAccount;
  final Future<bool> Function() _onWifi;
  bool _foreground = true;

  static const soulseekCellularKey = 'soulseek_cellular';

  /// A phone: MP3 by default, and other devices download for it.
  final bool mobile;

  /// Import from Spotify, Deezer, YouTube Music… (Task 11).
  late final ImportService imports = ImportService(
    repo: repo,
    catalog: catalog,
    spotify: SpotifyReader(fetcher),
    deezer: DeezerReader(fetcher),
    ytDlp: listReader,
    add: add,
  );

  static const forOthersKey = 'download_for_others';

  bool get canDownload => queue != null;

  Timer? _upgradeTimer;

  /// The Windows parts, built from the app's folders.
  static Downloads windows({
    required LibraryRepository repo,
    required Importer importer,
    required String appSupport,
  }) {
    const runner = IoProcessRunner();
    final fetcher = IoFetcher();
    final tools = ToolManager(
      root: Directory(p.join(appSupport, 'tools')),
      fetcher: fetcher,
      unpacker: const SystemUnpacker(runner),
    );
    final tagger =
        CatalogTagger(runner, () => tools.ensure(ToolId.ffmpeg), fetcher);
    final youtube = YoutubeDownloader(
        runner,
        () async => YtDlpTools(
              // At most daily: a current yt-dlp is what keeps YouTube
              // from refusing it.
              ytDlp: await tools.ensureFresh(ToolId.ytDlp),
              deno: await tools.ensure(ToolId.deno),
              ffmpeg: await tools.ensure(ToolId.ffmpeg),
            ));
    final downloader = YoutubeSongDownloader(youtube, tagger);
    final jobs = Directory(p.join(appSupport, 'download_jobs'));
    late final Downloads d;
    final queue = DownloadQueue(
      repo: repo,
      downloader: downloader,
      importer: LibrarySongImporter(importer),
      jobsRoot: jobs,
      downloadForOthers: () => d.downloadForOthers(),
    );
    final soulseek = SoulseekService(
      account: SoulseekAccount(const SecureSecretStore()),
      slskd: () => tools.ensure(ToolId.slskd),
      appDir: Directory(p.join(appSupport, 'slskd')),
    );
    final upgrade = UpgradeService(
      repo: repo,
      importer: importer,
      client: () async {
        try {
          await soulseek.start();
          final c = soulseek.client;
          return c == null
              ? null
              : SlskdSource(c, downloadsDir: () => soulseek.downloadsDir);
        } on Object catch (e) {
          _log.info('Soulseek unavailable: $e');
          return null;
        }
      },
      jobsRoot: jobs,
      quality: () => d.quality(),
      tagger: tagger,
    );
    Future<void> replace(Track track, CatalogSong song) async {
      final job = Directory(p.join(jobs.path, 'replace-${newId()}'));
      await job.create(recursive: true);
      try {
        final file = await downloader.fetch(_asWanted(song, repo.deviceId), job);
        await importer.replaceFile(track.id, file.path);
      } finally {
        if (await job.exists()) await job.delete(recursive: true);
      }
    }

    return d = Downloads(
      repo: repo,
      catalog: YtMusicCatalog(),
      queue: queue,
      tools: tools,
      soulseek: soulseek,
      upgrade: upgrade,
      replacer: replace,
      listReader: YtDlpListReader(runner, () => tools.ensure(ToolId.ytDlp)),
      fileTags: FileTagWriter(
        db: importer.db,
        repo: repo,
        store: importer.store,
        importer: importer,
        runner: runner,
        ffmpeg: () => tools.ensure(ToolId.ffmpeg),
        jobsRoot: jobs,
      ),
      fetcher: fetcher,
    );
  }

  /// The iPhone (M3b): YouTube Music in Dart, songs it keeps only (D6),
  /// failures and big imports left to the PC.
  static Downloads iphone({
    required LibraryRepository repo,
    required Importer importer,
    required String appSupport,
    required OptOut optOut,
  }) {
    final http = RangedDownloader();
    final downloader = DartYoutubeDownloader(ExplodeStreamSource(), http);
    final jobs = Directory(p.join(appSupport, 'download_jobs'));
    late final Downloads d;
    final account = SoulseekAccount(const SecureSecretStore());
    final slsk = SoulseekClient(credentials: account.ensure);
    final upgrade = UpgradeService(
      repo: repo,
      importer: importer,
      client: () => d._iphoneSoulseek(),
      jobsRoot: jobs,
      quality: () => d.quality(),
    );
    final queue = DownloadQueue(
      repo: repo,
      downloader: downloader,
      importer: LibrarySongImporter(importer, catalogTags: true),
      jobsRoot: jobs,
      concurrency: 1,
      downloadForOthers: () => d.downloadForOthers(),
      accept: (w) => optOut.keepsWanted(w.id),
      handOffFailures: true,
    );
    Future<void> replace(Track track, CatalogSong song) async {
      final job = Directory(p.join(jobs.path, 'replace-${newId()}'));
      await job.create(recursive: true);
      try {
        final file = await downloader.fetch(_asWanted(song, repo.deviceId), job);
        await importer.replaceFile(track.id, file.path);
        await repo.updateTrackTags(track.id,
            title: song.title,
            artist: song.artist,
            album: song.album?.title);
      } finally {
        if (await job.exists()) await job.delete(recursive: true);
      }
    }

    return d = Downloads(
      repo: repo,
      catalog: YtMusicCatalog(),
      queue: queue,
      upgrade: upgrade,
      replacer: replace,
      dartSoulseek: slsk,
      soulseekAccount: account,
      mobile: true,
    );
  }

  /// Soulseek on the iPhone: in the foreground, on Wi-Fi unless allowed
  /// on mobile data. A generated name that is taken gets a new one.
  Future<SoulseekSource?> _iphoneSoulseek() async {
    final c = dartSoulseek;
    if (c == null || !_foreground) return null;
    if (!await soulseekOnCellular() && !await _onWifi()) {
      _log.fine('Soulseek waits for Wi-Fi');
      return null;
    }
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        await c.connect();
        return c;
      } on SoulseekLoginException catch (e) {
        final account = soulseekAccount;
        final creds = await account?.current();
        if (account == null || creds == null || creds.own) {
          _log.info('Soulseek login refused: ${e.reason}');
          return null;
        }
        await account.regenerate(); // the name was taken
      } on Object catch (e) {
        _log.info('Soulseek unavailable: $e');
        return null;
      }
    }
    return null;
  }

  /// The iPhone app comes to the front or leaves it: Soulseek disconnects
  /// cleanly in the background, and upgrades wait.
  Future<void> setForeground(bool foreground) async {
    _foreground = foreground;
    if (!foreground) await dartSoulseek?.close();
  }

  Future<bool> soulseekOnCellular() async =>
      await repo.pref(soulseekCellularKey) == '1';

  Future<void> setSoulseekOnCellular(bool on) =>
      repo.setPref(soulseekCellularKey, on ? '1' : '0');

  Future<void> start() async {
    await _repairDownloadedTags();
    await queue?.start();
    final u = upgrade;
    if (u != null) {
      _upgradeTimer = Timer.periodic(const Duration(minutes: 30), (_) {
        unawaited(_runUpgrades());
      });
      Timer(const Duration(minutes: 1), () => unawaited(_runUpgrades()));
    }
  }

  /// Songs downloaded before 0.4.1 may show the file name ("tagged") and no
  /// artist or length: their Vorbis tags were not read. Fix them from the
  /// catalog data kept with the wanted song.
  Future<void> _repairDownloadedTags() async {
    try {
      for (final w in await repo.watchWanted().first) {
        final id = w.resolvedTrackId;
        if (w.state != WantedState.resolved || id == null) continue;
        await applyCatalogTags(repo, id, w);
      }
    } on Object catch (e, st) {
      _log.warning('could not repair downloaded tags', e, st);
    }
  }

  Future<void> _runUpgrades() async {
    try {
      final n = await upgrade?.runOnce() ?? 0;
      if (n > 0) _log.info('$n songs upgraded');
    } on Object catch (e, st) {
      _log.warning('upgrade pass failed', e, st);
    }
  }

  Future<void> dispose() async {
    _upgradeTimer?.cancel();
    try {
      // Less than a quit waits (3 s): a download slow to stop must not
      // leave slskd running after SnyBy.
      await queue?.dispose().timeout(const Duration(seconds: 2));
    } on Object catch (e) {
      _log.info('the download queue did not stop cleanly: $e');
    }
    await soulseek?.stop();
    await dartSoulseek?.close();
  }

  // -------------------------------------------------------------- settings

  Future<UpgradeQuality> quality() async => UpgradeQuality.parse(
      await repo.pref(UpgradeQuality.prefKey),
      fallback: UpgradeQuality.defaultFor(mobile: mobile));

  Future<void> setQuality(UpgradeQuality q) async {
    await repo.setPref(UpgradeQuality.prefKey, q.name);
    if (q == UpgradeQuality.off) await soulseek?.stop();
  }

  /// On by default on the PC, off on the iPhone.
  Future<bool> downloadForOthers() async {
    final v = await repo.pref(forOthersKey);
    return v == null ? !mobile : v != '0';
  }

  /// Big imports on the iPhone: "Download on this iPhone" off leaves the
  /// songs to the PC (D6).
  Future<void> leaveToOtherDevices(Iterable<String> wantedIds) async {
    await queue?.defer(wantedIds);
  }

  Future<void> setDownloadForOthers(bool on) async {
    await repo.setPref(forOthersKey, on ? '1' : '0');
    await queue?.pump();
  }

  // ---------------------------------------------------------------- adding

  /// Adds [song] to the library, and to [playlistId] when given. A song
  /// already downloaded goes straight in; others wait for a download.
  Future<void> add(CatalogSong song, {String? playlistId}) async {
    final w = await repo.addWanted(NewWanted(
      sourceKey: song.sourceKey,
      title: song.title,
      artist: song.artist,
      album: song.album?.title ?? '',
      durationMs: song.durationMs,
      coverUrl: _https(song.cover(544)),
    ));
    if (playlistId != null) {
      final resolved = w.resolvedTrackId;
      if (w.state == WantedState.resolved && resolved != null) {
        await repo.addToPlaylist(playlistId, resolved);
      } else {
        await repo.addWantedToPlaylist(playlistId, w.id);
      }
    }
    if (w.state == WantedState.notFound) await queue?.retry(w.id);
  }

  /// Adds every song of an album, in order.
  Future<void> addAll(List<CatalogSong> songs, {String? playlistId}) async {
    for (final s in songs) {
      await add(s, playlistId: playlistId);
    }
  }

  /// "Wrong version? Pick another" (D7): the chosen song's file replaces
  /// [track]'s; playlists, favorite and play count stay.
  Future<void> replace(Track track, CatalogSong song) async {
    final r = replacer;
    if (r == null) {
      throw StateError('Pick another needs the PC app for now');
    }
    await r(track, song);
  }

  /// Status per source key, for search results.
  Stream<Map<String, SongStatus>> statuses() =>
      repo.watchWanted().map((ws) => {
            for (final w in ws) w.sourceKey: statusOf(w),
          });

  SongStatus statusOf(WantedSong w) => switch (w.state) {
        WantedState.resolved => SongStatus.inLibrary,
        WantedState.notFound => SongStatus.notFound,
        WantedState.downloading => SongStatus.downloading,
        // The iPhone may leave it to the PC: "waiting" until it starts.
        _ => canDownload && !mobile
            ? SongStatus.downloading
            : SongStatus.waiting,
      };
}

/// iOS: Wi-Fi is `en0` (mobile data is `pdp_ip…`). Android: `wlan…`
/// (mobile data is `rmnet…`/`ccmni…`). Elsewhere: true.
Future<bool> isOnWifi() async {
  if (!DeviceKind.isPhone) return true;
  final ifs = await NetworkInterface.list();
  return ifs.any((i) =>
      (DeviceKind.isApple ? i.name == 'en0' : i.name.startsWith('wlan')) &&
      i.addresses.isNotEmpty);
}

String? _https(String? url) =>
    url != null && url.startsWith('https://') ? url : null;

WantedSong _asWanted(CatalogSong s, String deviceId) => WantedSong(
      id: wantedIdForSource(s.sourceKey),
      hlc: '',
      deleted: false,
      sourceKey: s.sourceKey,
      title: s.title,
      artist: s.artist,
      album: s.album?.title ?? '',
      durationMs: s.durationMs,
      coverUrl: _https(s.cover(544)),
      addedAt: 0,
      addedBy: deviceId,
      stateHlc: '',
      state: WantedState.wanted,
    );
