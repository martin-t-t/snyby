import 'package:logging/logging.dart';

/// Runs [steps] together before SnyBy quits, each for [limit] at most. None
/// fails the quit; the log names the ones that failed or took too long.
Future<void> stopAll(Map<String, Future<void> Function()> steps,
    {required Logger log, Duration limit = const Duration(seconds: 3)}) async {
  await Future.wait([
    for (final MapEntry(key: name, value: step) in steps.entries)
      () async {
        try {
          await step().timeout(limit);
        } on Object catch (e) {
          log.info('$name did not stop cleanly: $e');
        }
      }(),
  ]);
}
