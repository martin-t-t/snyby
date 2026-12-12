import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/player/playlist_edit.dart';

void main() {
  const abc = ['a', 'b', 'c'];

  test('the same playlist: nothing to do', () {
    expect(playlistEdit(abc, 1, abc, 1), isA<PlaylistSame>());
  });

  test('songs added at the end are appended, nothing reloaded', () {
    final e = playlistEdit(abc, 1, [...abc, 'd', 'e'], 1);
    expect(e, isA<PlaylistAppend>().having((a) => a.from, 'from', 3));
  });

  test('one song taken out (not the one playing) is removed in place', () {
    expect(playlistEdit(abc, 2, ['b', 'c'], 1),
        isA<PlaylistRemove>().having((r) => r.at, 'at', 0));
    expect(playlistEdit(abc, 0, ['a', 'b'], 0),
        isA<PlaylistRemove>().having((r) => r.at, 'at', 2));
  });

  test('anything else is built again', () {
    // The song playing goes.
    expect(playlistEdit(abc, 1, ['a', 'c'], 1), isNull);
    // Moved, inserted in the middle, shuffled.
    expect(playlistEdit(abc, 0, ['a', 'c', 'b'], 0), isNull);
    expect(playlistEdit(abc, 0, ['a', 'x', 'b', 'c'], 0), isNull);
    // The playing entry moved.
    expect(playlistEdit(abc, 0, [...abc, 'd'], 1), isNull);
    // Nothing known of what mpv holds.
    expect(playlistEdit(const [], -1, abc, 0), isNull);
    expect(playlistEdit(abc, 0, ['a', 'b'], 1), isNull);
  });
}
