import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// Background and text colours of a playlist cover: flat pairs, picked so
/// the name stays readable on each.
const playlistCoverStyles = <(Color, Color)>[
  (Color(0xFFEC9CC6), Color(0xFF1A1838)), // pink ink / navy
  (Color(0xFF131130), Color(0xFFEC9CC6)), // night / pink ink
  (Color(0xFF6366F1), Color(0xFFFFFFFF)), // indigo / white
  (Color(0xFF1E3A8A), Color(0xFFBFDBFE)), // navy / powder
  (Color(0xFF38BDF8), Color(0xFF082F49)), // sky / deep blue
  (Color(0xFF155E75), Color(0xFFA5F3FC)), // petrol / ice
  (Color(0xFF2DD4BF), Color(0xFF042F2E)), // teal / ink green
  (Color(0xFF0F766E), Color(0xFFFDE68A)), // deep teal / butter
  (Color(0xFF064E3B), Color(0xFF6EE7B7)), // forest / mint
  (Color(0xFF4ADE80), Color(0xFF052E16)), // green / pine
  (Color(0xFF3F6212), Color(0xFFD9F99D)), // olive / lime
  (Color(0xFFFEF08A), Color(0xFF713F12)), // lemon / umber
  (Color(0xFFFBBF24), Color(0xFF1C1917)), // amber / black
  (Color(0xFFFB923C), Color(0xFF431407)), // orange / chestnut
  (Color(0xFFF87171), Color(0xFF450A0A)), // coral / maroon
  (Color(0xFF7F1D1D), Color(0xFFFECACA)), // wine / rose
  (Color(0xFFDB2777), Color(0xFFFFFFFF)), // raspberry / white
  (Color(0xFF831843), Color(0xFFFBCFE8)), // plum / pink
  (Color(0xFFF0ABFC), Color(0xFF4A044E)), // orchid / aubergine
  (Color(0xFFE7E5E4), Color(0xFF7C2D12)), // sand / rust
  (Color(0xFFA8A29E), Color(0xFF1C1917)), // stone / black
  (Color(0xFFFAFAFA), Color(0xFF18181B)), // white / ink
  (Color(0xFF18181B), Color(0xFFFAFAFA)), // ink / white
  (Color(0xFF27272A), Color(0xFFFBBF24)), // graphite / amber
];

/// The style a playlist shows: its own choice, else one picked from its id
/// (stable, and the same on every device).
int playlistCoverStyle(String playlistId, int? chosen) {
  if (chosen != null && chosen >= 0 && chosen < playlistCoverStyles.length) {
    return chosen;
  }
  var h = 0;
  for (final c in playlistId.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return h % playlistCoverStyles.length;
}

/// A playlist's cover: its name on a flat colour pair. Small covers (rows)
/// show the first letters only.
class PlaylistCover extends StatelessWidget {
  const PlaylistCover(
      {super.key,
      required this.name,
      required this.style,
      required this.size,
      this.radius = 12});

  final String name;

  /// Index in [playlistCoverStyles] (see [playlistCoverStyle]).
  final int style;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) =
        playlistCoverStyles[style.clamp(0, playlistCoverStyles.length - 1)];
    final text = name.trim().isEmpty ? 'Playlist' : name.trim();
    final small = size < 72;
    final Widget label;
    if (small) {
      label = Center(
        child: Text(_initials(text),
            maxLines: 1,
            style: TextStyle(
                fontFamily: Uv.titleFont,
                fontSize: size * 0.36,
                fontWeight: FontWeight.w500,
                height: 1,
                color: fg)),
      );
    } else {
      final pad = size * 0.1;
      label = Padding(
        padding: EdgeInsets.all(pad),
        child: Align(
          alignment: Alignment.bottomLeft,
          child: Text(text,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              // The cover keeps its size whatever the text scale.
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                  fontFamily: Uv.titleFont,
                  fontSize: size * _fontFactor(text),
                  fontWeight: FontWeight.w500,
                  height: 1.08,
                  letterSpacing: -0.3,
                  color: fg)),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius.clamp(0, size / 4)),
      child: SizedBox.square(
        dimension: size,
        child: ColoredBox(color: bg, child: label),
      ),
    );
  }

  /// Short names large, long names smaller.
  static double _fontFactor(String text) {
    final longestWord = text
        .split(RegExp(r'\s+'))
        .fold<int>(0, (m, w) => w.length > m ? w.length : m);
    final n = text.length > longestWord * 1.6 ? text.length : longestWord * 2;
    if (n <= 8) return 0.2;
    if (n <= 16) return 0.16;
    if (n <= 28) return 0.13;
    return 0.11;
  }

  static String _initials(String text) {
    final words = text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final letters = words.length >= 2
        ? [for (final w in words.take(2)) w.characters.first]
        : text.characters.take(2).toList();
    return letters.join().toUpperCase();
  }
}

/// Lets the user pick [name]'s cover colours; returns the chosen index.
Future<int?> pickPlaylistCoverStyle(
    BuildContext context, String name, int current) {
  return showDialog<int>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Cover colours'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (var i = 0; i < playlistCoverStyles.length; i++)
              Semantics(
                button: true,
                selected: i == current,
                label: 'Colours ${i + 1}',
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.pop(c, i),
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          width: 2,
                          color: i == current
                              ? Uv.accent
                              : Colors.transparent),
                    ),
                    child: PlaylistCover(
                        name: name, style: i, size: 88, radius: 8),
                  ),
                ),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel')),
      ],
    ),
  );
}
