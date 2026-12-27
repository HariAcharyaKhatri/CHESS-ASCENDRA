-- Verified account email changes. No reset/verification plaintext is retained.
-- Existing cases without ownership proof remain pending; no automatic transfer.
ALTER TABLE admin_recovery_cases DROP CONSTRAINT IF EXISTS admin_recovery_cases_status_check;
ALTER TABLE admin_recovery_cases ADD CONSTRAINT admin_recovery_cases_status_check
  CHECK(status IN ('ownership_verification_required','email_verification_pending','completed','cancelled'));
DROP INDEX IF EXISTS admin_open_recovery_case_idx;
CREATE UNIQUE INDEX IF NOT EXISTS admin_open_recovery_case_idx ON admin_recovery_cases(user_id)
  WHERE status IN ('ownership_verification_required','email_verification_pending');

CREATE TABLE IF NOT EXISTS admin_email_verifications (
  case_id UUID PRIMARY KEY REFERENCES admin_recovery_cases(id),
  user_id UUID NOT NULL,
  old_email TEXT NOT NULL,
  new_email TEXT NOT NULL,
  ownership_token_version INTEGER NOT NULL CHECK(ownership_token_version>0),
  ownership_verified_at TIMESTAMPTZ NOT NULL,
  token_hash TEXT UNIQUE CHECK(token_hash IS NULL OR length(token_hash)=64),
  expires_at TIMESTAMPTZ NOT NULL,
  provider_status TEXT NOT NULL CHECK(provider_status IN ('pending','provider_accepted','failed')),
  previous_notice_status TEXT NOT NULL DEFAULT 'not_attempted'
    CHECK(previous_notice_status IN ('not_attempted','provider_accepted','failed','not_configured')),
  attempts INTEGER NOT NULL DEFAULT 0 CHECK(attempts>=0),
  used_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  CHECK(expires_at>ownership_verified_at),
  CHECK(old_email<>new_email)
);
CREATE INDEX IF NOT EXISTS admin_email_verifications_user_idx ON admin_email_verifications(user_id,ownership_verified_at DESC);

-- Append-only identity transition ledger prevents a stale full-store snapshot
-- or an interrupted post-commit flush from reverting an already verified email.
CREATE TABLE IF NOT EXISTS admin_verified_email_commits (
  sequence BIGSERIAL PRIMARY KEY,
  case_id UUID NOT NULL UNIQUE REFERENCES admin_recovery_cases(id),
  user_id UUID NOT NULL,
  old_email TEXT NOT NULL,
  new_email TEXT NOT NULL,
  token_version INTEGER NOT NULL CHECK(token_version>0),
  committed_at TIMESTAMPTZ NOT NULL,
  CHECK(old_email<>new_email)
);
CREATE INDEX IF NOT EXISTS admin_verified_email_user_idx ON admin_verified_email_commits(user_id,sequence DESC);
DROP TRIGGER IF EXISTS admin_verified_email_commits_no_update ON admin_verified_email_commits;
CREATE TRIGGER admin_verified_email_commits_no_update BEFORE UPDATE OR DELETE ON admin_verified_email_commits
  FOR EACH ROW EXECUTE FUNCTION reject_admin_console_audit_edit();
DROP TRIGGER IF EXISTS admin_verified_email_commits_no_truncate ON admin_verified_email_commits;
CREATE TRIGGER admin_verified_email_commits_no_truncate BEFORE TRUNCATE ON admin_verified_email_commits
  FOR EACH STATEMENT EXECUTE FUNCTION reject_admin_console_audit_edit();

CREATE OR REPLACE FUNCTION protect_verified_admin_email() RETURNS TRIGGER AS $$
DECLARE committed_email TEXT; committed_version INTEGER;
BEGIN
  -- Preserve existing intentional account anonymization.
  IF NEW.status='deleted' THEN RETURN NEW; END IF;
  SELECT new_email,token_version INTO committed_email,committed_version
    FROM admin_verified_email_commits WHERE user_id=NEW.id ORDER BY sequence DESC LIMIT 1;
  IF FOUND THEN
    NEW.email := committed_email;
    NEW.email_verified := true;
    NEW.token_version := GREATEST(COALESCE(NEW.token_version,1),committed_version);
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS protect_verified_admin_email ON users;
CREATE TRIGGER protect_verified_admin_email BEFORE INSERT OR UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION protect_verified_admin_email();

-- A password recovery token issued to the previous address must never become
-- usable again, including after a stale persistence snapshot is replayed.
CREATE OR REPLACE FUNCTION invalidate_old_email_reset_token() RETURNS TRIGGER AS $$
DECLARE changed_at TIMESTAMPTZ;
BEGIN
  SELECT committed_at INTO changed_at FROM admin_verified_email_commits
    WHERE user_id=NEW.user_id ORDER BY sequence DESC LIMIT 1;
  IF FOUND AND NEW.created_at<=changed_at THEN
    NEW.used_at := COALESCE(NEW.used_at,changed_at);
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;
DROP TRIGGER IF EXISTS invalidate_old_email_reset_token ON password_reset_tokens;
CREATE TRIGGER invalidate_old_email_reset_token BEFORE INSERT OR UPDATE ON password_reset_tokens
  FOR EACH ROW EXECUTE FUNCTION invalidate_old_email_reset_token();
