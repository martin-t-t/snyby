import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../app/updates.dart';
import '../../core/device_kind.dart';
import '../../core/version.dart';
import '../../providers.dart';
import '../whats_new.dart';
import '../widgets/uv_widgets.dart';

final _log = Logger('updates');

/// Opens a release page in the browser: SnyBy's pages on GitHub only.
Future<void> openReleasePage(Uri url) async {
  if (!Platform.isWindows) return;
  try {
    await Process.start(
        'explorer.exe', [UpdateService.releasePage(url).toString()]);
  } on Object catch (e) {
    _log.warning('could not open the release page: $e');
  }
}

/// Runs [UpdateService.install] and reports failures (banner and Settings):
/// whatever goes wrong ends in an [UpdateException], after a message.
Future<void> installUpdate(BuildContext context, WidgetRef ref,
    AvailableUpdate u, void Function(int, int?) onProgress) async {
  final updates = ref.read(servicesProvider).updates!;
  if (!updates.installed || !u.installable) {
    await openReleasePage(u.pageUrl);
    return;
  }
  try {
    await updates.install(u, onProgress: onProgress);
  } on Object catch (e) {
    final error = e is UpdateException
        ? e
        : UpdateException('Something went wrong ($e)');
    if (e is! UpdateException) _log.warning('update failed: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text('SnyBy ${u.version} was not installed: ${error.message}')));
    }
    throw error;
  }
}

/// "SnyBy 0.5.1 is available" at the top of the PC window (D10). Runs the
/// daily check once at start.
class UpdateBanner extends ConsumerStatefulWidget {
  const UpdateBanner({super.key});

  static bool _checked = false;

  @override
  ConsumerState<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends ConsumerState<UpdateBanner> {
  bool _hidden = false;
  (int, int?)? _progress;

  @override
  void initState() {
    super.initState();
    final updates = ref.read(servicesProvider).updates;
    if (updates != null && !UpdateBanner._checked) {
      UpdateBanner._checked = true;
      unawaited(updates.checkIfDue().then((u) {
        if (u != null && mounted) {
          ref.read(availableUpdateProvider.notifier).found(u);
        }
      }));
    }
  }

  String _mb(int bytes) => (bytes / 1e6).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final u = ref.watch(availableUpdateProvider);
    final updates = ref.watch(servicesProvider).updates;
    if (u == null || updates == null || _hidden) return const SizedBox();
    final p = _progress;
    final canInstall = updates.installed && u.installable;
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 14),
      decoration: BoxDecoration(
        color: Uv.tint,
        borderRadius: BorderRadius.circular(Uv.radiusRow),
        border: Border.all(color: Uv.border),
      ),
      child: Row(children: [
        const Icon(Icons.system_update_alt_rounded, color: Uv.accentText),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                    p == null
                        ? 'SnyBy ${u.version} is available'
                        : 'Installing SnyBy ${u.version}',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                MutedText(
                    p == null
                        ? canInstall
                            ? DeviceKind.isAndroid
                                ? 'You have $appVersion. Android asks you to '
                                    'confirm, then the new SnyBy replaces '
                                    'this one.'
                                : 'You have $appVersion. Installing takes a '
                                    'few seconds, then SnyBy restarts with '
                                    'your queue as it was.'
                            : 'You have $appVersion. Download the new version '
                                'from its release page.'
                        : p.$2 == null
                            ? '${_mb(p.$1)} MB'
                            : '${_mb(p.$1)} of ${_mb(p.$2!)} MB',
                    size: 12),
                if (p != null && p.$2 != null) ...[
                  const SizedBox(height: 8),
                  LinearProgressIndicator(value: p.$1 / p.$2!),
                ],
              ]),
        ),
        const SizedBox(width: 12),
        if (p == null) ...[
          TextButton(
              onPressed: () => openReleasePage(u.pageUrl),
              child: const Text("What's new")),
          const SizedBox(width: 6),
          FilledButton(
            onPressed: () async {
              if (!canInstall) return openReleasePage(u.pageUrl);
              setState(() => _progress = (0, null));
              try {
                await installUpdate(context, ref, u, (r, t) {
                  if (mounted) setState(() => _progress = (r, t));
                });
              } on Object catch (_) {
                // Back to "Install": the message is shown already.
                if (mounted) setState(() => _progress = null);
              }
            },
            child: Text(canInstall ? 'Install' : 'Download'),
          ),
          IconButton(
              tooltip: 'Later',
              color: Uv.muted,
              icon: const Icon(Icons.close_rounded, size: 18),
              onPressed: () => setState(() => _hidden = true)),
        ],
      ]),
    );
  }
}

/// Settings › About: version, "Check now" and the automatic check switch.
class UpdateSettingsRows extends ConsumerStatefulWidget {
  const UpdateSettingsRows({super.key});

  @override
  ConsumerState<UpdateSettingsRows> createState() => _UpdateSettingsRowsState();
}

class _UpdateSettingsRowsState extends ConsumerState<UpdateSettingsRows> {
  bool? _auto;
  bool _checking = false;
  String? _result;

  @override
  void initState() {
    super.initState();
    ref.read(servicesProvider).updates?.autoCheck().then((v) {
      if (mounted) setState(() => _auto = v);
    });
  }

  Future<void> _checkNow() async {
    final updates = ref.read(servicesProvider).updates!;
    setState(() {
      _checking = true;
      _result = null;
    });
    String result;
    try {
      final u = await updates.check();
      if (mounted) ref.read(availableUpdateProvider.notifier).found(u);
      result = u == null
          ? 'SnyBy is up to date.'
          : 'SnyBy ${u.version} is available.';
    } on UpdateException catch (e) {
      result = e.message;
    } on Object catch (e) {
      _log.warning('update check failed: $e');
      result = 'The check failed ($e).';
    }
    if (mounted) {
      setState(() {
        _checking = false;
        _result = result;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final updates = ref.watch(servicesProvider).updates;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      CardRow(
        label: 'Version',
        sub: _result,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          // The version number opens What's new.
          Semantics(
            label: "Version $appVersion, what's new",
            excludeSemantics: true,
            child: TextButton(
              onPressed: () => unawaited(showWhatsNew(context)),
              child: Text(appVersion, style: serifSub(16, color: Uv.link)),
            ),
          ),
          if (updates != null) ...[
            const SizedBox(width: 12),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 14)),
              onPressed: _checking ? null : _checkNow,
              child: Text(_checking ? 'Checking…' : 'Check now'),
            ),
          ],
        ]),
      ),
      if (updates != null)
        CardRow(
          label: 'Automatic update check',
          sub: 'Once a day at most, on GitHub. Nothing about you is sent.',
          trailing: Switch(
            value: _auto ?? true,
            onChanged: _auto == null
                ? null
                : (v) async {
                    setState(() => _auto = v);
                    await updates.setAutoCheck(v);
                  },
          ),
        ),
    ]);
  }
}
