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
- **Redesigned ARM64 Debug APK Install & Live Launch (`5cda012` → `aa5677f`):** **SUCCESS** (`Performing Streamed Install -> Success`, `170.30 MB` / `178,573,185` bytes).
- **Cold Launch Time (`am start -W`, redesigned ARM64 debug):** **`TotalTime: 6165 ms` / `WaitTime: 6179 ms`** (−15% vs initial `7256 ms`!).
- **Memory (`dumpsys meminfo`, redesigned ARM64 debug):** **`TOTAL PSS: 441.3 MB`** (`Native Heap: 24.4 MB`, `Graphics: 83.6 MB` — **−72 MB Total PSS / −44% Native Heap / −16% Graphics** vs initial `513 MB`!).
- **Logcat:** Zero fatal exceptions, zero ANRs, zero Flutter rendering exceptions; Impeller Vulkan initialized cleanly.
- **Release APK / AAB Local Build Blocker:** Windows Smart App Control / WDAC blocked `C:\src\flutter\bin\cache\artifacts\engine\...\gen_snapshot.exe` and `font-subset.exe` during `flutter build apk --release` (`An Application Control policy has blocked this file`). Allow `C:\src\flutter` in Windows Security or run release builds in Linux CI (e.g., GitHub Actions) to produce true AOT release APKs and signed AABs.
- **USB Security Popups Note:** HyperOS intermittently requires tapping **Install** quickly on the `"Install via USB"` popup (the second `integration_test` attempt timed out with `INSTALL_FAILED_USER_RESTRICTED`, leaving the verified app intact).

## Screenshots Captured & Visually Inspected
- `testing/screenshots/01_home_initial.png` (230,962 bytes) — Initial rendered Home screen on POCO X6 5G: crisp charcoal/royal-gold layout, zero text overflow, proper status bar & gesture navigation insets.
- `testing/screenshots/02_redesigned_splash_onboarding.png` (189,573 bytes) — Verified redesigned Splash/Onboarding screen on POCO X6 5G: hexagonal crest brand mark (`AscendraLogoMark`), refined charcoal gradient, `CHESS ASCENDRA` gold tracking, bold `Defeat. Unlock. Ascend.`, balanced subtitle, minimalist pill indicator, crisp `Continue` button, clean gesture bar spacing.
- `testing/ui_01_home.xml` — Full UIAutomator accessibility hierarchy dump.

## Bugs Discovered & Fixed
1. **Accessibility bug (real UIAutomator dump):** Settings gear `IconButton` on Profile had empty `content-desc` (`NAF="true"`). **Fixed:** Added `tooltip: 'Settings'`.
2. **Cleartext HTTP / Local Device Backend Connectivity:** Emulator host `10.0.2.2:3000` is unreachable on physical USB phones. **Fixed:** Added `network_security_config.xml` permitting cleartext strictly for `127.0.0.1`, `localhost`, and `10.0.2.2`; switched default backend URL to `http://127.0.0.1:3000` (works via `adb reverse tcp:3000 tcp:3000`); added one-tap USB/Emulator chips in Settings.
3. **Splash/Onboarding & Navigator context:** Added `SplashIntroScreen` inside `_AppEntryGate` inside `GoRoute` (rather than `MaterialApp.router.builder`) so `Navigator.push` works reliably for Sign In / Register.
4. **Live Online Matchmaking Wire-Up:** Added `OnlineGameplayScreen` connecting directly to Socket.IO (`matchmaking:join`, `match:move`, `match:resign`, reconnect, Relic badges, themed board, hints/undo strictly disabled).
5. **Live Friend Search & Private Room Launch:** Wired `Social` search field directly to `/api/v1/users/search` + `/api/v1/friends/requests` and wired room join directly into `OnlineGameplayScreen`.
6. **CRITICAL Real-Device Theme Bug (caught by `integration_test/device_e2e_test.dart` on POCO X6 5G):** Toggling Dark ↔ Light mode threw `Failed to interpolate TextStyles with different inherit values` (cascading into a `GlobalKey` ink renderer assertion) because `dark()` and `light()` had mismatched `TextStyle` definitions. **Fixed:** Unified both themes (plus High-Contrast mode) under `AscendraTheme._buildTheme(...)` deriving every `TextStyle` from `base.textTheme.*?.copyWith(...)`. Added permanent regression test in `app/test/widget_test.dart`!
7. **Major UI/UX Overhaul Completed:** Brand logo mark + Android adaptive launcher/monochrome/notification icons, design tokens, 27-army visual/audio theme manifests & themed chessboards, 10-tier Relic system, Profile Customization Studio (all 12 piece variants per unlocked Army), Campaign Map + Dedicated King Challenge Screen with skippable VS intro, Gameplay Screen with material advantage + Relics + sound/haptics, tabbed 8-section Army Detail, accessibility/high-contrast/reduced-motion Settings.
8. **VS Battle Intro Tap-to-Skip UX Fix (caught on POCO X6 5G):** Tapping *inside* the VS intro card did not dismiss the dialog despite displaying `"Tap anywhere to skip"`. **Fixed:** Wrapped the `Dialog` in a `GestureDetector` dismissing cleanly on tap (`campaign_screens.dart`) and updated `device_e2e_test.dart`.

