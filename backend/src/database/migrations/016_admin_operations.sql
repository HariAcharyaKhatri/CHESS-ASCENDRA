-- Phase 12 durable administrative operations. No existing earned entitlement is modified.
CREATE TABLE IF NOT EXISTS admin_manual_grants (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK(kind IN ('kingdom','army','relic')),
  resource_id TEXT NOT NULL,
  reason TEXT NOT NULL,
  issued_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  revoked_at TIMESTAMPTZ,
  revoked_by UUID REFERENCES users(id),
  revoke_reason TEXT
);
ALTER TABLE admin_manual_grants DROP CONSTRAINT IF EXISTS admin_manual_grants_kind_check;
ALTER TABLE admin_manual_grants ADD CONSTRAINT admin_manual_grants_kind_check CHECK(kind IN ('kingdom','army','relic'));
CREATE UNIQUE INDEX IF NOT EXISTS admin_manual_grants_active_idx ON admin_manual_grants(user_id, kind, resource_id) WHERE revoked_at IS NULL;
CREATE INDEX IF NOT EXISTS admin_manual_grants_user_idx ON admin_manual_grants(user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS admin_adjustments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK(kind IN ('rating','rewards')),
  category TEXT CHECK(category IN ('bullet','blitz','rapid','classical')),
  idempotency_key TEXT NOT NULL,
  fingerprint TEXT NOT NULL,
  before_value JSONB NOT NULL,
  after_value JSONB NOT NULL,
  reason TEXT NOT NULL,
  match_id UUID,
  reversal_of UUID UNIQUE REFERENCES admin_adjustments(id),
  created_by UUID NOT NULL REFERENCES users(id),
  status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','applied','uncertain')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  applied_at TIMESTAMPTZ,
  UNIQUE(user_id,kind,idempotency_key)
);
CREATE INDEX IF NOT EXISTS admin_adjustments_user_idx ON admin_adjustments(user_id, created_at DESC);
CREATE TABLE IF NOT EXISTS admin_support_tickets (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  subject TEXT NOT NULL,
  category TEXT NOT NULL,
  priority TEXT NOT NULL DEFAULT 'normal' CHECK(priority IN ('low','normal','high','urgent')),
  status TEXT NOT NULL DEFAULT 'open' CHECK(status IN ('open','in_progress','awaiting_player','resolved','closed')),
  match_id UUID,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS admin_support_tickets_user_idx ON admin_support_tickets(user_id, updated_at DESC);
CREATE INDEX IF NOT EXISTS admin_support_tickets_status_idx ON admin_support_tickets(status, updated_at DESC);
CREATE TABLE IF NOT EXISTS admin_support_messages (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ticket_id UUID NOT NULL REFERENCES admin_support_tickets(id) ON DELETE CASCADE,
  actor_id UUID NOT NULL REFERENCES users(id),
  body TEXT NOT NULL,
  internal BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS admin_support_messages_ticket_idx ON admin_support_messages(ticket_id, created_at);
CREATE TABLE IF NOT EXISTS admin_recovery_cases (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  new_email TEXT,
  reason TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'ownership_verification_required' CHECK(status IN ('ownership_verification_required','cancelled')),
  issued_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS admin_recovery_cases_user_idx ON admin_recovery_cases(user_id, created_at DESC);
CREATE TABLE IF NOT EXISTS admin_announcement (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  title TEXT NOT NULL,
  message TEXT NOT NULL,
  audience TEXT NOT NULL CHECK(audience IN ('all','player','android','web')),
  user_id UUID REFERENCES users(id) ON DELETE CASCADE,
  starts_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at TIMESTAMPTZ,
  type TEXT NOT NULL DEFAULT 'notice',
  internal_link TEXT,
  issued_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  withdrawn_at TIMESTAMPTZ,
  CHECK ((audience='player')=(user_id IS NOT NULL)),
  CHECK (expires_at IS NULL OR expires_at > starts_at)
);
CREATE INDEX IF NOT EXISTS admin_announcement_schedule_idx ON admin_announcement(starts_at, expires_at) WHERE withdrawn_at IS NULL;
CREATE TABLE IF NOT EXISTS admin_remote_settings (
  version BIGSERIAL PRIMARY KEY,
  settings JSONB NOT NULL,
  reason TEXT NOT NULL,
  issued_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- Rollback retains support, grants, adjustments, and audit evidence; stop mounting
-- Phase 12 routes/hooks rather than deleting rows. No destructive migration.
CREATE UNIQUE INDEX IF NOT EXISTS admin_adjustment_unique_refund_idx ON admin_adjustments(user_id, match_id) WHERE kind='rating' AND match_id IS NOT NULL AND reversal_of IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS admin_open_recovery_case_idx ON admin_recovery_cases(user_id) WHERE status='ownership_verification_required';

-- Explicit overrides live outside the seeded catalogue/snapshot; on boot
-- validated overrides are applied only after legacy seed/flag reconciliation.
CREATE TABLE IF NOT EXISTS admin_ai_overrides (
  ai_id UUID PRIMARY KEY REFERENCES ai_identities(id) ON DELETE CASCADE,
  payload JSONB NOT NULL,
  modified_by UUID NOT NULL REFERENCES users(id),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS admin_kingdom_overrides (
  bot_id TEXT PRIMARY KEY REFERENCES bots(id) ON DELETE CASCADE,
  payload JSONB NOT NULL,
  modified_by UUID NOT NULL REFERENCES users(id),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Expanded report categories/statuses; retain all legacy values.
ALTER TABLE reports DROP CONSTRAINT IF EXISTS reports_category_check;
ALTER TABLE reports ADD CONSTRAINT reports_category_check CHECK(category IN (
'engine_assistance','collusion','sandbagging','abuse','harassment','spam','inappropriate_username','inappropriate_avatar','rating_farming','technical_match_problem','other'));
ALTER TABLE reports DROP CONSTRAINT IF EXISTS reports_status_check;
ALTER TABLE reports ADD CONSTRAINT reports_status_check CHECK(status IN (
'open','reviewed','dismissed','escalated','under_review','action_required','resolved','rejected','appealed'));
