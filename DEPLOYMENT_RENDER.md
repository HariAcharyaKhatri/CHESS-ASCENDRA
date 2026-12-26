# Chess Ascendra — Free-Tier Production Deployment Guide (Render + Neon + Upstash)

Architecture uses **only free tiers**:
- **API & Socket.IO Server:** Render Web Service (`Free` plan, Node.js runtime, single instance)
- **PostgreSQL Database:** Neon PostgreSQL (`summer-hill-72791441`, `Free` plan, via `DATABASE_URL`)
- **Redis Coordinator:** Upstash Redis (`CHESS-ASCENDRA`, `699ef38f-444b-4d8b-8d1e-aeb4dc4fc462`, `Free` plan, native TLS `rediss://` via existing `ioredis` coordinator and `REDIS_URL`)

No duplicate Redis SDKs (`@upstash/redis` / `lib/redis.ts`) are used. All Redis access flows through `backend/src/database/redisCoordinator.ts`.

---

## 1. Exact Render Web Service Settings

You can deploy directly via the committed Blueprint [render.yaml](render.yaml) or configure manually in the Render Dashboard:

| Setting | Exact Value |
|---|---|
| Service Type | Web Service |
| Plan | **Free** (`$0/mo`, 512 MB RAM, sleeps after 15 min idle) |
| Runtime | **Node** (Node 22+) |
| Root Directory | `backend` |
| Shared Config Path | `CONFIG_DIR=../config` (reads repo-root `config/` JSON files directly) |
| Build Command | `npm ci && npm run build` *(compiles TypeScript AND copies `src/database/migrations/*.sql` into `dist/database/migrations/`)* |
| Start Command | `npm start` *(binds `0.0.0.0:$PORT`, auto-runs idempotent schema migrations + bot/army seeds, hydrates state, verifies Neon + Upstash connections)* |
| Health Check Path | `/api/v1/health` *(returns `200 ok` when Neon & Upstash are connected, `503 degraded` otherwise; issues **0 Redis PINGs** per probe)* |
| Auto-Deploy | `main` branch |

### Required Production Environment Variables (set in Render Dashboard)

| Variable | Required | Value / Notes |
|---|---|---|
| `NODE_ENV` | Yes | `production` *(enforces fail-fast startup: refuses to boot without valid `DATABASE_URL`, `REDIS_URL`, and strong `JWT_SECRET`)* |
| `PORT` | Auto | Provided automatically by Render (`server.listen(config.port, '0.0.0.0')`) |
| `CONFIG_DIR` | Yes | `../config` |
| `DATABASE_URL` | Yes | Neon **pooled** PostgreSQL connection string (`postgresql://...?sslmode=require`) |
| `REDIS_URL` | Yes | Upstash **native TLS** Redis connection string (`rediss://default:<TOKEN>@<HOST>:6379`) |
| `JWT_SECRET` | Yes | Strong random secret (`>= 32 chars`; generated automatically by `render.yaml`) |
| `CORS_ORIGIN` | Recommended | `*` (for mobile clients) or comma-separated allowed origins |
| `FIREBASE_PROJECT_ID` | Optional | Leave empty if Firebase Auth/FCM is not enabled |
| `RESEND_API_KEY` | Optional | Sending-only API key for password recovery (never commit this) |
| `PASSWORD_RESET_FROM` | Optional | Verified sender, e.g. `Chess Ascendra <recovery@your-domain.example>` |

> **Fail-Fast Guarantee:** In `NODE_ENV=production`, `backend/src/server.ts` exits non-zero if `DATABASE_URL` or `REDIS_URL` is missing or fails to connect. It will **never** silently fall back to in-memory storage in production.

### Password recovery setup
Password recovery email remains disabled until both optional variables are configured. Verify a sending domain with the provider, create a sending-only key, and add the two values in Render's environment settings. The server persists a hashed, single-use token before emailing the raw token; the web sign-in recovery form and Android recovery dialog accept the token. Requests return the same message for known and unknown addresses. See https://resend.com/docs/api-reference/emails/send-email . Verify delivery using an account you own after deployment; no provider credentials are included here.

