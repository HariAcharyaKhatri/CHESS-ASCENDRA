-- Phase 8: Allow waiting_for_players status for readiness-gated online matches
-- (Zero destructive changes; existing matches & accounts preserved verbatim.)

ALTER TABLE matches DROP CONSTRAINT IF EXISTS matches_status_check;
ALTER TABLE matches
  ADD CONSTRAINT matches_status_check
  CHECK (status IN ('waiting', 'waiting_for_players', 'active', 'completed', 'aborted', 'invalidated'));
