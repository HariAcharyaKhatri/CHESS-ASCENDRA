# Chess Ascendra — Real-Device Test Report (POCO X6 5G)

**Test Date:** 2026-12-23  
**Package ID:** `com.haryx.chessascendra`  
**Repository:** `HariAcharyaKhatri/CHESS-ASCENDRA` (`main`)

## Connected Device Information
- **Device:** POCO X6 5G (`23122PCD1I`, product `garnetp_in`, serial `26d538bd`)
- **OS:** Android 16 (API 36)
- **CPU Architecture:** `arm64-v8a,armeabi-v7a,armeabi`
- **RAM:** ~11.55 GB total (`MemTotal: 11550220 kB`, ~4.5 GB available at measurement)
- **Storage:** 463 GB total, **118 GB free** (75% used)
- **Screen:** `1220 × 2712` px @ `480 dpi`
- **Renderer:** Impeller (Vulkan)

## Installation, Launch & Performance Measurements
- **Initial APK (`df04e87`):** Installed cleanly (`Performing Streamed Install -> Success`, 170.3 MB / 178,572,327 bytes).
- **Cold Launch Time (`am start -W`):** `TotalTime: 7256 ms` / `WaitTime: 7270 ms` (debug JIT + Impeller Vulkan init).
- **Memory (`dumpsys meminfo`, debug build):** `TOTAL PSS: 513 MB` (`Native Heap: 43 MB`, `Graphics: 99 MB`, `Dalvik Heap: 1.9 MB`). *Debug builds include Dart VM service + JIT overhead; release AOT builds are substantially smaller.*
- **Redesigned UI APK (post-overhaul):** Built cleanly (`207.41 MB` / `217,484,510 bytes` — includes `integration_test` & updated configs). Final `adb install -r` returned `INSTALL_FAILED_USER_RESTRICTED: Install canceled by user` (HyperOS USB-install confirmation dialog requires user unlock/approval on device).

## Screenshots Captured
- `testing/screenshots/01_home_initial.png` (230,962 bytes) — Verified real rendered Home screen on POCO X6 5G: crisp charcoal/royal-gold layout, zero text overflow, proper status bar & gesture navigation insets.
- `testing/ui_01_home.xml` — Full UIAutomator accessibility hierarchy dump.

## Bugs Discovered & Fixed
1. **Accessibility bug (real UIAutomator dump):** Settings gear `IconButton` on Profile had empty `content-desc` (`NAF="true"`). **Fixed:** Added `tooltip: 'Settings'`.
2. **Cleartext HTTP / Local Device Backend Connectivity:** Emulator host `10.0.2.2:3000` is unreachable on physical USB phones. **Fixed:** Added `network_security_config.xml` permitting cleartext strictly for `127.0.0.1`, `localhost`, and `10.0.2.2`; switched default backend URL to `http://127.0.0.1:3000` (works via `adb reverse tcp:3000 tcp:3000`); added one-tap USB/Emulator chips in Settings.
3. **Splash/Onboarding & Navigator context:** Added `SplashIntroScreen` inside `_AppEntryGate` inside `GoRoute` (rather than `MaterialApp.router.builder`) so `Navigator.push` works reliably for Sign In / Register.
4. **Live Online Matchmaking Wire-Up:** Added `OnlineGameplayScreen` connecting directly to Socket.IO (`matchmaking:join`, `match:move`, `match:resign`, reconnect, Relic badges, themed board, hints/undo strictly disabled).
5. **Live Friend Search & Private Room Launch:** Wired `Social` search field directly to `/api/v1/users/search` + `/api/v1/friends/requests` and wired room join directly into `OnlineGameplayScreen`.
6. **CRITICAL Real-Device Theme Bug (caught by `integration_test/device_e2e_test.dart` on POCO X6 5G):** Toggling Dark ↔ Light mode threw `Failed to interpolate TextStyles with different inherit values` (cascading into a `GlobalKey` ink renderer assertion) because `dark()` and `light()` had mismatched `TextStyle` definitions. **Fixed:** Unified both themes (plus High-Contrast mode) under `AscendraTheme._buildTheme(...)` deriving every `TextStyle` from `base.textTheme.*?.copyWith(...)`. Added permanent regression test in `app/test/widget_test.dart`!
7. **Major UI/UX Overhaul Completed:** Brand logo mark + Android adaptive launcher/monochrome/notification icons, design tokens, 27-army visual/audio theme manifests & themed chessboards, 10-tier Relic system, Profile Customization Studio (all 12 piece variants per unlocked Army), Campaign Map + Dedicated King Challenge Screen with skippable VS intro, Gameplay Screen with material advantage + Relics + sound/haptics, tabbed 8-section Army Detail, accessibility/high-contrast/reduced-motion Settings.

## Automated & Live Verification Results
- **Flutter Static Analysis (`flutter analyze`):** **No issues found**
- **Flutter Unit & Widget Tests (`flutter test`):** **18/18 PASS**
- **Backend Vitest Suite (`npm test`):** **15/15 PASS**
- **Live Backend REST Multiplayer Test (port 3000 + `adb reverse`):** **PASS** (`HEALTH: ok`, room `KAPWJK`, `e4`/`e5` validated, out-of-turn blocked `403`, resign adjudicated `black_win`, `isRewardEligible: false`).
- **Real-Device `integration_test/device_e2e_test.dart` (pre-overhaul pass on POCO X6 5G):** Ran cleanly through Onboarding, Home, Campaign (27 bots), Bot Detail, live Conquest game vs Mochi (`1. e4` + Isolate AI reply), Resign dialog, Game Review, Pass & Play flip, Play, Armies (`0/27`), Sprout Slimes preview, Social (4 tabs), Profile, and Settings — caught Bug #6 during Dark↔Light toggle!

## Remaining Verification Once User Approves USB Install Popup
- Re-run `adb install -r app/build/app/outputs/flutter-apk/app-debug.apk` with phone unlocked and approve HyperOS **"Install via USB"** prompt.
- Launch `com.haryx.chessascendra/.MainActivity`, verify backend status shows green `"Connected to authoritative server"` via `adb reverse tcp:3000 tcp:3000`, and inspect refreshed screenshots of the redesigned Home lobby, Campaign Map, King Challenge, Themed Board, Army Detail, Relic Showcase, and Customization Studio.
- Optional: Enable **"USB debugging (Security settings)"** in MIUI/HyperOS Developer Options if you want ADB `input tap` shell scripting in addition to Flutter `integration_test`.
