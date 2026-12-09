import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/library/store_names.dart';

void main() {
  const root = r'D:\Music';

  List<String> seg(StoreName n, {String ext = 'mp3', int copy = 1}) =>
      n.segments(root, ext, copy: copy);

  test('album artist first, then artist; numbers only when known', () {
    expect(
        seg(const StoreName(
            title: 'Song',
            artist: 'Feat',
            albumArtist: 'Band',
            album: 'Record',
            trackNo: 3)),
        ['Band', 'Record', '03 Song.mp3']);
    expect(seg(const StoreName(title: 'Song', artist: 'Solo')),
        ['Solo', 'Unknown album', 'Song.mp3']);
    expect(seg(const StoreName(title: '  ')),
        ['Unknown artist', 'Unknown album', 'Untitled.mp3']);
  });

  test('disc prefix from disc 2, copies numbered', () {
    const n = StoreName(title: 'T', artist: 'A', album: 'B', trackNo: 7, discNo: 2);
    expect(seg(n).last, '2-07 T.mp3');
    expect(seg(const StoreName(title: 'T', trackNo: 7, discNo: 1)).last,
        '07 T.mp3');
    expect(seg(n, copy: 2).last, '2-07 T (2).mp3');
    expect(seg(n, ext: 'FLAC').last, '2-07 T.flac');
  });

  test('Windows-reserved characters, control characters, trailing dots', () {
    expect(sanitizeSegment('AC/DC', fallback: 'x'), 'AC_DC');
    expect(sanitizeSegment(r'a<b>c:d"e\f|g?h*i', fallback: 'x'),
        'a_b_c_d_e_f_g_h_i');
    expect(sanitizeSegment('tab\there\u0000', fallback: 'x'), 'tab_here_');
    expect(sanitizeSegment('  Mr. Big...  ', fallback: 'x'), 'Mr. Big');
    expect(sanitizeSegment('...', fallback: 'x'), 'x');
    expect(sanitizeSegment('', fallback: 'x'), 'x');
    // Not reserved: kept as they are.
    expect(sanitizeSegment('Kanon – Last Regrets／ Kaze', fallback: 'x'),
        'Kanon – Last Regrets／ Kaze');
    expect(sanitizeSegment('[KSLA-0026] 東方', fallback: 'x'),
        '[KSLA-0026] 東方');
  });

  test('device names get a prefix', () {
    for (final n in ['CON', 'con', 'Nul', 'COM1', 'lpt9', 'AUX.mp3', 'PRN ']) {
      expect(sanitizeSegment(n, fallback: 'x'), startsWith('_'), reason: n);
    }
    expect(sanitizeSegment('Console', fallback: 'x'), 'Console');
    expect(sanitizeSegment('COM10', fallback: 'x'), 'COM10');
  });

  test('long names are cut, whole paths stay under the limit', () {
    final long = StoreName(
        title: 'T' * 300, artist: 'A' * 300, album: 'B' * 300, trackNo: 1);
    final s = seg(long);
    expect(s[0].length, lessThanOrEqualTo(60));
    expect(s[1].length, lessThanOrEqualTo(60));
    final full = [root, ...long.segments(root, 'flac', copy: 99)].join(r'\');
    expect(full.length, lessThan(StoreName.maxPath));

    final deep = r'D:\' + 'x' * 150;
    final d = [deep, ...long.segments(deep, 'flac', copy: 99)].join(r'\');
    expect(d.length, lessThan(StoreName.maxPath));
  });

  test('cutting never splits a character or leaves a trailing dot', () {
    expect(truncateSegment('ab😀', 3), 'ab');
    expect(truncateSegment('ab. cd', 4), 'ab');
    expect(truncateSegment('abc', 5), 'abc');
  });
}
