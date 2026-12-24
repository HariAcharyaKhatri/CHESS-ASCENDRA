-- Chess Ascendra — Migration 004: Versioned Legal Documents, User Acceptances,
-- Account Deletion Requests, and AI Leaderboard Read Index.
-- Strictly additive & idempotent; never alters or resets existing users, 220 AI identities, or 880 ratings.

CREATE TABLE IF NOT EXISTS legal_documents (
  id TEXT PRIMARY KEY,
  doc_type TEXT NOT NULL,
  version TEXT NOT NULL,
  title TEXT NOT NULL,
  content_hash TEXT NOT NULL,
  language TEXT NOT NULL DEFAULT 'en',
  publication_status TEXT NOT NULL DEFAULT 'draft' CHECK (publication_status IN ('draft', 'published', 'archived')),
  material_change BOOLEAN NOT NULL DEFAULT FALSE,
  requires_mandatory_acceptance BOOLEAN NOT NULL DEFAULT FALSE,
  summary TEXT NOT NULL DEFAULT '',
  content_markdown TEXT NOT NULL,
  published_at TIMESTAMPTZ,
  effective_at TIMESTAMPTZ,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (doc_type, version, language)
);

CREATE INDEX IF NOT EXISTS idx_legal_documents_status
  ON legal_documents (doc_type, publication_status, updated_at DESC);

CREATE TABLE IF NOT EXISTS user_legal_acceptances (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  document_id TEXT NOT NULL REFERENCES legal_documents(id),
  doc_type TEXT NOT NULL,
  version TEXT NOT NULL,
  content_hash TEXT NOT NULL,
  accepted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  client_platform TEXT NOT NULL CHECK (client_platform IN ('android', 'web', 'api')),
  app_version TEXT,
  UNIQUE (user_id, doc_type, version, content_hash)
);

CREATE INDEX IF NOT EXISTS idx_user_legal_acceptances_user
  ON user_legal_acceptances (user_id, doc_type, accepted_at DESC);

CREATE TABLE IF NOT EXISTS account_deletion_requests (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL,
  status TEXT NOT NULL DEFAULT 'completed' CHECK (status IN ('pending', 'completed', 'cancelled')),
  reason TEXT,
  anonymized_label TEXT NOT NULL,
  requested_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  completed_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_ai_identities_active_only
  ON ai_identities (active, handle);
