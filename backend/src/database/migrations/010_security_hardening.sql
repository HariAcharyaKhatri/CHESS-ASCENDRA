-- Chess Ascendra — Migration 010: Phase 14 Security Hardening (strictly additive & idempotent)
-- Preserves all existing accounts, matches, ratings, kingdoms, and rewards verbatim.

ALTER TABLE matches ADD COLUMN IF NOT EXISTS is_custom_position BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE matches ADD COLUMN IF NOT EXISTS verification_level TEXT NOT NULL DEFAULT 'standard';

-- Enforce at most one reward claim per (match, user, claim_type) when linked to a match.
CREATE UNIQUE INDEX IF NOT EXISTS uq_reward_claims_match_user_type
  ON reward_claims (match_id, user_id, claim_type)
  WHERE match_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_password_reset_tokens_expires
  ON password_reset_tokens (expires_at)
  WHERE used_at IS NULL;
