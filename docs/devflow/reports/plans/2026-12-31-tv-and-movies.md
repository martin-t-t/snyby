# Plan — TV & Movies, for SnyBy 1.0.0

> **Status: DRAFT, to be approved by the user.** No issue is created and nothing is built before that.

**Goal.** The third part of SnyBy, the orange circle, opens. You search for a series or a movie,
keep your own list (to watch, watching, watched), play the files you have or download from links
and feeds you add, and pick up where you stopped on any of your devices.

**Decisions taken with the user (2026-12-31).**

| # | Topic | Decision |
|---|---|---|
| T1 | Titles, posters, episodes | **Cinemeta**, Stremio's public catalog. No account, no key. |
| T2 | Your list | **Kept in SnyBy** and synced between your devices. No Trakt. |
| T3 | Getting files | **Folders you have, links you paste, RSS feeds you add.** No torrent site is built in, named or searched in this part. |
| T4 | Languages | **Original audio, English subtitles.** You can change both in the player; the choice is remembered per title. |

**Proposed here, to confirm with the plan.**

| # | Topic | Proposal |
|---|---|---|
| P1 | Name | The part is called **TV & Movies** (today's dimmed circle says "TV & Series"). |
| P2 | Until 1.0.0 | Everything is merged step by step, but the circle stays dimmed until the last task. A fix release (0.9.15…) stays possible at any time. |
| P3 | End of an episode | Stop and go back to the title's page, as for Anime. No autoplay. |
| P4 | Watched | At 90 %, or by hand. In this part SnyBy is the only record, so what you mark here is your progress. |

**Out of scope for 1.0.0.** Trakt, IMDb or Letterboxd import; a built-in torrent search; new-episode
notifications; automatic downloads; subtitles fetched from a site (a subtitle file can be added by
hand, as in Anime); casting; trailers; recommendations.

---

## What was checked

- **Cinemeta** (tried on 2026-12-31, no key):
  - `catalog/{movie|series}/top/search=<words>.json` finds titles. French titles work too:
    "la casa de papel" gives *Money Heist*, "le fabuleux destin d'amélie" gives *Amélie*. Names come
    back in English.
  - `meta/{movie|series}/<imdb id>.json` gives the year, summary, genres, runtime, status, country,
    poster, background and, for a series, each episode's season, number, name, date and picture.
  - Season 0 holds recaps and specials (21 of them for *Severance*).
  - The search misses some titles (*Big Buck Bunny*, *Tears of Steel*).
  - No published terms for use by other apps were found. See Risks.
- **Ids are IMDb's** (`tt…`). TMDB and TVmaze can both be asked by IMDb id, so another source can
  replace Cinemeta without losing the list, the files or the positions.
- **What Anime already has and can serve both:** the player, the aria2 engine (PC), the built-in
  torrent engine (phones), the copy from PC to phone, the folder scan, the RSS reader, the links
  reader, the Thor's bottom screen.
- **What is Anime's only:** a show is one AniList number and an episode one number, with **no
  season**. `S02E05` is read as episode 5 when a file is stored. The TV part can't reuse the anime
  tables as they are.

## Architecture

```
lib/tv/
  catalog.dart         TvCatalog (interface): search(words), title(id)
  cinemeta.dart        CinemetaCatalog implements TvCatalog
  tv_names.dart        reads "Show.Name.S02E05.1080p", "Movie.Title.2010.1080p"
  tv_service.dart      refreshes titles on the list
  tv_providers.dart
lib/video/             shared by Anime and TV (moved out of lib/anime, Task 3)
  video_store.dart     VideoStore (interface): files, positions, requests, feeds of one part
  downloads, copy, folders, feeds, playback, torrent engines
lib/data/repo/tv_repository.dart        the list, episodes, progress
lib/data/repo/tv_video_store.dart       VideoStore over the tv_* tables
lib/ui/tv/             home, search, title page, downloads, files, settings
```

**New tables, not the anime ones** (schema v13). An older SnyBy refuses rows of a table it does not
know. If TV rows were put in the anime tables, a PC still on 0.9 would download them and file them
under the wrong season.

| Table | Holds | Id |
|---|---|---|
| `tv_titles` | kind (series, movie), name, year, poster, background, summary, genres, runtime, status, country, your status (none, to watch, watching, watched), added and changed dates | `tt…`, or `my-<uuid>` for one you typed in |
| `tv_episodes` | season, number, name, air date, picture | `<title>\|<season>\|<number>` |
| `tv_files` | which device has which file, size, length, source | `<device>\|<title>\|<season>\|<number>` |
| `tv_watch` | position, length, watched, when | `<title>\|<season>\|<number>` |
| `tv_requests` | downloads asked for; the wanted episodes with their seasons | uuid |
| `tv_feeds` | your feeds | uuid |

A movie is season 0, number 0 of its title, so files, positions and downloads have one shape.
Series specials are season 0 from number 1.

**One download queue.** Both parts share one queue, one aria2 and one limit of downloads at a time.
Two queues would double the limit and start two aria2.

**Sync.** A third domain, `tv`, next to music and anime, with its own switch.

---

# Phase A — Foundations

## Task 1 — Mockups
On PC, iPhone and Thor: the home page, the search, a series, a movie, the downloads. In the look of
0.6.0, in orange. **Done when** the user approves them. Nothing on screen is built before.

## Task 2 — Titles and your list
- `TvCatalog`, `CinemetaCatalog`, schema v13, `TvRepository`, the sync domain and its codec.
- The app takes only what it knows from an answer: sizes capped, ids checked (`tt` and digits),
  pictures over https from `images.metahub.space` and `episodes.metahub.space` only.
- A title is saved when you add it to your list or open it. Titles on your list are read again once
  a day at most, for new episodes. When Cinemeta does not answer, the saved one stays.
- **Add it by hand:** a name, a year, movie or series, when the search does not find it. For a
  series you give the number of episodes per season.
- **Tests:** recorded answers (search, movie, series, empty, broken, too large); v12 → v13
  migration; two devices adding, changing and removing the same title; a 0.9 device ignoring
  `tv` rows and receiving them once updated.

## Task 3 — One video engine for both parts
- `VideoStore`, and the downloads, copy, folders, feeds and player asking it instead of
  `EpisodeRepository`. The anime store implements it over today's tables.
- **No change for the user, no schema change.** Anime's existing tests pass with only their imports
  and set-up edited.
- The riskiest task: on its own, before anything depends on it.

# Phase B — Your list and your files

## Task 4 — The pages
- **Home:** *Continue* (what you started), *Watching* (next episode, "2 to watch"), *To watch*,
  *Watched*; series, movies or both.
- **Search:** your list first, then Cinemeta, after typing pauses. As Anime's search does.
- **A series:** poster, summary, seasons as tabs, episodes with their state and date, specials last,
  *mark the season watched*. **A movie:** the same page without episodes.
- **Your status** moves by itself: playing puts a title in *Watching*; the last episode of an ended
  series, or a movie watched, puts it in *Watched*. You can always set it.
- Phone, PC and Thor layouts, D-pad included. Routes `/tv`, `/tv/title/:id`, `/tv/play/…`.
- **Tests:** each page in the three sizes; status rules; offline; no result.

## Task 5 — Folders you have
- `tv_names.dart` reads `S02E05`, `S02E05E06`, `2x05`, `Season 2/05 - Name.mkv`, and
  `Title (2010)`. The year tells two movies or series of the same name apart.
- Files are matched to your list first. Others are listed under *Not matched*: SnyBy proposes a
  title from the search, and you confirm it or pick another. Files are never moved or renamed.
- **Tests:** a table of at least 60 real-looking names, wrong matches included ("1917", "2012",
  "24", "The 100", a show with a year in its name).

## Task 6 — The player
- Plays a TV file with the anime player: seeking, speed, subtitles, Thor controls, *next episode*
  across seasons.
- **Subtitles:** full English first, then the file's default. Signs-only and forced ones are not
  chosen.
- **Original audio:** a track the file marks as original (by flag or name), else one in the
  language of the title's country, else the file's default. Never a commentary.
- Position saved and synced; watched at 90 %.
- **Tests:** track choice on lists of tracks (MULTI, VFF + VO, commentary, no language); next
  episode at the end of a season; resume on the other device.

# Phase C — Getting files

## Task 7 — Links and the queue
- *Add a link* on a title's page or in Downloads: magnet, `.torrent`, direct video. SnyBy guesses
  the title, season and episodes; you confirm.
- A season pack: the right files are picked by season and number. Samples and extras are left out.
- Files go to `<folder>/<Title>/Season 02/` and `<folder>/<Movie> (2010)/`. The folder is chosen in
  Settings. The one-time notice is shown before the first source.
- **Tests:** packs with several seasons; a movie with a sample; one queue shared with Anime (limit,
  order, stop, retry); the disk is full.

## Task 8 — Feeds you add
- RSS feeds of this part, checked every 30 minutes by the PC. Items that match a title on your list,
  not watched and not already here, are offered. **Nothing downloads without your click.**
- SnyBy suggests no feed.
- **Tests:** matching by season and year; two series of the same name; a feed that fails.

# Phase D — Phones and 1.0.0

## Task 9 — iPhone, Android and Thor
- Copy an episode or a movie from the PC, or download it on the phone, with Anime's rules (Wi-Fi,
  in the background on Android).
