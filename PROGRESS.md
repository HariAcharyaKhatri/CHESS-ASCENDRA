# Chess Ascendra — Progress Tracker

**Last Updated:** 2026-12-23  
**Current Phase:** Major UI/UX Overhaul Complete + Real-Device Testing on POCO X6 5G (awaiting final HyperOS USB install approval)

## Environment & Connected Device
- **Host OS:** Windows (PowerShell 5.1)
- **Flutter / Dart:** Flutter 3.50.4 (stable), Dart 3.14.4 (`C:\src\flutter`)
- **Connected Physical Device:** **POCO X6 5G** (`23122PCD1I`, Android 16 / API 36, `arm64-v8a`, `1220×2712` @ 480 dpi, ~118 GB free, Impeller Vulkan)
- **GitHub:** `HariAcharyaKhatri/CHESS-ASCENDRA` (`main`, SHA-256 object format, noreply privacy email)

## Completed
- [x] **Phases 0–8 Core Foundation:** Full Flutter Android app (`com.haryx.chessascendra`), TypeScript/Express/Socket.IO backend, PostgreSQL schema migration, 27 exact bots & armies, 12 licensed standard `cburnett` SVGs (0 generated fantasy art), Glicko-2 ratings, economy/unlock/Aetherion/online-gate/Fair Play systems, validated puzzles & game review
- [x] **Major UI/UX Overhaul (Phases A–D):**
  - [x] Design tokens (`design_tokens.dart`), Dark/Light/High-Contrast themes with `TextStyle.lerp` parity fix (`app_theme.dart`)
  - [x] Brand mark vector logo (`AscendraLogoMark`), Android adaptive launcher/monochrome/notification icons, `config/branding_manifest.v1.json`
  - [x] 27 complete Army visual & audio theme manifests (`config/army_themes.v1.json`) + 27 themed chessboards
  - [x] 10-tier permanent achievement **Relic System** (`config/relics.v1.json`, `relic_system.dart`, `RelicBadgeWidget`, `RelicShowcaseScreen`)
  - [x] **Profile Customization Studio** (all 12 piece variants per unlocked Army as profile avatar, board/background/Relic selection, live preview, never force-equipped)
  - [x] Redesigned **Home Lobby**, **Campaign Map** (27 Kings, scroll-to-current, compact list toggle), **Dedicated King Challenge Screen** (themed backdrop, mini board, piece preview, skippable VS intro), **Gameplay Screen** (themed board, material advantage, Relics, large clocks, audio/haptics), **Tabbed 8-Section Army Detail**
  - [x] Centralized **Sound & Haptics** (`sound_haptics_service.dart`) and **Animation Policy** (`ascendra_animations.dart` with reduced motion & speed multiplier)
  - [x] Accessibility & Settings (High-Contrast, Reduced Motion, Animation Speed, Coordinates, Legal Highlights, Audio sliders, USB/Emulator backend chips)
  - [x] Live Socket.IO `OnlineGameplayScreen`, live Friend Search, `network_security_config.xml` (cleartext allowed strictly for loopback/emulator dev hosts)
  - [x] Docs added/updated: `UI_DESIGN_SYSTEM.md`, `COSMETICS_SYSTEM.md`, `RELIC_SYSTEM.md`, `DEVICE_TEST_REPORT.md`, `ASSET_INTEGRATION.md`, `PROGRESS.md`, `CHANGELOG.md`

## Test & Build Status
- **Flutter Static Analysis (`flutter analyze`):** **No issues found**
- **Flutter Unit & Widget Tests (`flutter test`):** **18/18 PASS**
- **Backend Tests (Vitest):** **16/16 PASS** (incl. real two-client Socket.IO E2E match in `socket_multiplayer.test.ts`)
- **Redesigned Android Debug APK (ARM64-only):** **PASS** (`170.30 MB` / `178,573,185 bytes`; universal debug APK is `207.41 MB`)
- **Release APK / AAB Local Build:** **BLOCKED** by Windows Smart App Control / WDAC blocking `gen_snapshot.exe` & `font-subset.exe` (build in Linux CI or allow `C:\src\flutter` in Windows Security)
- **POCO X6 5G Install:** **SUCCESS** (ARM64 debug APK installed & launched cleanly: **6165 ms** cold start, **441.3 MB Total PSS**, **24.4 MB Native Heap**, **83.6 MB Graphics**, zero Logcat errors; real screenshot `02_redesigned_splash_onboarding.png` inspected; VS intro tap-to-skip bug fixed & rebuilt)

## Pending External / Owner Items
- [ ] Approve HyperOS "Install via USB" prompt on POCO X6 5G to install redesigned APK and inspect updated screenshots
- [ ] Re-run `integration_test/device_e2e_test.dart` against the redesigned theme-fixed build on POCO X6 5G
- [ ] Owner-supplied custom artwork (27 armies × 12 pieces, King portraits, backgrounds, Relic icons, sound packs, final logo)
- [ ] Full PostgreSQL + Redis runtime store adapters (migrations & Docker Compose are ready)
- [ ] Firebase Auth/FCM credentials & release signing keystore for AAB builds
- [ ] Optional Stockfish GPLv3 native binary / licensed Maia ONNX weights + empirical ELO calibration
