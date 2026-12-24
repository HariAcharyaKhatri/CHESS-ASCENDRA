-- Chess Ascendra — Migration 005: Allow 'deleted' in users.status CHECK constraint.
-- Fixes P0 bug where deleteAndAnonymizeAccount() set user.status = 'deleted',
-- causing PostgreSQL flush transactions to roll back on users_status_check.
-- Strictly additive & idempotent.

ALTER TABLE users DROP CONSTRAINT IF EXISTS users_status_check;
ALTER TABLE users ADD CONSTRAINT users_status_check
  CHECK (status IN ('active', 'restricted', 'suspended', 'banned', 'deleted'));
