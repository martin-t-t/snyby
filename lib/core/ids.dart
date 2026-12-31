import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// Fixed namespace — NEVER change after release: track ids derive from it.
const snybyNamespace = '6f1c2b7e-4a0d-5e8b-9c3f-2d1a0b9e8c7d';

String newId() => _uuid.v4();

/// Whether [id] can name a folder: letters, digits and dashes only, as
/// [newId] makes them. A synced id is used as a folder name: `..`, a slash
/// or a drive would reach outside it.
bool isSafeId(String id) => _safeId.hasMatch(id);
final _safeId = RegExp(r'^[A-Za-z0-9-]{1,64}$');

/// Whether [id] is a title of the TV & Movies part: IMDb's (`tt1727587`), or
/// `my-<uuid>` for one typed in by hand.
bool isTvTitleId(String id) => _tvTitleId.hasMatch(id);
final _tvTitleId = RegExp(r'^(tt[0-9]{5,12}|my-[A-Za-z0-9-]{1,60})$');

/// Deterministic track id: the same content on any device yields the same id,
/// so independent imports on two devices never create duplicates.
String trackIdForHash(String contentHash) => _uuid.v5(snybyNamespace, contentHash);

/// Deterministic wanted-song id: adding the same source (e.g. `ytm:<videoId>`)
/// on two devices yields one wanted song.
String wantedIdForSource(String sourceKey) =>
    _uuid.v5(snybyNamespace, 'wanted:$sourceKey');
