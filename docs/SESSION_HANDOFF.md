# CHESS ASCENDRA — Session Handoff (Post Phase 5)

## Live Production State
- **Android Release:** **`v1.0.49`** (`universal=2049` / 132.7 MB, `arm64=4049` / 61.0 MB, AAB 109.7 MB) — CI `51626628677` (`8ada347`), installed in-place on POCO X6 5G (`26d538bd`).
- **Website:** `https://hariacharyakhatri.github.io/CHESS-ASCENDRA/` — **Midnight Slate & Emerald** redesign + official owner logo + 220-AI pagination + Stockfish 18 Lite WASM worker + `v1.0.49` download portal.
- **Backend:** `https://chess-ascendra.onrender.com` — running `dda85bc` (migrations `001`–`005`, SEC-1..SEC-5 hardening, `postgresql_connected`, `redis_connected`, `botsCount: 27`).
- **Database:** Neon PostgreSQL verified with real relational `game_reviews` (`1` row), `analysis_jobs` (`ec032732 COMPLETED`, `10289d91 PENDING`, `327df174 PENDING`), `matches` (`9`), `aiRatingHistory` (`1`), `accountDeletionRequests` (`3`).

## Critical P0 Defect Caught & Resolved in Phase 5
- `001_initial_schema.sql` omitted `'deleted'` from `users_status_check`, causing `PostgresPersistence.flush()` to silently roll back after any account deletion. Fixed via additive migration `005_allow_deleted_user_status.sql` (`dda85bc`) and verified live in Neon.

## Pending Owner Decisions Before Publishing Final Legal Policies
1. Legal operator name
2. Official support email & privacy contact email
3. Governing jurisdiction
4. Effective date
5. Retention period days for anonymized competitive records & security logs

(All-ages offline / jurisdiction-based online parental-consent wording is already deployed in `draft` status.)

## Suggested Next Steps
1. Run the short live Voice Chess microphone script on POCO X6 5G `v1.0.49` (tap mic in `15+10` or untimed → say `"Bishop D2"` → escape with `"Knight F3"` or `"cancel"`).
2. Play a quick manual Android ↔ Website match on `v1.0.49` and verify cross-platform rating/PGN sync.
3. Optional scaling task before `10,000` games: migrate away from single `runtime_state_sync` JSONB blob to relational-only incremental writes (see `TEST_RESULTS.md` storage projections).
4. Optional future upgrades: Cloudflare Pages/Vercel free tier if COOP/COEP multithread Stockfish WASM is wanted; optional downloadable Maia-3 (`22.86 MB`, MIT); free transactional SMTP for password-reset emails.
