# CHESS ASCENDRA — Session Handoff (Post Phase 12)

## Live Production State
- **Android Release:** **`v1.0.73`** (`universal=140,834,200` B / `versionCode=2073`, `arm64=64,647,972` B / `versionCode=4073`, `aab=116,498,709` B) — CI **`51783741835`** (`98bc823`), GREEN, `flutter analyze` `0` issues, **`156/156`** Flutter tests passed. Downloaded, SHA-256 verified (`f5d6fadf009c087f75a15896f633cf7a18426828e16546e676f3ace59ff33698`), and installed in-place (`adb install -r`) on POCO X6 5G (`26d538bd`, `lastUpdateTime=2026-12-25 17:57:47`). `phone_phase12_home.png` visually confirms the blue-dark redesigned Home dashboard with preserved user save & real photo avatar.
- **Backend:** `https://chess-ascendra.onrender.com` — LIVE on `d6809ba` (`47/47` tests passed, multi-session Socket.IO presence + Redis TTL heartbeat + `GET /api/v1/presence` + extended `PUT /api/v1/profiles/me` + enriched `/friends` & `/users/search` **live-verified E2E**).
- **Website:** Unchanged by design (`web/` untouched); GitHub Pages portal refreshed with `v1.0.73` `version.json`.

## Quick Owner On-Device Checklist (`v1.0.73` on POCO X6 5G)
1. **Online Presence (Mobile + Laptop):** Open `Social → Friends` and your **Profile** on POCO X6 5G (`v1.0.73`) — should show **Online (connected)** instead of Offline, and stay Online even if one of mobile/laptop closes!
2. **Walk the 5 tabs & key flows:**
   - **Home:** tap avatar → Profile, `View All` Ratings/Friends/Recent Games, bottom blue `Play` → New Game.
   - **Play (New Game):** tap Time Control (`3-col grid` + Custom), `Play a Friend`, `Play Bots` (header + grouped grid), `Private Room` (single screen), `Pass & Play`.
   - **Kingdoms:** verify all 27 Kingdoms & progress (`4 / 27`).
   - **Social:** verify 3 clean tabs (`Friends`, `Challenges`, `Alerts` — no duplicate `Ranks` or `Private Room`).
   - **More:** `Statistics`, `Theme` (5 tabs w/ live board preview), `Awards / Relics`, `Settings` (all sub-screens), `Game History` (filters), `Leaderboard` (`Human / AI Comp. / AI Fixed`), `Legal & Privacy`.
3. **Edit Profile:** Update `Display Name`, `Bio`, `Location` (manual), or `Username` (live availability check) and verify changes appear on the website after refresh.

## Remaining Follow-Ups
- Optional: add live `presence:update` Socket.IO subscription inside `web/src/services/realtimeContext.tsx` if instant without-refresh dot updates are wanted on the laptop web app (outside this Android-only task).
- Owner confirmation needed for 6 draft legal docs (`open_source_licenses` is `published`); prior infra notes (R2, Maia-2, SMTP password reset, COOP/COEP, `runtime_state_sync`, historical `PENDING` analysis job `5ff567dc`).
