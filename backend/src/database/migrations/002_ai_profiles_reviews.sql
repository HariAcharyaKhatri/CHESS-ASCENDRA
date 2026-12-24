-- Chess Ascendra — Migration 002: Persistent AI Population, Dynamic AI Ratings,
-- Human Profile Extensions, Depth-Aware Game Reviews, Durable Analysis Jobs,
-- and Future Rewarded-Ad Review Entitlements (ads disabled by default).
-- Strictly additive & idempotent; preserves all existing tables and data.

-- 1. Human Profile Extensions (country/flag, bio, opening, separate AI practice ratings)
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS country_code TEXT NOT NULL DEFAULT 'UN';
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS favorite_opening TEXT NOT NULL DEFAULT '';
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS preferred_theme TEXT NOT NULL DEFAULT 'standard';
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS privacy_settings JSONB NOT NULL DEFAULT '{"showCountry":true,"showRecentGames":true,"allowChallenges":true}'::jsonb;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS ai_practice_ratings JSONB NOT NULL DEFAULT '{}'::jsonb;

-- 2. Match Metadata Extensions (explicit classification & opening provenance)
ALTER TABLE matches ADD COLUMN IF NOT EXISTS match_classification TEXT;
ALTER TABLE matches ADD COLUMN IF NOT EXISTS ai_identity_id UUID;
ALTER TABLE matches ADD COLUMN IF NOT EXISTS opening_name TEXT;
ALTER TABLE matches ADD COLUMN IF NOT EXISTS eco_code TEXT;
ALTER TABLE matches ADD COLUMN IF NOT EXISTS pgn_hash TEXT;
ALTER TABLE matches ADD COLUMN IF NOT EXISTS duration_seconds INTEGER;
ALTER TABLE matches ADD COLUMN IF NOT EXISTS total_plies INTEGER NOT NULL DEFAULT 0;
ALTER TABLE matches ADD COLUMN IF NOT EXISTS white_country_code TEXT;
ALTER TABLE matches ADD COLUMN IF NOT EXISTS black_country_code TEXT;

