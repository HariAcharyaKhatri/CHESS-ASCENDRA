# Chess Ascendra — Phase 41 / 41.1 / 41.2 Progress & Release Readiness

## Starting Point & Safety
- **Date:** 2027-01-01
- **Original local checkout:** `main` at `f81157e` (`v1.0.88`) with 8 uncommitted UI edits.
- **Preserved backups:**
  - Git branch `backup/local-v1088` pinned at `f81157e`
  - Git stash `pre-phase41-local-v1088-edits`
  - Backup patch: `scratch/local_v1088_ui_edits.patch`
- **Base commit:** `origin/main` `e693fca` (`v1.0.134`, 45 commits ahead of `f81157e`).
- **Working branch:** `phase41` (strictly local — no commits, pushes, releases, production Neon DB writes, or phone/emulator uninstalls).
- **Existing `Pixel_7_API_35` emulator:** preserved untouched (release-signed `v1.0.134` `versionCode=4134` data kept intact).
- **Separate QA AVD created:** `Ascendra_Phase41_QA` (`system-images;android-35;google_apis;x86_64`, `pixel_7` profile).
- **QA debug APK note:** `app/build/app/outputs/flutter-apk/app-debug.apk` (`251.98 MB`, `264,224,253` B) was built for local QA with `--build-name=1.0.134 --build-number=4134 --dart-define=ASCENDRA_BACKEND_URL=http://10.0.2.2:3099` so it matches the latest GitHub release code without triggering an auto-overwrite. Production release builds continue to default to `https://chess-ascendra.onrender.com` and `app/android/app/src/main/res/xml/network_security_config.xml` stays strictly `cleartextTrafficPermitted="false"`.
- **Complete verified patch (includes all 22 modified + 6 new files):** `scratch/phase41_2_complete_from_e693fca.patch` (verified via `git apply --check` on a clean worktree at `e693fca`).

## Changes Delivered (22 modified tracked + 6 new untracked files)
### Phase 41 & 41.1 Core
- `web/src/utils/playPrefs.ts`, `web/src/pages/HomePage.tsx`, `web/src/pages/PlayOnlinePage.tsx` — persists last-used time control & Ranked/Casual preference (`10+0` default), demotes Quick Match when `Enter Game` is active, guards stale `/api/v1/health` responses after `offline`, removes dead inner Friends error JSX branches.
- `web/src/chess/reviewInsights.ts`, `web/src/pages/GameReviewPage.tsx` — scoped main-line review bookmark (`Continue review · <move>`), clears on restart/`Finish Review`, `findTurningPoint` link under accuracy cards (`showBest: true`).
- `web/src/components/MatchChat.tsx`, `web/src/styles/theme.css` — compact inline `.match-chat-inline` keeping clocks visible, Escape-to-close, `openRef` unread fix; zero-scroll desktop `.play-layout` verified across 7 viewports (`1280×720` through `2560×1440` + `125%` zoom).
- `web/index.html` — `og:*` & `twitter:*` metadata, updated title/description (`Chess Ascendra — Play, Review & Ascend`, 27 Kingdoms); hash URLs excluded from `web/public/sitemap.xml`.
- `web/src/engine/stockfishWorker.test.ts`, `web/src/tests/gameReviewPage.test.tsx`, `web/src/tests/playOnlinePage.test.tsx`, `web/src/tests/phase41.test.tsx` — jsdom 25 `readBlobText` helper, `localStorage.clear()`, `Play` button regex updates, 5 Phase 41 regression tests.
- `app/lib/data/local/app_database.dart`, `app/lib/features/home/home_and_play_screens.dart` — persisted quick-play preset & Ranked/Casual sync (`10+0` default across both `HomeScreen` and `PlayModeScreen`), `Enter Game` promotion, dead inner Friends branches removed.
- `app/lib/domain/analysis/review_insights.dart`, `app/lib/features/review/review_screen.dart` — scoped `ReviewBookmarkStore` + `findTurningPoint`, single-row `[ Continue review · <move> ] [ Restart ]` footer, inline turning point link under accuracy boxes.
- `app/lib/features/auth/skill_placement.dart` — `dartchess` legality check (+ Queen promotion on 8th rank) showing `"Illegal move — try again."` without burning a puzzle attempt.
- `app/lib/domain/updates/app_update_service.dart`, `app/test/app_update_service_test.dart` — Windows cross-platform path normalization (`package:path` `_normalizePath` + `p.join`) preventing deletion of claimed/current APKs, plus mixed-slash regression test.
- `app/lib/features/social/social_screens.dart` — lowered `_SocialActionsRow` stacking breakpoint `360` → `280` (verified live on `15_social.png` — single-row alignment!).
- `app/android/app/src/debug/res/xml/network_security_config.xml` — debug-only loopback/emulator cleartext (`127.0.0.1`, `10.0.2.2`, `localhost`).
- `backend/src/tests/phase8_multiplayer_lifecycle.test.ts` — connects `sockW` and attaches `match:aborted` listener before expiring `readinessDeadlineMs` (deterministic test fix; zero production changes or timeout increases).
- `app/test/phase41_test.dart` — 3 regression tests for `ReviewBookmarkStore`, `findTurningPoint`, and `SkillPlacement`.

