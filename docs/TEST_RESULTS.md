# CHESS ASCENDRA — Test Results (Phase 13 Connectivity Fix)

## Automated CI & Backend Verification
- **Android CI (`161133e`, Run `51788242734`):** **GREEN** (8m45s).
  - `flutter analyze`: **`No issues found! (ran in 8.1s)`** (initial `3db6161` run `51788006605` flagged 1 `unnecessary_import` of `dart:typed_data`, fixed in `161133e`).
  - `flutter test`: **`162 tests passed`** (includes 6 new regression tests in `app/test/phase13_realtime_connectivity_test.dart`).
  - Jobs green: `Detect Changed Areas`, `Flutter Analyze, Test & Signed Release Build`, `Publish Atomic GitHub Release`, `Deploy Playable Website & Download Portal (GitHub Pages)`.
- **Live Render Socket.IO Verification (`https://chess-ascendra.onrender.com`):**
  - Disposable account registered, connected over WebSocket (`transport=websocket`), `presence:ack` returned `{ online: true, status: 'online' }`, `GET /api/v1/presence` confirmed `online: true`, `matchmaking:join` returned `matchmaking:queued` (`casual:blitz:5+0:300:0`), disconnect cleared presence to `offline`, disposable account deleted (`200`).
  - Backend source unchanged since `d6809ba` (`47/47` tests green in prior run).

## Signed Release `v1.0.76` (Exact SHA-256)
- `CHESS-ASCENDRA-arm64.apk`: `64,647,971` B (`versionCode=4076`, SHA-256 `71715483b7ef474a7903e23b5e7c8d3f9fd2d37471ad02f33ed9ad1adb3ee84d`) — local download matched `SHA256SUMS.txt` byte-for-byte.
- `CHESS-ASCENDRA.apk`: `140,916,133` B (`versionCode=2076`, SHA-256 `a0747bed8cbc7561c18b082577c6dbd0137f0f16b0ee089e037e2810d5c93f6a`).
- `CHESS-ASCENDRA.aab`: `116,535,805` B (SHA-256 `dd21291ef5d7461025effb3259e4f9831458ac18f7a9944678abe3bae92c00e5`).

## Physical Device Verification — POCO X6 5G (`26d538bd`, `v1.0.76`)
- `adb install -r`: **`Success`**, `versionCode=4076`, `versionName=1.0.76`, `minSdk=24`, `targetSdk=36` (in-place upgrade, data preserved).
- **Cold launch & live Socket.IO `logcat` (`flutter:V`):**
  - `18:34:54.981` `[Realtime] created socket url=https://chess-ascendra.onrender.com transports=[websocket] forceNew=true`
  - `18:34:54.981` `[Realtime] connecting socket url=https://chess-ascendra.onrender.com`
  - `18:34:55.741` `[Realtime] connected sid=eR8pORUffa8HPrHdAAAA transport=websocket` (760 ms)
  - `18:34:55.881` `[Realtime] presence:ack {userId: ad9cc5d3-e8c9-4c1e-b07d-00db8c475ed7, online: true, status: online, lastSeenAt: 2026-12-25T13:04:56.413Z}` (140 ms)
- **30s foreground heartbeat:**
  - `18:35:25.890` `[Realtime] presence:ack {..., online: true, status: online, lastSeenAt: 2026-12-25T13:05:26.418Z}`
- **Background (`android.settings.SETTINGS`) → Resume (`com.haryx.chessascendra/.MainActivity`):**
  - `18:35:39.444` `[Realtime] connected sid=eR8pORUffa8HPrHdAAAA transport=websocket`
  - `18:35:39.778` `[Realtime] presence:ack {..., online: true, status: online, lastSeenAt: 2026-12-25T13:05:40.308Z}`
  - Same session ID preserved; `0` Socket.IO or auth errors.

## Honest Limits / Owner On-Device Checks Remaining
- HyperOS blocks `adb shell input tap` (`SecurityException: INJECT_EVENTS`), so interactive screen taps were not automated on device.
- Please verify manually on `v1.0.76`:
  - `Social → Friends` and `Profile` show **Online (connected)** (and stay online across mobile + website).
  - Ranked matchmaking, Casual matchmaking, Private Room creation/join, and Friend Challenge entry now dispatch immediately over the already-connected socket.
  - Android↔website live game, network toggle drop/reconnect, game completion, and rating sync.
- Prior minor note observed: resume fired `_handleConnected` twice (~1.3s apart) under HyperOS window-focus/PiP transitions; idempotent and harmless.
