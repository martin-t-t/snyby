import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Fixed namespace — NEVER change after release: track ids derive from it.
const snybyNamespace = '6f1c2b7e-4a0d-5e8b-9c3f-2d1a0b9e8c7d';

String newId() => _uuid.v4();

/// Deterministic track id: the same content on any device yields the same id,
/// so independent imports on two devices never create duplicates.
String trackIdForHash(String contentHash) => _uuid.v5(snybyNamespace, contentHash);

/// Deterministic wanted-song id: adding the same source (e.g. `ytm:<videoId>`)
/// on two devices yields one wanted song.
String wantedIdForSource(String sourceKey) =>
    _uuid.v5(snybyNamespace, 'wanted:$sourceKey');
