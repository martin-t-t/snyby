import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Result of running an external program.
class RunResult {
  const RunResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    this.timedOut = false,
    this.cancelled = false,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;
  final bool cancelled;

  bool get ok => exitCode == 0 && !timedOut && !cancelled;
}

/// Runs external programs (yt-dlp, ffmpeg, slskd…).
///
/// Arguments are passed as an argv list, never through a shell, so nothing
/// in a song title or URL can be interpreted as a command.
abstract interface class ProcessRunner {
  Future<RunResult> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? environment,
    Duration? timeout,
    Future<void>? cancel,
    void Function(String line)? onStdout,
    void Function(String line)? onStderr,
  });
}

class IoProcessRunner implements ProcessRunner {
  const IoProcessRunner();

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
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
      runInShell: false,
    );
    final out = StringBuffer();
    final err = StringBuffer();
    Future<void> pump(Stream<List<int>> s, StringBuffer buf,
            void Function(String)? onLine) =>
        s
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .forEach((line) {
          buf.writeln(line);
          onLine?.call(line);
        });
    final pumps = Future.wait(
        [pump(process.stdout, out, onStdout), pump(process.stderr, err, onStderr)]);

    var timedOut = false;
    var cancelled = false;
    // Once it exited, its pid may belong to another program: never kill it.
    var exited = false;
    Timer? timer;
    if (timeout != null) {
      timer = Timer(timeout, () {
        timedOut = true;
        unawaited(killTree(process));
      });
    }
    if (cancel != null) {
      unawaited(cancel.then((_) {
        if (exited) return null;
        cancelled = true;
        return killTree(process);
      }));
    }
    final code = await process.exitCode;
    exited = true;
    timer?.cancel();
    await pumps;
    return RunResult(
      exitCode: code,
      stdout: out.toString(),
      stderr: err.toString(),
      timedOut: timedOut,
      cancelled: cancelled && !timedOut,
    );
  }

  /// Kills [process] and everything it started.
  static Future<void> killTree(Process process) async {
    try {
      if (Platform.isWindows) {
        await Process.run(
            'taskkill', ['/PID', '${process.pid}', '/T', '/F'],
            runInShell: false);
      } else {
        await Process.run('pkill', ['-KILL', '-P', '${process.pid}'],
            runInShell: false);
        process.kill(ProcessSignal.sigkill);
      }
    } on Object {
      process.kill(ProcessSignal.sigkill);
    }
  }
}
