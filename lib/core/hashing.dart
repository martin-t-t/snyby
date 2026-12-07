import 'dart:io';

import 'package:crypto/crypto.dart';

final _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// True for a lowercase hex SHA-256 digest (used to validate content hashes
/// before they ever touch a file path).
bool isHexSha256(String s) => _hex64.hasMatch(s);

/// Streams the file through SHA-256 — constant memory regardless of size.
Future<String> sha256File(String path) async {
  final digest = await sha256.bind(File(path).openRead()).first;
  return digest.toString();
}
