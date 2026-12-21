# Plan Review Report: revision of 2026-12-21

**Feature**: an anime's Music page (openings, endings, soundtrack). Songs can be added to Music,
and theme videos play in the episode player.
**Plan**: [plans/2026-12-17-anime-openings-endings-into-music.md](plans/2026-12-17-anime-openings-endings-into-music.md)
**Earlier review** (of the first version): [2026-12-17-anime-openings-endings-into-music-plan-review.md](2026-12-17-anime-openings-endings-into-music-plan-review.md)
**Reviewers**: internal personas only. Architect and security ran on Opus, QA on Sonnet.
- **External review not run**: the config asks for codex, and neither `codex` nor the `claude`
  CLI is on this machine's PATH (EXT-0).

**Rounds**: 3
**Result**: NEEDS_USER_DECISION. Only because the external review is missing. The internal
review approves.
**Blocking**: 9 resolved / 0 open internally, plus EXT-0.

**Choices confirmed with the user (2026-12-21)**: the soundtrack comes from YouTube Music
albums; videos are streamed; the button and page are named "Music".

## Review history

### Round 1: all three reviewers found issues
- **Blocking findings:**
  - **SEC-6 = QA-1 = ARCH-2:** the route key was decoded twice. go_router already decodes path
    parameters, so a title with "100%" would crash.
  - **QA-2:** the merge and dedupe could lose a theme or its video:
    - the dedupe ignored the kind;
    - nothing chose which duplicate kept the video;
    - a Jikan theme could match a different song by sequence alone.
  - **ARCH-1:** leaving a theme video went to the Watching page, because it was opened with
    `go` and `_leave`'s fallback was fixed.
  - **ARCH-3:** the `_title` instruction was wrong, and five "Episode N" labels were not covered.
  - **ARCH-4:** choosing a track during an OP would have changed the show's episode track
    defaults.
- **Non-blocking findings, applied:**
  - SEC-7: exact host and `.webm`; `ytdl=no`, `load-unsafe-playlists=no` and a protocol
    whitelist for themes.
  - SEC-8: no URL in a route.
  - QA-3 to QA-8.
  - ARCH-5 to ARCH-8: a no-op PositionSaver, switching to the Music part before links into
    Music, FutureProvider types, route order.

### Round 2: QA and security approved; the architect found one new blocker
- **ARCH-9, blocking:**
  - With `push`, `routerDelegate.currentConfiguration` and `routeInformationProvider` give the
    page underneath the player. So `_routeChanged` would never clear `_away` after the user
    leaves the Anime part and comes back.
  - The fix uses `GoRouter.of(context).state.uri.path`.
  - The same flaw exists today for episodes, and the fix covers them too. The PR will say so.
- **SEC-10:** the conflicting advice (keep `currentConfiguration`) is superseded by ARCH-9.
- **Non-blocking findings, applied:**
  - ARCH-10: the label is page state, and the episode screenshot name is unchanged.
  - ARCH-11: the claim about the part switcher was dropped; it is checked live.
  - ARCH-12: `_saver` is built per item.
  - QA-10 to QA-13: a listenManual keeps the provider alive; the title match must be non-empty;
    a final dedupe; null sequences skip used numbers.
  - SEC-9: the Risks section names the exact host.

### Round 3: all three approved
- QA walked the merge over the fixtures by hand. The expected result in Task 8 holds exactly.
- The architect checked ARCH-9 against go_router 18.1.5: `state`, `ImperativeRouteMatch` and
  `goBranch` restore.
- **Non-blocking findings, applied:**
  - ARCH-13: test setup details.
  - ARCH-14 = QA-14: `_label` is listened to and disposed.
  - QA-15: the theme route sits inside the anime branch in the test.
  - QA-16: dedupe tie-break with null sequences.

## Not actioned: findings I decided not to fix now

| ID | Finding | Raised by | Blocks | Why not now | Suggested next step |
|----|---------|-----------|--------|-------------|---------------------|
| EXT-0 | No external (cross-tool) review: codex and the `claude` CLI are missing | devflow | yes (process) | It cannot run on this machine | Install codex or the Claude Code CLI, then rerun the plan review, or accept the internal review |
| ARCH-11 | The part switcher may show over a pushed player (`Shell` gets the page underneath); this is already the case for episodes | architect | no | Existing behaviour, outside this feature | Task 9 checks it live; if it shows, a separate fix passes `GoRouter.state.uri.path` to `Shell` |
| QA-7 (part) | A loose word match ("Re:Zero" → "zero") can list another show's OST | QA | no | It is only a link, and nothing is added without a click | Tune with real results after the live check |
| SEC-7 (part) | The trust root is still animethemes.moe (a redirect on their side is followed over https) | security | no | Accepted: it is the content source | None |
| ARCH-1/2/SEC-5 of 17 Dec, N1–N4 | Carried over from the first review | — | no | Unchanged; see the earlier report | As listed there |

## Final status

The plan is internally approved after three rounds, with nothing blocking. It can't be marked
DONE without a cross-tool review (EXT-0). The user decides whether the internal review is
enough.
