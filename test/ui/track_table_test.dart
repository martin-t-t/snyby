import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/ui/widgets/track_table.dart';

Track _t(String id, String title, String artist, String album, int addedAt) =>
    Track(
        id: id, hlc: 'h', deleted: false, contentHash: id, mediaKind: 'audio',
        fileExt: 'mp3', fileSize: 1, addedAt: addedAt, durationMs: 0,
        tagsHlc: 'h', title: title, artist: artist, album: album,
        albumArtist: '', genre: '');

void main() {
  final now = DateTime(2026, 12, 10, 12);
  final day = const Duration(days: 1).inMilliseconds;
  final ms = now.millisecondsSinceEpoch;
  final tracks = [
    _t('1', 'O.R.', '10-FEET', 'The First Slam Dunk', ms - day ~/ 2),
    _t('2', 'Flashforward', 'Kensuke Ushio', 'Chainsaw Man', ms - 3 * day),
    _t('3', 'Zone Press', '10-FEET', 'The First Slam Dunk', ms - 60 * day),
  ];
  List<String> ids(TrackFilters f) =>
      [for (final t in f.apply(tracks, now: now)) t.id];

  test('no filter keeps every track', () {
    expect(ids(TrackFilters.none), ['1', '2', '3']);
  });

  test('text filters match a part of the column, case aside', () {
    expect(ids(const TrackFilters(artist: '10-feet')), ['1', '3']);
    expect(ids(const TrackFilters(title: 'press')), ['3']);
    expect(ids(const TrackFilters(album: 'slam', title: 'o.r')), ['1']);
    expect(ids(const TrackFilters(album: '  chainsaw ')), ['2']);
  });

  test('date added filter keeps the recent ones', () {
    expect(ids(const TrackFilters(added: AddedWithin.day)), ['1']);
    expect(ids(const TrackFilters(added: AddedWithin.week)), ['1', '2']);
    expect(ids(const TrackFilters(added: AddedWithin.year)), ['1', '2', '3']);
  });

  test('withText / withAdded change one filter only', () {
    final f = const TrackFilters(artist: 'a')
        .withText(TrackColumn.title, 'b')
        .withAdded(AddedWithin.month);
    expect((f.title, f.artist, f.album, f.added),
        ('b', 'a', '', AddedWithin.month));
    expect(f.withAdded(null).added, isNull);
    expect(TrackFilters.none.isEmpty, isTrue);
  });

  test('formatAddedDate', () {
    expect(formatAddedDate(DateTime(2026, 3, 7).millisecondsSinceEpoch),
        '7 Mar 2026');
  });
}
