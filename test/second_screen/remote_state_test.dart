import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/second_screen/remote_state.dart';

void main() {
  test('a state goes through JSON unchanged', () {
    const s = RemoteState(
      mode: RemoteMode.episode,
      title: 'Episode 7',
      subtitle: 'A show',
      coverPath: '/tmp/c.img',
      position: Duration(seconds: 61),
      duration: Duration(minutes: 24),
      playing: true,
      volume: 0.5,
      upNext: ['B', 'C'],
      shuffle: true,
      repeat: 'one',
      audio: [RemoteOption('1', 'Japanese', selected: true)],
      subtitles: [RemoteOption('no', 'Off'), RemoteOption('2', 'English')],
      hasNext: true,
    );
    final back = RemoteState.decode(s.encode());
    expect(back.mode, RemoteMode.episode);
    expect(back.title, 'Episode 7');
    expect(back.subtitle, 'A show');
    expect(back.coverPath, '/tmp/c.img');
    expect(back.position, const Duration(seconds: 61));
    expect(back.duration, const Duration(minutes: 24));
    expect(back.playing, isTrue);
    expect(back.volume, 0.5);
    expect(back.upNext, ['B', 'C']);
    expect(back.shuffle, isTrue);
    expect(back.repeat, 'one');
    expect(back.audio, s.audio);
    expect(back.subtitles, s.subtitles);
    expect(back.hasNext, isTrue);
  });

  test('an old, partial or broken message still decodes', () {
    final partial = RemoteState.decode(
        '{"mode":"music","title":"A","volume":7,"upNext":["B",3],'
        '"audio":[{"id":1}],"repeat":"sometimes","future":true}');
    expect(partial.mode, RemoteMode.music);
    expect(partial.title, 'A');
    expect(partial.volume, 1);
    expect(partial.upNext, ['B']);
    expect(partial.audio, isEmpty);
    expect(partial.repeat, 'off');
    expect(partial.coverPath, isNull);

    expect(RemoteState.decode('not json').mode, RemoteMode.idle);
    expect(RemoteState.decode('[1]').mode, RemoteMode.idle);
    expect(RemoteState.decode('{"mode":"karaoke"}').mode, RemoteMode.idle);
  });

  test('commands go through JSON; unknown ones are dropped', () {
    final c = RemoteCommand.decode(
        const RemoteCommand(RemoteAction.seekBy, value: -10).encode())!;
    expect(c.action, RemoteAction.seekBy);
    expect(c.value, -10);
    final o = RemoteCommand.decode(
        const RemoteCommand(RemoteAction.subtitle, option: 'no').encode())!;
    expect(o.option, 'no');
    expect(RemoteCommand.decode('{"action":"dance"}'), isNull);
    expect(RemoteCommand.decode('nope'), isNull);
  });
}
