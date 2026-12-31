import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anilist.dart';
import 'package:snyby/core/hlc.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/data/repo/anime_repository.dart';
import 'package:snyby/data/repo/episode_repository.dart';
import 'package:snyby/data/repo/library_repository.dart';
import 'package:snyby/data/repo/tv_repository.dart';
import 'package:snyby/sync/change_codec.dart';
import 'package:snyby/tv/catalog.dart';

import '../tv/tv_rows.dart';

const _now = 1700000000000;
final _fp = 'f' * 64;

void main() {
  late AppDatabase db;
  late LibraryRepository repo;
  late List<ChangeRow> rows; // one of each entity, as the repository wrote them

  setUp(() async {
    db = AppDatabase.memory();
    repo = LibraryRepository(db, HlcClock('dev-a', nowMillis: () => _now),
        deviceId: 'dev-a', nowMillis: () => _now);
    final t = await repo.createTrack(const NewTrack(
        contentHash:
            '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        title: 'Song',
        artist: 'Art',
        fileExt: 'flac',
        fileSize: 1234,
        trackNo: 3,
        durationMs: 200000));
    final pl = await repo.createPlaylist('Mix');
    await repo.addToPlaylist(pl.id, t.id);
    final w = await repo.addWanted(
        const NewWanted(sourceKey: 'ytm:abc123', title: 'Wanted'));
    await repo.addWantedToPlaylist(pl.id, w.id);
    await repo.setFavorite(t.id, true);
    await repo.incrementPlayCount(t.id);
    await repo.recordPlay(t.id, playedAt: _now - 60000, listenedMs: 30000);
    await repo.trustDevice(deviceId: 'dev-b', certFingerprint: _fp, name: 'PC');
    await repo.revokeDevice('dev-c');
    final anime = AnimeRepository(repo);
    await anime.setUserName('kaito');
    await anime.saveWatching([
      AniListEntry(
          mediaId: 900001,
          titleRomaji: 'Shiosai no Shingou',
          progress: 5,
          listStatus: 'CURRENT',
          nextEpisode: 8,
          nextAiringAt:
              DateTime.fromMillisecondsSinceEpoch(_now + 3600000, isUtc: true),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(_now, isUtc: true)),
    ]);
    final eps = EpisodeRepository(repo, nowMillis: () => _now);
    await eps.addEpisodeFile(
        mediaId: 900001,
        episode: 6,
        path: r'D:\Anime\Tidewater Signal - 06.mkv',
        size: 1400000000,
        source: EpisodeSource.link);
    await eps.savePosition(900001, 6, positionMs: 60000, durationMs: 1420000);
    await eps.addFeed('My feed', 'https://example.org/rss');
    await eps.addRequest(
        kind: RequestKind.magnet,
        link: 'magnet:?xt=urn:btih:${'a' * 40}',
        title: 'Tidewater Signal - 06',
        mediaId: 900001,
        episodes: [6]);
    await TvRepository(repo, nowMillis: () => _now).keep(TvTitleInfo(
      id: 'tt11111111',
      kind: TvKind.series,
      name: 'Harbor Lights',
      year: 2024,
      posterUrl: 'https://images.metahub.space/poster/small/tt11111111/img',
      genres: const ['Drama'],
      // Before 1970: a negative date.
      releasedAt: DateTime.utc(1968, 10, 4),
      episodes: [
        TvEpisodeInfo(
            season: 1, number: 1, name: 'Pilot', airsAt: DateTime.utc(1968)),
      ],
    ));
    await writeOtherTvRows(repo);
    final changes = await db.select(db.changes).get()
      ..sort((a, b) => a.seq.compareTo(b.seq));
    rows = [for (final c in changes) ChangeRow.fromChange(c)];
  });
  tearDown(() => db.close());

  ChangeRow row(String entity) => rows.firstWhere((r) => r.entity == entity);

  /// [r] re-encoded with [edit] applied to its wire JSON.
  Object decodeEdited(ChangeRow r, void Function(Map<String, dynamic> j) edit,
      {int now = _now}) {
    final j = jsonDecode(jsonEncode(r.toJson())) as Map<String, dynamic>;
    edit(j);
    return ChangeCodec.decodeRow(j, nowMillis: now);
  }

  RejectReason reasonOf(Object decoded) {
    expect(decoded, isA<RejectedChange>());
    return (decoded as RejectedChange).reason;
  }

  test('every entity the repository writes round-trips through a page',
      () {
    expect(rows.map((r) => r.entity).toSet(), SyncEntity.all);
    final body = ChangeCodec.encodePage(rows, nextAfter: 99, more: true);
    final page = ChangeCodec.decodePage(body, nowMillis: _now);
    expect(page.rejected, isEmpty, reason: '${page.rejected}');
    expect(page.nextAfter, 99);
    expect(page.more, isTrue);
    expect(page.changes, hasLength(rows.length));
    for (var i = 0; i < rows.length; i++) {
      final a = rows[i], b = page.changes[i];
      expect(b.seq, a.seq);
      expect(b.entity, a.entity);
      expect(b.entityId, a.entityId);
      expect(b.hlc, a.hlc);
      expect(b.originDevice, 'dev-a');
      expect(b.payload, a.payload);
    }
  });

  test('unknown payload fields from a newer peer are dropped', () {
    final d = decodeEdited(row('playlists'),
        (j) => (j['payload'] as Map<String, dynamic>)['colour'] = 'red');
    expect(d, isA<ChangeRow>());
    expect((d as ChangeRow).payload.containsKey('colour'), isFalse);
  });

  test('a wanted song keeps only covers from the catalog image hosts', () {
    String? coverAfter(Object? url) {
      final d = decodeEdited(row('wanted_songs'),
          (j) => (j['payload'] as Map)['coverUrl'] = url);
      expect(d, isA<ChangeRow>()); // the row itself is kept
      return (d as ChangeRow).payload['coverUrl'] as String?;
    }

    for (final ok in [
      'https://lh3.googleusercontent.com/abc=w544-h544',
      'https://yt3.ggpht.com/abc=s544',
      'https://i.ytimg.com/vi/abc/hqdefault.jpg',
      'https://coverartarchive.org/release/x/front-500',
    ]) {
      expect(coverAfter(ok), ok);
    }
    for (final bad in [
      'http://lh3.googleusercontent.com/abc',
      'https://192.168.1.1/admin',
      'https://localhost/x',
      'https://googleusercontent.com.evil.example/x',
      'https://evilgoogleusercontent.com/x',
      'https://user@lh3.googleusercontent.com/x',
      'https://lh3.googleusercontent.com:8443/x',
      'file:///etc/passwd',
    ]) {
      expect(coverAfter(bad), isNull, reason: bad);
    }
    expect(coverAfter(null), isNull);
  });

  test('a TV title or episode keeps only pictures from the catalog', () {
    for (final (entity, field) in [
      (SyncEntity.tvTitles, 'posterUrl'),
      (SyncEntity.tvTitles, 'backgroundUrl'),
      (SyncEntity.tvEpisodes, 'pictureUrl'),
    ]) {
      Object? kept(String url) => (decodeEdited(
              row(entity),
              (j) => (j['payload'] as Map<String, dynamic>)[field] = url)
          as ChangeRow)
          .payload[field];
      const good = 'https://images.metahub.space/poster/small/tt1/img';
      expect(kept(good), good);
      for (final bad in [
        'http://images.metahub.space/a',
        'https://images.metahub.space.evil.example/a',
        'https://me@images.metahub.space/a',
        'https://192.168.1.1/a',
        'file:///etc/passwd',
      ]) {
        expect(kept(bad), isNull, reason: '$field $bad');
      }
    }
  });

  test('TV rows whose id does not say what they are about are refused', () {
    RejectReason? edited(String entity, Map<String, Object?> with_,
        {String? id}) {
      final r = decodeEdited(row(entity), (j) {
        (j['payload'] as Map<String, dynamic>).addAll(with_);
        if (id != null) j['id'] = id;
      });
      return r is RejectedChange ? r.reason : null;
    }

    expect(edited(SyncEntity.tvTitles, {'id': '../x'}, id: '../x'),
        RejectReason.idMismatch);
    expect(edited(SyncEntity.tvTitles, {'kind': 'game'}),
        RejectReason.badPayload);
    expect(edited(SyncEntity.tvTitles, {'myStatus': 'maybe'}),
        RejectReason.badPayload);
    expect(edited(SyncEntity.tvTitles, {'genres': '{"a":1}'}),
        RejectReason.badPayload);
    expect(edited(SyncEntity.tvEpisodes, {'season': 2}),
        RejectReason.idMismatch);
    expect(edited(SyncEntity.tvWatch, {'number': 4}), RejectReason.idMismatch);
    expect(edited(SyncEntity.tvFiles, {'deviceId': 'dev-b'}),
        RejectReason.idMismatch);
    expect(edited(SyncEntity.tvRequests, {'id': '../../x'}, id: '../../x'),
        RejectReason.idMismatch);
    expect(edited(SyncEntity.tvRequests, {'titleId': '../x'}),
        RejectReason.badPayload);
  });

  group('rejects individually', () {
    test('unknown entity', () {
      expect(reasonOf(decodeEdited(row('playlists'), (j) => j['entity'] = 'users')),
          RejectReason.unknownEntity);
    });

    test('entity names are not SQL', () {
      expect(
          reasonOf(decodeEdited(
              row('playlists'), (j) => j['entity'] = 'tracks; DROP TABLE x')),
          RejectReason.unknownEntity);
    });

    test('wrong payload types', () {
      expect(
          reasonOf(decodeEdited(row('tracks'),
              (j) => (j['payload'] as Map)['fileSize'] = '1234')),
          RejectReason.badPayload);
      expect(
          reasonOf(decodeEdited(
              row('tracks'), (j) => (j['payload'] as Map).remove('title'))),
          RejectReason.badPayload);
      expect(
          reasonOf(decodeEdited(row('track_stats'),
              (j) => (j['payload'] as Map)['positionMs'] = -1)),
          RejectReason.badPayload);
      expect(
          reasonOf(decodeEdited(row('playlists'),
              (j) => (j['payload'] as Map)['deleted'] = 'no')),
          RejectReason.badPayload);
    });

    test('missing envelope fields', () {
      expect(reasonOf(decodeEdited(row('playlists'), (j) => j.remove('hlc'))),
          RejectReason.malformed);
      expect(reasonOf(ChangeCodec.decodeRow(42, nowMillis: _now)),
          RejectReason.malformed);
    });

    test('content hash not 64 lowercase hex', () {
      expect(
          reasonOf(decodeEdited(row('tracks'), (j) {
            final p = j['payload'] as Map;
            p['contentHash'] = (p['contentHash'] as String).toUpperCase();
          })),
          RejectReason.badContentHash);
    });

    test('track id not derived from the content hash', () {
      expect(
          reasonOf(decodeEdited(row('tracks'), (j) {
            (j['payload'] as Map)['contentHash'] = 'a' * 64;
          })),
          RejectReason.badTrackId);
    });

    test('an upgraded track keeps the id of its original file', () {
      // Valid: the old hash moves to originalHash, the new one is any hash.
      final ok = decodeEdited(row('tracks'), (j) {
        final p = j['payload'] as Map;
        p['originalHash'] = p['contentHash'];
        p['contentHash'] = 'b' * 64;
      });
      expect(ok, isNot(isA<RejectedChange>()));
      expect(
          reasonOf(decodeEdited(row('tracks'), (j) {
            final p = j['payload'] as Map;
            p['originalHash'] = 'c' * 64; // not what the id derives from
          })),
          RejectReason.badTrackId);
      expect(
          reasonOf(decodeEdited(row('tracks'), (j) {
            (j['payload'] as Map)['originalHash'] = 'not a hash';
          })),
          RejectReason.badContentHash);
    });

    test('payload id differs from the change id', () {
      expect(
          reasonOf(decodeEdited(
              row('playlists'), (j) => (j['payload'] as Map)['id'] = 'other')),
          RejectReason.idMismatch);
      expect(
          reasonOf(decodeEdited(
              row('track_play_counts'), (j) => j['id'] = 'x|dev-a')),
          RejectReason.idMismatch);
    });

    test('file extension outside the content-store list', () {
      for (final ext in ['exe', 'FLAC', '../mp3', '']) {
        expect(
            reasonOf(decodeEdited(
                row('tracks'), (j) => (j['payload'] as Map)['fileExt'] = ext)),
            RejectReason.badExtension,
            reason: ext);
      }
    });

    test('trusted device fingerprint not 64 hex', () {
      expect(
          reasonOf(decodeEdited(row('trusted_devices'),
              (j) => (j['payload'] as Map)['certFingerprint'] = 'abc')),
          RejectReason.badPayload);
    });

    test('unparsable HLC, in the envelope or a field group', () {
      expect(
          reasonOf(decodeEdited(row('playlists'), (j) => j['hlc'] = 'yesterday')),
          RejectReason.badHlc);
      expect(
          reasonOf(decodeEdited(row('tracks'),
              (j) => (j['payload'] as Map)['tagsHlc'] = '12-3-x')),
          RejectReason.badHlc);
    });

    test('an HLC spelled with a sign or 0x, though int.parse reads it', () {
      final h = row('playlists').hlc;
      final id = h.substring(20);
      for (final bad in [
        '+${h.substring(1)}',
        '0x${h.substring(2)}',
        '${h.substring(0, 14)}+${h.substring(15)}',
        '${h.substring(0, 14)}0x${h.substring(16)}',
        '${h.substring(0, 13)}- 0001-$id',
      ]) {
        expect(reasonOf(decodeEdited(row('playlists'), (j) => j['hlc'] = bad)),
            RejectReason.badHlc,
            reason: bad);
        expect(
            reasonOf(decodeEdited(row('tracks'),
                (j) => (j['payload'] as Map)['tagsHlc'] = bad)),
            RejectReason.badHlc,
            reason: bad);
      }
    });

    test('HLC more than 24 h ahead is refused as future', () {
      final ahead = Hlc(_now + kMaxFutureMillis + 1, 0, 'dev-a').toString();
      final edge = Hlc(_now + kMaxFutureMillis, 0, 'dev-a').toString();
      expect(reasonOf(decodeEdited(row('playlists'), (j) => j['hlc'] = ahead)),
          RejectReason.future);
      expect(
          reasonOf(decodeEdited(row('tracks'),
              (j) => (j['payload'] as Map)['tagsHlc'] = ahead)),
          RejectReason.future);
      expect(decodeEdited(row('playlists'), (j) => j['hlc'] = edge),
          isA<ChangeRow>());
    });
  });

  test('payloadHlcs lists the HLCs stored in the payload', () {
    final t = row('tracks');
    final hlcs = ChangeCodec.payloadHlcs(t);
    expect(hlcs, contains(t.payload['hlc']));
    expect(hlcs, contains(t.payload['tagsHlc']));
    expect(hlcs.every((h) => Hlc.tryParse(h) != null), isTrue);
    for (final r in rows) {
      expect(ChangeCodec.payloadHlcs(r), isNotEmpty, reason: r.entity);
    }
  });

  test('a bad row never fails the page', () {
    final good = rows.map((r) => r.toJson()).toList();
    final bad = jsonDecode(jsonEncode(row('tracks').toJson()))
        as Map<String, dynamic>;
    (bad['payload'] as Map)['fileExt'] = 'exe';
    final body = jsonEncode({
      'changes': [good.first, bad, 'junk', ...good.skip(1)],
      'nextAfter': 12,
      'more': false,
    });
    final page = ChangeCodec.decodePage(body, nowMillis: _now);
    expect(page.changes, hasLength(rows.length));
    expect(page.rejected.map((r) => r.reason),
        [RejectReason.badExtension, RejectReason.malformed]);
    expect(page.rejected.first.entity, 'tracks');
    expect(page.nextAfter, 12);
  });

  test('an unreadable envelope throws', () {
    expect(() => ChangeCodec.decodePage('not json', nowMillis: _now),
        throwsFormatException);
    expect(() => ChangeCodec.decodePage('{"changes": []}', nowMillis: _now),
        throwsFormatException);
  });
}
