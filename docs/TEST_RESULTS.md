# CHESS ASCENDRA — Test Results (Phase 14 Security Hardening)

## Automated Suites & CI (`804ec89`, Run `51810827587` — ALL 6 JOBS GREEN)
- **Backend:** `tsc --noEmit` (`0` errors), `npm run build` (`OK`), **`npm test`: `16/16` files, `55/55` tests passed** (includes 8 grouped scenarios covering 22 security checks in `backend/src/tests/phase14_security_hardening.test.ts`), **`npm audit`: `0` vulnerabilities**.
- **Website:** `tsc --noEmit` (`0` errors), **`npm test`: `7/7` files, `24/24` tests passed**, `vite build` (`OK`, `dist/assets/index-BfMwcMYC.js`). **`npm audit`: `0` runtime vulnerabilities**; 8 dev-only advisories remain tied to `vitest@2.1.9` / `jsdom@25.0.1` (SemVer major upgrade deferred to avoid breaking React 18 / `@vitejs/plugin-react@4` without dedicated test-harness migration).
- **Android CI:** `flutter analyze` (`No issues found! (ran in 7.4s)`), **`flutter test`: `162 tests passed`**, signed release **`v1.0.78`** published (`app/` unchanged since `v1.0.76`).
- **Async `crypto.scrypt` local benchmark:** `hashMs: 34`, `verifyMs: 34`, `concurrent6MaxEventLoopLagMs: 13 ms` (non-blocking).

## Read-Only Historical Reward & Database Audit (Neon PostgreSQL)
- `runtime_state_sync`: `154,343` B payload (`802,816` B total table size).
- Users: `34` total (`28` non-deleted). Matches table: `12` (`4 bot_practice`, `1 casual_online`, `3 friend_online`, `6 ranked_online`). `runtime_state_sync`: `14` matches, `4` bot matches, `4` reward claims.
- Suspicious findings: **`0`** zero-move campaign victories, **`0`** custom-FEN campaign wins, **`0`** duplicate reward claims, **`0`** `bot_progression` conquest wins recorded in Postgres at audit time.
- Schema gap discovered & fixed: `reward_claims`, `xp_transactions`, and `ap_transactions` tables had `0` rows because `PostgresPersistence.flush()` previously only stored them in `runtime_state_sync`; now mirrored idempotently on flush alongside per-user hash diffing.

## Non-Destructive Live Production Verification (`https://chess-ascendra.onrender.com`)
- `GET /api/v1/health`: `200`, `postgresql_connected`, `redis_connected`, `botsCount: 27`.
- Cross-user `GET /api/v1/users/:id`: `200`, `emailExposed: false`, `apExposed: false`, `prefsExposed: false`, `privacyExposed: false`.
- Custom FEN `POST /api/v1/bots/bot_mochi_100/matches`: `201`, `forcedPracticeOnly: true`, `mode: 'bot_practice'`, `isRewardEligible: false`.
- Server-authoritative `POST /api/v1/bots/bot_mochi_100/matches/:matchId/move`: `200`, `moveOk: true`, `verificationLevel: 'server_authoritative'`.
- Unauthorized Socket.IO `match:ready`: `{ ok: false, code: 'NOT_PARTICIPANT' }`.
- Disposable test accounts deleted cleanly (`200`, `200`).

## Honest Limits / Not Executed
- Local Docker CLI is not installed in this Windows environment, so `backend/Dockerfile` could not be container-built locally (verified `COPY config /app/config` and `ENV CONFIG_DIR=/app/config` statically).
- Malformed/flood crash testing was run strictly against isolated local test servers, never against live production.
- Offline client-replayed campaign completions (`completeBotMatch`) are strictly board-validated and labeled `client_replay_unverified`, because any server cannot mathematically prove an offline player did not use external engine help or control both sides.
- Automated email delivery for password recovery remains unconfigured on free hosting (honest UI messaging retained; no fake "email sent" claim).
