import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/core/cover_url.dart';

void main() {
  group('hdCoverCandidates', () {
    test('Google image links ask for 1200 px first', () {
      expect(
          hdCoverCandidates(
              'https://lh3.googleusercontent.com/abc_DEF-1=w120-h120-l90-rj'),
          [
            'https://lh3.googleusercontent.com/abc_DEF-1=w1200-h1200-l90-rj',
            'https://lh3.googleusercontent.com/abc_DEF-1=w120-h120-l90-rj',
          ]);
      expect(hdCoverCandidates('https://yt3.ggpht.com/xyz=s88-c-k'), [
        'https://yt3.ggpht.com/xyz=w1200-h1200-l90-rj',
        'https://yt3.ggpht.com/xyz=s88-c-k',
      ]);
    });

    test('a Google link without a size suffix gets one', () {
      expect(hdCoverCandidates('https://lh3.googleusercontent.com/abc'), [
        'https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj',
        'https://lh3.googleusercontent.com/abc',
      ]);
    });

    test('an HD link is not asked twice', () {
      const hd = 'https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj';
      expect(hdCoverCandidates(hd), [hd]);
    });

    test('video thumbnails: maxresdefault, then hqdefault', () {
      expect(
          hdCoverCandidates(
              'https://i.ytimg.com/vi/dQw4w9WgXcQ/sddefault.jpg?sqp=-oaymwE&rs=AOn4'),
          [
            'https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg',
            'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
            'https://i.ytimg.com/vi/dQw4w9WgXcQ/sddefault.jpg?sqp=-oaymwE&rs=AOn4',
          ]);
    });

    test('other links are kept as they are', () {
      const caa = 'https://coverartarchive.org/release/x/front-500';
      expect(hdCoverCandidates(caa), [caa]);
      expect(hdCoverCandidates('not a url'), ['not a url']);
    });

    test('every candidate of an allowed link is allowed', () {
      for (final url in [
        'https://lh3.googleusercontent.com/abc=w60-h60',
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
      ]) {
        expect(hdCoverCandidates(url).every(isAllowedCoverUrl), isTrue);
      }
    });
  });

  test('videoThumbnailId', () {
    expect(videoThumbnailId('https://i.ytimg.com/vi/dQw4w9WgXcQ/hq720.jpg'),
        'dQw4w9WgXcQ');
    expect(
        videoThumbnailId('https://i.ytimg.com/vi_webp/dQw4w9WgXcQ/x.webp'),
        'dQw4w9WgXcQ');
    expect(videoThumbnailId('https://lh3.googleusercontent.com/vi/a/b'), isNull);
    expect(videoThumbnailId('https://i.ytimg.com/an_webp/x/y.webp'), isNull);
  });
}
