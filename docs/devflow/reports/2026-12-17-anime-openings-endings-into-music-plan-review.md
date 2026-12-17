# Plan Review Report

**Feature**: Anime openings & endings into Music
**Plan**: docs/devflow/reports/plans/2026-12-17-anime-openings-endings-into-music.md
**Reviewer**:
- Internal personas: architect (opus), security (opus) and qa (sonnet) in round 1, then one combined opus reviewer in rounds 2 and 3.
- External: **none ran**. Codex is not installed (`no codex binary supports 'exec --json'`), and the `claude` CLI is not on PATH for the fallback either.

**Rounds**: 3
**Result**: NEEDS_USER_DECISION. The internal review approved the plan, but the external
cross-tool review could not run.
**Blocking**: 4 resolved / 0 open (QA-1/ARCH-7, QA-2, R2-1, plus the fix-induced R2-1)

## Review History

### Round 1
- **Security: APPROVED**, with 5 non-blocking findings:
  - SEC-1: the Jikan regex can backtrack on a long line.
  - SEC-2: the number of themes and the field lengths are unbounded.
  - SEC-3: `int.parse` can throw on an overflowing number.
  - SEC-4: a `TypeError` escapes the source fallback.
  - SEC-5: privacy; the theme list is requested when the page opens.
- **QA: ISSUES.**
  - Blocking:
    - QA-1: `addAll` takes the playlist before it knows anything was found.
    - QA-2: no lock, so two callers can create two playlists.
  - Non-blocking:
    - QA-3: transient failures are cached as Not found.
    - QA-4: the match cache is keyed by position.
    - QA-5: the cache write and the SnackBar depend on `mounted`.
    - QA-6: one source failing plus an empty answer is cached as "none".
    - QA-7: the name-based adoption picks a playlist non-deterministically.
    - QA-8: the widget test harness needs more detail.
    - QA-9: the live check skips the iPhone.
    - QA-10: duplicate sequence numbers (fine).
- **Architect: ISSUES, non-blocking.**
  - ARCH-1: `ImportSite.anime` stretches the enum.
  - ARCH-2: `sourceKeysIn` belongs in the repository.
  - ARCH-3: Riverpod 3 retries the provider by itself.
  - ARCH-4: the test needs a `runAsync` loop.
  - ARCH-5: the cache is keyed by position.
  - ARCH-6: "Not found" means two things.
  - ARCH-7: the same issue as QA-1.
  - ARCH-8: reading `ref` after unmount; the fixture URL must be encoded.
- **External**: FAILED, no backend available (see above).

### Round 2
- **Delta.** All blocking findings and every cheap non-blocking one were fixed in the plan.
  ARCH-1 and ARCH-2 were kept as they are.
- **Result: ISSUES.**
  - Blocking: R2-1. Caching only found songs removed the "Not found + Search" state.
  - Non-blocking:
    - R2-2: what the row + does when nothing is found.
    - R2-3: `_serial` must not carry an error over to the next run.
    - R2-4: the widget test must insert the show row and scroll.
    - R2-5: the second-pass results must map back by index.

### Round 3
- **Delta.** R2-1 through R2-5 were fixed: `_missing` set, row + rule, error-proof `_serial`,
  test setup, index mapping and an explicit `createdAt` sort.
- **Result: APPROVED**, with 4 non-blocking notes (N1–N4).

## Not actioned — findings I decided not to fix now

| ID | Finding | Raised by | Blocks | Why not now | Suggested next step |
|----|---------|-----------|--------|-------------|---------------------|
| ARCH-1 | `ImportSite.anime` stretches a link-source enum | architect | no | Works as is; the alternative refactors `match` | Add `ImportService.matchTracks` if another non-link source appears |
| ARCH-2 | `sourceKeysIn` would fit `LibraryRepository` better | architect | no | Making it public is acceptable; smaller diff | Move it when the repository is next touched |
| SEC-5 | Jikan and AnimeThemes see which shows the user opens | security | no | Same kind of traffic as AniList already; noted in Risks | Fetch on demand if the user prefers |
| QA-10 | Sequence numbers can collide in AnimeThemes | qa | no | Dedup is by title and artist | None |
| N1 | Test snippet uses a bare `db` | round 3 | no | Implementation detail | Use `s.repo.db` inside `tester.runAsync` |
| N2 | How the test reaches the show page | round 3 | no | Implementation detail | Pump `AnimeShowPage(mediaId: 1)` directly; don't tap Open or Search (they need a router) |
| N3 | Sorting by `createdAt` can tie | round 3 | no | Rare | Break ties by `id` |
| N4 | `_runs` entries are never removed | round 3 | no | One future per show, harmless | None |

## Final Status
The plan is approved by three rounds of internal review. Every blocking finding is resolved.
**No external (cross-tool) review ran.** Neither Codex nor the `claude` CLI is available on
this PC, so devflow's "different tool's eyes" gate is not met. The implementer should apply
N1–N3 while coding.
