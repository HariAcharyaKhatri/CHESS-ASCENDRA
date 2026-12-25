# CHESS ASCENDRA — Test Results (Phase 10)

## Automated Test Suites
- **Backend (`d34e8fb`):** `tsc --noEmit` (0 errors), `npm run build` (OK), **`npm test`: 13/13 files, 43/43 tests passed** (includes `phase10_fixed_ai_and_challenges.test.ts`). `npm audit --omit=dev`: **0 vulnerabilities**.
- **Website (`d34e8fb`):** `tsc --noEmit` (0 errors), **`npm test`: 6/6 files, 22/22 tests passed** (includes `phase10.test.ts`), `vite build` clean (`0` CSS/JS warnings; `index-CjU_3L2N.js` `209.16 kB` / `57.16 kB` gzip, `index-BmB02Hxg.css` `25.19 kB` / `6.16 kB` gzip, `vendor` `183.83 kB`, `realtime` `42.17 kB`, `chess` `37.71 kB`, `stockfish.wasm` `7,295,411` B, `stockfish.js` `21,429` B). `npm audit --omit=dev`: **0 vulnerabilities**.
- **Android CI (`a142b85`, Run `51761425153`):** GREEN. `flutter analyze`: **`No issues found! (ran in 10.7s)`**. **`flutter test`: `149 tests passed`** (includes `phase10_gameplay_and_social_test.dart`, updated `phase3_voice_and_theme_test.dart` & `master_features_test.dart`).
  - Note: earlier CI runs `51760289625` (`d34e8fb`, `piece` declaration order in `ChessBoardWidget`) and `51760757013` (`7a7d5da`, 2 outdated Phase 6 assertions) were fixed in `7a7d5da` and `a142b85`.

## Signed Release `v1.0.63` (Exact SHA-256)
- `CHESS-ASCENDRA-arm64.apk`: `64,253,173` B (`versionCode=4063`, SHA-256 `f80364b8c8768c711b81a0e3cf58b663518a3921aff35d37d281bea4185effd2`)
- `CHESS-ASCENDRA.apk`: `139,816,831` B (`versionCode=2063`, SHA-256 `76cc52b6aa7fadf601036318121703e84eaeb613634220a508b448ba5727cc8a`)
- `CHESS-ASCENDRA.aab`: `115,772,169` B (SHA-256 `2895376dc49915663fca6bb47efc10c56c8fd337b2bf4b259fcb24f650e26b49`)
- **POCO X6 5G (`26d538bd`, `1220×2712`):** `adb install -r` **Success**, `versionCode=4063`, `versionName=1.0.63`, `lastUpdateTime=2026-12-25 14:59:15`, `minSdk=24`, `targetSdk=36`.
- **On-Device Screenshots Visually Verified:**
  - `phone_phase10_home.png`: **Kingdoms** screen (`Obsidian #171B22`, `1 / 27 owned`, `Mochi`..`Brannik` portraits, `Starlight` starter bar, crisp bottom nav).
  - `phone_p10_result_landscape.png`: **Live Campaign Victory vs Piko (`500 Elo`)** (`Victory!`, `You won by checkmate`, `AI · Fixed`, `1 – 0`, `25 moves`, `Campaign Conquest`, `Open Game (1.e4 e5)`, `Rating: Campaign · Fixed 500`, `Rewards: +89 XP • +38 AP (provisional offline)`, `Next King reached: Fang (800 ELO)`, `Game Review`, `Rematch`, `New Game`, `Copy PGN`, `Home`).
  - Note: automated tab switching via `adb shell input tap` was blocked by HyperOS (`SecurityException: INJECT_EVENTS`), so `Social`, `Home`, and `Profile` tab captures on `v1.0.63` remain unverified visually via ADB.

## Live Production Verification (`d34e8fb`)
- **Render + Neon (`phase10_live_prod.mjs`):**
  - `registerStatus: 201`, **`immediateAvatarUploadStatus: 200`** (`2,087 ms`, zero sleep!), `avatarVersion: 1`, `avatarMime: "image/webp"`.
  - `lbHumansStatus: 200`, `lbAiCompStatus: 200`, `lbAiFixedStatus: 200`, `lbAiFirstHasFixedFlag: true`, `lbAiTotal: 220`.
  - `neonTotalChallenges: 40`, **`neonStalePending: 0`**, **`neonDuplicatePairs: 0`**.
- **GitHub Pages 6-Viewport Audit (`phase8_live_site_audit.mjs`):** `1920`, `1440`, `1280`, `768`, `390`, `360` — `overflowPx: 0`, `reviewOffsetPx: 12`, `consoleErrs: []`, `failedReqs: []`.
- **Legal Documents (`GET /api/v1/legal/documents`):** `open_source_licenses` = `published`; 6 others = `draft` pending `legalOperatorName`, `officialSupportEmail`, `officialPrivacyContact`, `governingJurisdiction`, `effectiveDate`, `minimumAgeConfirmation`, `retentionPeriodDays`.

