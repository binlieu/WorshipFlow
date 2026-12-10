# Current status

Updated: 2026-11-27 (night run)

## Summary

On 2026-11-22 (night) `main` passes `./scripts/check.sh` with 3,476 package tests and Debug and Release builds; the schema is v15. The whole operator workflow (library, edit, playlist, preview, live to audience, stage and broadcast compositions, media, cues, macros, MIDI, remote control, scripture, program packages) is Implemented and Unit Tested, and the modes are measured against the design by rectangles (UI-008). Keyboard control has been run with real key events through the debug hook (FIX-N, FIX-V); almost none of the 2026-11-22 features has been operated by a person. SDI output is Simulated only: no video hardware is owned, so nothing is Hardware Verified or Live-Service Verified. The Phase 0 timing criterion (KI-007) depends on the soak result recorded in `docs/15-agent-handoff.md`. The table below is per slice and was last filled in on 2026-11-21: its test counts are the counts when each slice landed, and slices after UI-005h (FIX-K to FIX-V, UI-005c to g, UI-006, SYS-015, UI-007, UI-008, TESTDATA-001) have no row; see `docs/17-change-log.md` and `docs/15-agent-handoff.md` for those.

REVIEW-5 (0 high, 6 medium, 23 low) and FIX-W (M1 to M5 and the migration-backup low fixed; M6 open until after the idle soak); FIX-X then fixed lows L3, L9 and L13 (Blackout keeps video objects playing; marker delete asks first); not yet in an installed build (build 197 has neither FIX-W nor FIX-X).

2026-11-26: FIX-Y fixed the remaining lows outside the output path (REVIEW-5 L2, L4, L7, L8, L10, L11, L14, L15, L16; REVIEW-4 L1, L7; KI-280) and FIX-Z replaced the capture sample's copyrighted chorus with public-domain verses. Open from the reviews: M6 and L17 to L23 (output path), planned as OUT-002f in the night run AI/specs/NIGHT-RUN-2026-11-27.md. Build 197 is still the installed build and has none of FIX-W, FIX-X, FIX-Y or FIX-Z.

2026-12-10 (install): build 231 (NDI input) installed for the owner, library backed up first to `WORSHIPFLOW-backup-2026-12-10-a`; not launched yet.

2026-12-10 (later): MEDIA-004b on `main`: live sources connect to real NDI sources through the user's installed runtime. Gate passed on the third run with 3,819 tests (KI-295). Verification: Unit Tested, Simulated, and seen as a one-Mac loop-back; not verified on a network; nothing Hardware Verified.

2026-12-10: MEDIA-004a on `main`: live sources (to become NDI input) against a fake source, migration v16 (one-way), ADR-0010 accepted, NDI licence read and accepted by the owner. Gate passed on the fourth run with 3,762 tests (three runs failed in load-flaky tests, KI-295). Verification: Unit Tested and Simulated; not seen running; no real NDI connection yet. No new build packaged.

2026-11-27 (evening): FIX-AC on `main` (`ef42cbf`): video object heard under Clear words, package format 2, bundled King James Version in the packaged build. Gate passes with 3,713 tests. Build 224 packaged and then installed for the owner the same evening (library backed up first to `WORSHIPFLOW-backup-2026-11-27-d`). Verification: Unit Tested; the bundled import was also seen in a scratch launch of the packaged build. Hardware Verified: nothing.

2026-11-27 (night run): gate passes on `main` with 3,639 tests (second run; the first failed in one callback-wait test under load). An idle 60-minute soak of the installed build's code on the 60 Hz display presented 216,003 frames and dropped 2, both in one event 0.18 s after start; nothing after that (Simulated on one native display; not Hardware Verified). Build 210 with FIX-W to FIX-Z is packaged and not installed. OUT-002f (M6 and the output-path lows) was merged the same morning after before/after soaks of 10 minutes at 60 Hz (3 dropped before, 2 after, all at start-up); gate 3,669 tests; build 215 holds it and was installed for the owner on 2026-11-27. FIX-AA (the app does not read the Desktop at launch, KI-291; gate 3,671 tests) followed the same day after build 215 waited at launch behind a macOS permission question; build 219 holds it and replaced build 215 in Applications on the owner's word. It launched to its window with no permission question (one launch, seen by the coordinator). FIX-AB (the Show grid follows Live and Preview; a bin video clicked as background is heard; KI-292; gate 3,690 tests) followed from the owner's report on build 219: Implemented and Unit Tested, scrolling seen in a debug run, sound not played, Not Verified by hand. Build 221 holds it and replaced build 219 in Applications on the owner's word the same afternoon.

## Verification by slice

