-- Phase 9: Optional player biography column (additive, safe for existing accounts)
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS bio TEXT NOT NULL DEFAULT '';
