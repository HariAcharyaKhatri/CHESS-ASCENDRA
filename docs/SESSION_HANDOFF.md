# CHESS ASCENDRA — Session Handoff (Post Phase 13 Connectivity Fix)

## Live Production State
- **Android Release:** **`v1.0.76`** (`universal=140,916,133` B / `versionCode=2076`, `arm64=64,647,971` B / `versionCode=4076`, `aab=116,535,805` B) — CI **`51788242734`** (`161133e`), GREEN, `flutter analyze` `0` issues, **`162/162`** Flutter tests passed. Downloaded, SHA-256 verified (`71715483b7ef474a7903e23b5e7c8d3f9fd2d37471ad02f33ed9ad1adb3ee84d`), and installed in-place (`adb install -r`) on POCO X6 5G (`26d538bd`).
- **Live Device Proof (`logcat`):** Cold launch connected to `https://chess-ascendra.onrender.com` via `transport=websocket` in 760 ms, received `presence:ack { online: true, status: online }` in 140 ms, fired the 30s heartbeat cleanly, and stayed connected across Settings background/resume.
- **Backend:** `https://chess-ascendra.onrender.com` — healthy (`postgresql_connected`, `redis_connected`, `botsCount: 27`); unchanged since `d6809ba`.
- **Website:** Unchanged by design (`web/` untouched); GitHub Pages refreshed with `v1.0.76` `version.json`.

## Root Causes Fixed (`3db6161` + `161133e`)
1. `OnlineGameplayScreen._connect()` never handled `sock.connected == true` (shared persistent socket never re-fired `'connect'`, hanging matchmaking / rooms / friend challenges).
2. `AscendraApiClient.ensureRealtimeSocket()` missed `.enableForceNew()` (triggering `socket_io_client` 3.1.6's global `Manager` cache reuse bug after `saveToken()`/`disconnectRealtime()` when `parsed.path == ''` vs `nsps['/']`), passed `wss://` with unused `'polling'` on native IO, and lacked an `_socketInFlight` mutex.
3. `RealtimeCoordinator` swallowed `connect_error`/`disconnect` reasons with zero `[Realtime]` logs, bound Manager reconnect events on `Socket` instead of `sock.io`, skipped heartbeat/`notifyListeners()` when already connected, lacked `_restartRequested` re-entrancy protection, paused heartbeats on transient `AppLifecycleState.inactive`, and retried dead tokens infinitely on auth rejection.

## Quick Owner On-Device Verification (`v1.0.76`)
1. Open `Social → Friends` and `Profile` → confirm **Online (connected)**.
2. Start a **Ranked** or **Casual** matchmaking queue, a **Private Room**, and a **Friend Challenge** against the website.
3. Toggle Wi-Fi / mobile data briefly during a live game to confirm reconnect, finish a match, and confirm rating/PGN sync across Android and web.
4. Keep prior follow-ups in mind (optional `presence:update` live listener in `web/src/services/realtimeContext.tsx`, 6 draft legal docs pending owner confirmation, R2/Maia-2/SMTP/COOP/COEP notes).
