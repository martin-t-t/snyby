import 'package:snyby/app/background_work.dart';

class FakeBackgroundHost implements BackgroundHost {
  final calls = <String>[];
  bool allow = true;
  void Function()? stopped;

  @override
  Future<bool> start(String text) async {
    calls.add('start $text');
    return allow;
  }

  @override
  Future<void> update(String text) async => calls.add('update $text');

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  set onStopped(void Function() f) => stopped = f;
}
