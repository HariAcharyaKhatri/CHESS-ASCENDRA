-- Nullable for historical games; absence means use the untouched packaged defaults.
-- Match creation captures the effective tier; never rewrite it when settings change.
ALTER TABLE matches ADD COLUMN IF NOT EXISTS online_reward_tier_snapshot JSONB;
