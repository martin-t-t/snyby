import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/theme.dart';
import '../../core/device_kind.dart';
import '../../providers.dart';
import '../../sync/pairing.dart';
import '../../sync/sync_service.dart';
import '../ink/kit.dart';
import '../widgets/uv_widgets.dart';

final _log = Logger('sync.pairing');

enum PairMode { show, enter, scan }

bool get _canScan => DeviceKind.isPhone;

/// Pairing (spec §4.4, decision D4). One device shows a QR code and a typed
/// code; the other scans or types it. Both then show the same 6-digit
/// confirmation code, and the pairing is saved only once the user says the
/// codes match.
class PairPage extends ConsumerStatefulWidget {
  const PairPage({super.key, this.mode, this.back = '/sync'});

  final PairMode? mode;

  /// The Sync page it came from (Music's or Anime's): one pairing serves
  /// both.
  final String back;

  @override
  ConsumerState<PairPage> createState() => _PairPageState();
}

class _PairPageState extends ConsumerState<PairPage> {
  late PairMode _mode;

  // Show mode.
  PairingHost? _host;
  PairingPayload? _payload;
  DateTime? _expires;
  Timer? _tick;

  // Enter / scan modes.
  final _code = TextEditingController();
  bool _scanned = false;

  bool _busy = false;
  String? _error;

  /// Reached; waiting for the user to compare the confirmation codes.
  PairedDevice? _found;

  SyncService get _sync => ref.read(syncProvider)!;

  @override
  void initState() {
    super.initState();
    _mode = widget.mode ?? (_canScan ? PairMode.scan : PairMode.show);
    if (_mode == PairMode.scan && !_canScan) _mode = PairMode.enter;
    if (_mode == PairMode.show) unawaited(_openHost());
  }

  @override
  void dispose() {
    _tick?.cancel();
    unawaited(_host?.close());
    _code.dispose();
    super.dispose();
  }

  Future<void> _setMode(PairMode m) async {
    _tick?.cancel();
    final host = _host;
    _host = null;
    await host?.close();
    if (!mounted) return;
    setState(() {
      _mode = m;
      _payload = null;
      _error = null;
      _found = null;
      _scanned = false;
    });
    if (m == PairMode.show) await _openHost();
  }

  Future<void> _openHost() async {
    setState(() {
      _payload = null;
      _error = null;
      _found = null;
    });
    // "Show a new code": the last window (expired or failed) is closed.
    _tick?.cancel();
    final old = _host;
    _host = null;
    await old?.close();
    if (!mounted) return;
    final addresses = await SyncService.lanAddresses();
    final address = addresses.firstOrNull;
    if (!mounted) return;
    if (address == null) {
      setState(() => _error = 'This device is not connected to a network.');
      return;
    }
    final host = _sync.pairingHost();
    _host = host;
    final PairingPayload payload;
    try {
      payload = await host.open(
          advertisedHost: address, alternates: addresses.skip(1).toList());
    } on Object catch (e) {
      // A host that failed to open is closed, never kept.
      if (_host == host) _host = null;
      await host.close();
      if (mounted) setState(() => _error = 'Could not start pairing: $e');
      return;
    }
    if (!mounted || _host != host) {
      await host.close();
      return;
    }
    setState(() {
      _payload = payload;
      _expires = DateTime.now().add(kPairingWindow);
    });
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    final device = await host.result;
    _tick?.cancel();
    // The other device has saved this one already. Until it is confirmed
    // here, this device refuses its syncs: keep the offer, so the Sync page
    // shows it if this page is left.
    if (device != null) _sync.offerPairing(device);
    if (!mounted || _host != host) return;
    setState(() {
      _payload = null;
      if (device == null) {
        _error = 'The code expired or a wrong code was tried. Show a new '
            'code to try again.';
      } else {
        _found = device;
      }
    });
  }

