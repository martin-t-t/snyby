import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/phone_torrent_engine.dart';
import 'package:snyby/anime/release_name.dart';
import 'package:snyby/core/ids.dart';

/// Names that come from other devices or from torrents, used as paths.
void main() {
  test('a synced id names a folder only if it stays a folder name', () {
    expect(isSafeId(newId()), isTrue);
    for (final bad in [
      '',
      '..',
      '.',
      r'..\..\Documents',
      '../x',
      r'C:\Users\me',
      '/etc',
      'a b',
      'x' * 65,
    ]) {
      expect(isSafeId(bad), isFalse, reason: bad);
    }
  });

  test('only video files are served or deleted as episodes', () {
    expect(isVideoPath(r'D:\Anime\Show\Show - 01.mkv'), isTrue);
    expect(isVideoPath('/var/Anime/7/ep.MP4'), isTrue);
    for (final bad in [
      r'C:\Users\me\.ssh\id_rsa',
      r'C:\Users\me\AppData\Roaming\snyby\snyby.db',
      '/x/.mkv',
      r'C:\x\file.txt::$DATA',
      'mkv',
    ]) {
      expect(isVideoPath(bad), isFalse, reason: bad);
    }
  });

  test('a torrent naming files outside its folder is refused', () {
    expect(unsafeTorrentPath('Show: Season 2', ['Show: Season 2/01.mkv']),
        isNull);
    expect(unsafeTorrentPath('Show', ['Show/../../Library/snyby.db']),
        'Show/../../Library/snyby.db');
    expect(unsafeTorrentPath('..', ['../x.mkv']), '..');
    expect(unsafeTorrentPath('Show', ['/etc/x']), '/etc/x');
    expect(unsafeTorrentPath('Show', [r'Show\..\..\x']), r'Show\..\..\x');
    expect(unsafeTorrentPath('', ['x.mkv']), '');
  });
}
