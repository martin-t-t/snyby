// SPIKE (M2 Task 1): validates mDNS + mutual TLS on real iPhone/Windows
// devices. Lives on the spike branch only; deleted after the go/no-go.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/theme.dart';
import '../sync/credentials.dart';
import '../ui/widgets/uv_widgets.dart';

const _type = '_snyby._tcp';

class LabPeer {
  LabPeer({required this.id, required this.name, required this.certPem});
  final String id;
  final String name;
  final String certPem;
  String get fingerprint => DeviceCredentials.fingerprintOf(
      DeviceCredentials(certPem: certPem, keyPem: '').certDer);

  Map<String, String> toJson() => {'id': id, 'name': name, 'cert': certPem};
  static LabPeer fromJson(Map<String, dynamic> j) => LabPeer(
      id: j['id'] as String, name: j['name'] as String, certPem: j['cert'] as String);
}

class Sighting {
  Sighting(this.id, this.name, this.host, this.port, this.pairPort);
  final String id;
  final String name;
  final String host;
  final int port;
  final int pairPort;
}

class SyncLab extends ChangeNotifier {
  SyncLab({required this.dir, required this.deviceId, required this.deviceName});

  final String dir;
  final String deviceId;
  final String deviceName;

  late DeviceCredentials creds;
  final peers = <String, LabPeer>{};
  final sightings = <String, Sighting>{};
  final log = <String>[];
  HttpServer? _server;
  HttpServer? _pairServer;
  Timer? _pairTimer;
  BonsoirBroadcast? _broadcast;
  BonsoirDiscovery? _discovery;
  String? lastCode;
  bool disposed = false;

  int get port => _server?.port ?? 0;
  int get pairPort => _pairServer?.port ?? 0;

  void _log(String s) {
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    log.insert(0, '${two(t.hour)}:${two(t.minute)}:${two(t.second)}  $s');
    if (log.length > 200) log.removeLast();
    if (!disposed) notifyListeners();
  }

  File get _peersFile => File(p.join(dir, 'peers.json'));

  Future<void> start() async {
    creds = await loadOrCreateCredentials(FileKeyStore(dir), deviceId);
    _log('This device: $deviceName · fp ${creds.fingerprint.substring(0, 16)}…');
    if (await _peersFile.exists()) {
      final list = jsonDecode(await _peersFile.readAsString()) as List<dynamic>;
      for (final j in list) {
        final peer = LabPeer.fromJson(j as Map<String, dynamic>);
        peers[peer.id] = peer;
      }
      _log('Loaded ${peers.length} paired device(s)');
    }
    await _startServer();
    await _advertise();
    await _browse();
  }

  Future<void> _savePeers() => _peersFile.writeAsString(
      jsonEncode([for (final p in peers.values) p.toJson()]));

  // ---------------------------------------------------------------- server
  Future<void> _startServer() async {
    final old = _server;
    final oldPort = old?.port ?? 0;
    await old?.close(force: true);
    final ctx = creds.securityContext(
        trustedCertPems: [for (final p in peers.values) p.certPem]);
    try {
      _server = await HttpServer.bindSecure(InternetAddress.anyIPv4, oldPort, ctx,
          requestClientCertificate: true);
    } on SocketException {
      _server = await HttpServer.bindSecure(InternetAddress.anyIPv4, 0, ctx,
          requestClientCertificate: true);
    }
    _log('mTLS server on port $port (trusts ${peers.length} device(s))');
    _server!.listen(_handle, onError: (Object e) => _log('server error: $e'));
  }

