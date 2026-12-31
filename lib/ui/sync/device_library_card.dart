import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/device_kind.dart';
import '../../app/theme.dart';
import '../../data/db/database.dart';
import '../../providers.dart';
import '../../sync/sync_service.dart';
import '../widgets/uv_widgets.dart';

/// Sync page (phones): how many songs play from the phone's own music
/// instead of being downloaded, and the list of them.
class DeviceLibraryCard extends StatelessWidget {
  const DeviceLibraryCard({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => UvCard(gap: 4, children: [
        CardRow(
          label: '${plural(count, 'song')} already on ${DeviceKind.here}',
          sub: 'They play from ${DeviceKind.isAndroid ? 'its own music' : 'your Music library'}, '
              'so they are not downloaded.',
          trailing: const Icon(Icons.chevron_right_rounded, color: Uv.muted),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const DeviceLibrarySongsPage())),
        ),
      ]);
}

/// The songs that play from the phone's own music, each with
/// "Download anyway".
class DeviceLibrarySongsPage extends ConsumerWidget {
  const DeviceLibrarySongsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(deviceLibraryTracksProvider).value ?? const [];
    return Scaffold(
      appBar: AppBar(title: Text('Already on ${DeviceKind.here}')),
      body: tracks.isEmpty
          ? const Center(child: MutedText('No songs'))
          : ListView.builder(
              itemCount: tracks.length,
              itemBuilder: (_, i) => _SongRow(track: tracks[i]),
            ),
    );
  }
}

class _SongRow extends ConsumerWidget {
  const _SongRow({required this.track});

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final who = track.artist.isNotEmpty ? track.artist : track.albumArtist;
    return ListTile(
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text([who, track.album].where((s) => s.isNotEmpty).join(' · '),
          maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: TextButton(
        onPressed: () async {
          final sync = ref.read(syncProvider);
          await ref.read(deviceLibraryProvider)?.downloadAnyway(track.id);
          if (sync != null) unawaited(sync.syncAll(domain: SyncDomain.music));
        },
        child: const Text('Download anyway'),
      ),
    );
  }
}
