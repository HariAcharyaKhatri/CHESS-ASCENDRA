-- Phase 12 owner-only console. Separate append-only administration tables avoid
-- overwriting these records through runtime_state_sync snapshots.
CREATE TABLE IF NOT EXISTS admin_privileged_sessions (
  id UUID PRIMARY KEY,
  owner_user_id UUID NOT NULL,
  secret_hash TEXT NOT NULL UNIQUE CHECK (length(secret_hash) = 64),
  login_hash TEXT NOT NULL CHECK (length(login_hash) = 64),
  token_version INTEGER NOT NULL CHECK (token_version > 0),
  device_label TEXT NOT NULL,
  device_fingerprint TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  last_active_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  expires_at TIMESTAMPTZ NOT NULL,
  step_up_until TIMESTAMPTZ NOT NULL,
  revoked_at TIMESTAMPTZ,
  CHECK (expires_at > created_at)
);
CREATE INDEX IF NOT EXISTS admin_privileged_sessions_owner_idx
  ON admin_privileged_sessions(owner_user_id, created_at DESC);

-- Durable attempt windows and replay protection. Never persist raw MFA codes.
CREATE TABLE IF NOT EXISTS admin_mfa_attempt_windows (
  owner_user_id UUID PRIMARY KEY,
  window_started_at TIMESTAMPTZ NOT NULL,
  attempts INTEGER NOT NULL CHECK (attempts >= 0)
);
CREATE TABLE IF NOT EXISTS admin_mfa_used_steps (
  owner_user_id UUID NOT NULL,
  timestep BIGINT NOT NULL,
  used_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY(owner_user_id,timestep)
);
CREATE TABLE IF NOT EXISTS admin_recovery_used_codes (
  owner_user_id UUID NOT NULL,
  code_hash TEXT NOT NULL CHECK (length(code_hash) = 64),
  used_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY(owner_user_id,code_hash)
);

CREATE TABLE IF NOT EXISTS admin_restrictions (
  id UUID PRIMARY KEY,
  target_user_id UUID NOT NULL,
  issued_by UUID NOT NULL,
  restriction_type TEXT NOT NULL CHECK (restriction_type IN
    ('account','chat','ranked','friend','social','profile','username','avatar','leaderboard')),
  reason_category TEXT NOT NULL,
  reason TEXT NOT NULL CHECK (length(reason) BETWEEN 1 AND 1000),
  player_message TEXT,
  evidence_ref TEXT,
  created_at TIMESTAMPTZ NOT NULL,
  expires_at TIMESTAMPTZ,
  revoked_at TIMESTAMPTZ,
  revoked_by UUID,
  revocation_reason TEXT,
  CHECK (expires_at IS NULL OR expires_at > created_at),
  CHECK ((revoked_at IS NULL AND revoked_by IS NULL AND revocation_reason IS NULL)
    OR (revoked_at IS NOT NULL AND revoked_by IS NOT NULL AND revocation_reason IS NOT NULL))
);
CREATE INDEX IF NOT EXISTS admin_restrictions_history_idx
  ON admin_restrictions(target_user_id,created_at DESC);
CREATE INDEX IF NOT EXISTS admin_restrictions_active_idx
  ON admin_restrictions(target_user_id,restriction_type,expires_at) WHERE revoked_at IS NULL;

CREATE TABLE IF NOT EXISTS admin_warnings (
  id UUID PRIMARY KEY,
  target_user_id UUID NOT NULL,
  issued_by UUID NOT NULL,
  reason TEXT NOT NULL CHECK (length(reason) BETWEEN 1 AND 1000),
  player_message TEXT,
  evidence_ref TEXT,
  created_at TIMESTAMPTZ NOT NULL
);
CREATE INDEX IF NOT EXISTS admin_warnings_target_idx ON admin_warnings(target_user_id,created_at DESC);

-- A ban immediately revokes old player JWT token versions, including across a
-- process crash. Merge this monotonic floor into the authoritative store at boot.
CREATE TABLE IF NOT EXISTS admin_account_session_floor (
  target_user_id UUID PRIMARY KEY,
  min_token_version INTEGER NOT NULL CHECK (min_token_version > 0)
);

CREATE TABLE IF NOT EXISTS admin_console_audit (
  id UUID PRIMARY KEY,
  actor_id UUID NOT NULL,
  target_user_id UUID,
  action TEXT NOT NULL,
  reason TEXT NOT NULL,
  before_json JSONB,
  after_json JSONB,
  reference TEXT,
  success BOOLEAN NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS admin_console_audit_time_idx ON admin_console_audit(created_at DESC);
CREATE INDEX IF NOT EXISTS admin_console_audit_target_idx ON admin_console_audit(target_user_id,created_at DESC);
-- Audit records are append-only; reversals append a new audited transaction.
CREATE OR REPLACE FUNCTION reject_admin_console_audit_edit() RETURNS TRIGGER AS $$
BEGIN
  RAISE EXCEPTION 'Admin audit history is append-only';
END;
$$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS admin_console_audit_no_update ON admin_console_audit;
CREATE TRIGGER admin_console_audit_no_update
  BEFORE UPDATE OR DELETE ON admin_console_audit
  FOR EACH ROW EXECUTE FUNCTION reject_admin_console_audit_edit();
DROP TRIGGER IF EXISTS admin_console_audit_no_truncate ON admin_console_audit;
CREATE TRIGGER admin_console_audit_no_truncate
  BEFORE TRUNCATE ON admin_console_audit
  FOR EACH STATEMENT EXECUTE FUNCTION reject_admin_console_audit_edit();
