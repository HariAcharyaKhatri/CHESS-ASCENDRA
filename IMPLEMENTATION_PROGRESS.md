# Chess Ascendra Phase 12 implementation
Baseline: `3a6c356694ff05f52064bf15f89a494f7ddde9553f41a27034100ff8b0233e2d` (v1.0.91).
Status: implemented local review candidate; integration checks passed. Approval and protected production configuration pending. No production migrations, remote writes, push, deployment, live matches, or real-user destructive tests.
## Scope and decisions
- User's latest clarification overrides Phase 11 single overall model: separate Bullet, Blitz, Rapid, Classical competitive pools, with online humans and server-authoritative AI sharing a category. Offline/campaign games remain unrated; ranked friend/private rooms require explicit consent.
- User's latest message: mobile Victory result visual only (plus essential server-rating compatibility); other UI work website, and admin console desktop website only. Keep existing Android gameplay and voice settings rather than silently replace them.
- Mobile reference: 691x1536 victory, forest/castle-crown header, dark emerald card, dynamic score/identity/rewards, actual unlocked Fang or correct Kingdom artwork. No hardcoded reference stats or identity.
- Admin reference: attached 1350x846 player management mock and interactive HTML; real data through secure APIs, not demo records in production.
- New owner privileges require immutable UUID and verified server-side TOTP, normal auth and scoped privileged session. No secret or credential exposed. Production admin remains disabled until owner verifies configuration.
## Milestones (local)
| Milestone | Scope | Status |
| --- | --- | --- |
| 1 | Current repository and scope, documentation | complete |
| 2 | Category rating, migration, web premoves/settings and gameplay | local implementation complete; see limitations |
| 3 | Owner authentication, admin permission and sessions | local implementation complete; see limitations |
| 4 | Dashboard, players, independent restrictions, manual grants, recovery | local implementation complete; see limitations |
| 5 | Rating management, reports, tickets, bot and Kingdom controls | local implementation complete; see limitations |
| 6 | Remote config, announcements, system health, audit | local implementation complete; see limitations |
| 7 | Integration, isolated migration validation, tests and screenshots | local verification complete |
| Mobile | Dynamic Victory result and Fang art, compatibility | local implementation complete; see limitations |
## Verification policy
Record actual test counts, failed/blocked tests, setup requirements, feature gaps and screenshots. Unknown or unavailable metrics remain unavailable, not fabricated. User approval needed for any production release or migration.

## Implementation coverage
| Requirement | Current implementation / scope |
| --- | --- |
| 12.1 Ratings | Four independent Glicko category pools; legacy overall read alias retained for older clients only. Server-derived base + 40 increments; category-specific stats, history, peak, leaderboards and matchmaking. Ranked direct challenges and private rooms require explicit consent from both sides; ordinary casual games and offline/campaign remain unrated. |
| Rating migration | Additive 014, archive old pools/overall ledger, replay verified attributable Phase 11 results from preserved category seeds; deterministic documented fallback when history is insufficient. Guarded pre-traffic rollback tested; no destructive rollback after new rated traffic. |
| 12.2 Premoves | Website confirmed-position tap/drag queue, single or up to five, invalid-dependent cancellation, promotion/castling legality, right-click/Escape/clear, disconnect/resync/termination clearing, server optional expected-ply validation. Website campaign protocol returns both moves atomically: premove disabled in that mode rather than show a false queue. |
| 12.3 Settings | Website three-dot menu uses only sound, premove, voice, auto queen, vibration when supported. Voice disabled initially, explicit action, at least ten minutes. Confirm resign and actual game actions remain separate; overlay doesn't shift board. Android advanced gameplay settings intentionally not redesigned following latest scope. |
| 12.4 Voice | Website browser recognition, legal move resolution, explicit mic activation, stop on lifecycle transitions/remote disable; browser unsupported state and tests. Existing Android native voice behavior preserved; physical microphone recognition not tested. |
| 12.5–6 Console and security | Lazy desktop website console with server-side immutable UUID owner eligibility, additional authenticator/recovery proof, hashed privileged sessions, 15-minute inactivity expiry, step-up, rate limiting, replay protection, session/device history, append-only audit. Normal/guest/mobile UI hidden; viewport is not security. No admin in Android. Protected deployment configuration required. Optional passkeys and device allowlist not implemented. |
| 12.7 Overview | Real aggregate stats, filters, growth/match graphs, verified health/storage and current process API latency/socket metrics where available. Historical active user/device data unavailable if not collected; show unavailable, not fabricated. |
| 12.8–9 Players and moderation | Search, player detail, independent durable restrictions, expiry/revocation, evidence and reason, warning, account session invalidation, REST/socket enforcement and leaderboard filtering; verified owner cannot affect their own active competitive opponent. Existing app has no direct game chat transport; stored chat restriction is ready for future chat handlers. |
| 12.10 Manual grants | Durable separately tracked Kingdom/army/relic grants, selected/bulk grant and revocation without removing earned items, actual army/piece ownership overlay, balance adjustments and audit. Manual relics displayed as admin-granted, never earned. Independent general badge/relic equipment/board-theme/cosmetic catalogue beyond existing actual assets is not invented; unsupported items unavailable. |
| 12.11 Recovery | Admin initiated reset request to verified address, actual provider acknowledgement when configured, single-use token/session revocation. Email recovery requires case + active account/current password proof + new-mailbox verification; commit durable, previous address notification status recorded, sessions and previous reset codes revoked. If both old login and credentials are lost, case remains pending ownership proof; no arbitrary ownership transfer. |
| 12.12 Ratings admin | Audited per-category adjustment, refund/reversal records and idempotency; no hidden overwrite. Owner cannot manipulate own current opponent. |
| 12.13 Active game administration | Actual active/completed game list, board/clocks/player data, PGN export, technical abort with no rating changes allowed only through protected action, no live engine assistance, owner-involved match protected. |
| 12.14 Bots and Kingdoms | Persist validated online AI overrides; Kingdom enable/availability and supported progression gates, wins, prices and veteran requirements. Art-linked Kingdom order and calibrated strength changes that require asset/content migration are not editable. Preserve earned items. |
| 12.15 Reports | Report/fair play views, status workflow, protected adjudication, appeal handling and moderation actions; no auto permanent ban based on accuracy alone. |
| 12.16 Support | Website Help & Support tickets, private replies/internal notes, priority/status, restricted-account appeal with verified user credentials, no secrets in support records. Android new support UI excluded by latest website-only scope. |
| 12.17 Config | Maintenance/new registration, online matchmaking/AI wait, friend/rooms, reviews and Voice Chess, optional update notice, historical versions/rollback. New ranked-human matches snapshot bounded category XP/AP overrides, never affect in-flight/AI/offline/campaign. Minimum web version/mandatory-update metadata recorded; hard client update lock not claimed implemented. |
| 12.18 Announcements | Validated audience, publish/edit/withdraw, scheduling and expiration, safe internal links; actual web announcement UI on non-game pages. Server Android audience endpoint available; Android display not changed per latest scope. |
| 12.19 System | Genuine available process memory/CPU/uptime, worker/search, current websocket count/rolling API latency and database storage, match/review counts. Safe maintenance preview and supported operations only; no arbitrary SQL, no unrestricted production deletion. |
| 12.20 Audit | Persisted append-only admin audit including before/after, target, reason, reference, timestamps, failure and reversal records; redaction of common credentials. |
| 12.21 Database | Additive migrations 014–018, normalized category settlements and admin data, bounded/paged queries, transactional sensitive records and conflict/lease protections. Existing application persistence retained with incremental normalized changes; no wholesale architecture rewrite. |
| Mobile Victory | Real Flutter widget 691×1536; scenic crown, fixed real score, XP/AP, actual unlocked King portrait. Latest user correction: existing official Fang only, no custom Fang asset; dynamic canonical portrait for EVERY kingdom. Verified Fang/Gobbo/Aetherion. |


