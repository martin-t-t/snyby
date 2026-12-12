import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/library/cover_cache.dart';

/// A JPEG header saying [w]×[h] (enough for [imageDimensions]).
Uint8List jpegHeader(int w, int h) => Uint8List.fromList([
      0xFF, 0xD8, // SOI
      0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00, // APP0, 2 bytes of data
      0xFF, 0xC0, 0x00, 0x11, 0x08, h >> 8, h & 255, w >> 8, w & 255, 3,
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    ]);

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('snyby_covers_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('imageDimensions', () {
    test('JPEG start-of-frame', () {
      expect(imageDimensions(jpegHeader(544, 300)), (544, 300));
    });

    test('PNG header', () {
      final png = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
        0, 0, 4, 176, 0, 0, 2, 208,
      ];
      expect(imageDimensions(png), (1200, 720));
    });

    test('anything else', () {
      expect(imageDimensions([1, 2, 3]), isNull);
      expect(imageDimensions([0xFF, 0xD8, 0x00, 0x00, 0, 0, 0, 0, 0, 0, 0]),
          isNull);
    });
  });

  test('pickFolderImage prefers cover, folder, front, album, AlbumArt', () {
    expect(pickFolderImage(['01.mp3', 'Folder.JPG', 'cover.png']), 'cover.png');
    expect(pickFolderImage(['01.mp3', 'front.jpeg', 'Folder.jpg']), 'Folder.jpg');
    expect(
        pickFolderImage([
          'AlbumArtSmall.jpg',
          'AlbumArt_{1234}_Large.jpg',
          'notes.txt',
        ]),
        'AlbumArt_{1234}_Large.jpg');
    expect(pickFolderImage(['album.jpg', 'AlbumArtSmall.jpg']), 'album.jpg');
    expect(pickFolderImage(['scan.jpg', 'cover.gif', 'cover.txt']), isNull);
  });

  test('readCoverOf: embedded picture, else the folder image for user folders',
      () {
    final dir = Directory(p.join(tmp.path, 'Album'))..createSync();
    final song = File(p.join(dir.path, '01.mp3'))..writeAsBytesSync([0, 1, 2]);
    File(p.join(dir.path, 'Cover.JPG')).writeAsBytesSync([9, 9, 9]);
    expect(readCoverOf(CoverSource(song.path, inUserFolder: true)), [9, 9, 9]);
    // Store files: only what is embedded.
    expect(readCoverOf(CoverSource(song.path, inUserFolder: false)), isNull);
  });

  group('CoverCache', () {
    late Map<String, Uint8List?> pictures;
    late List<String> reads;
    late List<String> located;

    CoverCache cache({Map<String, String>? paths, CoverFallback? fallback}) =>
        CoverCache(
          dir: Directory(p.join(tmp.path, 'cache')),
          fallback: fallback,
          locate: (hash) async {
            located.add(hash);
            final path = paths == null ? '/music/$hash.mp3' : paths[hash];
            return path == null
                ? null
                : CoverSource(path, inUserFolder: false);
          },
          read: (s) async {
            final hash = p.basenameWithoutExtension(s.path);
            reads.add(hash);
            return pictures[hash];
          },
          resize: (bytes, size) async => bytes,
        );

    setUp(() {
      pictures = {};
      reads = [];
      located = [];
    });

    test('reads a song once, then from disk', () async {
      pictures['a'] = Uint8List.fromList([1, 2, 3]);
      final c = cache();
      final f = await c.thumb('a');
      expect(f!.readAsBytesSync(), [1, 2, 3]);
      expect(await c.thumb('a'), isNotNull);
      expect(reads, ['a']);
      expect(c.peek('a'), (true, f));

      // A new cache (next start) finds it on disk.
      final again = cache();
      expect(again.peek('a'), (false, null));
      expect((await again.thumb('a'))!.readAsBytesSync(), [1, 2, 3]);
      expect(reads, ['a']);
    });

    test('remembers songs without a cover', () async {
      final c = cache();
      expect(await c.thumb('none'), isNull);
      expect(c.peek('none'), (true, null));
      expect(await cache().thumb('none'), isNull);
      expect(reads, ['none']);
    });

    test('a song not on this device is asked again later', () async {
      final c = cache(paths: {});
      expect(await c.thumb('x'), isNull);
      expect(c.peek('x'), (false, null));
      expect(await c.thumb('x'), isNull);
      expect(located, ['x', 'x']);
      expect(reads, isEmpty);
    });

    test('songs of an album share the first cover found', () async {
      pictures['t1'] = Uint8List.fromList([7]);
      pictures['t2'] = Uint8List.fromList([8]);
      final c = cache();
      final key = CoverCache.albumKey('Discovery', '', 'Daft Punk');
      final all = await Future.wait([
        for (final h in ['t1', 't2', 't3', 't4']) c.thumb(h, albumKey: key),
      ]);
      expect(all.map((f) => f!.readAsBytesSync().single), [7, 7, 7, 7]);
      expect(reads, ['t1']);
      expect(c.peek('t9', albumKey: key).$1, isTrue);
    });

    test('a song without a cover takes its album\'s', () async {
      pictures['t2'] = Uint8List.fromList([8]);
      final c = cache();
      final key = CoverCache.albumKey('Discovery', 'Daft Punk', '');
      expect(await c.thumb('t1', albumKey: key), isNull);
      expect((await c.thumb('t2', albumKey: key))!.readAsBytesSync(), [8]);
      expect((await c.thumb('t3', albumKey: key))!.readAsBytesSync(), [8]);
      expect(reads, ['t1', 't2']);
    });

    test('albumThumb takes the first song with a cover', () async {
      pictures['b'] = Uint8List.fromList([5]);
      final c = cache();
      final f = await c.albumThumb([('a', null), ('b', null), ('c', null)]);
      expect(f!.readAsBytesSync(), [5]);
      expect(reads, ['a', 'b']);
    });

    test('invalidate reads the song again', () async {
      pictures['a'] = Uint8List.fromList([1]);
      final c = cache();
      await c.thumb('a');
      pictures['a'] = Uint8List.fromList([2]);
      await c.invalidate('a');
      expect((await c.thumb('a'))!.readAsBytesSync(), [2]);
      expect(reads, ['a', 'a']);
    });

    test('album keys', () {
      expect(CoverCache.albumKey('', 'A', 'B'), isNull);
      expect(CoverCache.albumKey('X', 'A', 'B'),
          CoverCache.albumKey('x ', 'a', 'C'));
      expect(CoverCache.albumKey('X', '', 'B'),
          isNot(CoverCache.albumKey('X', '', 'C')));
    });

    test('full reads the file each time', () async {
      pictures['a'] = Uint8List.fromList([4, 4]);
      final c = cache();
      expect(await c.full('a'), [4, 4]);
      expect(await c.full('a'), [4, 4]);
      expect(reads, ['a', 'a']);
    });

    group('fallback (Music library)', () {
      late Map<String, Uint8List> art;
      late List<(String, int)> asked;
      Future<Uint8List?> fallback(String hash, int size) async {
        asked.add((hash, size));
        return art[hash];
      }

      setUp(() {
        art = {};
        asked = [];
      });

      test('a song not on this device takes its artwork', () async {
        art['x'] = Uint8List.fromList([6, 6]);
        final c = cache(paths: {}, fallback: fallback);
        final f = await c.thumb('x');
        expect(f!.readAsBytesSync(), [6, 6]);
        expect(c.fromFallback('x'), isTrue);
        expect(await c.stored('x'), isTrue);
        expect(asked, [('x', 256)]);
        // Full size for the player.
        expect(await c.full('x'), [6, 6]);
        expect(asked.last, ('x', kFullCoverSize));
        // Kept on disk: the next start does not ask again.
        asked.clear();
        expect(await cache(paths: {}, fallback: fallback).thumb('x'),
            isNotNull);
        expect(asked, isEmpty);
      });

      test('nothing there: asked once per run', () async {
        final c = cache(paths: {}, fallback: fallback);
        expect(await c.thumb('y'), isNull);
        expect(await c.thumb('y'), isNull);
        expect(asked, [('y', 256)]);
        expect(located, ['y', 'y']);
        // A song just found in the Music library is asked again.
        art['y'] = Uint8List.fromList([3]);
        expect(await c.fill(['y']), 1);
        expect((await c.thumb('y'))!.readAsBytesSync(), [3]);
      });

      test('the file\'s own cover comes first', () async {
        pictures['a'] = Uint8List.fromList([1]);
        art['a'] = Uint8List.fromList([2]);
        final c = cache(fallback: fallback);
        expect((await c.thumb('a'))!.readAsBytesSync(), [1]);
        expect(await c.full('a'), [1]);
        expect(asked, isEmpty);
        expect(await c.fill(['a']), 0);
        expect(asked, isEmpty);
      });

      test('a file without a cover takes the artwork', () async {
        expect(await cache().thumb('b'), isNull);
        art['b'] = Uint8List.fromList([4]);
        final c = cache(fallback: fallback);
        expect((await c.thumb('b'))!.readAsBytesSync(), [4]);
        expect(File(p.join(tmp.path, 'cache', 'b.none')).existsSync(), isFalse);
      });
    });

    group('put', () {
      test('keeps a cover for a song without one, full size too', () async {
        final c = cache(paths: {});
        expect(await c.put('x', Uint8List.fromList([8, 8])), isTrue);
        expect(c.peek('x').$2!.readAsBytesSync(), [8, 8]);
        expect(await c.full('x'), [8, 8]);
        // The next start too.
        expect((await cache(paths: {}).thumb('x'))!.readAsBytesSync(), [8, 8]);
        // Never over it.
        expect(await c.put('x', Uint8List.fromList([9])), isFalse);
        expect((await c.thumb('x'))!.readAsBytesSync(), [8, 8]);
      });

      test('never over the cover of the song\'s file', () async {
        pictures['a'] = Uint8List.fromList([1]);
        final c = cache();
        expect(await c.put('a', Uint8List.fromList([9])), isFalse);
        expect((await c.thumb('a'))!.readAsBytesSync(), [1]);
        expect(await c.full('a'), [1]);
      });

      test('a file without a cover takes it', () async {
        final c = cache();
        expect(await c.thumb('n'), isNull);
        expect(await c.put('n', Uint8List.fromList([5]), keepFull: false),
            isTrue);
        expect((await c.thumb('n'))!.readAsBytesSync(), [5]);
        // Not kept full size: the player shows the thumbnail.
        expect(await c.full('n'), [5]);
        await c.invalidate('n');
        expect(await c.stored('n'), isFalse);
      });
    });

    group('choose', () {
      test('comes before the file\'s cover, until unchoose', () async {
        pictures['a'] = Uint8List.fromList([1]);
        final c = cache();
        expect((await c.thumb('a'))!.readAsBytesSync(), [1]);
        expect(await c.chosen('a'), isFalse);

        expect(await c.choose('a', Uint8List.fromList([7, 7])), isTrue);
        expect(await c.chosen('a'), isTrue);
        expect(c.peek('a').$2!.readAsBytesSync(), [7, 7]);
        expect((await c.thumb('a'))!.readAsBytesSync(), [7, 7]);
        expect(await c.full('a'), [7, 7]);
        expect(await c.hasCover('a'), isTrue);
        // The file is left as it is.
        expect(await c.fileCover('a'), [1]);
        // The next start too.
        final next = cache();
        expect((await next.thumb('a'))!.readAsBytesSync(), [7, 7]);
        expect(await next.full('a'), [7, 7]);
        // Automatic fills never replace it.
        expect(await next.put('a', Uint8List.fromList([9])), isFalse);
        expect((await next.thumb('a'))!.readAsBytesSync(), [7, 7]);

        await next.unchoose('a');
        expect(await next.chosen('a'), isFalse);
        expect((await next.thumb('a'))!.readAsBytesSync(), [1]);
        expect(await next.full('a'), [1]);
      });

      test('over a cover kept by put, which comes back after', () async {
        final c = cache(paths: {});
        expect(await c.put('x', Uint8List.fromList([8])), isTrue);
        expect(await c.choose('x', Uint8List.fromList([5]), keepFull: false),
            isTrue);
        expect((await c.thumb('x'))!.readAsBytesSync(), [5]);
        // Not kept full size: the player shows its thumbnail.
        expect(await c.full('x'), [5]);
        await c.unchoose('x');
        expect((await c.thumb('x'))!.readAsBytesSync(), [8]);
        expect(await c.full('x'), [8]);
      });

      test('a picture that cannot be read is not kept', () async {
        final c = CoverCache(
          dir: Directory(p.join(tmp.path, 'cache')),
          locate: (_) async => null,
          resize: (_, _) async => null,
        );
        expect(await c.choose('z', Uint8List.fromList([1])), isFalse);
        expect(await c.chosen('z'), isFalse);
      });
    });
  });
}
