-- Chess Ascendra — Migration 006: Normalized Compressed User Avatars (WebP BYTEA)
-- Kept strictly outside runtime_state_sync JSONB so snapshot sync never bloats.
-- Enforces <= 40 KB master (256x256) and <= 12 KB thumbnail (64x64).
-- Automatically removed on user deletion (ON DELETE CASCADE).
-- Strictly additive & idempotent.

ALTER TABLE profiles
  ADD COLUMN IF NOT EXISTS avatar_version INTEGER NOT NULL DEFAULT 0;

CREATE TABLE IF NOT EXISTS user_avatars (
  user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  mime_type TEXT NOT NULL DEFAULT 'image/webp' CHECK (mime_type = 'image/webp'),
  width INTEGER NOT NULL CHECK (width BETWEEN 32 AND 256),
  height INTEGER NOT NULL CHECK (height BETWEEN 32 AND 256),
  master_bytes BYTEA NOT NULL,
  thumb_bytes BYTEA NOT NULL,
  master_size_bytes INTEGER NOT NULL CHECK (master_size_bytes > 0 AND master_size_bytes <= 40960),
  thumb_size_bytes INTEGER NOT NULL CHECK (thumb_size_bytes > 0 AND thumb_size_bytes <= 12288),
  version INTEGER NOT NULL DEFAULT 1,
  storage_backend TEXT NOT NULL DEFAULT 'postgres_bytea' CHECK (storage_backend IN ('postgres_bytea', 'r2')),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
