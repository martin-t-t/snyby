import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_providers.dart';
import '../../anime/anime_service.dart';
import '../../app/theme.dart';
import '../widgets/uv_widgets.dart';
import 'show_page.dart';
import 'watching_page.dart';

/// Settings › Anime (0.7.0): the AniList username, Refresh, Disconnect and
/// "Open my AniList". The username is shared with the other devices.
class AnimeSettingsCard extends ConsumerWidget {
  const AnimeSettingsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(aniListUserProvider).value;
    final service = ref.watch(animeServiceProvider);
    final status = ref.watch(animeStatusProvider).value ?? service.status;
    return UvCard(gap: 4, children: [
      const SectionTitle('Anime'),
      if (user == null) ...[
        const MutedText(
            'Add your AniList username to see your Watching list. Read '
            'only: SnyBy never signs in, and your list must be public.'),
        const SizedBox(height: 8),
        const AniListConnectCard(embedded: true),
      ] else ...[
        CardRow(
          label: 'AniList · $user',
          sub: '${animeStatusLine(status, DateTime.now())} · '
              'shared with your devices',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(
                onPressed: status.refreshing
                    ? null
                    : () => unawaited(service.refresh()),
                child: const Text('Refresh')),
            TextButton(
                onPressed: () => unawaited(
                    ref.read(animeRepoProvider).setUserName(null)),
                child: const Text('Disconnect')),
          ]),
        ),
        if (Platform.isWindows)
          CardRow(
            label: 'Open my AniList',
            trailing: const Icon(Icons.open_in_new_rounded,
                size: 18, color: Uv.muted),
            onTap: () => unawaited(openInBrowser(Uri.https(
                'anilist.co', '/user/${Uri.encodeComponent(user)}/animelist'))),
          ),
      ],
    ]);
  }
}
