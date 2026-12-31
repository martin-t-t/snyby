import 'package:flutter_test/flutter_test.dart';
import 'package:snyby/anime/anime_themes.dart';

/// Asks the real AnimeThemes, with SnyBy's own code, whether openings and
/// endings can still be read: its schema changes without notice. Run once a
/// day by .github/workflows/anime-themes.yml, never with the other tests.
/// No video is opened.
void main() {
  /// A site down for a moment is not a change: three tries.
  Future<List<AnimeTheme>> read(int id,
      {List<String> titles = const [], int? year}) async {
    for (var attempt = 1;; attempt++) {
      try {
        return await AnimeThemesReader().themes(id, titles: titles, year: year);
      } on ThemesUnavailable {
        if (attempt == 3) rethrow;
        await Future<void>.delayed(const Duration(seconds: 45));
      }
    }
  }

  void complete(List<AnimeTheme> themes) {
    expect(themes.map((t) => t.kind), contains(ThemeKind.opening));
    expect(themes.map((t) => t.kind), contains(ThemeKind.ending));
    expect(themes.where((t) => t.artists.isNotEmpty), isNotEmpty,
        reason: 'no artist');
    expect(themes.where((t) => t.video != null), isNotEmpty,
        reason: 'no video link SnyBy accepts');
  }

  const timeout = Timeout(Duration(minutes: 5));

  // Sousou no Frieren, 2023.
  test('a show by its AniList id', () async {
    complete(await read(154587));
  }, timeout: timeout);

  test('a show by its title, when no AniList id leads to it', () async {
    complete(
        await read(999999999, titles: ['Sousou no Frieren'], year: 2023));
  }, timeout: timeout);
}
