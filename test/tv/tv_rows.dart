import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/sync/merger.dart';

const sintel = 'tt1727587';

TvFile tvFile(String hlc, {String device = 'dev-a', int season = 0,
        int number = 0, String path = r'D:\Videos\Sintel (2010)\Sintel.mkv'}) =>
    TvFile(
        id: '$device|$sintel|$season|$number',
        hlc: hlc,
        deleted: false,
        deviceId: device,
        titleId: sintel,
        season: season,
        number: number,
        path: path,
        size: 129000000,
        source: 'link',
        addedAt: 1);

/// One row of each table whose repository comes later (files, positions,
/// downloads, sources), recorded as a repository would.
Future<void> writeOtherTvRows(LibraryRepository repo) async {
  String stamp() => repo.clock.send().toString();
  Future<void> write(
      String entity, String id, String hlc, Map<String, dynamic> row) async {
    await writeSyncedRow(repo.db, entity, row);
    await repo.recordChange(entity, id, hlc, row);
  }

  final f = tvFile(stamp(), device: repo.deviceId);
  await write(SyncEntity.tvFiles, f.id, f.hlc, f.toJson());
  final w = TvWatchData(
      id: '$sintel|0|0',
      hlc: stamp(),
      deleted: false,
      titleId: sintel,
      season: 0,
      number: 0,
      positionMs: 60000,
      durationMs: 888000,
      watched: false,
      playedAt: 1);
  await write(SyncEntity.tvWatch, w.id, w.hlc, w.toJson());
  final r = TvRequest(
      id: 'req-1',
      hlc: stamp(),
      deleted: false,
      kind: 'magnet',
      link: 'magnet:?xt=urn:btih:${'a' * 40}',
      title: 'Sintel',
      titleId: sintel,
      episodes: '[[0,0]]',
      state: 'waiting',
      doneBytes: 0,
      createdAt: 1,
      updatedAt: 1);
  await write(SyncEntity.tvRequests, r.id, r.hlc, r.toJson());
  final s = TvFeed(
      id: 'feed-1',
      hlc: stamp(),
      deleted: false,
      kind: 'feed',
      name: 'My feed',
      url: 'https://example.org/rss',
      enabled: true,
      addedAt: 1,
      matches: 0);
  await write(SyncEntity.tvFeeds, s.id, s.hlc, s.toJson());
}