### Migrations
- Schema migration (`001_initial_schema.sql`) and seeding of all 27 official Kings/Armies run **automatically and idempotently** on server startup inside `PostgresPersistence.initializeAndHydrate()`.
- You can also run migrations manually anytime:
  ```bash
  cd backend
  npm run build
  npm run migrate
  ```

---

## 2. Local Environment Setup (Never Commit Secrets)

Store local credentials in git-ignored `backend/.env` (copy from `backend/.env.example`):
- `DATABASE_URL` — Neon Postgres URL
- `REDIS_URL` — Upstash `rediss://` URL (copy from Upstash Console → `CHESS-ASCENDRA` → **Connect** → `ioredis` / Redis TLS URL)

`backend/src/config/index.ts` loads `backend/.env` automatically on `npm start`, `npm run dev`, and `npm run migrate` (without overriding OS env vars, and skipped automatically under Vitest unit tests).

---

## 3. Free-Tier Redis & Postgres Usage Optimization

- **Zero per-second clock writes:** Active chess clocks run strictly in server memory (`lastMoveAtMs` elapsed subtraction) and sync to clients via Socket.IO move events. The 1-second timeout sweep issues **0 Redis commands** and **0 Postgres queries**.
- **Zero health-probe Redis PINGs:** `/api/v1/health` checks cached `ioredis` readiness (`redis.status === 'ready'`) instead of issuing `PING`.
- **Presence only on connect/disconnect:** Socket.IO issues `SADD` on connect and `SREM` on disconnect (**2 Redis commands per user session**).
- **Zero idle Postgres writes:** `PostgresPersistence` only writes when state is dirty (`markDirty()`), with debounced 2s writes for in-progress moves and a fast 150ms flush on completed matches, resignations, draws, auth registration, and army unlocks — allowing Neon Free compute to scale to zero when idle.
- **Incremental active moves:** An ordinary online or bot move writes only changed active match rows and new move/idempotency rows; it does not rewrite the entire runtime JSON snapshot. Match starts, results and other account/social mutations still request a full snapshot. At restart the newer normalized move history, FEN/PGN and clocks overlay the last snapshot; timed online clocks resume from the last durable checkpoint rather than charging downtime. The existing 2-second debounce remains, so a sudden process crash before the write may lose an unflushed move. This is not a guarantee of 1,000-game production capacity.
- **What is persisted (transactional):**
  - `runtime_state_sync` (atomic snapshot for fast restart hydration, incl. private rooms & friend challenges)
  - Normalized tables: `users`, `profiles`, `equipped_armies`, `online_progression` (authoritative source of Relic tiers), `ratings` (Glicko-2 per time category), `bot_progression` (27-King campaign progress), `user_army_ownership`, `user_titles`, `matches` (full PGN, FEN, outcome, termination reason), `match_results`, and `match_moves`.

---

## 4. Load-Testing Plan — 100 Concurrent Bullet Players

Target profile: **100 concurrent players = 50 simultaneous `1+0` Bullet games** (average ~60 plies / ~30 moves per side, ~90–120s per match, ~30–40 games completed/min at peak).

### Pre-Test Caveats on Free Plans
- Render Free has **512 MB RAM** and shared CPU (1 instance) — 50 WebSocket games easily fit in RAM (~60–110 MB total RSS), with CPU spikes mainly during `chess.js` PGN regeneration + Postgres flush serialization.
- Test against a **dedicated test branch** in Neon (`neon checkout loadtest --create`) and a **test Redis prefix/DB** (never spam production accounts).

### Estimated Free-Tier Resource Consumption (100 concurrent Bullet players, 1-hour peak test)

