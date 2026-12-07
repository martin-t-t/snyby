import '../player_service.dart';

/// Connects the player to the OS media session (lock screen, Control Center,
/// media keys, Windows volume flyout).
abstract class MediaSessionBridge {
  Future<void> init(PlayerService player);
  Future<void> dispose();
}

/// Used on platforms/tests without a media session.
class NoopMediaSession implements MediaSessionBridge {
  @override
  Future<void> init(PlayerService player) async {}
  @override
  Future<void> dispose() async {}
}