| Slice | Implemented | Unit Tested | Simulated | Hardware Verified | Live-Service Verified |
|---|---|---|---|---|---|
| OUT-001 render spike | Yes | Yes (21 tests) | n/a | Not Verified | Not Verified |
| SYS-001 SQLite store | Yes | Yes | n/a | n/a | Not Verified |
| OUT-002 screens and live control | Yes | Yes | Yes (fake outputs and displays) | Not Verified | Not Verified |
| OUT-003/SLIDE-002 themes, Looks, props, image layers | Yes | Yes | n/a | Not Verified | Not Verified |
| OUT-004 operator workspace (with LIB-001, LIB-002, LIB-003, SLIDE-005) | Yes | Yes (logic) | n/a | Not Verified | Not Verified |
| APP-001 integration pass (settings in SQLite, focus, section orders, theme editor) | Yes | Yes (logic) | n/a | Not Verified | Not Verified |
| HW-004 real bridge wired into the app and the test kit | Yes | Yes | Yes (simulated; driver-absent state run for real) | **Not Verified** | Not Verified |
| HWTEST-001 hardware test kit and log bundle | Yes | Yes | Yes (simulated card, with injected faults) | Not Verified | Not Verified |
| CUE-002b cues, macros, schedule, MIDI and remote control wired into the app (schema v10), with FIX-E review fixes | Yes | Yes (2126 tests) | Debug snapshot hook; MIDI through a virtual port and the remote server on loopback only | Not Verified | Not Verified |
| UI-003 Show mode to design revision 2 (dock, controller, toolbar timers, tabs, Quick edit tab, stage message) | Yes | Yes (logic, 2010 tests at the end of Part 1) | Debug snapshot hook with real key events only | Not Verified | Not Verified |
| UI-002 Screens signal map, Edit/Media/Stage to the design, light appearance, playlist headers and countdowns (schema v8) | Yes | Yes (logic) | Simulated card only | Not Verified | Not Verified |
| UI-005h output looks (type weights and sizes, audience gradient, lower-third plate and accent bar in the key matte, stage composition, Classic themes; schema v13) | Yes | Yes (UI005hTests, 2645 tests at the end) | Simulated (SDI readback, simulated card) | **Not Verified** (no keyer has seen the matte) | Not Verified |
| UI-001 six-mode shell, design tokens, app icon, Show mode, Blackout | Yes | Yes (logic) | n/a | Not Verified | Not Verified |
| LIB-004c scripture interface (Scripture view, passages in Show, playlist items, Translations screen; no migration) | Yes | Yes (logic) | Debug snapshot hook with invented text and real key events | Not Verified | Not Verified |
| LIB-004b scripture store and import tool | Yes (no interface) | Yes | Tool run against the owner's real database | n/a | Not Verified |
| LIB-004 scripture engine rules (Phase 4) | Yes (rules only) | Yes (109 tests) | n/a | n/a | Not Verified |
| CUE-001 cue engine rules (Phase 3) | Yes (rules only) | Yes (191 tests) | n/a | n/a | Not Verified |
| HW-003 real DeckLink bridge (SDK 16.0) | Yes | Yes (mapping and driver-absent only) | n/a | **Not Verified** | Not Verified |
| HW-002, OUT-005 SDI and mirrored outputs in the app | Yes | Yes | Yes (simulated card, real-time driver) | Not Verified | Not Verified |
| HW-001, KEY-001 SDI engine with simulated device | Yes | Yes | Yes (simulated Duo 2, manual clock) | Not Verified | Not Verified |
| MEDIA-005, MEDIA-006 audio library and routing | Yes | Yes | Silent render path only | Not Verified | Not Verified |
| SLIDE-001b slide objects editor and reflow fixes | Yes | Yes (logic) | n/a | Not Verified | Not Verified |
| MEDIA-001 media bin, backgrounds, foreground video in the workspace | Yes | Yes (logic) | n/a | Not Verified | Not Verified |
| SLIDE-001a slide objects: model, rendering, storage (no editor) | Yes | Yes | n/a | Not Verified | Not Verified |
| MEDIA-002 media transport, probing, thumbnails, player, media layers (engine only) | Yes (not wired into the app) | Yes | n/a | Not Verified | Not Verified |
| STAGE-001b stage layout editor, timers panel, clock setting | Yes | Yes (logic) | n/a | Not Verified | Not Verified |
| STAGE-001a stage layouts, timers, time formatting (rules and storage) | Yes | Yes | n/a | n/a | Not Verified |
| SYS-002 settings and media references in SQLite (schema v3) | Yes (store only; app still reads JSON) | Yes | n/a | n/a | Not Verified |
| SLIDE-003/004 sections, arrangements, reflow | Yes (rules and storage; no editor UI yet) | Yes | n/a | n/a | Not Verified |

Every other slice in `AI/TASK-BREAKDOWN.md` is Todo.

## Environment

- Development Mac: Mac mini M4, 16 GB, macOS 27.2, Xcode 26.6, Swift 6.3.3. Two 1920 × 1080 displays at 100 Hz.
- Tools added: XcodeGen 2.48.0 (Homebrew).
- No DeckLink, enclosure or ATEM. Desktop Video is not installed.

FIX-J (review fixes of UI-005h: fit to block, text cache, clamped decoding, tolerant loading, stage parts, font check, scripture limits, opaque-key and plate opacity, fill and key tests): Implemented, Unit Tested (see `AI/reports/FIX-J-report.md` for the count); Simulated only for the SDI readback test; Hardware Verified: Not Verified; Live-Service Verified: Not Verified.
