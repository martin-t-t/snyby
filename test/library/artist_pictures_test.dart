import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:snyby/catalog/ytmusic.dart';
import 'package:snyby/download/fetcher.dart';
import 'package:snyby/library/artist_pictures.dart';

class _Fetcher implements Fetcher {
  final asked = <String>[];
  @override
  Future<String> getText(Uri uri, {int? maxBytes}) => throw UnimplementedError();
  @override
  Future<String> download(Uri uri, File into,
      {void Function(int received, int? total)? onProgress,
      int? maxBytes}) async {
    asked.add('$uri');
    await into.writeAsBytes([1, 2, 3]);
    return '';
  }
}

CatalogArtist _artist(String name, [String? url]) => CatalogArtist(
    browseId: 'UC_$name',
    name: name,
    thumbnails: [if (url != null) Thumbnail(url, 240, 240)]);

void main() {
  late Directory tmp;
  late _Fetcher fetcher;
  late List<String> lookups;
  late List<CatalogArtist> Function(String) answer;
  var now = DateTime(2026, 12, 10);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pictures');
    fetcher = _Fetcher();
    lookups = [];
    answer = (_) => [];
    now = DateTime(2026, 12, 10);
  });
  tearDown(() => tmp.delete(recursive: true));

  ArtistPictures pictures() => ArtistPictures(
        dir: Directory(p.join(tmp.path, 'artist_pictures')),
        lookup: (name) async {
          lookups.add(name);
          return answer(name);
        },
        fetcher: fetcher,
        now: () => now,
      );

  test('the catalog artist with the same name gives the picture, kept on disk',
      () async {
    answer = (_) => [
          _artist('Kensuke Ushio Tribute', 'https://img/other'),
          _artist('Kensuke Ushio', 'https://img/ushio'),
        ];
    final file = await pictures().picture('kensuke ushio');
    expect(file, isNotNull);
    expect(await file!.readAsBytes(), [1, 2, 3]);
    expect(fetcher.asked, ['https://img/ushio']);

    // A later launch finds it on disk: no search, no download.
    final again = await pictures().picture('Kensuke Ushio');
    expect(again!.path, file.path);
    expect(lookups, ['kensuke ushio']);
    expect(fetcher.asked, hasLength(1));
  });

  test('no artist of that name: the initial stays, asked again later',
      () async {
    answer = (_) => [_artist('CHANMINA fan club', 'https://img/x')];
    expect(await pictures().picture('CHANMINA'), isNull);
    expect(await pictures().picture('CHANMINA'), isNull);
    expect(lookups, hasLength(1));
    expect(fetcher.asked, isEmpty);

    now = now.add(const Duration(days: 15));
    answer = (_) => [_artist('Chanmina', 'https://img/chanmina')];
    expect(await pictures().picture('CHANMINA'), isNotNull);
    expect(lookups, hasLength(2));
  });

  test('a failed search is retried, and the same name is asked once at a time',
      () async {
    final pics = pictures();
    answer = (_) => throw const SocketException('offline');
    expect(await pics.picture('10-FEET'), isNull);
    answer = (_) => [_artist('10-FEET', 'https://img/10feet')];
    final both = await Future.wait(
        [pics.picture('10-FEET'), pics.picture('10-feet')]);
    expect(both.every((f) => f != null), isTrue);
    expect(lookups, hasLength(2));
  });

  test('no name, no search', () async {
    expect(await pictures().picture('  '), isNull);
    expect(lookups, isEmpty);
  });

  test('normalizeArtistName ignores case, spaces and punctuation', () {
    expect(normalizeArtistName('KENSUKE-USHIO'), 'kensukeushio');
    expect(normalizeArtistName('Kensuke Ushio'), 'kensukeushio');
    expect(normalizeArtistName('潮 京輔'), '潮京輔');
  });
}