### Phase 41.2 Live Emulator Bug Fixes
1. **Game Chat modal crash (`app/lib/features/online/online_gameplay_screen.dart`):**
   - **Caught live** on `Ascendra_Phase41_QA` (`20b_game_chat_sent.png`): dismissing the Game Chat bottom sheet triggered `ErrorWidget` (`Display recovered from an unexpected error`) because `showModalBottomSheet(...).whenComplete(controller.dispose)` disposed `TextEditingController` mid-exit animation.
   - **Fixed** by extracting `_MatchChatSheet` `StatefulWidget` owning `_controller.dispose()` safely in `State.dispose()`, adding `mounted` guards, `textInputAction: TextInputAction.send`, `Send message` tooltip, and `SafeArea(top: false, ...)`.
   - **Verified live** (`34a_chat_sent_open.png`, `34b_chat_closed_no_crash.png`, `CRASH_COUNT=0`).
2. **Game History pagination spinner (`app/lib/features/history/game_history_body.dart`):**
   - Replaced bare `CircularProgressIndicator()` (tiny off-center-looking green sliver seen in `emu_history.png`) with a centered `Padding` + `Row` (`18×18` spinner + `'Loading games…'`).
3. **Stale `0 friends` on `Profile` (`app/lib/features/profile/profile_and_settings_screens.dart`):**
   - Added `ref.listen` on `username` inside `_ProfileScreenState` so signing in / switching accounts reloads `_friends` immediately, and fixed singular/plural grammar (`1 friend` vs `0 friends` / `2 friends`).
   - **Verified live** (`24_profile_fixed.png`: `Joined Jan 1, 2027 · 1 friend · Lv 2`).
4. **`Play` tab default mismatch (`app/lib/features/home/home_and_play_screens.dart`, `app/test/redesign_layout_and_journey_test.dart`):**
   - Unified `PlayModeScreen` unset fallback from `'5+0'` to `'10+0'` matching `HomeScreen` and web `DEFAULT_PLAY_PREF`.
   - **Verified live** (`21_play_fixed.png`: `10 min (Rapid)`).

## Clean Full-Suite Verification (Strictly Solo Sequential Runs)
| Project / Suite | Lint / Analyze | Passed | Failed | Skipped | Build |
| --- | --- | ---: | ---: | ---: | --- |
| **Backend (`backend/`)** | `tsc --noEmit`: **PASS (0 errors)** | **217** (`59/59` files) | **0** | **7** (`phase12_admin_security.test.ts` ×4, `phase12_email_recovery.test.ts` ×3) | **PASS** |
| **Backend Phase 12 PG (isolated disposable PGlite `pgcrypto`, `127.0.0.1:54329`)** | — | **14** (`9/9` admin security + `5/5` email recovery) | **0** | **0** | — |
| **Web (`web/`)** | `tsc --noEmit`: **PASS (0 errors)** | **237** (`59/59` files) | **0** | **0** | **PASS (`2.93s`)** |
| **Flutter (`app/`, `ASC_TEST_STOCKFISH_JS` + `ASC_TEST_USER_PGN`)** | `flutter analyze`: **No issues found (`2.5s`)** | **385** | **0** | **0** | QA debug APK built (`44.2s` incremental) |