CREATE INDEX IF NOT EXISTS idx_matches_classification ON matches (match_classification, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_matches_pgn_hash ON matches (pgn_hash);

-- 3. Persistent Fictional AI Opponent Identities (separate namespace from human users!)
CREATE TABLE IF NOT EXISTS ai_identities (
  id UUID PRIMARY KEY,
  handle TEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL,
  country_code TEXT NOT NULL DEFAULT 'UN',
  avatar_id TEXT NOT NULL,
  bio TEXT NOT NULL DEFAULT '',
  personality TEXT NOT NULL,
  opening_preferences JSONB NOT NULL DEFAULT '[]'::jsonb,
  engine_config JSONB NOT NULL DEFAULT '{}'::jsonb,
  calibrated_strength_elo INTEGER NOT NULL,
  ratings JSONB NOT NULL DEFAULT '{}'::jsonb,
  peak_ratings JSONB NOT NULL DEFAULT '{}'::jsonb,
  stats_by_time_control JSONB NOT NULL DEFAULT '{}'::jsonb,
  total_games INTEGER NOT NULL DEFAULT 0 CHECK (total_games >= 0),
  wins INTEGER NOT NULL DEFAULT 0 CHECK (wins >= 0),
  losses INTEGER NOT NULL DEFAULT 0 CHECK (losses >= 0),
  draws INTEGER NOT NULL DEFAULT 0 CHECK (draws >= 0),
  active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  last_match_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_ai_identities_strength ON ai_identities (active, calibrated_strength_elo);

-- 4. AI Rating History (immutable ledger, unique per (ai_identity_id, match_id) to block duplicates)
CREATE TABLE IF NOT EXISTS ai_rating_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ai_identity_id UUID NOT NULL REFERENCES ai_identities(id) ON DELETE CASCADE,
  match_id UUID NOT NULL,
  time_category TEXT NOT NULL CHECK (time_category IN ('bullet', 'blitz', 'rapid', 'classical')),
  previous_rating DOUBLE PRECISION NOT NULL,
  new_rating DOUBLE PRECISION NOT NULL,
  rating_delta DOUBLE PRECISION NOT NULL,
  rating_deviation DOUBLE PRECISION NOT NULL,
  volatility DOUBLE PRECISION NOT NULL,
  peak_rating DOUBLE PRECISION NOT NULL,
  result TEXT NOT NULL CHECK (result IN ('win', 'loss', 'draw')),
  eligible_game_count INTEGER NOT NULL,
  recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (ai_identity_id, match_id)
);

CREATE INDEX IF NOT EXISTS idx_ai_rating_history_ai ON ai_rating_history (ai_identity_id, time_category, recorded_at DESC);

-- 5. Permanent Depth-Aware Game Reviews (Normal & Full revisions preserved independently)
CREATE TABLE IF NOT EXISTS game_reviews (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  match_id UUID NOT NULL REFERENCES matches(id) ON DELETE CASCADE,
  pgn_hash TEXT NOT NULL,
  analysis_level TEXT NOT NULL CHECK (analysis_level IN ('normal', 'full')),
  engine_name TEXT NOT NULL,
  engine_version TEXT NOT NULL,
  nnue_network_id TEXT,
  engine_binary_id TEXT,
  requested_target_depth INTEGER,
  actual_min_depth INTEGER,
  actual_max_depth INTEGER,
  actual_avg_depth DOUBLE PRECISION,
  actual_median_depth DOUBLE PRECISION,
  total_nodes BIGINT,
  total_duration_ms BIGINT,
  threads INTEGER,
  hash_mb INTEGER,
  multipv INTEGER,
  node_budget BIGINT,
  time_budget_ms BIGINT,
  accuracy_formula_version TEXT NOT NULL,
  classification_formula_version TEXT NOT NULL,
  wdl_model_version TEXT NOT NULL,
  execution_env TEXT NOT NULL,
  provenance TEXT NOT NULL CHECK (provenance IN ('on_device', 'server_worker', 'verified', 'unverified')),
  verification_status TEXT NOT NULL DEFAULT 'unverified' CHECK (verification_status IN ('verified', 'unverified', 'rejected')),
  completion_status TEXT NOT NULL DEFAULT 'completed' CHECK (completion_status IN ('partial', 'completed', 'failed')),
  white_accuracy DOUBLE PRECISION,
  black_accuracy DOUBLE PRECISION,
  white_performance_estimate JSONB,
  black_performance_estimate JSONB,
  opening_name TEXT,
  eco_code TEXT,
  summary_counts JSONB NOT NULL DEFAULT '{}'::jsonb,
  positions_compact JSONB NOT NULL DEFAULT '[]'::jsonb,
  submitted_by_user_id UUID REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  completed_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_game_reviews_lookup
  ON game_reviews (match_id, pgn_hash, analysis_level, completion_status, completed_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS idx_game_reviews_unique_verified
  ON game_reviews (match_id, pgn_hash, analysis_level, engine_version, accuracy_formula_version, classification_formula_version, provenance);

-- 6. Durable Background Analysis Job Queue
CREATE TABLE IF NOT EXISTS analysis_jobs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  match_id UUID NOT NULL REFERENCES matches(id) ON DELETE CASCADE,
  pgn_hash TEXT NOT NULL,
  analysis_level TEXT NOT NULL CHECK (analysis_level IN ('normal', 'full')),
  priority INTEGER NOT NULL DEFAULT 3,
  status TEXT NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'QUEUED', 'PROCESSING', 'PAUSED', 'COMPLETED', 'FAILED', 'CANCELLED')),
  worker_identity TEXT,
  lease_expires_at TIMESTAMPTZ,
  attempt_count INTEGER NOT NULL DEFAULT 0,
  max_attempts INTEGER NOT NULL DEFAULT 5,
  progress_pct DOUBLE PRECISION NOT NULL DEFAULT 0,
  completed_positions INTEGER NOT NULL DEFAULT 0,
  total_positions INTEGER NOT NULL DEFAULT 0,
  last_checkpoint INTEGER NOT NULL DEFAULT 0,
  failure_reason TEXT,
  retry_at TIMESTAMPTZ,
  requested_by_user_id UUID REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (match_id, analysis_level, pgn_hash)
);

CREATE INDEX IF NOT EXISTS idx_analysis_jobs_pending
  ON analysis_jobs (status, priority ASC, created_at ASC)
  WHERE status IN ('PENDING', 'QUEUED', 'FAILED', 'PAUSED');

-- 7. Future Rewarded-Ad Review Access Entitlements (ads disabled by default!)
CREATE TABLE IF NOT EXISTS review_access_entitlements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  match_id UUID NOT NULL REFERENCES matches(id) ON DELETE CASCADE,
  access_level TEXT NOT NULL CHECK (access_level IN ('normal', 'full')),
  source TEXT NOT NULL CHECK (source IN ('free_policy', 'free_fallback', 'rewarded_ad', 'premium')),
  granted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, match_id, access_level)
);
