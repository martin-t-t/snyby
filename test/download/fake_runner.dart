import 'dart:async';

import 'package:snyby/download/process_runner.dart';

/// One scripted program run.
class FakeRun {
  FakeRun({
    this.exitCode = 0,
    this.stdout = const [],
    this.stderr = const [],
    this.effect,
    this.hang = false,
  });

  final int exitCode;
  final List<String> stdout;
  final List<String> stderr;

  /// Runs before the output (e.g. writes the downloaded file).
  final FutureOr<void> Function(List<String> args)? effect;

  /// Never exits on its own: only a cancel or timeout ends it.
  final bool hang;
}

class Call {
  const Call(this.executable, this.arguments);
  final String executable;
  final List<String> arguments;
}

/// A [ProcessRunner] that plays [FakeRun]s from a script, by executable
/// name or in order.
class FakeRunner implements ProcessRunner {
  FakeRunner([List<FakeRun>? script]) : script = script ?? [];

  final List<FakeRun> script;
  final calls = <Call>[];

  @override
  Future<RunResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    Duration? timeout,
    Future<void>? cancel,
    void Function(String line)? onStdout,
    void Function(String line)? onStderr,
  }) async {
    calls.add(Call(executable, List.of(arguments)));
    if (script.isEmpty) throw StateError('unexpected run of $executable');
    final r = script.removeAt(0);
    await r.effect?.call(arguments);
    if (r.hang) {
      final timedOut = Completer<bool>();
      Timer? t;
      if (timeout != null) t = Timer(timeout, () => timedOut.complete(true));
      unawaited(cancel?.then((_) {
        if (!timedOut.isCompleted) timedOut.complete(false);
      }));
      final isTimeout = await timedOut.future;
      t?.cancel();
      return RunResult(
          exitCode: -9,
          stdout: '',
          stderr: '',
          timedOut: isTimeout,
          cancelled: !isTimeout);
    }
    for (final l in r.stdout) {
      onStdout?.call(l);
    }
    for (final l in r.stderr) {
      onStderr?.call(l);
    }
    return RunResult(
        exitCode: r.exitCode,
        stdout: r.stdout.join('\n'),
        stderr: r.stderr.join('\n'));
  }
}