| Resource | Calculation | 1-Hour Peak Usage | Free-Tier Fit |
|---|---|---|---|
| **Upstash Redis commands** | 100 connects (`SADD`) + 100 disconnects (`SREM`) + ~20% reconnects + optional lock calls | **~240–500 commands/hour** (~0.1% of 500K/mo free quota) | Easily within free tier (even sustained 10 hrs/day stays well under 500K/mo) |
| **Socket.IO move traffic** | 50 games × 60 plies / ~90s ≈ **33 moves/sec** (~66 outbound frames/sec) | ~120,000 moves/hr | Comfortable for single Node 22 process |
| **Neon Postgres flushes** | Debounced 2s during active play + immediate on game end (≈50 game completions/90s → coalesced single-flight batch) | ~1,800–2,500 tx/hr | Watch Neon **compute-hours** & **storage** (PGNs + `match_moves` ≈ 2.5 KB/game ≈ ~5 MB/hr; optimize `flush()` later to delta-only rows if >10K matches accumulate!) |
| **Render Free RAM** | Node + Express + Socket.IO + 50 active matches in memory | ~90–140 MB RSS | Fits inside 512 MB |

### Execution Script Outline (Run Locally Against Staging/Branch)
1. **Stage 1 — Smoke (10 users / 5 games):** Verify login, matchmaking pairing, legal moves, server clock increment, disconnect/reconnect resync, checkmate/timeout adjudication, and `/api/v1/health` staying `200`.
2. **Stage 2 — Target (100 users / 50 Bullet `1+0` games):**
   - Spawn 100 Socket.IO clients (`transports: ['websocket']`) using synthetic test JWTs against a Neon loadtest branch.
   - Drive realistic `300ms–1200ms` think times between legal moves; simulate 5% abrupt disconnects + reconnects.
   - Capture:
     - p50 / p95 / p99 `match:move` round-trip latency (target: **p95 < 150 ms**)
     - Socket error/timeout rate (target: **0% rejected legal moves, 0 crashes**)
     - Render RAM RSS (target: **< 300 MB**)
     - Upstash Redis Console command delta before vs. after test (verify **~2–4 commands per user session**, zero 1 Hz spikes!)
     - Neon query time & flush duration (`pg_stat_statements` + server logs)
3. **Stage 3 — Persistence Verification:** Restart the server mid-idle, then verify via SQL that every completed match has non-empty `pgn`, accurate `outcome`, updated `ratings`, `online_progression.verified_ranked_games`, `profiles.total_xp` / `ap_balance`, and zero duplicate rewards.
4. **Known Scaling Bottleneck (Honest Note):** `PostgresPersistence.flush()` currently serializes the full `runtime_state_sync` JSONB blob and iterates `store.matches` on each flush. For **100 concurrent players** with hundreds of historical matches this is fine, but once total lifetime matches exceed **~5,000–10,000**, refactor `flush()` to persist only dirty user/match IDs (incremental row upserts) so transactions stay <20ms.

---

## 5. Manual Steps Remaining

1. **Upstash `REDIS_URL`:** Open Upstash Console → database `CHESS-ASCENDRA` (`699ef38f-444b-4d8b-8d1e-aeb4dc4fc462`) → **Connect** → copy the `rediss://...` TLS connection string into local `backend/.env` as `REDIS_URL=` (or restart Antigravity + sign in to Upstash MCP).
2. **Render Deployment:** Connect GitHub repo `HariAcharyaKhatri/CHESS-ASCENDRA` in Render → **New → Blueprint** (reads `render.yaml`) → enter `DATABASE_URL` (Neon pooled URL) and `REDIS_URL` (Upstash `rediss://` URL) → deploy.
3. **Android App URL:** Update the app's backend URL setting (Profile → Server Diagnostics / Settings) to your deployed `https://<service>.onrender.com` URL when testing online multiplayer over mobile data/Wi-Fi. *(Note: Render Free sleeps after 15 min idle, so the first request after sleep takes ~30–50s to wake.)*
