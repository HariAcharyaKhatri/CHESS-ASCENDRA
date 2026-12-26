-- Additive and idempotent. Legacy ratings and AI practice data remain archives.
-- Rollback is non-destructive: stop reading overall_ratings and retain it for auditing.
CREATE TABLE IF NOT EXISTS overall_ratings (
  user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  rating DOUBLE PRECISION NOT NULL,
  rating_deviation DOUBLE PRECISION NOT NULL,
  volatility DOUBLE PRECISION NOT NULL,
  games_played INTEGER NOT NULL CHECK (games_played >= 0),
  provisional BOOLEAN NOT NULL,
  source_time_category TEXT NOT NULL CHECK (source_time_category IN ('rapid','blitz','bullet','classical','initial')),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
INSERT INTO overall_ratings (user_id,rating,rating_deviation,volatility,games_played,provisional,source_time_category)
SELECT DISTINCT ON (user_id) user_id,rating,rating_deviation,volatility,games_played,provisional,time_category
FROM ratings
ORDER BY user_id,games_played DESC,rating_deviation ASC,
  CASE time_category WHEN 'rapid' THEN 1 WHEN 'blitz' THEN 2 WHEN 'bullet' THEN 3 WHEN 'classical' THEN 4 ELSE 5 END
ON CONFLICT (user_id) DO NOTHING;

ALTER TABLE matches ADD COLUMN IF NOT EXISTS rating_scope TEXT;
ALTER TABLE matches ADD COLUMN IF NOT EXISTS rating_system TEXT;
-- Append-only durable settlement ledger: unique human+match identity.
CREATE TABLE IF NOT EXISTS overall_rating_settlements (
  match_id UUID NOT NULL REFERENCES matches(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  rating_before DOUBLE PRECISION NOT NULL,
  rating_after DOUBLE PRECISION NOT NULL,
  rating_delta DOUBLE PRECISION NOT NULL,
  settled_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (match_id,user_id)
);