- **Formerly skipped 9 tests resolved:**
  - `phase12_admin_security.test.ts` (4 PG tests) & `phase12_email_recovery.test.ts` (3 PG tests) — executed against a disposable in-memory `@electric-sql/pglite` server (`pgcrypto` extension) in `scratch/pglite_fixture/` (**zero repo `package.json` changes, zero Neon production DB access**).
  - `review_accuracy_integrity_test.dart` (2 Stockfish tests) — executed against `backend/node_modules/stockfish/bin/stockfish-18-lite-single.js` and `scratch/qa_user_rounds.pgn` (`Fool's Mate: W=29.3, B=99.8, g4=11.6, depths=[10,10,10,10]`; `Round 1: W=97.2, B=96.3`; `Round 2: W=96.5, B=99.7`).
- `git diff --check`: **Exit 0** (LF→CRLF notice only on `app/android/app/src/debug/res/xml/network_security_config.xml`).

## Real Interactive Cross-Platform Testing (`Ascendra_Phase41_QA` ↔ Desktop Browser)
Isolated in-memory local backend (`127.0.0.1:3099`, dev-only CORS `http://127.0.0.1:4176,http://localhost:4176`, 3 seeded matches + live matches) with separate accounts `AlphaQA` (`IN`) and `BetaQA` (`US`):
- **Android challenges Website (`411d2cd7-917f-4a24-9ac6-901237f65070`):** `5+0 Ranked`, opposite colors (`Alpha QA` White vs `Beta QA` Black), correct names/ratings/flags/clocks (`1038 IN` vs `1362 US`), zero CORS/console errors. Terminated `<2` plies → correctly excluded from completed history & rating stayed `1,362`.
- **Website challenges Android (`08eade57-2c6a-4f74-8872-62398e28b868`):** `5+0 Ranked`, incoming banner on Android (`32_incoming_challenge_live.png`), opposite colors (`Beta QA` White vs `Alpha QA` Black), live chat sent & closed crash-free (`AlphaQA: Hi Beta`), **2 live queued premoves** (`e7→e5` + `d8→h4#`, `35_premove_highlights.png`) fired automatically on `1. f4` and `2. g4`, delivering real checkmate!
  - Android result (`36_victory_checkmate.png`): `You Won! · You won by checkmate · Alpha QA 1267 (+229) vs Beta QA 1133 · +118 XP · +44 AP · 1 Great, 1 Excellent`.
  - Web result (`final_step_46.png`): `Defeat · You lost by checkmate · 0–1 · BLITZ ELO: 1,362 → 1,133 (−229) · +15 XP`.
  - **PGN persistence verified:** `1. f4 e5 2. g4 Qh4# 0-1` on `GET /api/v1/profiles/<id>/matches`.
  - **Cross-platform History & Shared Review sync verified:** Web History updated to **`4 matching games`**; opening `#/review?matchId=08eade57...` (`final_step_54.png`) displayed `Verified shared Stockfish 18 Lite (avg depth 11.5 · d11–12)`, `Beta QA 27.9%` vs `Alpha QA 95.1%`, **`Turning point · 2.g4 −51 pp`**, `1 Inaccuracy, 1 Blunder` vs `1 Great, 1 Excellent`.
- **Matchmaking & Online AI (`37_matchmaking.png`, `38_online_ai.png`, `39_android_defeat.png`):**
  - Searching state showed clean board outline + `Finding an opponent ••• 00:02` + `Cancel search` (no AI offer, no Human Only checkbox, no fake clocks).
  - Auto-matched `Riku Khanna` (`IN`, `(1360)`, `AI` badge clearly shown) against `Alpha QA` **Rapid** pool (`1362`).
  - After 2 legal moves + Resign: `You Lost · You resigned · Alpha QA 1221 (−141)` while **`Riku Khanna` stayed fixed at `1360 AI`**.
- **Earlier loopback WS/API benchmark (Phase 41.1):** readiness gate paused clocks until both emitted `match:ready`; 4 moves + disconnect/reconnect stayed `active` (no false abort); avg WS move latency **`1.68 ms`**; resign settlement **`4.3 ms`**; shared review `596 ms` first / `14 ms` cached repeat GET.
- **Note on chat visibility on web:** `"Hi Beta"` was sent & confirmed on Android (`34a_chat_sent_open.png`), while the web chat drawer remained collapsed before White moved, so the browser DOM check did not open the drawer to inspect the message.

