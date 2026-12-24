# CHESS ASCENDRA — Master Requirements Tracker (Phase 4)

| ID | Area | Requirement | Priority | Status |
|---|---|---|---|---|
| P0-1 | Voice Clarification Lock | Full-vocabulary escape during clarification (`Knight F3`, `Nf3`, `Pawn E4`, `e2 e4`, `Rook C1`, `Kingside castle`), bare square/file/rank resolution before SAN | P0 | DEPLOYED (v1.0.47) |
| P0-2 | Voice State Machine | Explicit `VoiceFlowState` (`off`, `initializing`, `listening`, `processing`, `awaitingClarification`, `waitingForOpponent`, `error`), 15s clarification timeout, `Cancel Selection`, priority biasing hints | P0 | DEPLOYED (v1.0.47) |
| P0-3 | Voice Consent & Gate | Manual mic activation OFF by default, Hands-Free on tap, `isUntimed || initialBaseTimeSeconds > 600` gate, zero auto-TTS when OFF | P0 | DEPLOYED (v1.0.45 / v1.0.47) |
| P0-4 | Native Vosk Safety | Preserve `4ab57c1` removal of runtime `Recognizer.setGrammar()` | P0 | DEPLOYED (v1.0.42–v1.0.47) |
| P0-5 | 5-Bot Pilot & 220 AI DB | Verified live Neon `ai_identities` (220 active, 5 exact pilot handles, stored time-control ratings, DB consistency sync in `flush()`) | P0 | DEPLOYED (Render + Neon) |
| P1-1 | Playable Website | React 18 + TS + Vite platform at `https://hariacharyakhatri.github.io/CHESS-ASCENDRA/` (Graphite & Sage, HashRouter, mobile drawer, APK download preserved) | P1 | DEPLOYED (GitHub Pages) |
| P1-2 | Shared Auth & Multiplayer | Shared Render backend JWT auth, Socket.IO online play, reconnect/refresh recovery, human-first thresholds (`5/10/15/30s`), private rooms, friends/challenges/alerts | P1 | DEPLOYED (Pages + Render) |
| P1-3 | Shared Leaderboards | `Humans` (default), `AI`, `All Players`, `5-Bot Pilot` toggle, Bullet/Blitz/Rapid/Classical, country/search/pagination, equal competition ranks for ties | P1 | DEPLOYED (Render + Web) |
| P1-4 | Legal Docs (Draft) | 7 shared versioned documents (`config/legal_documents.v1.json` + migration `004_legal_and_leaderboards.sql`), hash validation, idempotency, draft non-blocking | P1 | DEPLOYED (Render + Neon + Web + v1.0.47) |
| P1-5 | Account Deletion | Self-service `DELETE /api/v1/account` + `POST /api/v1/account/delete` on Android & Web (password + `DELETE`, erases PII, invalidates JWT, anonymizes PGNs) | P1 | TESTED (Live disposable account) |
| P2-1 | Web-Only Chess Review | Reused MIT `Chess-Review` modules (`accuracyCore.mjs`, `wdlUtils.ts`, `cburnett` SVGs, ECO `openingsData.json`) + single-thread Stockfish 18 Lite WASM Web Worker (7.29 MB, zero COOP/COEP) | P2 | DEPLOYED (GitHub Pages) |
| P2-2 | External Imports | Chess.com / Lichess public username imports strictly isolated from Ascendra ratings/leaderboards | P2 | IMPLEMENTED (Web) |
| P2-3 | Android Legal UI | `LegalDocumentsScreen` + Settings section + unchecked Registration checkbox (offline JSON + server refresh) | P2 | DEPLOYED (v1.0.47) |
| P3-1 | Independent CI/CD | Separate path-filtered jobs for Backend, Website, Android Signed Release, Atomic Release, and GitHub Pages deploy | P3 | DEPLOYED & VERIFIED |
| P3-2 | Ad-Free Policy | `advertisementsEnabled = false`, `reviewAccessMode = FREE`, zero ad SDKs/tracking | P3 | DEPLOYED |
| BLK-1 | Final Legal Publish | Operator name, support email, privacy contact, governing jurisdiction, effective date, retention days | P1 | BLOCKED (Owner confirmation) |
| BLK-2 | Multi-Thread WASM / Maia / SMTP | COOP/COEP hosting (not on GitHub Pages Free), optional Maia bundle, free transactional email provider | P3 | BLOCKED (Free-tier limits) |
