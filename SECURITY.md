# Chess Ascendra — Security Architecture

## Trust Boundary

The Android client is considered **untrusted**. All authoritative state transitions occur strictly on the backend:

- Move legality (independent `chess.js` validation on every online move)
- Game clocks & timeout adjudication (server monotonic clock + increment math)
- Match IDs (server-generated UUIDv4)
- Reward computation (integer-only XP/AP ledger, `idempotency_key` unique constraint)
- Army ownership & AP purchases (PostgreSQL row-level locking transaction `FOR UPDATE`)
- Progression gate verification & Veteran counters (`verified_ranked_games`, `verified_ranked_wins`)
- Fair Play reward holds, sanctions, and leaderboard visibility

## Transport, Auth & Secrets

- HTTPS/WSS required in staging/production (`NODE_ENV=production`).
- Passwords hashed with Node `crypto.scrypt` + per-user random salt (timing-safe verification); Firebase Auth JWT verification adapter supported when credentials are provided.
- Access tokens signed with HMAC-SHA256 JWT (`JWT_SECRET` read strictly from environment variables; startup rejects default dev secrets in production).
- Mobile client stores tokens inside `flutter_secure_storage` (Android Keystore-backed EncryptedSharedPreferences / KeyStore).
- **Zero secrets committed to Git** (enforced in `.gitignore`).

## Abuse Prevention

- Rate limiting middleware on authentication, matchmaking, reward claims, friend requests, and reporting endpoints.
- Strict request payload schema validation (`zod`) with unknown-field stripping.
- Replay protection via server-issued match IDs, move sequence numbers, and unique claim idempotency keys.
- SQL parameterized queries exclusively (zero string concatenation).
- Security headers (`helmet`), CORS restriction in production, bounded JSON body sizes.
- Active ranked online games and reward-eligible conquest games strictly block hint/undo/eval endpoints and local engine analysis helpers.