- Movies are large: the free space is checked before a copy or a download starts. The largest
  file accepted from the PC is raised if 4K movies need it.
- **Expected: no Swift change.** If one is needed, the user is asked before it is merged.

## Task 10 — Opening the part
- The circle is lit and renamed; `Ctrl+3`; Settings › TV & Movies; What's new; README; credits.
- A daily check that Cinemeta still answers, next to AnimeThemes'.
- `docs/1.0.0-acceptance.md`: what the user checks on the PC, the iPhone and the Thor.
- Version 1.0.0. **Released only when the user says so.**

---

## Order

```
1 ──► 4
2 ──► 4 ──► 5 ──► 6 ──► 9 ──► 10
3 ──► 5     7 needs 3, 4, 5      8 needs 7      9 needs 6, 7
```

1, 2 and 3 can be done at the same time. After Task 6 the part is already usable with your own files.

## Risks

| Risk | Answer |
|---|---|
| Cinemeta closes, changes, or refuses other apps (no terms found) | Everything goes through `TvCatalog`; ids are IMDb's; saved titles stay; daily check. TMDB (free key) is the replacement, about the size of half of Task 2. |
| Cinemeta misses a title | *Add it by hand*. |
| Task 3 breaks Anime | Done alone, no change of behaviour, today's tests, then tried by the user on an anime episode before Phase B builds on it. |
| A file is put on the wrong title | You confirm anything not already on your list; a match can be changed; files are never renamed. |
| The original language is wrong | The player's menu; the choice is remembered per title. |
| Copyright | No source built in, named or suggested; the notice; tests only with free films (Sintel, Tears of Steel, Big Buck Bunny). |

## Done when

- A new user, without any account, adds a series and a movie, plays both from a folder on the PC,
  and resumes them on the phone.
- A season pack of free videos added by a link lands on the right episodes.
- Anime and Music behave as in 0.9.14, and a device still on 0.9 keeps syncing with one on 1.0.0.
- `flutter analyze` and every test pass; Windows, iPhone and Android build.
