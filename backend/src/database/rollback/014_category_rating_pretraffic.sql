-- MANUAL ONLY; never placed in migrations/. Run with all app instances stopped,
-- after a full offline database backup, BEFORE accepting any traffic on Phase12.
-- Retains category tables, immutable/replayed settlement ledgers and migration backups.
-- Abort on live category settlement or new accounts; after traffic use a forward
-- recovery instead so neither legitimate category results nor admin corrections vanish.
BEGIN;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM category_rating_settlements WHERE source = 'category_v2') THEN
    RAISE EXCEPTION 'Phase12 has live category settlements; forward recovery required';
  END IF;
  IF EXISTS (
    SELECT 1 FROM runtime_state_sync s,
    LATERAL jsonb_array_elements(s.payload->'ratings') entry
    WHERE s.state_key='primary' AND NOT EXISTS (
      SELECT 1 FROM category_rating_migration_backups b WHERE b.user_id::text=entry->>0
    )
  ) THEN
    RAISE EXCEPTION 'New accounts or missing backups; forward recovery required';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM runtime_state_sync WHERE state_key='primary' AND payload->>'ratingArchitectureVersion'='2'
  ) THEN
    RAISE EXCEPTION 'Phase12 migration not active';
  END IF;
END $$;

UPDATE runtime_state_sync s SET
  payload = jsonb_set(
    s.payload - 'ratingArchitectureVersion' - 'categoryRatingMigrationBackups' - 'migratedCategoryRatingPoints',
    '{ratings}',
    (SELECT COALESCE(jsonb_agg(jsonb_build_array(entry->>0, b.archived_ratings) ORDER BY entry->>0),'[]'::jsonb)
      FROM jsonb_array_elements(s.payload->'ratings') entry
      JOIN category_rating_migration_backups b ON b.user_id::text=entry->>0)
  ),
  updated_at = NOW()
WHERE state_key='primary';
COMMIT;
