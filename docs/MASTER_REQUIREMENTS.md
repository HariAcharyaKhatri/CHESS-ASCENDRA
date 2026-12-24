# CHESS ASCENDRA — Master Requirements Tracker

| ID | Area | Requirement | Priority | Status |
|---|---|---|---|---|
| P0-1 | Online Stability | Fix ~4-move online crash, listener leaks, duplicate/invalid events, recoverable error handling | P0 | TESTED |
| P0-2 | Player Panels | Show real opponent & player username, avatar, country flag, rating, clock, connection & AI badge | P0 | TESTED |
| P0-3 | Match Termination | Fix resignation/timeout/draw ending clocks, disabling moves, REST fallback & single reward persistence | P0 | TESTED |
| P0-4 | Post-Game Modal | Integrate `PostGameResultModal` into both Online & Local/Campaign gameplay (dismissible & reopenable) | P0 | IMPLEMENTED |
| P1-1 | Private Rooms | Single-screen `PrivateRoomScreen` updating code in-place without stacking duplicate routes | P1 | IMPLEMENTED |
| P1-2 | Username Validation | Identical frontend/backend rules (`3–24`, `A-Za-z0-9_`, no spaces, reserved list, live availability) | P1 | TESTED |
| P1-3 | Account Security | Authoritative `users.password_hash` sync, `token_version` session invalidation, change/forgot/reset endpoints | P1 | TESTED |
| P1-4 | Profile Integrations | 108+ ISO country picker synced to DB, `AiProfileScreen`, `HumanProfileScreen` | P1 | IMPLEMENTED |
| P1-5 | Smart Matchmaking | Human-first queues (`5/10/15/30s`), `humanOnly`, playable AI fallback transition | P1 | TESTED |
| P1-6 | Automatic & Full Review | Durable `analysis_jobs`, claim/fail/submit endpoints, PostgreSQL table mirrors, Flutter cache sync | P1 | TESTED |
| P1-7 | Ad-Free Policy | `advertisementsEnabled = false`, `reviewAccessMode = FREE`, zero ad SDKs/permissions | P1 | DEPLOYED |
| P2-1 | Global Error Recovery | `FlutterError.onError`, `PlatformDispatcher.onError`, friendly `ErrorWidget.builder` | P2 | IMPLEMENTED |
| P2-2 | Distribution Pipeline | Permanent signing key, monotonic `versionCode`, atomic release, GitHub Pages, SHA-256 updater | P2 | DEPLOYED |
