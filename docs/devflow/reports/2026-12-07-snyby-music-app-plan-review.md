# Plan Review Report

**Feature**: SnyBy — free, serverless music app (Windows + iOS) with P2P Wi-Fi sync and PC downloader
**Plan**: `docs/devflow/reports/plans/2026-12-07-snyby-music-app.md` (M1 Foundation, detailed)
**Spec**: `docs/specs/2026-12-07-snyby-design.md` (all milestones M1–M4)
**Reviewer**: internal personas only — architect (opus), security (opus), QA (sonnet). **No external cross-tool review**: the configured external backend (Codex CLI) is not installed on this machine and the Claude CLI fallback is absent; the user chose to proceed with internal reviews only.
**Rounds**: 4
**Result**: APPROVED_WITH_NOTES
**Blocking**: 8 resolved / 0 open

## Review History

### Round 1
- Architect: ISSUES — blocking ARCH-1 (single HLC per row clobbers favorite/tags), ARCH-2 (random track ids duplicate across devices), ARCH-3 (absolute iOS paths break on reinstall); non-blocking ARCH-4..12 (pull by seq, unbounded change log, local_files keying, deletes leave files, iOS scan of store, HLC counter overflow, no FKs, wrong cross-refs/rustup, case-sensitive search).
- Security: APPROVED with SEC-1..10 (binary verification, yt-dlp option injection, dart:io mTLS limits, revocation, pairing code, change validation, CI supply chain, IP filter, key storage/log redaction, aria2 RPC).
- QA: ISSUES — blocking QA-1 (`package:test` under `flutter test`), QA-2 (generated code before tests), QA-3 (hash concurrency untestable), QA-4 (no 50k scale tests); non-blocking QA-5..11.
- External: attempted, failed (no Codex binary) — no verdict.

### Round 2
Delta: per-field-group HLCs, UUIDv5 track ids, relative store paths, flutter_test everywhere, Conventions block, injected hasher, 50k test, plus all applied non-blockers and SEC spec text.
- Architect: ISSUES — new blocking ARCH-13 (deleted external track revived by rescan); non-blocking ARCH-14..18.
- Security: APPROVED with SEC-11..13 + follow-ups on SEC-7/9/10.
- QA: APPROVED with QA-12..15.

### Round 3
Delta: `excluded` column, `ImportOrigin {userImport, rescan}`, rescan-never-revives tests; ARCH-14..18, QA-12..15, SEC follow-ups applied.
- Architect: APPROVED (ARCH-13 closed) with ARCH-19..22.
- Security: APPROVED with SEC-14, SEC-15.
- QA: APPROVED with QA-16, QA-17.

### Round 4 (confirmation)
Delta: import-origin rules, revival clears `excluded`, `ImportResult.skipped`, bulk-insert hash naming, spec revocation rule.
- Architect: APPROVED (notes ARCH-23, ARCH-24, revocation-order note).
- Security: APPROVED (note SEC-16).
- QA: APPROVED (note QA-18).

## Not actioned — findings I decided not to fix now

| ID | Finding | Raised by | Blocks | Why not now | Suggested next step |
|----|---------|-----------|--------|-------------|---------------------|
| ARCH-23 | Re-picking a folder (userImport) never revives unchanged excluded files because the scanner's `known` snapshot includes excluded rows | Architect R4 | no | Arrived in the final confirmation round; editing would invalidate the approved snapshot | During Task 10: for `userImport` folder scans, omit excluded rows from `known`; add a test |
| ARCH-24 | Task 10 test wording "store file arriving later for a tombstoned hash" overlaps with "inbox revives" | Architect R4 | no | Wording only | During Task 10: read it as "file with tombstoned hash found at a new path by rescan → excluded, not revived" |
| QA-18 | New tests (skipped result, inbox revival, delete→re-import→playable) listed in Step 4, not Step 3 | QA R4 | no | Ordering nit | Write them first anyway (TDD) when doing Task 10 |
| SEC-16 | Compromised device could revoke honest devices first; recovery needs re-paired device to revoke the attacker | Security R4 | no | M2 design detail | Add to M2 plan: re-pair flow lets user revoke suspects; local revocations applied before syncing |
| ARCH-R4-rev | Revocation validity evaluated on arrival is order-dependent; mutual revocations may diverge | Architect R4 | no | M2 design detail | Add to M2 plan: store `revokedBy`, compute effective revocations deterministically from the whole set |
| EXT | No external cross-tool review happened | devflow | no | Codex CLI not installed; user chose internal-only | Optionally `npm i -g @openai/codex` + `codex login` and run `devflow:review` on the plan or on M1 code |

## Final Status
M1 plan approved after 4 internal rounds; all 8 blocking findings resolved (QA-1..4, ARCH-1..3, ARCH-13). Spec carries the M2/M3 security and sync design corrections. Remaining notes are non-blocking and listed above for the implementer and the M2 plan.