  Future<void> _join(PairingPayload payload) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    var ok = false;
    try {
      final device = await _sync.join(payload);
      ok = true;
      if (mounted) setState(() => _found = device);
    } on PairingException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object catch (e) {
      _log.warning('pairing: could not reach ${payload.host}: $e');
      if (mounted) {
        setState(() => _error = 'Could not reach the other device at '
            '${payload.host}. Check that both are on the same network. If '
            'it is a PC, its network must be Private, not Public: Windows '
            'Firewall blocks SnyBy on public networks.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
      // After a failed attempt the camera may scan again (a new code), after
      // a pause so one code on screen is not tried over and over.
      if (!ok) {
        unawaited(Future<void>.delayed(const Duration(seconds: 3), () {
          if (mounted) _scanned = false;
        }));
      }
    }
  }

  void _submitCode() {
    final text = _code.text;
    final payload =
        PairingPayload.parseUri(text) ?? PairingPayload.parseTyped(text);
    if (payload == null) {
      setState(() => _error = 'This code is not valid. Check it and try '
          'again.');
      return;
    }
    unawaited(_join(payload));
  }

  void _onScan(BarcodeCapture capture) {
    if (_scanned || _busy || _found != null) return;
    for (final b in capture.barcodes) {
      final payload =
          b.rawValue == null ? null : PairingPayload.parseUri(b.rawValue!);
      if (payload != null) {
        _scanned = true;
        unawaited(_join(payload));
        return;
      }
    }
  }

  Future<void> _confirm() async {
    final device = _found!;
    setState(() => _busy = true);
    try {
      await _sync.addPairedDevice(device);
    } on Object catch (e) {
      _log.warning('pairing: could not save ${device.name}', e);
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not save the pairing: $e';
        });
      }
      return;
    }
    if (_sync.pendingPairing?.deviceId == device.deviceId) {
      _sync.offerPairing(null);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Paired with ${device.name}')));
    context.go(widget.back);
  }

  void _reject() => setState(() {
        if (_sync.pendingPairing?.deviceId == _found?.deviceId) {
          _sync.offerPairing(null);
        }
        _found = null;
        _scanned = false;
        _error = 'Pairing cancelled: nothing was saved. If the codes did not '
            'match, another device may be on your network. Try again on a '
            'network you trust.';
      });

  @override
  Widget build(BuildContext context) {
    final found = _found;
    return Scaffold(
      body: ListView(padding: pagePadding(context), children: [
        BackLink('Sync', onTap: () => context.go(widget.back)),
        const SizedBox(height: 12),
        const PageTitle('Pair a new device'),
        const SizedBox(height: 18),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: found != null
              ? _confirmCard(found)
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SegmentedButton<PairMode>(
                    segments: [
                      const ButtonSegment(
                          value: PairMode.show, label: Text('Show code')),
                      if (_canScan)
                        const ButtonSegment(
                            value: PairMode.scan, label: Text('Scan')),
                      const ButtonSegment(
                          value: PairMode.enter, label: Text('Enter code')),
                    ],
                    selected: {_mode},
                    onSelectionChanged: _busy
                        ? null
                        : (s) => unawaited(_setMode(s.single)),
                  ),
                  const SizedBox(height: 16),
                  switch (_mode) {
                    PairMode.show => _showCard(),
                    PairMode.enter => _enterCard(),
                    PairMode.scan => _scanCard(),
                  },
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: const TextStyle(color: Uv.error)),
                  ],
                ]),
        ),
      ]),
    );
  }

  Widget _showCard() {
    final payload = _payload;
    if (payload == null) {
      return _error != null
          ? Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                  onPressed: _openHost, child: const Text('Show a new code')))
          : const Center(
              child: Padding(
                  padding: EdgeInsets.all(24), child: Meet(width: 120)));
    }
    final left = _expires!.difference(DateTime.now());
    final secs = left.isNegative ? 0 : left.inSeconds;
    final countdown =
        '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';
    return UvCard(children: [
      const MutedText('On the other device, open SnyBy › Sync › Scan QR code.'),
      Center(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: QrImageView(
              data: payload.toUri(),
              size: 220,
              backgroundColor: Colors.white),
        ),
      ),
      const MutedText('Pairing with another computer? Type this code there, '
          'in Sync › Enter a code:'),
      SelectableText(payload.toTypedCode(),
          style: const TextStyle(
              fontFamily: 'monospace', fontSize: 15, height: 1.5)),
      MutedText('Valid for $countdown · single use'),
    ]);
  }

  Widget _enterCard() => UvCard(children: [
        const MutedText('Type the code shown on the other device (three '
            'lines), or paste a snyby://pair link.'),
        TextField(
          controller: _code,
          minLines: 3,
          maxLines: 4,
          enabled: !_busy,
          autocorrect: false,
          style: const TextStyle(fontFamily: 'monospace'),
          decoration: const InputDecoration(
              hintText: 'ABCD EFGH …\n192.168.1.20:52000\nABCD EFGH …'),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            onPressed: _busy ? null : _submitCode,
            child: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Pair'),
          ),
        ),
      ]);

  Widget _scanCard() => UvCard(children: [
        const MutedText('Point the camera at the code shown on your computer '
            'in SnyBy › Sync › Pair a new device.'),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 320,
            child: _busy
                ? const Center(child: Meet(width: 140, joined: true))
                : MobileScanner(onDetect: _onScan),
          ),
        ),
      ]);

  Widget _confirmCard(PairedDevice device) {
    final code = _sync.confirmationCodeWith(device);
    final shown = code.length == 6
        ? '${code.substring(0, 3)} ${code.substring(3)}'
        : code;
    return UvCard(children: [
      SectionTitle('Check the code on ${device.name}'),
      const MutedText('Both devices show a code. Pair only if they are the '
          'same.'),
      Center(
        child: Text(shown,
            style: const TextStyle(
                fontFamily: Uv.bodyFont,
                fontSize: 40,
                letterSpacing: 4,
                fontWeight: FontWeight.w600)),
      ),
      Wrap(spacing: 10, runSpacing: 10, children: [
        FilledButton(
            onPressed: _busy ? null : _confirm,
            child: const Text('The codes match')),
        OutlinedButton(
            onPressed: _busy ? null : _reject,
            child: const Text('They don\'t match')),
      ]),
      if (_error != null)
        Text(_error!, style: const TextStyle(color: Uv.error)),
    ]);
  }
}
