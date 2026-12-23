# Chess Ascendra — Real-Device Test Report (POCO X6 5G)

**Test Date:** 2026-12-23  
**Production Package ID:** `com.haryx.chessascendra`  
**Isolated Stress-Test Package ID:** `com.haryx.chessascendra.test`  
**Repository:** `HariAcharyaKhatri/CHESS-ASCENDRA` (`main`, local asset integration commit **NOT pushed** to public GitHub)

## Connected Device Information
- **Device:** POCO X6 5G (`23122PCD1I`, product `garnetp_in`, serial `26d538bd`)
- **OS:** Android 16 (API 36)
- **CPU Architecture:** `arm64-v8a,armeabi-v7a,armeabi`
- **RAM:** ~11.55 GB total (`MemTotal: 11550220 kB`)
- **Storage:** 463 GB total, **118 GB free** (75% used)
- **Screen:** `1220 × 2712` px @ `480 dpi`
- **Renderer:** Impeller (Vulkan)

## ARM64 Debug APK Size Investigation (`178,607,054` → `132,046,960` bytes)
- **Observed change:** `178,607,054` bytes (`170.33 MB`) → `132,046,960` bytes (`125.93 MB`), delta **`−46,560,094` bytes (`−44.40 MB`)**.
- **Root cause (verified via Python `zipfile` entry comparison):** Incremental ZIP slack from repeated in-place AGP `packageDebug` builds left `~46.85 MB` of dead unreferenced space in the earlier `178.6 MB` APK. When Gradle cleanly repacked the APK after `-PtestAppIdSuffix` invalidated the archive, ZIP overhead dropped to **`295,794` bytes (`0.28 MB`)**.
- **Entry comparison proves ZERO missing assets, libs, or plugins:**
  - `lib/`: `58,639,596` bytes (`11` `.so` files) — **identical** in both builds (`arm64-v8a/libflutter.so` `38,076,728`, `libVkLayer_khronos_validation.so` `15,684,360`, `libsqlite3.so` + `libdartjni.so` + `libdatastore_shared_counter.so` across `arm64-v8a`, `armeabi-v7a`, `x86_64`).
  - `flutter_assets/kernel_blob.bin`: `113,840,256` raw / `36,981,052` compressed (vs `113,842,448` / `36,982,114` earlier).
  - `flutter_assets/isolate_snapshot_data`: `11,587,909` raw / `4,349,034` compressed — **identical**.
  - `classes*.dex`: `13` dex files (`7,124,782` comp / `17,961,756` raw). Confirmed present: `xyz/luan/audioplayers`, `io/flutter/plugins/sharedpreferences`, `com/it_nomads/fluttersecurestorage`, `eu/simonbinder/sqlite3`, `io/flutter/embedding/engine/FlutterJNI`.
  - `kingdoms_v1`: **`264` files** (`23,106,318` raw / `23,052,184` compressed) — **identical**, `0` duplicate entries, `0` leaked ZIP/staging/HTML/backend/`node_modules`/`.env` files.
  - `assets/chess/standard/`: `12` SVGs; `assets/audio/standard/`: `13` WAVs (`171,230` bytes); all JSON configs + `AssetManifest.bin` + `AndroidManifest.xml` present.
  - **Badging (`aapt`):** `package: name='com.haryx.chessascendra' versionCode='1' versionName='1.0.0'`, `minSdk='24'`, `targetSdk='36'`, `application-label:'Chess Ascendra'`, `uses-permission: android.permission.INTERNET`.
  - **Isolated test APK (`app-kingdoms-test.apk` / `app-perf-test.apk`):** `132,096,160` / `132,101,220` bytes (`com.haryx.chessascendra.test`), matching the compacted production APK within `54 KB`.

## Extended Memory & Performance Stress Test (POCO X6 5G)
- **Strict App Separation:** Measured exclusively on **`com.haryx.chessascendra.test` (PID `18308`)** while `com.haryx.chessascendra` was not running (`ORIGINAL_PID=` empty), guaranteeing zero app/data confusion. Production app data was never modified or cleared.
- **Test script:** `app/integration_test/kingdoms_perf_stress_test.dart`.
- **Cold launch (`com.haryx.chessascendra.test`):** `TotalTime: 5468 ms` / `WaitTime: 5481 ms` (final production launch `com.haryx.chessascendra`: `5841 ms`).

