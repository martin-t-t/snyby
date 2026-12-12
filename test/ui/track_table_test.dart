import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/data/db/database.dart';
import 'package:snyby/ui/widgets/track_table.dart';

Track _t(String id, String title, String artist, String album, int addedAt,
        int durationMs) =>
    Track(
        id: id, hlc: 'h', deleted: false, contentHash: id, mediaKind: 'audio',
        fileExt: 'mp3', fileSize: 1, addedAt: addedAt, durationMs: durationMs,
        tagsHlc: 'h', title: title, artist: artist, album: album,
        albumArtist: '', genre: '');

void main() {
  final tracks = [
    _t('1', 'O.R.', '10-FEET', 'Slam Dunk', 300, 119000),
    _t('2', 'flashforward', 'Kensuke Ushio', 'Chainsaw Man', 100, 45000),
    _t('3', 'Zone Press', '10-FEET', 'Slam Dunk', 200, 99000),
  ];
  List<String> ids(TrackSort s) => [for (final t in s.apply(tracks)) t.id];

  test('no sort keeps the library order', () {
    expect(ids(TrackSort.none), ['1', '2', '3']);
  });

  test('text columns sort A to Z, case aside, then Z to A', () {
    expect(ids(const TrackSort(SortKey.title)), ['2', '1', '3']);
    expect(ids(const TrackSort(SortKey.title, descending: true)),
        ['3', '1', '2']);
    // Same artist: ties go by title.
    expect(ids(const TrackSort(SortKey.artist)), ['1', '3', '2']);
    expect(ids(const TrackSort(SortKey.album)), ['2', '1', '3']);
  });

  test('date added and time sort by value', () {
    expect(ids(const TrackSort(SortKey.added)), ['2', '3', '1']);
    expect(ids(const TrackSort(SortKey.added, descending: true)),
        ['1', '3', '2']);
    expect(ids(const TrackSort(SortKey.time)), ['2', '3', '1']);
  });

  test('clicking a header sorts, clicking again flips', () {
    final a = TrackSort.none.clicked(SortKey.title);
    expect((a.key, a.descending), (SortKey.title, false));
    final b = a.clicked(SortKey.title);
    expect((b.key, b.descending), (SortKey.title, true));
    // The date starts with the newest.
    final c = b.clicked(SortKey.added);
    expect((c.key, c.descending), (SortKey.added, true));
    expect(c.clicked(SortKey.added).descending, isFalse);
  });

  test('formatAddedDate', () {
    expect(formatAddedDate(DateTime(2026, 3, 7).millisecondsSinceEpoch),
        '7 Mar 2026');
  });

  test('the Tracks order is saved and read back', () {
    for (final s in [
      TrackSort.none,
      const TrackSort(SortKey.added, descending: true),
      const TrackSort(SortKey.title),
    ]) {
      final back = TracksSortPref.decode(TracksSortPref.encode(s))!;
      expect((back.key, back.descending), (s.key, s.descending));
    }
    expect(TracksSortPref.decode(null), isNull);
    expect(TracksSortPref.decode('nope:asc'), isNull);
    expect(TracksSortPref.decode('broken'), isNull);
  });
}
