-- Independent on-device reviews and per-requester analysis jobs.
-- Keep immutable review IDs; multiple depths/submissions per match are legitimate.
DROP INDEX IF EXISTS idx_game_reviews_unique_verified;
ALTER TABLE analysis_jobs DROP CONSTRAINT IF EXISTS analysis_jobs_match_id_analysis_level_pgn_hash_key;
CREATE UNIQUE INDEX IF NOT EXISTS idx_analysis_jobs_owner_scope
  ON analysis_jobs (match_id, analysis_level, pgn_hash,
    COALESCE(requested_by_user_id, '00000000-0000-0000-0000-000000000000'::uuid));
