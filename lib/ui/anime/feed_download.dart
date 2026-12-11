import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../anime/anime_providers.dart';
import '../../anime/feeds.dart';
import '../../anime/release_search.dart';
import '../../core/format_bytes.dart';
import '../../data/db/database.dart';
import '../../data/repo/anime_repository.dart';
import '../../providers.dart';

/// Asks before a feed's release is downloaded (a click shouldn't start
/// gigabytes), then adds it to the queue. Returns whether it was added.
Future<bool> confirmFeedDownload(
    BuildContext context, WidgetRef ref, FeedOffer o) async {
  final feeds = ref.read(feedServiceProvider);
  if (feeds == null) return false;
  final eps = o.episodes;
  final what = eps.length == 1
      ? 'Episode ${eps.single}'
      : 'Episodes ${eps.first}–${eps.last}';
  final details = [
    what,
    if (o.release.resolution != null) '${o.release.resolution}p',
    if (o.item.size != null) formatBytes(o.item.size!),
    'from ${o.feedName}',
  ].join(' · ');
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Download this release?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(o.item.title),
          const SizedBox(height: 8),
          Text(details),
          if (o.release.batch) ...[
            const SizedBox(height: 8),
            const Text('A batch: only the episodes you still need are '
                'downloaded from it.'),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Download')),
      ],
    ),
  );
  if (ok != true) return false;
  await feeds.download(o);
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text('$what added to Downloads')));
  }
  return true;
}

/// Asks before a release found on nyaa.si is downloaded as [r]'s episode
/// of [mediaId], then adds it to the queue and remembers its group for the
/// show. Returns whether it was added.
Future<bool> confirmReleaseDownload(BuildContext context, WidgetRef ref,
    {required int mediaId, required ReleaseGroup group, required GroupRelease r}) async {
  final what = 'Episode ${r.episode}';
  final details = [
    what,
    if (r.release.resolution != null) '${r.release.resolution}p',
    if (r.item.size != null) formatBytes(r.item.size!),
    if (r.item.seeders != null) '${r.item.seeders} seeders',
    'from ${group.name} on nyaa.si',
  ].join(' · ');
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Download this release?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(r.item.title),
          const SizedBox(height: 8),
          Text(details),
          if (r.release.episode != r.episode) ...[
            const SizedBox(height: 8),
            Text('${group.name} numbers it ${r.release.episode}: it is filed '
                'as episode ${r.episode}, as on AniList.'),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Download')),
      ],
    ),
  );
  if (ok != true) return false;
  await ref.read(episodeRepoProvider).addRequest(
        kind: r.item.kind,
        link: r.item.link,
        title: r.item.title,
        mediaId: mediaId,
        episodes: [r.episode],
        runBy: await newRequestRunBy(ref),
      );
  if (group.name != noGroup) {
    await ref.read(repoProvider).setPref(FeedService.groupKey(mediaId), group.name);
  }
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text('$what added to Downloads')));
  }
  return true;
}

/// Asks before a batch found on nyaa.si is downloaded for [show], then adds
/// it to the queue. Returns whether it was added.
Future<bool> confirmBatchDownload(
    BuildContext context, WidgetRef ref, AnimeShow show, BatchRelease b) async {
  final aired = show.aired ?? 0;
  final details = [
    b.range,
    if (b.release.resolution != null) '${b.release.resolution}p',
    if (b.item.size != null) formatBytes(b.item.size!),
    if (b.item.seeders != null) '${b.item.seeders} seeders',
    'from ${b.group} on nyaa.si',
  ].join(' · ');
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Download this batch?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(b.item.title),
          const SizedBox(height: 8),
          Text(details),
          const SizedBox(height: 8),
          Text(b.episodes.isEmpty
              ? 'Every episode in it is filed by the number in its name.'
              : 'Each episode in it is filed by the number in its name.'),
          if (b.episodes.isNotEmpty && aired > 0 && b.episodes.last > aired) ...[
            const SizedBox(height: 8),
            Text('It goes up to episode ${b.episodes.last}, past this '
                'show\'s $aired: it may count from an earlier part.'),
          ],
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel')),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Download')),
      ],
    ),
  );
  if (ok != true) return false;
  await ref.read(episodeRepoProvider).addRequest(
        kind: b.item.kind,
        link: b.item.link,
        title: b.item.title,
        mediaId: show.mediaId,
        episodes: b.episodes,
        runBy: await newRequestRunBy(ref),
      );
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Batch added to Downloads')));
  }
  return true;
}
