import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/anime_video_store.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/video/player_item.dart';
import 'package:snyby/video/video_store.dart';

void main() {
  test('the engine knows no part: nothing in lib/video imports one', () {
    final parts = RegExp(r"^import '.*/(anime|tv|data|ui)/", multiLine: true);
    for (final f in Directory('lib/video').listSync().whereType<File>()) {
      expect(parts.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
    }
  });

  group("Anime's store", () {
    late AppDatabase db;
    late EpisodeRepository eps;
    late AnimeVideoStore store;
    setUp(() {
      db = AppDatabase.memory();
      eps = EpisodeRepository(
          LibraryRepository(db, HlcClock('pc'), deviceId: 'pc'));
      store = AnimeVideoStore(eps,
          showTitle: (id) async => id == 7 ? 'Re: Harbor' : null);
    });
    tearDown(() => db.close());

    test('keeps hand matches as 0.9 wrote them', () {
      expect(store.encodeRef(animeRef(7, 3)), '7|3');
      expect(store.decodeRef('7|3'), animeRef(7, 3));
      for (final bad in ['', '7', 'x|3', '7|x']) {
        expect(store.decodeRef(bad), isNull, reason: bad);
      }
    });

    test('names a file after its show and episode', () async {
      expect(await store.placeFor(animeRef(7, 3), fallback: 'x'),
          endsWith('Re Harbor - 03'));
      expect(await store.placeFor(animeRef(8, 12), fallback: 'Asked for'),
          endsWith('Asked for - 12'));
    });

    test('reads and writes the same rows as the repository', () async {
      final v = animeRef(7, 3);
      await store.addFile(v,
          path: '/a/ep.mkv', size: 9, source: EpisodeSource.folder);
      final f = (await store.fileHere(v))!;
      expect((f.ref, f.size, f.inOwnFolder), (v, 9, true));
      expect(await store.filesHere(inOwnFolders: true), hasLength(1));
      expect(await store.filesAnywhere(), {v});
      await store.savePosition(v, positionMs: 950, durationMs: 1000);
      expect(await store.position(v), (positionMs: 950, durationMs: 1000));
      expect((await eps.position(7, 3))!.watchedHere, isTrue);

      final r = await eps.addRequest(
          kind: RequestKind.magnet,
          link: 'magnet:?xt=urn:btih:x',
          title: 'T',
          mediaId: 7,
          episodes: [3, 4]);
      final q = (await store.requestsIn({RequestState.waiting})).single;
      expect((q.id, q.showId), (r.id, '7'));
      expect(q.episodes, [v.no, animeRef(7, 4).no]);

      await store.removeFile(v);
      expect(await store.filesHere(), isEmpty);
    });

    test('the player keeps the track choices saved before', () {
      const e = EpisodeItem(7, 3);
      expect((e.subtitlePref, e.audioPref), ('anime_sub_7', 'anime_audio_7'));
      expect((e.label, e.shortLabel), ('Episode 3', 'E3'));
      expect(e.next.route, '/anime/play/7/4');
      expect(e.video, animeRef(7, 3));
    });
  });
}
