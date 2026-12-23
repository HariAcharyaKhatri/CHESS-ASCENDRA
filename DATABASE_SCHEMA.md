# Chess Ascendra — Database Schema

PostgreSQL migration: [`backend/src/database/migrations/001_initial_schema.sql`](backend/src/database/migrations/001_initial_schema.sql).  
Mobile offline persistence: Drift / SQLite (`app/lib/data/local/app_database.dart`).

## Authoritative Backend Tables

1. **Identity & Profiles:** `users`, `profiles`, `refresh_tokens`, `config_versions`
2. **Ratings & Progression:** `ratings` (unique `(user_id, time_category)` Glicko-2 fields: rating, rd, volatility, games_played, provisional), `online_progression` (separate counters: `total_recorded_games`, `verified_ranked_games`, `verified_ranked_wins`, `draws`, `losses`, `aborted_games`, `invalidated_games`, `pending_verification_games`), `bot_progression` (per `(user_id, bot_id)`: `unlocked`, `defeated_once`, `conquest_wins`, `draw_count`, `loss_count`, `practice_games`, `best_performance`)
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
