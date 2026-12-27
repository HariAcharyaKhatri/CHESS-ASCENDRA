-- Phase 12: separate time categories with shared online human/authoritative AI pools.
-- Additive and idempotent. The old ratings, overall_ratings and overall_rating_settlements
-- remain untouched for audit. Replay of verified Phase11 games happens once during hydration.
CREATE TABLE IF NOT EXISTS category_ratings (
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  time_category TEXT NOT NULL CHECK (time_category IN ('bullet','blitz','rapid','classical')),
  rating DOUBLE PRECISION NOT NULL CHECK (rating >= 100),
  rating_deviation DOUBLE PRECISION NOT NULL,
  volatility DOUBLE PRECISION NOT NULL,
  games_played INTEGER NOT NULL CHECK (games_played >= 0),
  provisional BOOLEAN NOT NULL,
  peak_rating DOUBLE PRECISION NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id,time_category)
);
CREATE INDEX IF NOT EXISTS idx_category_ratings_leaderboard ON category_ratings(time_category,rating DESC) WHERE games_played > 0;
CREATE TABLE IF NOT EXISTS category_rating_migration_backups (
  user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  archived_ratings JSONB NOT NULL,
  replayed_games INTEGER NOT NULL CHECK (replayed_games >= 0),
  fallback_category TEXT CHECK (fallback_category IN ('bullet','blitz','rapid','classical')),
  migrated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE TABLE IF NOT EXISTS category_rating_settlements (
  match_id UUID NOT NULL REFERENCES matches(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  time_category TEXT NOT NULL CHECK (time_category IN ('bullet','blitz','rapid','classical')),
  rating_before DOUBLE PRECISION NOT NULL,
  rating_after DOUBLE PRECISION NOT NULL,
  rating_delta DOUBLE PRECISION NOT NULL,
  source TEXT NOT NULL CHECK (source IN ('category_v2','phase11_replay')),
  settled_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (match_id,user_id)
);
CREATE INDEX IF NOT EXISTS idx_category_rating_history ON category_rating_settlements(user_id,time_category,settled_at);
ALTER TABLE matches ADD COLUMN IF NOT EXISTS origin TEXT;