## Phase 10 Playwright E2E (`phase10_verify_all.mjs`)
- `premoveShownBefore: 1`, `plyCountAfterDragAndPremove: 2` (pointer drag `e2→e4` + single premove `e7→e5`).
- `defeatScoreColor: "rgb(215, 107, 112)"`, `victoryScoreColor: "rgb(111, 173, 131)"`, `defeatNotGreen: true`.
- `mobileHomeOverflow: 0`, `pageErrors: []`.
- Caught & resolved `PlayOnlinePage` completed-match `match:join` loop via `endedHandledRef` + refs.
- Note: prior Phase 9 `MoveList` matrix (`boxH: 240`, `minRowH/maxRowH: 30` across `0..200` plies) and zero-dev-control `/review` remain unchanged.

## Controlled Local Scale Load Test (`phase10_load_scale.mjs`, loopback only — excludes Render/Redis/Neon RTT)
| Players | Matches | Moves ACKed | Errors | Throughput | p50 | p95 | p99 | Total RSS (Delta) |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 100 | 50 | 100 | 0 | 1,754 moves/s | 27.34 ms | 29.54 ms | 29.85 ms | 110.37 MB (+27.99 MB) |
| 250 | 125 | 250 | 0 | 2,336 moves/s | 55.38 ms | 60.11 ms | 60.34 ms | 158.11 MB (+46.26 MB) |
| 500 | 250 | 500 | 0 | 1,969 moves/s | 121.82 ms | 128.35 ms | 129.81 ms | 178.20 MB (+19.62 MB) |
| 1,000 | 500 | 1,000 | 0 | 2,294 moves/s | 220.24 ms | 247.31 ms | 248.52 ms | 279.64 MB (+93.22 MB) |

## Live Neon DB Audit & Growth Projections
- **Total DB size:** `13,352,960` B (`12.73 MB`).
- **Largest relations (observed):** `runtime_state_sync` (`835,584` B relation; `1` row), `ai_identities` (`483,328` B; `220` rows), `legal_documents` (`253,952` B; `7`), `game_reviews` (`172,032` B; `5`), `bots` (`172,032` B; `27`), `matches` (`155,648` B; `13`), `users` (`139,264` B; `30` rows), `ratings` (`114,688` B; `120`).
- **Prior AI history:** Pre-Phase 10 dynamic ratings (e.g., `Gaurav Khanna` rapid `2325.04`) preserved; frozen going forward (`delta = 0`).
- **Linear projections (excl. `runtime_state_sync` growth):** `1k` games `~52.5 MB`, `10k` `~515.5 MB` (exceeds Neon Free `512 MB`), `100k` `~5.1 GB`, `1M` `~51.4 GB`.

## Stockfish 18 Engine Benchmarks (Chromium Web Worker)
- **Bundled `Stockfish 18 Lite WASM` (`7,295,411` B, `stockfish.js` `21,429` B):**
  - `opening_sicilian` (`d12`): `selDepth 25`, `178,488` nodes, `949,404` nps, `cp 33`, `g1f3`, `420 ms`.
  - `tactical_middlegame` (`d12`): `selDepth 24`, `59,796` nodes, `866,608` nps, `cp -23`, `d2d3`, `269 ms`.
  - `endgame_lucena` (`d14`): `selDepth 23`, `67,883` nodes, `1,170,396` nps, `cp 334`, `c1d1`, `255 ms`.
  - `forced_mate_2` (`d10`): `selDepth 18`, `3,408` nodes, `284,000` nps, `cp -163`, `h5f7`, `215 ms`.
  - **Deep (`15 s` cap):** `endgame_lucena` `d22` (`selDepth 51`, `1,630,136` nodes, `1,479,252` nps, `cp 435`, `c1h1`, `1,341 ms`); `d26`/`d30` capped at `d24` (`selDepth 57`, `19,715,461`–`19,820,746` nodes, `1,512,185`–`1,545,152` nps, `cp 508`, `c1d1`, `15,015`–`15,023 ms`); `opening_sicilian` `d18` (`selDepth 34`, `880,114` nodes, `1,020,026` nps, `cp 31`, `g1f3`, `1,092 ms`).
- **Full `Stockfish 18 NNUE` (`107.76 MB` lazy `unpkg`, Phase 8 verified):** `maxDepth: 19`, `1,085,956` nodes, `MultiPV 2`, `g1f3`, `3,217 ms`.

## Honest Limits / Not Executed Live
- Interactive human **PC-browser ↔ physical POCO X6 5G** match (requires two live human-operated devices simultaneously).
- Android `v1.0.63` `Social → Friends`, `Social → Challenges`, `Home`, `Profile` visual inspection via ADB (HyperOS blocks `INJECT_EVENTS`).
- Physical Android gallery avatar upload round-trip, physical touch drag/premove test, and spoken-audio Voice Chess mic test.
- Maia-2 integration (evaluated only: MIT, quantized `~22.7 MB` ONNX), Cloudflare R2 integration (evaluated only: `10 GB-mo` free), COOP/COEP multithread WASM hosting, SMTP password reset.