| Checkpoint (`PID 18308`, Debug JIT) | Dart RSS | `ImageCache` | `KingdomAtlasCache` | `totalRefCount` | `brokenAssets` |
|---|---:|---:|---:|---:|---:|
| Baseline (start) | `527.7 MB` (`553,336,832 B`) | `4.5 MB` (10 imgs) | `0 / 6` | `0` | `0` |
| After opening all 27 Army previews (`Pieces` tab) | `562.7 MB` (peak `606.0 MB`) | `11.9 MB` (29 imgs) | **`6 / 6` (peak `6`)** | **`0`** | `0` |
| After 4 themed board switches + flips | `563.6 MB` (`+0.8 MB`) | `16.9 MB` | `6 / 6` | **`0`** | `0` |
| After 3 computer games (Mochi, Sahir, Ignis) | `582.1 MB` | `16.9 MB` | `6 / 6` | **`0`** | `0` |
| After 30 repeated MP3 sound plays + mute check | `582.6 MB` (`+0.5 MB`) | — | `6 / 6` | **`0`** | `0` |
| Final post-lifecycle summary | **`558.6 MB` (`+30.91 MB`)** | **`0 B` (0 imgs)** | **`6 / 6`** | **`0`** | `0` |

- **Android `dumpsys meminfo` (`PID 18308`):**
  - Baseline: `TOTAL PSS: 540,730 KB` (`528.1 MB`), `Native Heap: 68,008 KB`, `Graphics: 86,884 KB`.
  - Post-stress (before restore re-run): `TOTAL PSS: 579,520 KB` (`565.9 MB`, `+37.9 MB`), `Native Heap: 59,704 KB` (**−8.3 MB**), `Graphics: 4,204 KB` (**−82.7 MB** while backgrounded).
  - Post-`KEYCODE_HOME` + `am start` restore: `PID 18308` stayed alive without crashing. *(Note: restoring an `integration_test` APK via `am start` re-triggered the test harness once inside the same process, raising `TOTAL PSS` to `749,815 KB`; this is an `integration_test` artifact rather than normal app restore behavior.)*
- **LRU Eviction Confirmed:** After opening all 27 army `Pieces` tabs sequentially, only the 6 most recent sheets remained cached (`fallen_angels`, `serpent_court`, `automatons`, `time_owls`, `eclipse_panthers`, `celestial_court`) — **21/27 sheets evicted & disposed automatically**, `totalRefCount: 0`.
- **Sound Stress Check:** `30 / 30` clip play calls succeeded; muted call returned `false`; zero app `MediaPlayer` errors. (Repeated Xiaomi OS `/odm/etc/audio/audio_lowpower_app_list.xml` lines come from system `audioserver` PID `2454`.)
- **Frame Timing (`SchedulerBinding`, `471` debug JIT frames):**
  - **GPU Raster:** `avgRasterMs: 2.42 ms`, `maxRasterMs: 23.86 ms`, `slowRasterOver16ms: 1`, **`slowRasterOver33ms: 0`**.
  - **Dart Build (debug JIT):** `avgBuildMs: 34.77 ms`, `maxBuildMs: 2084.96 ms`, `slowBuildOver16ms: 277` (debug JIT + rapid pushing of 27 full tabs + initial test decode spikes; true 60 FPS UI build timing requires Linux CI release/profile AOT build).
  - *Note:* `dumpsys gfxinfo` reported `0` frames because Impeller Vulkan renders directly to a `SurfaceView` outside Android HWUI.
- **Test Harness Note (Remaining Minor Test Bug):** In `kingdoms_perf_stress_test.dart`, calling `binding.handleAppLifecycleStateChanged` directly from `resumed` → `inactive` → `paused` → `resumed` skipped Flutter 3.x's `hidden` state, triggering 3 framework state-machine assertions (`previousState == null || previousState == ...`). App runtime did not crash; update the test sequence to pass through `AppLifecycleState.hidden` in a future test cleanup.

## Previous Installation, Launch & Performance History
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
