import 'package:material_ui/material_ui.dart';

import '../ink/page_header.dart';
import '../widgets/uv_widgets.dart';

/// Anime › Watching (0.7.0). Until the AniList list arrives (Tasks 3–6 of
/// the 0.7.0 plan) it says where the list will come from.
class WatchingPage extends StatelessWidget {
  const WatchingPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const PageHeader(title: 'Anime', subtitle: 'watching'),
        Expanded(
          child: ListView(padding: pagePadding(context), children: const [
            MutedText(
                'Your AniList Watching list will show here: the shows you '
                'follow, the episode you are on and the next to air.'),
          ]),
        ),
      ]),
    );
  }
}
