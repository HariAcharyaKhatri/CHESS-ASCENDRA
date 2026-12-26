# Chess Ascendra — Database Schema

PostgreSQL migration: [`backend/src/database/migrations/001_initial_schema.sql`](backend/src/database/migrations/001_initial_schema.sql).  
Mobile offline persistence: Drift / SQLite (`app/lib/data/local/app_database.dart`).

## Authoritative Backend Tables

1. **Identity & Profiles:** `users`, `profiles`, `refresh_tokens`, `config_versions`
2. **Ratings & Progression:** `overall_ratings` (one authoritative Glicko-2 rating per user), `overall_rating_settlements` (unique match/user settlement), legacy `ratings` (original per-time-control records retained as archives), `online_progression` (separate counters: `total_recorded_games`, `verified_ranked_games`, `verified_ranked_wins`, `draws`, `losses`, `aborted_games`, `invalidated_games`, `pending_verification_games`), `bot_progression` (per `(user_id, bot_id)`: `unlocked`, `defeated_once`, `conquest_wins`, `draw_count`, `loss_count`, `practice_games`, `best_performance`)
3. **Bots & Armies:** `bots`, `armies`, `army_assets`, `user_army_ownership` (unique `(user_id, army_id)`, `unlock_path`, `revoked`, `revoked_reason`), `equipped_armies`, `user_favorite_armies`, `user_titles`
4. **Matches:** `matches` (mode, time_category, time_control, white/black IDs or bot_id, FEN, PGN, clocks, status, outcome, fair_play_status, is_reward_eligible, server-issued UUID), `match_moves` (ply, san, uci, fen_after, elapsed_ms, server_timestamp), `match_results`
5. **Economy Ledgers (Integer-Only, Append-Only):** `xp_transactions`, `ap_transactions` (non-negative balance enforced with row locking `FOR UPDATE` on `profiles.ap_balance`), `reward_claims` (unique `idempotency_key`)
6. **Social & Realtime:** `friend_requests`, `friendships`, `user_blocks`, `private_rooms` (unique `room_code`), `matchmaking_queues`, `notifications`
7. **Challenges & Achievements:** `achievements`, `user_achievements`, `challenges`, `challenge_progress`
8. **Fair Play & Governance:** `reports`, `fair_play_investigations`, `account_sanctions`, `appeals`, `audit_logs`
9. **Tournaments:** `tournaments`, `tournament_participants`
10. **Training:** `puzzles`, `user_puzzle_attempts`

## Key Constraints

- `profiles.ap_balance >= 0` (`CHECK` constraint) and `BIGINT` integer storage.
- `reward_claims.idempotency_key` is `UNIQUE`, guaranteeing duplicate claim requests can never double-credit AP, XP, or Army ownership.
- `user_army_ownership` has `UNIQUE (user_id, army_id)`.
- `ratings` has `UNIQUE (user_id, time_category)`.
- Partial index on leaderboards excludes `users.status = 'banned'`.


## Phase 11 migration (013)
- Additive, idempotent migration; the most established official legacy rating (most games, then smallest RD, then Rapid/Blitz/Bullet/Classical) initializes the overall row with its original uncertainty and game count. AI practice ratings never seed Overall Elo.
- Existing category rows and legacy AI history remain intact, archived in active application logic. Existing match records are preserved.
- Overall rating and rated-match settlement rows are written in the same full PostgreSQL transaction as the frozen runtime snapshot. Normalized active-match move metadata supports restart recovery for authoritative AI games.
- Rollout/rollback: take a database backup before production migration; do not run prior binaries concurrently with the new writer. Rollback keeps the additive tables and history; choose explicitly how to reconcile new Overall Elo games before a downgrade rather than overwriting or deleting data.
