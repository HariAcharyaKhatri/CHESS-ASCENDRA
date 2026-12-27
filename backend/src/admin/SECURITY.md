# Owner console provisioning (local test/production operator)

The administration API denies access by default. No owner is automatically assigned
from a username, email, legacy role, a frontend flag, or a guest account. Existing
player login remains unchanged. Admin Mode requires its own server-issued, opaque
session and real additional verification.

## Required protected backend settings

Configure the following **only in the protected backend environment** (Render
environment variables in a production deployment; never Git, GitHub Pages,
Android APK, browser code, chat, or screenshots).

- `ADMIN_OWNER_USER_ID`: the immutable account UUID of the verified non-guest
  owner. Obtain it from that user's authenticated account summary, not a
  public profile guess. Verify the account belongs to the intended operator.
- `ADMIN_TOTP_SECRET_BASE32`: an authenticator-compatible, cryptographically
  random 160-bit or stronger Base32 TOTP secret. Add the same secret locally to
  the owner's authenticator as a **time-based** entry (6 digits, SHA-1, 30s).
  Securely generate and enroll it outside the application; no server endpoint
  exposes the secret or a QR code.
- Optional `ADMIN_RECOVERY_CODE_HASHES`: comma-separated SHA-256 lowercase hex
  hashes of individually generated high-entropy recovery codes (for example,
  24 random bytes encoded as base64url per code). Save the original codes in
  the owner's password manager. The original codes must not be persisted in
  the backend or disclosed in logs. Each configured code can be consumed once.

Do not use the deterministic RFC test vector from the automated tests on a real
account. No credentials have been generated or configured for production by this
implementation.

The owner must be an active non-guest user. The existing normal login JWT
plus real TOTP/recovery proof opens Admin Mode. The privileged token is opaque
and must be retained only in browser memory; its digest, normal-login digest,
and token version are stored server-side. A distinct recent verification is
required before sensitive actions (use the next authenticator code, because
replaying a previously used code is denied). Privileged sessions have a 15-minute
server inactivity timeout, an 8-hour absolute cap, and a 5-minute step-up window.
Revocation of the player JWT also invalidates its privileged session.

Suspicious failed-verification attempts and new-device sessions generate
in-app security notifications. The device history deliberately omits raw IP,
user agent, privileged token and MFA data. New-device notification is advisory,
not an approved-device allowlist. An optional physical device enrollment/passkey
flow is not included.

The local PostgreSQL migration adds administration restrictions, warnings,
hashed privileged sessions, MFA replay/rate-limit records, durable session
revocation floors and append-only audit history. It is additive/idempotent.
The application must load restrictions and revocation floors before opening
HTTP or Socket.IO traffic; it must not silently fall back to unprotected
in-memory administration on production DB errors. Unsetting admin MFA config
disables new console access but does **not** disable existing restrictions.

## Local integration tests

The standard backend suite runs admin security unit tests. To run the four
optional PostgreSQL integration tests, start a dedicated throwaway local
PostgreSQL instance (or PGlite PG-wire test server) and set
`PHASE12_ADMIN_TEST_DATABASE_URL` to its localhost connection string. The tests
reject non-local hosts, create a random isolated schema, and drop only that
test schema after completion. They validate migration reruns, owner/nonowner/
guest access, MFA/step-up/replay, idle expiry, independent temporary and
permanent bans, durable token invalidation, and append-only audit enforcement.

Never point the fixtures at production.
