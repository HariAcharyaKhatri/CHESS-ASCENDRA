# CHESS ASCENDRA — Test Results (Phase 11)

## Automated Test Suites
- **Backend (`0fb82fa`, CI `51770601266`):** `tsc --noEmit` (0 errors), `npm run build` (OK), **`npm test`: 14/14 files, 45/45 tests passed** (includes `phase11_prefs_and_history.test.ts`). `npm audit --omit=dev`: **0 vulnerabilities**.
- **Website (`0fb82fa`, CI `51770601266`):** `tsc --noEmit` (0 errors), **`npm test`: 7/7 files, 24/24 tests passed** (includes `phase11.test.ts`), `vite build` clean (`index-D1vzbitG.js` `265.70 kB`, `index-B-kTVLmk.css` `37.08 kB`). `npm audit --omit=dev`: **0 vulnerabilities**.
- **Android CI (`ad479b4`, Run `51772436500`):** GREEN. `flutter analyze`: **`No issues found! (ran in 11.0s)`**. **`flutter test`: `153 tests passed`** (includes `phase11_voice_and_theme_test.dart`, updated `redesign_layout_and_journey_test.dart`, `phase4_voice_recovery_test.dart`, and `voice_parser_and_resolver_test.dart`).
  - Intermediate CI iterations resolved: `51770601266` (`0fb82fa` → `539a4ba`, 4 analyze errors), `51771235087` (`539a4ba` → `53bbfd5`, 12 test updates incl. `"Bishop from f4"`), `51771716379` (`53bbfd5` → `ad479b4`, 1-line `'Which piece?'` fallback in `voice_bar_widget.dart`).

## Signed Release `v1.0.68` (Exact SHA-256)
- `CHESS-ASCENDRA-arm64.apk`: `64,383,982` B (`versionCode=4068`, SHA-256 `78af6e4c567c27cfdb4db13471e7e3e4a6d2287e2c6b556ed2ed3c273a2e39ce`) — local hash verified exact match after download.
- `CHESS-ASCENDRA.apk`: `139,964,023` B (`versionCode=2068`, SHA-256 `db050c5289706607e9aea81d9aa8442c543e67bb6912abe456383a13fa478c93`).
- `CHESS-ASCENDRA.aab`: `115,827,890` B (SHA-256 `7d7b78b2ba3d22a519daa36dd1eba80e7862a49601b8e3fa47392808e53e4662`).
- **POCO X6 5G (`26d538bd`, `1220×2712`):** `adb install -r` **Success**, `versionCode=4068`, `versionName=1.0.68`, `lastUpdateTime=2026-12-25 16:26:42`, `minSdk=24`, `targetSdk=36`.
- **On-Device Screenshot Visually Verified (`phone_phase11_home.png`, `741,677` B):**
  - Clean `Ascendra` Home dashboard: `Play online (3+2 >)`, **Ragnar (`1000 Elo · Ironfjord`)** banner, `Level 2 · 202/300 XP · Online ready`, compact **2×2 grid** (`Play Bots`, `Play a Friend`, `Private Room`, `Pass & Play`), `Kingdom journey (4 / 27)`, `Kingdoms collection (1 / 27)`, `Recent games & review (5)`, bottom nav (`Home`, `Play`, `Kingdoms`, `Social`, `Profile`). Zero `Daily puzzle` / `Lessons` / `Coach` / `Clubs` clutter; all existing save data preserved.

## Live Production Verification
- **Render Backend (`https://chess-ascendra.onrender.com`):**
  - `GET /api/v1/health`: `200` (`postgresql_connected`, `redis_connected`, `botsCount: 27`).
  - Unauthenticated guards: `GET /api/v1/profiles/me/preferences` → `401`, `GET /api/v1/matches` → `401`, dummy UUID `rating-history` → `404`, dummy UUID `friends` → `404`.
  - Authenticated disposable smoke check (`verify_phase11_live_backend.mjs`): `register: 201`, `GET preferences: 200` (`["preferences","preferredTheme"]`), `PUT preferences {ivory_light, classic_olive}: 200`, re-read `GET preferences: 200` (persisted!), invalid theme `PUT: 400`, `rating-history: 200` (`["bullet","blitz","rapid","classical","ai_competitive"]`), `friends: 200`, filtered `matches: 200`.
    - Note: the one disposable `p11chk_*` smoke-test account hit `400` on cleanup because the script passed `confirmation` instead of `confirmText: 'DELETE'`; script updated afterward to use `confirmText: 'DELETE'`.
- **Live GitHub Pages Playwright Audit (`verify_phase11_live_pages.mjs`):**
  - `pageErrors: []`, `consoleErrors: []`, `overflows: []` across all 13 desktop (`1440×900`) & mobile (`390×844`) views (`home`, `settings`, `local`, `bots`, `kingdoms`, `leaderboard`, `social`).
  - `hasPuzzlesOrClubs: false`.
  - All 6 themes switched live inside Settings with verified `data-theme`, `bodyBg`, `bodyColor`, and `headingColor`:
    - `classic_olive`: `rgb(48,46,43)` / `rgb(245,243,239)`
    - `obsidian_emerald`: `rgb(23,27,34)` / `rgb(241,244,248)`
    - `midnight_blue`: `rgb(17,24,39)` / `rgb(241,245,251)`
    - `royal_gold`: `rgb(24,22,19)` / `rgb(247,242,232)`
    - `graphite`: `rgb(28,30,33)` / `rgb(242,243,245)`
    - `ivory_light`: `rgb(243,241,236)` / `rgb(29,33,37)` (headings also `rgb(29,33,37)`)
  - **`Apply Theme` persistence check:** Clicked `Apply Theme` on `Ivory Light`, reloaded `/`, confirmed `data-theme="ivory_light"`, `bg="rgb(243, 241, 236)"`, `color="rgb(29, 33, 37)"`, `hColor="rgb(29, 33, 37)"` (`live_d_home_ivory_persisted.png`).
  - **Prior Phase 11 local E2E (`0fb82fa`):** `mlStats: { plies: "4", boxH: 240, cells: [30,30,30,30] }`, `voiceMatches: 1`.

## Prior Phase 10 Baselines (Unchanged)
- Loopback scale load tests (`100/250/500/1000` players, `0` errors, `1,754–2,336` moves/s) and live Neon DB audit (`13,352,960` B / `12.73 MB` baseline; `10k` games projected `~515.5 MB`).
- Stockfish 18 Lite WASM (`7,295,411` B, `d22` in `1,341 ms`, `d24` cap at `15 s`) and lazy Full NNUE (`107.76 MB`, `maxDepth: 19`, `MultiPV 2`).

## Honest Limits / Not Executed Live
- Interactive human **PC-browser ↔ physical POCO X6 5G** match (requires two live human-operated devices simultaneously).
- Android `v1.0.68` `Social`, `Profile`, `Settings`, and live `Voice Chess` taps via ADB (HyperOS blocks `INJECT_EVENTS`).
- Physical Android gallery avatar upload, touch drag/premove, and spoken-audio Voice Chess mic recognition test.
- Android Settings full 11-section sub-screen parity (currently compact 6-theme live picker + existing Studio).
- Maia-2 integration, Cloudflare R2 setup, COOP/COEP multithread WASM hosting, SMTP password reset, and 6 draft legal docs pending owner details.
