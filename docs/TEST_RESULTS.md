# CHESS ASCENDRA — Test Results (Phase 12)

## Automated Test Suites
- **Backend (`d6809ba`, local & CI `51781424133`):** `tsc --noEmit` (0 errors), `npm run build` (OK), **`npm test`: 15/15 files, 47/47 tests passed** (includes `phase12_presence_and_profile.test.ts`). CI Backend job `160083523775` GREEN (25s).
- **Android CI (`98bc823`, Run `51783741835`):** GREEN. `flutter analyze`: **`No issues found! (ran in 9.1s)`**. **`flutter test`: `156 tests passed`** (includes `phase12_mobile_redesign_test.dart`, updated `widget_test.dart`, `redesign_layout_and_journey_test.dart`, `social_and_1600_gate_test.dart`, `phase3_voice_and_theme_test.dart`, `phase10_gameplay_and_social_test.dart`).
  - Intermediate CI fixes resolved cleanly:
    - `51781424133` (`d6809ba` → `4bbd136`): 18 analyzer items (imports, `.initialSeconds <= 0`, `UsernameValidator.validate`, `AiProfileScreen(aiIdentityId:)`).
    - `51782562343` (`4bbd136` → `6269a58`): 1 unnecessary `services.dart` import.
    - `51782965900` (`6269a58` → `98bc823`): `149 passed, 7 failed` — fixed `HomeScreen` AppBar `9.0px` overflow (`Flexible`/`FittedBox`), all 27 `BotPickerScreen` grid cell `3.3px` bottom overflows (`0.66` aspect ratio + `44px` medallion), `PlayModeScreen` compact spacing at `320×568`, `5 min (Blitz)` label in test, and `RatingsStatsScreen` viewport/aspect ratio.

## Live Production Multi-Session Presence & Edit Profile E2E (`verify_phase12_live_presence.mjs`)
- Target: `https://chess-ascendra.onrender.com` (Render + Upstash Redis + Neon PostgreSQL)
- Results:
  - `reg: 201`
  - `before`: `{ online: false, status: "offline", lastSeenAt: null }`
  - `bothConnected` (mobile + laptop simulation): `{ online: true, status: "online", lastSeenAt: "2026-12-25T12:09:35.230Z" }`
  - `oneDeviceLeft` (closed 1 socket): **`{ online: true, status: "online" }`** (stays Online!)
  - `allClosed` (closed last socket): **`{ online: false, status: "offline", lastSeenAt: "2026-12-25T12:09:37.064Z" }`**
  - `editProfile` (`PUT /api/v1/profiles/me` w/ `firstName`, manual `location`, `bio`): `status: 200`, `firstName: "Test"`, `location: "Manual City"`
  - `cleanupDeleted`: **`200`** (disposable test account cleanly removed!)

## Signed Release `v1.0.73` (Exact SHA-256)
- `CHESS-ASCENDRA-arm64.apk`: `64,647,972` B (`versionCode=4073`, SHA-256 `f5d6fadf009c087f75a15896f633cf7a18426828e16546e676f3ace59ff33698`) — exact local SHA-256 match verified.
- `CHESS-ASCENDRA.apk`: `140,834,200` B (`versionCode=2073`, SHA-256 `26d4095ebcc49796992f691789d2c262b40a4307ef4a553488f6576cee3f2c79`).
- `CHESS-ASCENDRA.aab`: `116,498,709` B (SHA-256 `9938adc53caf5f6cde182d618043ad8161d49228ce89d6d4e94b7bd4b67c3149`).
- **POCO X6 5G (`26d538bd`, `1220×2712`):** `adb install -r` **Success**, `versionCode=4073`, `versionName=1.0.73`, `lastUpdateTime=2026-12-25 17:57:47`, `minSdk=24`, `targetSdk=36`, **`0` `flutter:E` or `AndroidRuntime:E` launch errors**.
- **On-Device Screenshot Visually Verified (`phone_phase12_home.png`, `258,156` B):**
  - Clean blue-dark `#101722` Home dashboard: custom photo avatar + Relic badge, symbol-only Ascendra logo + serif title, Friends + Notifications (`2`) shortcuts, horizontal cards (`Play Bots`, `Ragnar 1000 Elo · 4/27`, `Victory · Review`), 4-card Ratings (`1200` each), live Friends strip showing `kajalkhatri` + country flag + status dot, 2 recent Campaign Conquest wins (`Fang`, `Piko`) w/ `Review` buttons, prominent blue `Play` button, crisp 5-tab nav (`Home`, `Play`, `Kingdoms`, `Social`, `More`).

## Honest Limits / Not Executed Automatically
- Only the launch screen (`Home`) was captured via ADB on POCO X6 5G because HyperOS blocks `adb shell input tap` (`SecurityException: INJECT_EVENTS`). All other 23 redesigned screens are covered by CI widget tests (`156/156` passing) and await manual owner taps on-device.
- Interactive two-device PC↔Android live match, Android gallery photo upload, and spoken Voice Chess mic recognition remain owner checks.
- Minimal web client `presence:update` socket listener wasn't modified (per strict "Do not redesign the website" scope); laptop already reads the fixed backend `online` / `presenceStatus` on load/refresh.
