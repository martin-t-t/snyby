import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';

import 'der.dart';

/// This device's TLS identity: an ECDSA P-256 key pair and a self-signed
/// X.509 certificate whose CN is the device id. Peers pin the SHA-256
/// fingerprint of the certificate (spec §4.1, §4.4).
class DeviceCredentials {
  DeviceCredentials({required this.certPem, required this.keyPem})
      : certDer = Der.fromPem(certPem);

  /// PEM certificate (`CERTIFICATE`).
  final String certPem;

  /// PEM PKCS#8 private key (`PRIVATE KEY`). Never logged.
  final String keyPem;

  final Uint8List certDer;

  /// Lowercase hex SHA-256 of the certificate DER (64 chars).
  String get fingerprint => fingerprintOf(certDer);

  static String fingerprintOf(List<int> der) =>
      crypto.sha256.convert(der).toString();

  static const _oidEcPublicKey = '1.2.840.10045.2.1';
  static const _oidP256 = '1.2.840.10045.3.1.7';
  static const _oidEcdsaSha256 = '1.2.840.10045.4.3.2';
  static const _oidCommonName = '2.5.4.3';
  static const _oidBasicConstraints = '2.5.29.19';
  static const _oidKeyUsage = '2.5.29.15';

  /// Generates a new key pair and a self-signed certificate valid [years].
  static DeviceCredentials generate(String deviceId,
      {int years = 20, DateTime? now}) {
    final rnd = _secureRandom();
    final gen = ECKeyGenerator()
      ..init(ParametersWithRandom(
          ECKeyGeneratorParameters(ECCurve_prime256v1()), rnd));
    final pair = gen.generateKeyPair();
    final priv = pair.privateKey as ECPrivateKey;
    final pub = pair.publicKey as ECPublicKey;
    final pubPoint = pub.Q!.getEncoded(false); // 0x04 || X || Y

    final algId = Der.seq([Der.oid(_oidEcdsaSha256)]); // no parameters
    final name = Der.seq([
      Der.setOf([
        Der.seq([Der.oid(_oidCommonName), Der.utf8String(deviceId)])
      ])
    ]);
    final from = (now ?? DateTime.now()).toUtc().subtract(const Duration(days: 1));
    // UTCTime stops at 2049; cap the validity there.
    var to = DateTime.utc(from.year + years, from.month, from.day);
    if (to.year > 2049) to = DateTime.utc(2049, 12, 31);
    final spki = Der.seq([
      Der.seq([Der.oid(_oidEcPublicKey), Der.oid(_oidP256)]),
      Der.bitString(pubPoint),
    ]);
    // Key usage: digitalSignature (bit 0) + keyCertSign (bit 5) → 0x84,
    // 2 unused bits.
    final keyUsage = Der.tlv(0x03, [0x02, 0x84]);
    final extensions = Der.ctx(3, Der.seq([
      Der.seq([
        Der.oid(_oidBasicConstraints),
        Der.boolean(true),
        Der.octetString(Der.seq([Der.boolean(true)])),
      ]),
      Der.seq([
        Der.oid(_oidKeyUsage),
        Der.boolean(true),
        Der.octetString(keyUsage),
      ]),
    ]));
    final serialBytes = Uint8List.fromList(
        List.generate(16, (_) => Random.secure().nextInt(256)));
    serialBytes[0] &= 0x7f; // positive
    final serial = BigInt.parse(
        serialBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        radix: 16);

    final tbs = Der.seq([
      Der.ctx(0, Der.integer(BigInt.two)), // v3
      Der.integer(serial),
      algId,
      name, // issuer = subject (self-signed)
      Der.seq([Der.utcTime(from), Der.utcTime(to)]),
      name,
      spki,
      extensions,
    ]);

    final signer = ECDSASigner(SHA256Digest(), HMac(SHA256Digest(), 64))
      ..init(true, PrivateKeyParameter<ECPrivateKey>(priv));
    final sig = signer.generateSignature(tbs) as ECSignature;
    final sigDer = Der.seq([Der.integer(sig.r), Der.integer(sig.s)]);
    final cert = Der.seq([tbs, algId, Der.bitString(sigDer)]);

    final sec1 = Der.seq([
      Der.integer(BigInt.one),
      Der.octetString(Der.unsigned(priv.d!, width: 32)),
      Der.ctx(1, Der.bitString(pubPoint)),
    ]);
    final pkcs8 = Der.seq([
      Der.integer(BigInt.zero),
      Der.seq([Der.oid(_oidEcPublicKey), Der.oid(_oidP256)]),
      Der.octetString(sec1),
    ]);
    return DeviceCredentials(
        certPem: Der.pem('CERTIFICATE', cert),
        keyPem: Der.pem('PRIVATE KEY', pkcs8));
  }

  static SecureRandom _secureRandom() {
    final seed = Uint8List.fromList(
        List.generate(32, (_) => Random.secure().nextInt(256)));
    return FortunaRandom()..seed(KeyParameter(seed));
  }

  /// TLS context presenting this device's certificate. [trustedCertPems]
  /// are the paired peers' certificates (server side: the only client
  /// certificates accepted). No system roots.
  SecurityContext securityContext({List<String> trustedCertPems = const []}) {
    final ctx = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(certPem))
      ..usePrivateKeyBytes(utf8.encode(keyPem));
    if (trustedCertPems.isNotEmpty) {
      ctx.setTrustedCertificatesBytes(utf8.encode(trustedCertPems.join()));
    }
    return ctx;
  }
}

/// Where the private key is kept. Production (Task 3) uses
/// flutter_secure_storage; the spike keeps PEM files in app support.
abstract class KeyStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class MemoryKeyStore implements KeyStore {
  final _m = <String, String>{};
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async {
    _m[key] = value;
  }
}

/// SPIKE ONLY: plain files. Replaced by secure storage in Task 3.
class FileKeyStore implements KeyStore {
  FileKeyStore(this.dir);
  final String dir;
  @override
  Future<String?> read(String key) async {
    final f = File('$dir${Platform.pathSeparator}$key');
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> write(String key, String value) async {
    await Directory(dir).create(recursive: true);
    await File('$dir${Platform.pathSeparator}$key').writeAsString(value);
  }
}

/// Loads this device's credentials from [store], creating them on first use.
Future<DeviceCredentials> loadOrCreateCredentials(
    KeyStore store, String deviceId) async {
  final cert = await store.read('device_cert.pem');
  final key = await store.read('device_key.pem');
  if (cert != null && key != null) {
    return DeviceCredentials(certPem: cert, keyPem: key);
  }
  final c = DeviceCredentials.generate(deviceId);
  await store.write('device_key.pem', c.keyPem);
  await store.write('device_cert.pem', c.certPem);
  return c;
}

/// 6-digit code shown on both devices during pairing; the same on both
/// sides whatever the order of the fingerprints.
String confirmationCode(String fpA, String fpB) {
  final pair = ([fpA, fpB]..sort()).join(':');
  final h = crypto.sha256.convert(utf8.encode(pair)).bytes;
  final n = ((h[0] << 24) | (h[1] << 16) | (h[2] << 8) | h[3]) & 0x7fffffff;
  return (n % 1000000).toString().padLeft(6, '0');
}
