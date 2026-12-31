import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/video/phone_background.dart';
import 'package:snyby/app/background_work.dart';

import '../app/fake_background_host.dart';

void main() {
  late List<String> calls;
  late bool wifi;
  late FakeBackgroundHost host;

  setUp(() {
    calls = [];
    wifi = true;
    host = FakeBackgroundHost();
  });

  PhoneEpisodesInBackground episodes(BackgroundWork? work) {
    final e = PhoneEpisodesInBackground(
      hold: (h) => calls.add('hold $h'),
      resume: () async => calls.add('resume'),
      suspend: () async => calls.add('suspend'),
      onWifi: () async => wifi,
      work: work,
    );
    work?.onEnded = e.ended;
    return e;
  }

  BackgroundWork busy() => BackgroundWork(host: host)
    ..set(PhoneEpisodesInBackground.workName, label: 'Downloading');

  testWidgets('iPhone: saved and stopped, then on again', (t) async {
    final e = episodes(null);
    await e.hidden();
    await e.hidden(); // hidden, then paused
    expect(calls, ['hold true', 'suspend']);
    e.shown();
    expect(calls, ['hold true', 'suspend', 'hold false', 'resume']);
  });

  testWidgets('Android: goes on in the background', (t) async {
    final work = busy();
    final e = episodes(work);
    await e.hidden();
    await t.pump(const Duration(seconds: 30));
    expect(calls, isEmpty);
    expect(work.running, isTrue);
    e.shown();
    work.dispose();
  });

  testWidgets('Android: stops when nothing downloads, or when refused',
      (t) async {
    final idle = BackgroundWork(host: host);
    await episodes(idle).hidden();
    expect(calls, ['hold true', 'suspend']);
    idle.dispose();
    calls.clear();
    host.allow = false;
    final work = busy();
    await episodes(work).hidden();
    expect(calls, ['hold true', 'suspend']);
    work.dispose();
  });

  testWidgets('Android: waits for Wi-Fi, and goes on when it is back',
      (t) async {
    final work = busy();
    final e = episodes(work);
    wifi = false;
    await e.hidden();
    expect(calls, ['hold true', 'suspend']);
    await t.pump(const Duration(seconds: 10));
    expect(calls, hasLength(2));
    wifi = true;
    await t.pump(const Duration(seconds: 10));
    expect(calls.skip(2), ['hold false', 'resume']);
    e.shown();
    work.dispose();
  });

  testWidgets('Android ends the service: saved and stopped', (t) async {
    final work = busy();
    final e = episodes(work);
    await e.hidden();
    host.stopped!();
    await t.pump(const Duration(seconds: 30));
    expect(calls, ['hold true', 'suspend']);
    e.shown();
    work.dispose();
  });
}