  Future<void> _handle(HttpRequest req) async {
    final cert = req.certificate;
    final fp = cert == null ? null : DeviceCredentials.fingerprintOf(cert.der);
    final peer = peers.values.where((p) => p.fingerprint == fp).firstOrNull;
    final from = req.connectionInfo?.remoteAddress.address ?? '?';
    if (peer == null) {
      _log('REFUSED request from $from (cert ${fp == null ? 'none' : '${fp.substring(0, 12)}…'})');
      req.response.statusCode = HttpStatus.forbidden;
    } else {
      _log('Served ${req.uri.path} to ${peer.name} ($from)');
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'id': deviceId, 'name': deviceName}));
    }
    await req.response.close();
  }

  // ---------------------------------------------------------------- pairing
  Future<void> openPairing() async {
    await _pairServer?.close(force: true);
    _pairServer = await HttpServer.bindSecure(
        InternetAddress.anyIPv4, 0, creds.securityContext());
    _log('Pairing open on port $pairPort for 2 minutes');
    _pairTimer?.cancel();
    _pairTimer = Timer(const Duration(minutes: 2), closePairing);
    _pairServer!.listen((req) async {
      try {
        if (req.method != 'POST' || req.uri.path != '/pair') {
          req.response.statusCode = HttpStatus.notFound;
        } else {
          final j = jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
          final peer = LabPeer(
              id: j['id'] as String,
              name: j['name'] as String,
              certPem: j['cert'] as String);
          peers[peer.id] = peer;
          await _savePeers();
          lastCode = confirmationCode(creds.fingerprint, peer.fingerprint);
          _log('PAIRED with ${peer.name} — code $lastCode (must match the other screen)');
          req.response.write(jsonEncode({
            'id': deviceId,
            'name': deviceName,
            'cert': creds.certPem,
            'port': port,
          }));
        }
      } on Object catch (e) {
        req.response.statusCode = HttpStatus.badRequest;
        _log('pairing error: $e');
      }
      await req.response.close();
      if (peers.isNotEmpty) await _startServer();
    });
    await _advertise();
  }

  Future<void> closePairing() async {
    _pairTimer?.cancel();
    await _pairServer?.close(force: true);
    _pairServer = null;
    _log('Pairing closed');
    await _advertise();
  }

  /// Joins the pairing window of the device at [host]:[pairPort].
  Future<void> pairWith(String host, int pairPort) async {
    String? serverFp;
    final client = HttpClient(context: creds.securityContext())
      ..connectionTimeout = const Duration(seconds: 5)
      ..badCertificateCallback = (cert, h, p) {
        serverFp = DeviceCredentials.fingerprintOf(cert.der);
        return true; // trust on first use, confirmed by the 6-digit code
      };
    try {
      final req = await client.postUrl(Uri(scheme: 'https', host: host, port: pairPort, path: '/pair'));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'id': deviceId, 'name': deviceName, 'cert': creds.certPem}));
      final res = await req.close();
      final body = await utf8.decodeStream(res);
      if (res.statusCode != 200) {
        _log('Pairing refused: HTTP ${res.statusCode}');
        return;
      }
      final j = jsonDecode(body) as Map<String, dynamic>;
      final peer = LabPeer(
          id: j['id'] as String, name: j['name'] as String, certPem: j['cert'] as String);
      if (peer.fingerprint != serverFp) {
        _log('Pairing ABORTED: certificate in the reply differs from the TLS one');
        return;
      }
      peers[peer.id] = peer;
      await _savePeers();
      lastCode = confirmationCode(creds.fingerprint, peer.fingerprint);
      _log('PAIRED with ${peer.name} — code $lastCode (must match the other screen)');
      await _startServer();
    } on Object catch (e) {
      _log('Pairing failed: $e');
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------- ping
  /// mTLS request to a paired device; succeeds only if both certs are pinned.
  Future<void> ping(String host, int port, {LabPeer? expect}) async {
    final target = expect;
    final client = HttpClient(context: creds.securityContext())
      ..connectionTimeout = const Duration(seconds: 5)
      ..badCertificateCallback = (cert, h, p) {
        final fp = DeviceCredentials.fingerprintOf(cert.der);
        return target == null
            ? peers.values.any((x) => x.fingerprint == fp)
            : fp == target.fingerprint;
      };
    final sw = Stopwatch()..start();
    try {
      final req = await client.getUrl(Uri(scheme: 'https', host: host, port: port, path: '/ping'));
      final res = await req.close();
      final body = await utf8.decodeStream(res);
      _log(res.statusCode == 200
          ? 'PING OK $host:$port in ${sw.elapsedMilliseconds} ms → $body'
          : 'PING refused by $host:$port: HTTP ${res.statusCode}');
    } on Object catch (e) {
      _log('PING FAILED $host:$port: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// Regenerates this device's certificate (check 3: a changed cert must be
  /// refused by peers until re-paired).
  Future<void> regenerateCertificate() async {
    creds = DeviceCredentials.generate(deviceId);
    final store = FileKeyStore(dir);
    await store.write('device_key.pem', creds.keyPem);
    await store.write('device_cert.pem', creds.certPem);
    _log('New certificate · fp ${creds.fingerprint.substring(0, 16)}… (peers should now refuse us)');
    await _startServer();
  }

  Future<void> forgetPeers() async {
    peers.clear();
    await _savePeers();
    _log('Forgot all paired devices');
    await _startServer();
  }

  // ---------------------------------------------------------------- mDNS
  Future<void> _advertise() async {
    try {
      await _broadcast?.stop();
      final b = BonsoirBroadcast(
        service: BonsoirService(
          name: 'SnyBy $deviceName',
          type: _type,
          port: port,
          attributes: {'id': deviceId, 'pp': '$pairPort'},
        ),
      );
      _broadcast = b;
      await b.initialize();
      await b.start();
      _log('Advertising $_type on port $port${pairPort > 0 ? ' (pairing $pairPort)' : ''}');
    } on Object catch (e) {
      _log('mDNS advertise failed: $e');
    }
  }

  Future<void> _browse() async {
    try {
      final d = BonsoirDiscovery(type: _type);
      _discovery = d;
      await d.initialize();
      d.eventStream!.listen((event) {
        switch (event) {
          case BonsoirDiscoveryServiceFoundEvent():
            unawaited(Future<void>.sync(
                () => d.serviceResolver.resolveService(event.service)));
          case BonsoirDiscoveryServiceResolvedEvent():
          case BonsoirDiscoveryServiceUpdatedEvent():
            final s = switch (event) {
              BonsoirDiscoveryServiceResolvedEvent(:final service) => service,
              BonsoirDiscoveryServiceUpdatedEvent(:final service) => service,
              _ => null,
            };
            if (s == null) return;
            final id = s.attributes['id'];
            if (id == null || id == deviceId) return;
            final host = s.hostAddresses
                    .where((a) => a.contains('.'))
                    .firstOrNull ??
                s.hostAddress;
            if (host == null) return;
            final pp = int.tryParse(s.attributes['pp'] ?? '') ?? 0;
            final isNew = !sightings.containsKey(id);
            sightings[id] = Sighting(id, s.name, host, s.port, pp);
            if (isNew) _log('FOUND ${s.name} at $host:${s.port}');
            notifyListeners();
          case BonsoirDiscoveryServiceLostEvent():
            final id = event.service.attributes['id'];
            if (id != null && sightings.remove(id) != null) {
              _log('LOST ${event.service.name}');
            }
          default:
            break;
        }
      });
      await d.start();
      _log('Browsing for $_type…');
    } on Object catch (e) {
      _log('mDNS browse failed: $e');
    }
  }

  @override
  void dispose() {
    disposed = true;
    _pairTimer?.cancel();
    unawaited(_server?.close(force: true));
    unawaited(_pairServer?.close(force: true));
    unawaited(_broadcast?.stop());
    unawaited(_discovery?.stop());
    super.dispose();
  }
}

/// Settings › Sync lab (test build only).
class SyncLabPage extends StatefulWidget {
  const SyncLabPage({
    super.key,
    required this.dir,
    required this.deviceId,
    required this.deviceName,
  });

  final String dir;
  final String deviceId;
  final String deviceName;

  @override
  State<SyncLabPage> createState() => _SyncLabPageState();
}

class _SyncLabPageState extends State<SyncLabPage> {
  late final SyncLab lab = SyncLab(
      dir: widget.dir, deviceId: widget.deviceId, deviceName: widget.deviceName);
  final _host = TextEditingController();

  @override
  void initState() {
    super.initState();
    lab.addListener(_changed);
    unawaited(lab.start());
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    lab.removeListener(_changed);
    lab.dispose();
    _host.dispose();
    super.dispose();
  }

  (String, int)? _parseHost() {
    final parts = _host.text.trim().split(':');
    if (parts.length != 2) return null;
    final port = int.tryParse(parts[1]);
    return port == null ? null : (parts[0], port);
  }

  @override
  Widget build(BuildContext context) {
    final small = OutlinedButton.styleFrom(
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 12));
    return Scaffold(
      appBar: AppBar(title: const Text('Sync lab (test)')),
      body: ListView(padding: pagePadding(context), children: [
        UvCard(gap: 8, children: [
          const SectionTitle('This device'),
          MutedText('${widget.deviceName} · mTLS port ${lab.port}'
              '${lab.pairPort > 0 ? ' · pairing port ${lab.pairPort}' : ''}'),
          if (lab.lastCode != null)
            Text('Last pairing code: ${lab.lastCode}',
                style: const TextStyle(
                    fontFamily: Uv.titleFont,
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: Uv.accentText)),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton(
                onPressed: lab.pairPort > 0 ? lab.closePairing : lab.openPairing,
                child: Text(lab.pairPort > 0 ? 'Close pairing' : 'Open pairing')),
            OutlinedButton(
                style: small,
                onPressed: lab.regenerateCertificate,
                child: const Text('New certificate')),
            OutlinedButton(
                style: small,
                onPressed: lab.forgetPeers,
                child: const Text('Forget paired devices')),
          ]),
        ]),
        const SizedBox(height: 12),
        UvCard(gap: 6, children: [
          SectionTitle('Found on this Wi-Fi (${lab.sightings.length})'),
          if (lab.sightings.isEmpty) const MutedText('Nothing yet…'),
          for (final s in lab.sightings.values)
            Row(children: [
              Expanded(
                child: Text(
                    '${s.name}\n${s.host}:${s.port}'
                    '${lab.peers.containsKey(s.id) ? ' · paired' : ''}',
                    style: const TextStyle(fontSize: 13)),
              ),
              if (s.pairPort > 0)
                TextButton(
                    onPressed: () => lab.pairWith(s.host, s.pairPort),
                    child: const Text('Pair')),
              TextButton(
                  onPressed: () =>
                      lab.ping(s.host, s.port, expect: lab.peers[s.id]),
                  child: const Text('Ping')),
            ]),
        ]),
        const SizedBox(height: 12),
        UvCard(gap: 8, children: [
          const SectionTitle('By address'),
          TextField(
              controller: _host,
              decoration: const InputDecoration(hintText: '192.168.1.20:54321')),
          Wrap(spacing: 8, children: [
            OutlinedButton(
                style: small,
                onPressed: () {
                  final h = _parseHost();
                  if (h != null) unawaited(lab.pairWith(h.$1, h.$2));
                },
                child: const Text('Pair (pairing port)')),
            OutlinedButton(
                style: small,
                onPressed: () {
                  final h = _parseHost();
                  if (h != null) unawaited(lab.ping(h.$1, h.$2));
                },
                child: const Text('Ping (mTLS port)')),
          ]),
        ]),
        const SizedBox(height: 12),
        UvCard(gap: 4, children: [
          const SectionTitle('Log'),
          for (final l in lab.log)
            SelectableText(l,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
        ]),
      ]),
    );
  }
}

/// Opens the lab from Settings.
void openSyncLab(BuildContext context,
    {required String appSupport,
    required String deviceId,
    required String deviceName}) {
  unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SyncLabPage(
          dir: p.join(appSupport, 'spike_sync'),
          deviceId: deviceId,
          deviceName: deviceName))));
}
