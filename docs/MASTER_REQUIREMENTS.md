# CHESS ASCENDRA — Master Requirements Tracker

| ID | Area | Requirement | Priority | Status |
|---|---|---|---|---|
| P0-1 | Online Stability | Fix native Vosk `SIGABRT` (`Recognizer::SetGrm`) + Socket.IO listener leaks & state guards | P0 | DEPLOYED (v1.0.42) |
| P0-2 | Player Panels | Show real opponent & player username, avatar, flag, rating, clock, connection & AI badge | P0 | DEPLOYED (v1.0.42) |
| P0-3 | Match Termination | Resignation confirm, idempotent server end, 1.8s REST fallback, single reward credit | P0 | DEPLOYED (v1.0.42) |
| P0-4 | Post-Game Modal | Integrate `PostGameResultModal` into Online & Local/Campaign gameplay | P0 | DEPLOYED (v1.0.42) |
| P1-1 | Private Rooms | Single-screen `PrivateRoomScreen` updating code in-place without stacking routes | P1 | DEPLOYED (v1.0.42) |
| P1-2 | Username Validation | Shared frontend/backend rules (`3–24`, `A-Za-z0-9_`, no spaces, reserved, live availability) | P1 | DEPLOYED (v1.0.42) |
| P1-3 | Account Security | Authoritative `users.password_hash` + `token_version` sync, change/forgot/reset endpoints | P1 | DEPLOYED (v1.0.42) |
| P1-4 | Profile Integrations | 110 ISO country picker synced to DB, `AiProfileScreen`, `HumanProfileScreen` | P1 | DEPLOYED (v1.0.42) |
| P1-5 | Smart Matchmaking | Human-first (`5/10/15/30s`), `humanOnly`, playable AI fallback | P1 | DEPLOYED (v1.0.42) |
| P1-6 | Automatic & Full Review | Durable `analysis_jobs`, claim/fail/submit endpoints, PostgreSQL mirrors, Flutter cache sync | P1 | DEPLOYED (v1.0.42) |
| P3-1 | Manual Mic Control | Ephemeral per-game `_sessionConsentActive`, mic/recognition/TTS strictly OFF at start | P0 | IMPLEMENTED |
| P3-2 | Time-Control Gate | Voice Chess strictly `isUntimed || initialBaseTimeSeconds > 600` (hide mic on `<= 10m`) | P0 | IMPLEMENTED |
| P3-3 | Stop Auto-Speaking | Default ALL TTS announcements OFF (`voiceSpeechDefaultsVersion: 3`), block TTS without consent | P0 | IMPLEMENTED |
| P3-4 | Default Hands-Free | Explicit mic tap activates Hands-Free + auto-rearm; second tap/background revokes session | P0 | IMPLEMENTED |
| P3-5 | Unified Voice Parsing | Simultaneous NL/SAN/spaced/coordinate parsing, all castling/EP/promo aliases, `"pawn"` → all 8 | P0 | IMPLEMENTED |
| P3-6 | No Silent Piece Swap | Explicit illegal piece move (`"Knight H4"`) rejects immediately, never falls back to `"h4"` | P0 | IMPLEMENTED |
| P3-7 | No Bogus `G2/D2` Merge | Stop merging unrelated destination squares across noisy STT alternatives | P0 | IMPLEMENTED |
| P3-8 | Graphite & Sage UI | New centralized palette (`#1C2024`, `#282E34`, `#779E8C`, `#426C59`, `#DCE3D5`, `#789587`, `#C8AB72`) | P1 | IMPLEMENTED |
| P3-9 | Compact Voice Strip | Replace oversized `112dp` panel / `72dp` circle with sleek compact status strip (0px when OFF) | P1 | IMPLEMENTED |
| P3-10 | Ad-Free Policy | `advertisementsEnabled = false`, `reviewAccessMode = FREE`, zero ad SDKs/permissions | P1 | DEPLOYED |
| P3-11 | Native Vosk Safety | Preserve `4ab57c1` removal of runtime `setGrammar()`; serialize `SpeechService` stop before recreate | P0 | DEPLOYED (v1.0.42) |
