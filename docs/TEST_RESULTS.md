# CHESS ASCENDRA — Test Results (Phase 15 Server-Authoritative Campaign)

## Automated Suites & CI
- **Backend (`9a8d977`, CI `51817209155` & local):** `tsc --noEmit` (`0` errors), `npm run build` (`OK`), **`npm test`: `17/17` files, `62/62` tests passed** (includes `progression_economy.test.ts` updated for server-authoritative wins + `phase15_authoritative_campaign.test.ts` covering all 16 regression scenarios and backpressure `503 ENGINE_BUSY`), **`npm audit --omit=dev`: `0` vulnerabilities**.
- **Website (`9a8d977`, CI `51817209155` & local):** `tsc --noEmit` (`0` errors), **`npm test`: `8/8` files, `27/27` tests passed** (includes `phase15.test.ts`), `vite build` (`OK`, `dist/assets/index-C5cHkWLY.js`). **`0` runtime vulnerabilities** (8 dev-only tied to `vitest@2.1.9`/`jsdom@25.0.1` remain deferred).
- **Android CI (`b418085`, Run `51817692557` — ALL ACTIVE JOBS GREEN):**
  - `flutter analyze`: **`No issues found! (ran in 8.3s)`**
  - `flutter test`: **`167 tests passed`** (includes 5 new tests in `app/test/phase15_campaign_client_test.dart`)
  - Signed release **`v1.0.81`**:
    - `CHESS-ASCENDRA-arm64.apk`: `64,647,972` B (`arm64VersionCode=4081`, SHA-256 `268ff3cd31b83d21bd17c452b15f047b79f8a5cb209e7f2c130420cd53fc8137` — matched locally)
    - `CHESS-ASCENDRA.apk`: `140,948,903` B (`universalVersionCode=2081`, SHA-256 `e4409282b1af934d1e6105b170c82960f84170b482c196d27627539750dc153b`)
    - `CHESS-ASCENDRA.aab`: `116,618,402` B (SHA-256 `a392683a48b9453e3974147585f7860f2d6edfcb8921ee92d91b3ba0eb1fd34f`)

## Local `worker_threads` Concurrency Benchmark (Compiled `dist/`, `maxWorkers: 1`, `maxQueue: 32`, mixed `bot_mochi_100` & `bot_aetherion_3200`, 2 moves/game)
| Concurrent Games | HTTP Moves | Status | Move Avg | Move p95 | Event Loop p95 | Event Loop Max | Human Heartbeat p95 | RSS RAM |
|---|---|---|---|---|---|---|---|---|
| 1 | 2 | 100% `200` | 181 ms | 304.8 ms | 19.3 ms | 19.5 ms | 3.9 ms | 113.7 MB |
| 5 | 10 | 100% `200` | 428 ms | 906.7 ms | 19.2 ms | 24.3 ms | 2.3 ms | 130.0 MB |
| 10 | 20 | 100% `200` | 617 ms | 1,508.7 ms | 19.4 ms | 24.1 ms | 1.1 ms | 139.1 MB |
| 25 | 50 | 100% `200` | 1,454 ms | 3,755.9 ms | 19.4 ms | 23.6 ms | 1.6 ms | 159.6 MB |

- Engine telemetry note: `maxNodesSeen: 1536`, `lastDepth: 1..2`, `timeouts: 0`, `workerRestarts: 0`. Because `chess.js` move generation adds JS overhead, configured campaign Elo labels (`100`–`3200`) are **calibrated progression tiers**, NOT FIDE/CCRL-measured playing strength or Stockfish NNUE.

## Live Production Verification (`https://chess-ascendra.onrender.com`, `9a8d977`) & Neon Read-Only Audit
- `/api/v1/health`: `200`, `postgresql_connected`, `redis_connected`, `botsCount: 27`, `botEngine.mode: worker_threads`, `maxWorkers: 2`, `maxQueue: 24`.
- End-to-end disposable-account smoke check (deleted `200`):
  - `POST /api/v1/bots/bot_mochi_100/matches`: `201`, `verificationLevel: 'server_authoritative'`.
  - `POST .../move` (`e2e4`, `expectedPly: 0`, `idempotencyKey`): `200`, bot replied `g8f6` (`completedSearches: 1`, cold worker latency `573 ms`, `maxNodesSeen: 20`, `timeouts: 0`).
  - Exact retry: `duplicate: true`, identical `botMove.uci`. Stale `expectedPly: 0`: `409 STALE_PLY`.
  - In-progress `/complete`: `409 SERVER_AUTHORITATIVE_MATCH_IN_PROGRESS`.
  - `POST .../resign`: `200`, `armyUnlocked: false` (`+10 XP`, `0 AP`, `0` conquest wins).
  - Fresh-match unverified `/complete`: `200`, `unverifiedReplayBlocked: true`, `xp: 0`, `ap: 0`, `armyUnlocked: false`.
  - Custom FEN start + mate-in-1 move: `verificationLevel: 'custom_position_practice'`, `forcedPracticeOnly: true`, `xp: 0`, `armyUnlocked: false`.
- Neon migration `011`: `bot_move_idempotency` table exists (8 columns) with `idx_matches_active_bot_user` and `idx_bot_move_idempotency_created_at`.
- Read-only historical reward audit (post smoke test): `28` active non-deleted users (`37` total incl. anonymized deleted), `19` matches, `0` duplicate match claims (table & sync), `0` `bot_progression` conquest wins, `reward_claims` mirrored relationally (`1` `granted` `bot_conquest` loss `+10 XP`, `1` `denied` `bot_unverified_replay`, `1` `denied` `bot_custom_position`), `xp_transactions` (`1` row, `10` XP), `ap_transactions` (`0` rows). `runtime_state_sync` payload = `163,561` B (`1,990,656` B table size due to Postgres MVCC dead tuples pre-autovacuum).

## Physical Device Verification (`26d538bd`, POCO X6 5G)
- In-place install: `adb install -r CHESS-ASCENDRA-arm64.apk` → `Success`, `versionCode=4081`, `versionName=1.0.81` (existing data preserved).
- Launched app & captured screenshot (`p15_launch.png`): confirmed green Wi-Fi connected indicator, active `Ranked • 3+2` human matchmaking screen, and clean `AudioTrack` playback in `logcat` with zero crashes.
- Live `logcat` (`-s flutter`) on `v1.0.81`: `transports=[websocket] forceNew=true`, connected in ~1.9s (`transport=websocket`), three consecutive 30s `presence:ack` heartbeats (`online: true, status: online`), zero leaked JWTs, zero crashes.
- **Honest HyperOS manual-test note:** HyperOS blocks automated `adb shell input tap` (`INJECT_EVENTS`), so interactive tapping through a full live Conquest victory, offline airplane-mode campaign play, custom FEN practice, Voice Chess turn, Game Review open, and human online game completion must be completed manually on-device.