## Verified results (local candidate, 27 December 2026)
- Backend TypeScript lint and production build passed; **138/138 tests**, 32 files. The complete suite used a disposable PGlite PostgreSQL wire-protocol test database for optional admin/email integration tests; no production DB or other real accounts were used.
- Website TypeScript lint, **91/91 tests**, 24 files, production Vite build passed. Admin is a separate lazy-loaded production bundle.
- Flutter analyze zero issues, **239/239 tests** with actual optional Stockfish fixture enabled. Corrected final Victory snapshot exactly 691×1536; 20 targeted result tests include several canonical portraits. No physical phone test or new signed APK yet.
- Database migrations 001–018 all executed twice in an isolated PostgreSQL-compatible engine with pgcrypto. Rating migration, guarded rollback, restart and idempotent ledger, normalized reward snapshot, independent timed restrictions and durable grants/settings were also tested through PostgresPersistence/PG-wire.
- Genuine browser flow on the production-built admin frontend against disposable Express + PostgreSQL-compatible backend: owner TOTP, separate step-up, permanent chat restriction and refreshed state, canonical Kingdom grant/revoke, all major screens, normal/guest/mobile owner denied, UI lock. No admin request failures or page errors in final run. Fixture accounts are synthetic.
- Actual browser through real local API: player support creates ticket and reply, normal user has no owner UI; verified email case uses current-password proof and a test mailer (synthetic only), new-mailbox token verification, previous session logout, new-email login. The mock provider does not send real email.
- Chromium disposable gameplay fixture: actual tap/drag moves, multiple queued premoves, dependent moves revalidated on each confirmation, no duplicate, expected-ply server guard, stable desktop+mobile-browser menu and layout. Profile/rank preview uses synthetic fixture ratings.
- Total automated suite tests: **468 passed**, zero failed. Additionally, focused browser and database fixture checks passed. No production push/CI run, no production migration, no physical handset, no live match or real delivery. Scope is not a certification of every device or production traffic scale.

## Production prerequisites (do not perform without owner approval)
1. Review the implemented previews and this document. Apply the binary-capable patch on exact baseline; do not combine blindly with concurrent unpushed edits.
2. Back up Neon database and schedule a controlled migration/deploy window. Validate deployment on a separate staging DB first. Migration 014 pre-traffic rollback is guarded; do not downgrade after new rated traffic. Keep all rating archives.
3. Configure protected server environment `ADMIN_OWNER_USER_ID` (the verified existing account's immutable UUID) and `ADMIN_TOTP_SECRET_BASE32` (strong privately provisioned authenticator secret); optional high-entropy hashed recovery codes as documented in backend/src/admin/SECURITY.md. Do not commit or send secrets. Without these the admin API stays unavailable. Desktop nav is only for verified owner; normal bearer is not sufficient for administration.
4. Configure `RESEND_API_KEY` and verified `PASSWORD_RESET_FROM` sender for actual password reset and email verification. No delivery is promised until provider acceptance and real recipient-side test. Old-address notice failure is explicitly recorded.
5. Backend deployment, live health, CI + signed Android packaging and user approval of APK update remain pending.
