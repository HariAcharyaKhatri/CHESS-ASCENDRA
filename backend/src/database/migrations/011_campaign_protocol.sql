-- Chess Ascendra — Migration 011: Phase 15 Server-Authoritative Campaign Protocol
-- Strictly additive & idempotent. Preserves all existing accounts, matches, ratings,
-- kingdoms, XP/AP ledgers, and rewards verbatim.
--
-- Rollback instructions (safe, non-destructive to player history):
--   DROP INDEX IF EXISTS idx_matches_active_bot_user;
--   DROP TABLE IF EXISTS bot_move_idempotency;

CREATE TABLE IF NOT EXISTS bot_move_idempotency (
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  match_id UUID NOT NULL REFERENCES matches(id) ON DELETE CASCADE,
  idempotency_key TEXT NOT NULL,
  request_fingerprint TEXT NOT NULL,
  expected_ply INT,
  player_uci TEXT NOT NULL,
  response_json JSONB NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, match_id, idempotency_key)
);

CREATE INDEX IF NOT EXISTS idx_bot_move_idempotency_created_at
  ON bot_move_idempotency (created_at);

CREATE INDEX IF NOT EXISTS idx_matches_active_bot_user
  ON matches (status, last_move_at)
  WHERE bot_id IS NOT NULL AND status = 'active';
