import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/app/background_work.dart';

import 'fake_background_host.dart';

void main() {
  late FakeBackgroundHost host;
  late DateTime now;
  late BackgroundWork work;
  late int ended;

  setUp(() {
    host = FakeBackgroundHost();
    now = DateTime.utc(2026, 12, 29);
    ended = 0;
    work = BackgroundWork(host: host, now: () => now)..onEnded = () => ended++;
  });

  Future<void> pass(WidgetTester t, Duration d) async {
    now = now.add(d);
    await t.pump(d);
  }

  const s = Duration(seconds: 1);

  testWidgets('short work never shows a notification', (t) async {
    work.set('songs', label: 'Downloading One');
    await pass(t, s);
    work.set('songs', label: null);
    await pass(t, s * 20);
    expect(host.calls, isEmpty);
    work.dispose();
  });

  testWidgets('lasting work starts, says what it does, then stops',
      (t) async {
    work.set('songs', label: 'Downloading One');
    await pass(t, s * 4);
    work.set('episodes', label: 'Downloading an episode');
    work.set('songs', label: null);
    work.set('episodes', label: null);
    await pass(t, s * 5);
    expect(work.running, isTrue, reason: 'it lingers');
    await pass(t, s * 6);
    expect(host.calls, [
      'start Downloading One',
      'update Downloading One · Downloading an episode',
      'update Downloading an episode',
      'stop',
    ]);
    expect(ended, 1);
    work.dispose();
  });

  testWidgets('work that comes back in time keeps it running', (t) async {
    work.set('songs', label: 'Downloading One');
    await pass(t, s * 4);
    work.set('songs', label: null);
    await pass(t, s * 5);
    work.set('songs', label: 'Downloading Two');
    await pass(t, s * 20);
    expect(host.calls, ['start Downloading One', 'update Downloading Two']);
    work.dispose();
  });

  testWidgets('leaving the screen starts it at once', (t) async {
    work.set('songs', label: 'Downloading One');
    work.leaving();
    await t.pump();
    expect(host.calls, ['start Downloading One']);
    work.dispose();
  });

  testWidgets('refused by Android: asked again only on the screen',
      (t) async {
    host.allow = false;
    work.set('episodes', label: 'Downloading an episode');
    await pass(t, s * 4);
    work.setVisible(false);
    work.set('episodes', label: 'Downloading an episode (2%)', progress: 2);
    await pass(t, s * 60);
    expect(host.calls, hasLength(1));
    expect(await work.keeps('episodes'), isFalse);
    host.allow = true;
    work.setVisible(true);
    await pass(t, s * 4);
    expect(work.running, isTrue);
    work.dispose();
  });

  testWidgets('nothing to keep alive without that work', (t) async {
    work.set('songs', label: 'Downloading One');
    expect(await work.keeps('episodes'), isFalse);
    expect(host.calls, isEmpty);
    work.dispose();
  });

  testWidgets('in the background, work that does not move ends it',
      (t) async {
    work.set('episodes', label: 'Downloading an episode', progress: 0);
    await pass(t, s * 4);
    await pass(t, const Duration(minutes: 20));
    expect(work.running, isTrue, reason: 'on the screen it may wait');
    work.setVisible(false);
    await pass(t, const Duration(minutes: 10));
    work.set('episodes', label: 'Downloading an episode', progress: 5);
    await pass(t, const Duration(minutes: 10));
    expect(work.running, isTrue, reason: 'it moved');
    await pass(t, const Duration(minutes: 6));
    await pass(t, s * 11);
    expect(work.running, isFalse);
    expect(ended, 1);
    work.dispose();
  });

  testWidgets('ended by Android (6 hours a day)', (t) async {
    work.set('episodes', label: 'Downloading an episode');
    await pass(t, s * 4);
    work.setVisible(false);
    host.stopped!();
    expect(work.running, isFalse);
    expect(ended, 1);
    await pass(t, s * 60);
    expect(host.calls, hasLength(1), reason: 'not started again');
    work.dispose();
  });

  testWidgets('run lasts as long as its body, also when it fails',
      (t) async {
    final c = Completer<int>();
    final r = work.run('Syncing', () => c.future);
    await pass(t, s * 4);
    expect(host.calls, ['start Syncing']);
    unawaited(expectLater(r, throwsStateError));
    c.completeError(StateError('lost'));
    await t.pump();
    await pass(t, s * 11);
    expect(host.calls.last, 'stop');
    work.dispose();
  });

  testWidgets('the Android channel', (t) async {
    const channel = MethodChannel('snyby/background_work');
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      calls.add('${call.method} ${call.arguments}');
      return call.method == 'start' ? true : null;
    });
    final host = AndroidBackgroundHost();
    var stopped = false;
    host.onStopped = () => stopped = true;
    expect(await host.start('a'), isTrue);
    await host.update('b');
    await host.stop();
    expect(calls, ['start a', 'update b', 'stop null']);
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('stopped')),
        (_) {});
    expect(stopped, isTrue);
  });
}
