-- Chess Ascendra — Initial Authoritative PostgreSQL Schema
-- Migration 001: Complete normalized schema with integrity constraints & indexes

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- Configuration version registry
CREATE TABLE IF NOT EXISTS config_versions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  config_name TEXT NOT NULL,
  version TEXT NOT NULL,
  payload JSONB NOT NULL,
  applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (config_name, version)
);

-- Users & authentication
CREATE TABLE IF NOT EXISTS users (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  player_code TEXT NOT NULL UNIQUE,
  username TEXT NOT NULL UNIQUE,
  email TEXT UNIQUE,
  password_hash TEXT,
  firebase_uid TEXT UNIQUE,
  is_guest BOOLEAN NOT NULL DEFAULT FALSE,
  role TEXT NOT NULL DEFAULT 'player' CHECK (role IN ('player', 'moderator', 'admin')),
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'restricted', 'suspended', 'banned')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Profiles & authoritative economy balances (integer-only AP/XP)
CREATE TABLE IF NOT EXISTS profiles (
  user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  display_name TEXT NOT NULL,
  avatar_placeholder_id TEXT NOT NULL DEFAULT 'default_king',
  total_xp BIGINT NOT NULL DEFAULT 0 CHECK (total_xp >= 0),
  player_level INTEGER NOT NULL DEFAULT 1 CHECK (player_level >= 1),
  ap_balance BIGINT NOT NULL DEFAULT 0 CHECK (ap_balance >= 0),
  puzzle_rating INTEGER NOT NULL DEFAULT 1200,
  puzzle_streak INTEGER NOT NULL DEFAULT 0,
  puzzle_best_streak INTEGER NOT NULL DEFAULT 0,
  highest_defeated_bot_elo INTEGER NOT NULL DEFAULT 0,
  bio TEXT NOT NULL DEFAULT '',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Official bots (27 seeded from config/bot_army_registry.v1.json)
CREATE TABLE IF NOT EXISTS bots (
  id TEXT PRIMARY KEY,
  sort_order INTEGER NOT NULL UNIQUE,
  king_name TEXT NOT NULL,
  army_id TEXT NOT NULL UNIQUE,
  target_elo INTEGER NOT NULL,
  difficulty_tier TEXT NOT NULL,
  personality TEXT NOT NULL,
  playing_style TEXT NOT NULL,
  description TEXT NOT NULL,
  required_conquest_wins INTEGER NOT NULL CHECK (required_conquest_wins > 0),
  required_online_games_gate INTEGER NOT NULL DEFAULT 0 CHECK (required_online_games_gate >= 0),
  points_price BIGINT NOT NULL CHECK (points_price > 0),
  veteran_games_required INTEGER NOT NULL CHECK (veteran_games_required > 0),
  veteran_wins_required INTEGER NOT NULL CHECK (veteran_wins_required > 0),
  is_final_boss BOOLEAN NOT NULL DEFAULT FALSE,
  engine_profile JSONB NOT NULL,
  portrait_asset TEXT,
  army_artwork_asset TEXT,
  sound_pack_asset TEXT,
  registry_version TEXT NOT NULL
);

-- Collectible armies (27 fantasy armies; standard set is separate)
CREATE TABLE IF NOT EXISTS armies (
  id TEXT PRIMARY KEY,
  bot_id TEXT NOT NULL UNIQUE REFERENCES bots(id),
  army_name TEXT NOT NULL,
  king_name TEXT NOT NULL,
  target_elo INTEGER NOT NULL,
  piece_directory TEXT NOT NULL,
  is_collectible BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS army_assets (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  army_id TEXT NOT NULL REFERENCES armies(id) ON DELETE CASCADE,
  color TEXT NOT NULL CHECK (color IN ('white', 'black')),
  piece_type TEXT NOT NULL CHECK (piece_type IN ('king', 'queen', 'rook', 'bishop', 'knight', 'pawn')),
  asset_path TEXT NOT NULL,
  format TEXT NOT NULL CHECK (format IN ('webp', 'png', 'svg')),
  checksum_sha256 TEXT,
  uploaded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (army_id, color, piece_type)
);

-- User army ownership (permanent unless revoked for confirmed fraud)
CREATE TABLE IF NOT EXISTS user_army_ownership (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  army_id TEXT NOT NULL REFERENCES armies(id),
  unlock_path TEXT NOT NULL CHECK (unlock_path IN ('conquest', 'currency', 'veteran')),
  acquired_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  revoked BOOLEAN NOT NULL DEFAULT FALSE,
  revoked_at TIMESTAMPTZ,
  revoked_reason TEXT,
  UNIQUE (user_id, army_id)
);

CREATE TABLE IF NOT EXISTS equipped_armies (
  user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  army_id TEXT NOT NULL DEFAULT 'standard',
  online_visual_mode TEXT NOT NULL DEFAULT 'classic' CHECK (online_visual_mode IN ('classic', 'fantasy')),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS user_favorite_armies (
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  army_id TEXT NOT NULL REFERENCES armies(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, army_id)
);

CREATE TABLE IF NOT EXISTS user_titles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title_code TEXT NOT NULL,
  title_label TEXT NOT NULL,
  source TEXT NOT NULL,
  awarded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  revoked BOOLEAN NOT NULL DEFAULT FALSE,
  UNIQUE (user_id, title_code)
);

-- Glicko-2 competitive ratings by time category
CREATE TABLE IF NOT EXISTS ratings (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  time_category TEXT NOT NULL CHECK (time_category IN ('bullet', 'blitz', 'rapid', 'classical')),
  rating DOUBLE PRECISION NOT NULL DEFAULT 1200,
  rating_deviation DOUBLE PRECISION NOT NULL DEFAULT 350,
  volatility DOUBLE PRECISION NOT NULL DEFAULT 0.06,
  games_played INTEGER NOT NULL DEFAULT 0 CHECK (games_played >= 0),
  provisional BOOLEAN NOT NULL DEFAULT TRUE,
  peak_rating DOUBLE PRECISION NOT NULL DEFAULT 1200,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, time_category)
);

CREATE INDEX IF NOT EXISTS idx_ratings_leaderboard ON ratings (time_category, rating DESC) WHERE games_played >= 5;

-- Separate authoritative online progression counters
CREATE TABLE IF NOT EXISTS online_progression (
  user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  total_recorded_games INTEGER NOT NULL DEFAULT 0 CHECK (total_recorded_games >= 0),
  verified_ranked_games INTEGER NOT NULL DEFAULT 0 CHECK (verified_ranked_games >= 0),
  verified_ranked_wins INTEGER NOT NULL DEFAULT 0 CHECK (verified_ranked_wins >= 0),
  draws INTEGER NOT NULL DEFAULT 0 CHECK (draws >= 0),
  losses INTEGER NOT NULL DEFAULT 0 CHECK (losses >= 0),
  aborted_games INTEGER NOT NULL DEFAULT 0 CHECK (aborted_games >= 0),
  invalidated_games INTEGER NOT NULL DEFAULT 0 CHECK (invalidated_games >= 0),
  pending_verification_games INTEGER NOT NULL DEFAULT 0 CHECK (pending_verification_games >= 0),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Per-bot campaign & practice record
CREATE TABLE IF NOT EXISTS bot_progression (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  bot_id TEXT NOT NULL REFERENCES bots(id),
  unlocked BOOLEAN NOT NULL DEFAULT FALSE,
  defeated_once BOOLEAN NOT NULL DEFAULT FALSE,
  conquest_wins INTEGER NOT NULL DEFAULT 0 CHECK (conquest_wins >= 0),
  reward_eligible_wins_post_ownership INTEGER NOT NULL DEFAULT 0 CHECK (reward_eligible_wins_post_ownership >= 0),
  draw_count INTEGER NOT NULL DEFAULT 0 CHECK (draw_count >= 0),
  loss_count INTEGER NOT NULL DEFAULT 0 CHECK (loss_count >= 0),
  practice_games INTEGER NOT NULL DEFAULT 0 CHECK (practice_games >= 0),
  best_performance TEXT,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, bot_id)
);

-- Matches & moves
CREATE TABLE IF NOT EXISTS matches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  mode TEXT NOT NULL CHECK (mode IN ('bot_campaign', 'bot_practice', 'ranked_online', 'casual_online', 'friend_online', 'pass_and_play')),
  time_category TEXT CHECK (time_category IN ('bullet', 'blitz', 'rapid', 'classical', 'untimed')),
  time_control_label TEXT NOT NULL DEFAULT 'untimed',
  initial_seconds INTEGER NOT NULL DEFAULT 0,
  increment_seconds INTEGER NOT NULL DEFAULT 0,
  white_user_id UUID REFERENCES users(id),
  black_user_id UUID REFERENCES users(id),
  bot_id TEXT REFERENCES bots(id),
  player_color TEXT CHECK (player_color IN ('white', 'black')),
  initial_fen TEXT NOT NULL DEFAULT 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
  current_fen TEXT NOT NULL DEFAULT 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
  pgn TEXT NOT NULL DEFAULT '',
  white_time_ms BIGINT NOT NULL DEFAULT 0,
  black_time_ms BIGINT NOT NULL DEFAULT 0,
  last_move_at TIMESTAMPTZ,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('waiting', 'active', 'completed', 'aborted', 'invalidated')),
  outcome TEXT CHECK (outcome IN ('white_win', 'black_win', 'draw', 'aborted')),
  termination_reason TEXT,
  is_reward_eligible BOOLEAN NOT NULL DEFAULT FALSE,
  fair_play_status TEXT NOT NULL DEFAULT 'clear' CHECK (fair_play_status IN ('clear', 'pending_verification', 'flagged', 'invalidated')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  completed_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_matches_white_user ON matches (white_user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_matches_black_user ON matches (black_user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_matches_status ON matches (status);

CREATE TABLE IF NOT EXISTS match_moves (
  id BIGSERIAL PRIMARY KEY,
  match_id UUID NOT NULL REFERENCES matches(id) ON DELETE CASCADE,
  ply INTEGER NOT NULL,
  san TEXT NOT NULL,
  uci TEXT NOT NULL,
  fen_after TEXT NOT NULL,
  elapsed_ms INTEGER NOT NULL DEFAULT 0,
  server_timestamp TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (match_id, ply)
);

CREATE TABLE IF NOT EXISTS match_results (
  match_id UUID PRIMARY KEY REFERENCES matches(id) ON DELETE CASCADE,
  white_rating_before DOUBLE PRECISION,
  white_rating_after DOUBLE PRECISION,
  white_rating_delta DOUBLE PRECISION,
  black_rating_before DOUBLE PRECISION,
  black_rating_after DOUBLE PRECISION,
  black_rating_delta DOUBLE PRECISION,
  white_xp_awarded INTEGER NOT NULL DEFAULT 0,
  black_xp_awarded INTEGER NOT NULL DEFAULT 0,
  white_ap_awarded INTEGER NOT NULL DEFAULT 0,
  black_ap_awarded INTEGER NOT NULL DEFAULT 0,
  recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Immutable integer-only XP & AP ledgers
CREATE TABLE IF NOT EXISTS xp_transactions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  amount BIGINT NOT NULL,
  reason TEXT NOT NULL,
  match_id UUID REFERENCES matches(id),
  reference_id TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_xp_tx_user ON xp_transactions (user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS ap_transactions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  amount BIGINT NOT NULL,
  balance_after BIGINT NOT NULL CHECK (balance_after >= 0),
  reason TEXT NOT NULL,
  match_id UUID REFERENCES matches(id),
  reference_id TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ap_tx_user ON ap_transactions (user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS reward_claims (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  idempotency_key TEXT NOT NULL UNIQUE,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  match_id UUID REFERENCES matches(id),
  claim_type TEXT NOT NULL,
  xp_amount BIGINT NOT NULL DEFAULT 0,
  ap_amount BIGINT NOT NULL DEFAULT 0,
  army_id TEXT REFERENCES armies(id),
  status TEXT NOT NULL CHECK (status IN ('granted', 'held', 'denied', 'reversed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Achievements & Challenges
CREATE TABLE IF NOT EXISTS achievements (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  description TEXT NOT NULL,
  category TEXT NOT NULL,
  reward_xp INTEGER NOT NULL DEFAULT 0,
  reward_ap INTEGER NOT NULL DEFAULT 0,
  title_reward TEXT
);

CREATE TABLE IF NOT EXISTS user_achievements (
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  achievement_id TEXT NOT NULL REFERENCES achievements(id),
  unlocked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, achievement_id)
);

CREATE TABLE IF NOT EXISTS challenges (
  id TEXT PRIMARY KEY,
  cadence TEXT NOT NULL CHECK (cadence IN ('daily', 'weekly', 'monthly', 'special')),
  title TEXT NOT NULL,
  description TEXT NOT NULL,
  objective_type TEXT NOT NULL,
  target_value INTEGER NOT NULL,
  reward_xp INTEGER NOT NULL DEFAULT 0,
  reward_ap INTEGER NOT NULL DEFAULT 0,
  active_from TIMESTAMPTZ NOT NULL,
  active_until TIMESTAMPTZ NOT NULL
);

CREATE TABLE IF NOT EXISTS challenge_progress (
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  challenge_id TEXT NOT NULL REFERENCES challenges(id),
  current_value INTEGER NOT NULL DEFAULT 0,
  completed BOOLEAN NOT NULL DEFAULT FALSE,
  claimed BOOLEAN NOT NULL DEFAULT FALSE,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, challenge_id)
);

-- Social features
CREATE TABLE IF NOT EXISTS friend_requests (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sender_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  receiver_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'accepted', 'rejected', 'cancelled')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  responded_at TIMESTAMPTZ,
  CHECK (sender_id <> receiver_id)
);

CREATE TABLE IF NOT EXISTS friendships (
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  friend_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, friend_id),
  CHECK (user_id <> friend_id)
);

CREATE TABLE IF NOT EXISTS user_blocks (
  blocker_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  blocked_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (blocker_id, blocked_id),
  CHECK (blocker_id <> blocked_id)
);

CREATE TABLE IF NOT EXISTS private_rooms (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  room_code TEXT NOT NULL UNIQUE,
  host_user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  guest_user_id UUID REFERENCES users(id),
  time_control_label TEXT NOT NULL,
  initial_seconds INTEGER NOT NULL,
  increment_seconds INTEGER NOT NULL,
  match_id UUID REFERENCES matches(id),
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'started', 'closed', 'expired')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  expires_at TIMESTAMPTZ NOT NULL
);

CREATE TABLE IF NOT EXISTS matchmaking_queues (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL UNIQUE REFERENCES users(id) ON DELETE CASCADE,
  mode TEXT NOT NULL CHECK (mode IN ('ranked', 'casual')),
  time_category TEXT NOT NULL CHECK (time_category IN ('bullet', 'blitz', 'rapid', 'classical')),
  time_control_label TEXT NOT NULL,
  initial_seconds INTEGER NOT NULL,
  increment_seconds INTEGER NOT NULL,
  rating DOUBLE PRECISION NOT NULL,
  joined_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Fair Play, Reports, Sanctions, Appeals, Audit
CREATE TABLE IF NOT EXISTS reports (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  reported_user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  match_id UUID REFERENCES matches(id),
  category TEXT NOT NULL CHECK (category IN ('engine_assistance', 'collusion', 'sandbagging', 'abuse', 'other')),
  details TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'reviewed', 'dismissed', 'escalated')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS fair_play_investigations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  match_id UUID REFERENCES matches(id),
  trigger_reason TEXT NOT NULL,
  signals JSONB NOT NULL DEFAULT '{}'::jsonb,
  risk_score DOUBLE PRECISION NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'screening', 'deep_review', 'cleared', 'sanctioned')),
  resolution_notes TEXT,
  reviewed_by UUID REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  resolved_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS account_sanctions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  investigation_id UUID REFERENCES fair_play_investigations(id),
  sanction_type TEXT NOT NULL CHECK (sanction_type IN ('warning', 'reward_hold', 'temporary_ban', 'permanent_ban')),
  reason TEXT NOT NULL,
  xp_revoked BIGINT NOT NULL DEFAULT 0,
  ap_revoked BIGINT NOT NULL DEFAULT 0,
  armies_revoked TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
  active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS appeals (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  sanction_id UUID NOT NULL REFERENCES account_sanctions(id) ON DELETE CASCADE,
  statement TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'submitted' CHECK (status IN ('submitted', 'under_review', 'approved', 'denied')),
  reviewer_notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  resolved_at TIMESTAMPTZ
);

-- Tournaments (extensible Arena/Swiss/Knockout foundation)
CREATE TABLE IF NOT EXISTS tournaments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  format TEXT NOT NULL CHECK (format IN ('arena', 'swiss', 'knockout')),
  visibility TEXT NOT NULL DEFAULT 'public' CHECK (visibility IN ('public', 'private', 'seasonal')),
  time_category TEXT NOT NULL CHECK (time_category IN ('bullet', 'blitz', 'rapid', 'classical')),
  time_control_label TEXT NOT NULL,
  max_players INTEGER NOT NULL DEFAULT 64,
  starts_at TIMESTAMPTZ NOT NULL,
  ends_at TIMESTAMPTZ,
  status TEXT NOT NULL DEFAULT 'upcoming' CHECK (status IN ('upcoming', 'active', 'completed', 'cancelled')),
  created_by UUID REFERENCES users(id),
  tie_break_rule TEXT NOT NULL DEFAULT 'buchholz',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS tournament_participants (
  tournament_id UUID NOT NULL REFERENCES tournaments(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  score DOUBLE PRECISION NOT NULL DEFAULT 0,
  tie_break DOUBLE PRECISION NOT NULL DEFAULT 0,
  wins INTEGER NOT NULL DEFAULT 0,
  draws INTEGER NOT NULL DEFAULT 0,
  losses INTEGER NOT NULL DEFAULT 0,
  joined_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (tournament_id, user_id)
);

-- Notifications & Audit Logs
CREATE TABLE IF NOT EXISTS notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  type TEXT NOT NULL,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  data JSONB NOT NULL DEFAULT '{}'::jsonb,
  read_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_notifications_user ON notifications (user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS audit_logs (
  id BIGSERIAL PRIMARY KEY,
  actor_user_id UUID REFERENCES users(id),
  action TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  details JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Puzzles
CREATE TABLE IF NOT EXISTS puzzles (
  id TEXT PRIMARY KEY,
  fen TEXT NOT NULL,
  moves_uci TEXT[] NOT NULL,
  rating INTEGER NOT NULL,
  themes TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[],
  title TEXT NOT NULL,
  license_source TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS user_puzzle_attempts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  puzzle_id TEXT NOT NULL REFERENCES puzzles(id),
  solved BOOLEAN NOT NULL,
  rating_delta INTEGER NOT NULL DEFAULT 0,
  attempted_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