## Performance Measurements (Strictly Separating Debug QA vs Old Release)
| Metric | Old Release `v1.0.134` (`Pixel_7_API_35`) | New Phase 41.2 **Debug** QA Build (`Ascendra_Phase41_QA`) |
| --- | --- | --- |
| Cold launch (`am start -W`) | `1807 ms` (AOT release) | `9069 ms` (first post-install), `5651 ms` (fresh), `4888 ms` (signed-in warm cache), `7556 ms` (after relaunch w/ `-gpu host`) — *debug JIT + VM service, not comparable to AOT release* |
| Memory (`dumpsys meminfo`) | `299,137 KB` PSS / `426,472 KB` RSS | `371,159 KB` PSS (launch) → `457,654 KB` PSS (after Kingdoms + Stockfish review textures) |
| Frame rendering (`dumpsys gfxinfo`) | Not measured | SwiftShader GL (review): `18` frames, `50th: 53ms`, `90th: 89ms`, `95th/99th: 150ms`; Host AMD GPU (online match start): `8` frames, `50th: 38ms`, `90th/95th: 950ms` *(debug JIT + emulator shader compilation)* |
| APK size | Not compared | Debug APK: `251.98 MB` (`264,224,253` B) — *debug contains unstripped symbols & JIT runtime; not comparable to release APK* |
| Review open timing (Fool's Mate) | — | First open wait: `3361 ms` (incl. UI render), cached reopen wait: `2260 ms` (incl. UI render); backend Stockfish 18.0.5 API: `596 ms` first / `14 ms` cached repeat GET |
| Move & end-of-game latency (local WS) | — | Avg move RTT: **`1.68 ms`** (`1.4`, `1.8`, `1.4`, `2.1 ms`); resign settlement: **`4.3 ms`** |
| Android Review ply-to-ply board shift (`2. g4` → `2... Qh4#`) | — | **`0 px`** (`rank8=[30,747][46,784]`, `Next`/`Finish Review`=`[289,2190][917,2316]`) |

## Complete Phase 41 Master Prompt Requirement Checklist
| Requirement | Status | Evidence / Notes |
| --- | --- | --- |
| Phase 39/40 audit (foreground recovery, stale health rejection, placement legality, server-verified mates, hidden Friends card on error) | **COMPLETED** | Reproduced & fixed stale web health rejection + Android placement legality; dead Friends JSX removed; tests passing. |
| Headline #1: One clear next action (`Enter Game` promotion, persisted preset + Ranked/Casual) | **COMPLETED** | Web & Android (`playPrefs.ts`, `LocalPreferences`, `11_home.png`, `21_play_fixed.png`). |
| Headline #2: Resume where I stopped (scoped main-line bookmark + orientation, clear on restart/finish) | **COMPLETED** | Web & Android (`30_continue_review.png`: `Continue review · 2.g4 [Restart]`). |
| Headline #3: Jump to the turning point (existing eval/win%, skips forced/book, no extra engine pass) | **COMPLETED** | Web & Android (`28_review_summary.png` `−45.0 pp`, `final_step_54.png` `−51 pp`). |
| Desktop responsive zero-scroll board (`1280×720`–`2560×1440` + `125%` zoom) | **COMPLETED** | 7/7 viewports `0px` H/V scroll; `1920×1080` board grew `576px` → `896px` (`+142%` area). |
| Matchmaking quiet board, no Human-only, no early AI reveal; clear AI badge post-match | **COMPLETED** | `37_matchmaking.png`, `38_online_ai.png` (`Riku Khanna (1360) AI`). |
| Multi-premove queue + progressive tint + final outline + cancel `×` | **COMPLETED** | Verified live (`35_premove_highlights.png`, fired `e7→e5` + `d8→h4#` checkmate). |
| In-game chat keeps active clock visible & doesn't persist in PGN | **COMPLETED** | Inline web `.match-chat-inline` + Android `_MatchChatSheet` crash fix (`34a_chat_sent_open.png`, `34b_chat_closed_no_crash.png`). |
| Android 3-dot menu limited to Sound, Premove, Voice Chess, Auto Queen, Vibration | **PARTIALLY COMPLETED** | Currently shows `Cosmetics Studio`, `Voice Chess Settings`, `Single premove`, `Multiple premoves` (`19_three_dot_menu.png`). |
| Victory & Defeat screens (clear outcome, delta, zero clutter) | **PARTIALLY COMPLETED** | Both captured live (`36_victory_checkmate.png`, `39_android_defeat.png`); minor polish: slightly darker scrim behind player names/ratings on top half, hide `No rewards / No XP awarded` on Defeat, match `Mute` icon background with `Share`/`X`. |
| Draw modal live screenshot on Android | **UNVERIFIED** | Verified on History (`82.2% D` row) and backend/unit tests; live Android Draw modal not photographed. |
| Kingdom Map & Piece Selection visuals | **COMPLETED** | Verified live (`13_kingdoms_collection.png`, `22_kingdoms_journey.png`, `23_piece_selection.png`). |
| Kingdom Unlock animation live screenshot | **UNVERIFIED** | Preserved & unit-tested; beating Mochi live via blind adb taps not captured. |
| Profile, Social & History consistency | **COMPLETED** | Fixed live `1 friend` reload + grammar (`24_profile_fixed.png`), `_SocialActionsRow` stacking (`15_social.png`), centered History spinner (`25_game_history.png`). |
| Game Review accuracy (`ascendra_accuracy_v4`), shared Stockfish sync & 0px shift | **COMPLETED** | Verified live across Android + Web + 2 Stockfish CLI tests (`0px` shift). |
| Voice Chess (`>10m` canonical Phase 3 rule vs prompt's `>=10m` wording) | **PARTIALLY COMPLETED** | Voice parser/safety/mic-off-by-default verified by unit tests (`voice_parser_and_resolver_test.dart`, `phase3_voice_and_theme_test.dart`); live mic not tested on emulator; note canonical rule is strictly `> 600s` or untimed (preserving Phase 3 contract). |
| Connection recovery (readiness gate, 120s grace, no false abort) | **COMPLETED** | Verified by `phase8_multiplayer_lifecycle.test.ts`, `phase18_online_timing.test.ts`, and local acceptance run. |
| Admin Panel authorization & desktop-only narrow notice | **COMPLETED** | `phase12_admin_security.test.ts` (9/9 via PGlite), `phase12_email_recovery.test.ts` (5/5 via PGlite), `uiAdminLoading.test.tsx`. |
| SEO metadata & clean sitemap | **COMPLETED** | `web/index.html` (`og:*`, `twitter:*`, title/description) & `web/public/sitemap.xml` (no hash URLs). |
| Full backend + web + Flutter suites (incl. 9 previously skipped tests) | **COMPLETED** | **0 failures, 0 skipped** across all suites (PG tests via disposable PGlite; Stockfish tests via `stockfish-18-lite-single.js`). |
| Physical POCO X6 5G + Release-signed APK benchmarks + Production Lighthouse | **UNVERIFIED** | No physical phone connected; release keystore not used; GitHub Pages not deployed yet. |

## Remaining Minor Polish Observations (Non-Blocking)
- `19_three_dot_menu.png`: trim menu items to match the 5-control spec (`Sound`, `Premove`, `Voice Chess`, `Auto Queen`, `Vibration`) in a dedicated follow-up after updating dependent tests.
- `36_victory_checkmate.png` / `39_android_defeat.png`: darken top backdrop behind player rating text; remove `Mute` circle ring mismatch; hide zero `No XP awarded` note.
- `17_challenge_sent.png`: pending challenge note currently renders under `Find Friends` search box rather than on the challenged friend's row.
- `01_launch.png` / `31_social_challenges_ready.png`: standardize `ELO` → `Elo` and consider hiding `Official registry version: 1.0.0` from player-facing Challenges tab.
- `final_step_24.png` (narrow webview mobile play): verify rank-8 clearance above `.mobile-bottom-nav` at short mobile heights.
- Local QA backend (`phase41_local_server.ts`) does not mount `adminPublicRouter`, explaining expected `404` responses on `/api/v1/announcements`, `/api/v1/app-controls`, and `/api/v1/admin/access`.
- Live Android `Draw` modal, `Kingdom Unlock` animation, `Voice Chess` microphone, and physical `POCO X6 5G` / release AOT benchmarks remain unverified.
