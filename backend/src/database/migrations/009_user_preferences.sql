-- Phase 11: Cross-platform account preferences (additive, safe for existing accounts)
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS preferences_json JSONB NOT NULL DEFAULT '{}'::jsonb;
