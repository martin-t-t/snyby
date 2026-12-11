import 'change_codec.dart';

/// The two syncs between paired devices (after 0.7.9): the music library and the
/// anime part. Each has its own switch, its own position in each peer's
/// change log and its own status, so one never waits on or fails because of
/// the other. Pairing (who belongs to the group) is shared.
enum SyncDomain {
  music('Music'),
  anime('Anime');

  const SyncDomain(this.label);

  final String label;

  /// The `?domain=` value on the wire and in the database.
  String get wire => name;

  /// The domain named [s] on the wire, or null.
  static SyncDomain? fromWire(String? s) =>
      s == null ? null : values.asNameMap()[s];

  /// The entities that belong to this domain.
  Set<String> get entities => switch (this) {
        SyncDomain.music => SyncEntity.music,
        SyncDomain.anime => SyncEntity.anime,
      };

  /// What this domain's pull carries: its own entities, plus the shared
  /// trust sets (pairing and unpairing reach a device through either sync).
  Set<String> get carries => {...entities, ...SyncEntity.shared};

  /// Device pref (local, never synced) holding the on/off switch.
  String get prefKey => 'sync_$name';

  /// The domain [entity] belongs to; null for the shared trust sets.
  static SyncDomain? of(String entity) {
    for (final d in values) {
      if (d.entities.contains(entity)) return d;
    }
    return null;
  }
}

/// `PeerStatus.reason` when the other device has this sync turned off.
const kOffThere = 'off_there';

/// [PeerStatus.reason]: the other device refused this one, which it doesn't
/// know (its side of the pairing was never confirmed).
const kNotPairedThere = 'not_paired_there';

/// The `error` of a 409 answer to `GET /changes?domain=`: that sync is off
/// on the device asked.
const kDomainOff = 'domain_off';