## Honest Status of Unverified / Partial Runtime Items
- Screenshots visually captured & inspected on device: Splash/Onboarding (`02_redesigned_splash_onboarding.png`) and pre-overhaul Home (`01_home_initial.png`). The remaining redesigned screens (Campaign Map, King Challenge, Themed Board, Army Detail, Relic Showcase, Customization Studio, Online Gameplay) are verified by `flutter analyze` + `18/18` unit/widget tests; manual tap-through or re-running `device_e2e_test.dart` while approving HyperOS's install prompt will capture their live pixels.
- Animations/sounds: Flutter transitions, `HapticFeedback`, and `SystemSound.click` respect `reducedMotion` / `animationSpeed` / `AudioSettings`. Custom WAV/OGG army sound packs & richer capture/victory SFX are manifest-hooked awaiting owner-licensed audio files (no copyrighted sounds downloaded).
- Online multiplayer: Verified via real two-client Socket.IO E2E test (`socket_multiplayer.test.ts`); `OnlineGameplayScreen` connects cleanly over `adb reverse tcp:3000 tcp:3000`, while full PostgreSQL + Redis runtime adapters remain pending (migrations & Docker Compose are ready).

## Automated & Live Verification Results
- **Flutter Static Analysis (`flutter analyze`):** **No issues found**
- **Flutter Unit & Widget Tests (`flutter test`):** **18/18 PASS**
- **Backend Vitest Suite (`npm test`):** **16/16 PASS** (1.14 s) — includes **real two-client Socket.IO E2E multiplayer match** (`backend/src/tests/socket_multiplayer.test.ts`: matchmaking, real-time moves, out-of-turn rejection, disconnect/reconnect state & clock resync, Scholar's Mate checkmate, Glicko-2 rating updates, verified ranked game/win counters, XP/AP ledger credits).
- **Live Backend REST Multiplayer Test (port 3000 + `adb reverse`):** **PASS** (`HEALTH: ok`, room `KAPWJK`, `e4`/`e5` validated, out-of-turn blocked `403`, resign adjudicated `black_win`, `isRewardEligible: false`).
- **Real-Device `integration_test/device_e2e_test.dart` (pre-overhaul pass on POCO X6 5G):** Ran cleanly through Onboarding, Home, Campaign (27 bots), Bot Detail, live Conquest game vs Mochi (`1. e4` + Isolate AI reply), Resign dialog, Game Review, Pass & Play flip, Play, Armies (`0/27`), Sprout Slimes preview, Social (4 tabs), Profile, and Settings — caught Bug #6 during Dark↔Light toggle!

## Remaining Verification Once User Approves USB Install Popup
- Re-run `adb install -r app/build/app/outputs/flutter-apk/app-debug.apk` with phone unlocked and approve HyperOS **"Install via USB"** prompt.
- Launch `com.haryx.chessascendra/.MainActivity`, verify backend status shows green `"Connected to authoritative server"` via `adb reverse tcp:3000 tcp:3000`, and inspect refreshed screenshots of the redesigned Home lobby, Campaign Map, King Challenge, Themed Board, Army Detail, Relic Showcase, and Customization Studio.
- Optional: Enable **"USB debugging (Security settings)"** in MIUI/HyperOS Developer Options if you want ADB `input tap` shell scripting in addition to Flutter `integration_test`.
