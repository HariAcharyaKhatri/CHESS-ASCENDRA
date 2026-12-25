# CHESS ASCENDRA — Session Handoff (Post Phase 9)

## Live Production State
- **Android Release:** **`v1.0.59`** (`universal=133.29 MB` / `versionCode=2059`, `arm64=61.28 MB` / `versionCode=4059`, `aab=110.33 MB`) — CI **`51752540356`** (`d5048f3`), **6/6 jobs green**, `147/147` Flutter tests passed. Installed in-place on POCO X6 5G (`26d538bd`); owner's custom profile photo and progression data visually verified (`phone_phase9_home.png`), zero new crashes.
- **Website:** `https://hariacharyakhatri.github.io/CHESS-ASCENDRA/` — live on `d5048f3` (React `#310` fixed, fixed `30px` `MoveList`, clean automatic Game Review with zero dev controls, Chess.com-style `HumanProfilePage` + `Edit Profile` + single-row mobile tabs, `0` overflows across 6 viewports).
- **Backend:** `https://chess-ascendra.onrender.com` — live on `d5048f3` (`postgresql_connected`, `redis_connected`, `botsCount: 27`, migrations `001`–`008`, canonical `enrichMatchPayload` contract on REST + Socket.IO + friend-challenge accept + rooms + moves, `zeroDbPollution: true`, `npm audit --omit=dev: 0`).

## Quick 5-Step Owner Physical Verification (PC ↔ POCO X6 5G)
1. Sign in on **PC browser** (with custom profile photo) and **POCO X6 5G (`v1.0.59`)** using two mutually friended accounts.
2. Send a **5+0** challenge from PC to Android; verify the popup shows PC's avatar and `5+0`.
3. Accept on Android; confirm **both** devices open the same match, **both** display **`5:00`**, PC is **White** and Android is **Black**, and PC's custom photo shows in Android's opponent bar (and vice versa).
4. Play `1. e4 e5`; confirm board sync, active clocks, and tight `30px` top-aligned move rows on PC.
5. Resign after 1 ply to confirm `<2`-ply clean abort (zero history/stats clutter), or finish a game and open **Game Review** to confirm clean automatic review with zero developer controls.

## Remaining Follow-Ups
1. **P2 Backend Fix:** Flush `users` row (`flushNow()`) before `avatarStore.put()` in `PUT /api/v1/profiles/me/avatar` to eliminate the ~2s post-registration FK race (`500` -> `200`).
2. **Optional Android Parity:** Add dedicated `Edit Profile` modal and `Overview/Games/Stats/Kingdoms` tabs to Android `ProfileScreen`/`HumanProfileScreen`.
3. **Legal Publish Details (Owner):** Operator name, support email, privacy contact, governing jurisdiction, effective date, retention days.
4. **Scale / Infra Items:** Cloudflare R2 past ~20k avatars; retire `runtime_state_sync` JSONB blob (`~529 KB` raw / `2.07 MB` relation size today) when scaling past hundreds of active users; COOP/COEP multithread WASM host eval; free SMTP for password reset.
