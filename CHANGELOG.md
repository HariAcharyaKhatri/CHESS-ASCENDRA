# Chess Ascendra — Changelog

## [0.5.0] — 2026-12-23 (Standard Defaults, Brilliant Move `!!` & Voice/Blindfold Chess, Local Only)
### Added
- Runtime voice JSON pack in `app/assets/voice/` (`commands.json`, `capture_commands.json`, `vocabulary.json`; zero CSVs/`positions.json` bundled).
- Test fixtures in `app/test/fixtures/positions.json` (all 23 supplied FEN fixtures).
- Native Android Kotlin `MethodChannel`/`EventChannel` voice bridge (`MainActivity.kt`, `AndroidManifest.xml` `RECORD_AUDIO` + speech/TTS queries).
- Modular Voice Chess services (`app/lib/domain/voice/`): `VoicePreferences`, `VoiceDictionary`, `ChessVoiceCommandParser`, `VoiceMoveResolver`, `VoiceAnnouncementService`, `VoicePermissionManager`, `SpeechRecognitionService`, `VoiceSessionController` (11-state machine with echo/stale/duplicate/partial/confirmation guards).
- `VoiceChessSettingsScreen`, compact `VoiceStatusBar`, and Blindfold Chess (`hidePieces`/`hideBoard` + `Reveal Board`) integrated into `GameplayScreen`, `OnlineGameplayScreen`, `ChessBoardWidget`, and `SettingsScreen`.
- 12-tier `MoveQuality` with turquoise `#1ECAD3` `Brilliant (!!)` deep-verification algorithm, `BrilliantMoveConfig`, `principalVariationSan`, `alternatives`, tap-to-inspect pre-move mini-board bottom sheet in `GameReviewScreen`, and `ProfileScreen` `Brilliant`/`Great` counters.
- Comprehensive test suites: `app/test/voice_parser_and_resolver_test.dart` (`169` parser cases + `23` fixtures + session tests) and `app/test/brilliant_and_cosmetics_test.dart` (`90/90` Flutter tests passing).
- Documentation: `VOICE_CHESS.md`, `BRILLIANT_MOVE_SYSTEM.md`, updated `COSMETICS_SYSTEM.md` & `DEVICE_TEST_REPORT.md`.

### Changed
- Switched default player/opponent pieces, board, and sound pack to `standard` (Classic) across all game modes; kept `starlight` free/optional (`0/27`) with careful one-time legacy starter migration (`cosmeticsSchemaVersion: 2`).
- Expanded Cosmetics Studio to all 9 independent customization slots + `Reset to Classic`, and drove player move sounds directly from `soundPackId`.
- Replaced obsolete `Online Piece Visual Mode` toggle in `SettingsScreen` and `OnlineGameplayScreen` with `Cosmetics Studio` and `Voice Chess Settings`.

### Fixed
- Hindi multi-word capture/promotion phrase parsing (`ले लो`, `बनाओ`, `प्रमोशन`) where Dart RegExp `\b` failed on Devanagari boundaries.
- `VoiceSessionController` restoring `awaitingConfirmation`/`awaitingClarification` after `tts_done`.
- Removed duplicate unused `_showMoveDetailSheet` in `review_screen.dart` and added missing `cosmetics_models.dart` import in `profile_and_settings_screens.dart`.

## [0.4.0] — 2026-12-23 (Native Ascendra UI Redesign & POCO X6 5G Verification, Local Only)
### Added
- Bundled SIL OFL 1.1 variable fonts `DMSans-Variable.ttf` (`56,344` B) and `Fraunces-Variable.ttf` (`72,492` B) in `app/assets/fonts/` (`75,292` B compressed in APK) with `OFL_LICENSES.txt` and `LICENSES.md` attribution.
- Original `CustomPainter` vector scenery (`chapter_scenery.dart`, `RepaintBoundary`) for all 3 Elo chapters: Verdant Highlands (`100–1400`), Ember Peaks (`1500–2300`), Celestial Starvault (`2400–3200`), plus High-Contrast flat fallback.
- Shared `KingMedallionAvatar`, `EloRangeTabs`, `KingPortraitGrid`, `OnlineSetupSheet` (all 13 timed presets), `PassAndPlaySetupSheet` (incl. `Untimed`), and `KingDetailSheet` (`king_picker_widgets.dart`).
- `BotPickerScreen` (`bot_picker_screen.dart`) with `9-9-9` Elo chapters, swipeable `PageView`, search/filter/favorites/list toggle.
- Animated serpentine `JourneyChapterMap` (`journey_map_widget.dart`) with single-shot `pendingCampaignJump` persistence (`app_state.dart`), skip control, reduced-motion instant crossfade, and cross-chapter transitions.
- `app/test/redesign_layout_and_journey_test.dart` and `app/integration_test/redesign_device_test.dart` (`40/40` Flutter tests passing; `12` `rd_*` + `rd_final_live.png` screenshots on POCO X6 5G).

### Changed
- Redesigned deep-blue/ivory/mint/amber theme tokens and unified `AscendraTheme._buildTheme(...)` (`Dark`, `Light`, `High-Contrast`), crisp selected `ChoiceChip` border, and `Kingdoms` bottom tab (index 2 & saved `armyId` keys preserved).
- Refreshed `HomeScreen`, zero-scroll `PlayModeScreen`, `KingdomsScreen` (`Collection` `0/27` + separate `Starlight` bar vs `Journey`), `GameplayScreen` result banners, `Onboarding`, `Social`, and `Profile`/`Settings` (`Technical Diagnostics`).
- Added `KingdomAtlasCache.evictUnused()` triggered on `AppLifecycleState.paused` / `didHaveMemoryPressure()` (`atlasCachedAfterBg: 0` verified on device) and physical-size `cacheWidth`/`cacheHeight` decoding.

### Removed
- Dead legacy `_LegacyCampaignPlaceholderRemoved` / `_CampaignScreenState` widget class (`12,491` chars) from `app/lib/features/campaign/campaign_screens.dart`.

## [0.1.0] — 2026-12-23
### Added
- Phase 0 complete: environment audit, Flutter stable SDK installed at `C:\src\flutter`, Git repository initialized (`main`).
- Centralized versioned JSON configs in `config/` for all 27 official Bots & Armies, reward economy, and online progression gates.
- Downloaded official `cburnett` SVG standard chess pieces (Colin M. L. Burnett) into `app/assets/chess/standard/{white,black}/`.
- Created empty folder hierarchy for all 27 fantasy armies (no generated fantasy artwork) plus `app/assets/manifests/armies_manifest.json` and `asset_fallback_config.json`.
- Created Docker Compose stack for PostgreSQL 16, Redis 7, and backend API.
- Added complete project documentation suite (`README.md`, `ARCHITECTURE.md`, `DEVELOPMENT_PLAN.md`, `PROGRESS.md`, `ASSET_INTEGRATION.md`, `BOT_REGISTRY.md`, `REWARD_ECONOMY.md`, `FAIR_PLAY.md`, `DATABASE_SCHEMA.md`, `API_DOCUMENTATION.md`, `TESTING.md`, `SECURITY.md`, `LICENSES.md`).
- Implemented modular TypeScript + Express + Socket.IO backend with PostgreSQL schema migration (`001_initial_schema.sql`), `chess.js` rules validation, Glicko-2 ratings, economy/progression/unlock/Aetherion rules, Fair Play screening/sanctions/appeals, social/private-room APIs, and 15 passing Vitest tests.
- Implemented Flutter Android app (`com.haryx.chessascendra`) with Material 3 dark/light theme, `dartchess` rules controller, interactive chessboard, Hybrid local Isolate AI + Stockfish/Maia adapters, 27-bot campaign, practice mode, 27-army collection & fallback resolver, Drift persistence, post-game review, validated puzzles, social/profile/settings/Fair Play screens, 17 passing Flutter tests, clean `flutter analyze`, and built debug APK (`app/build/app/outputs/flutter-apk/app-debug.apk`).
- Added `kotlin.incremental=false` to `app/android/gradle.properties` to resolve Windows Kotlin incremental cache lock error.

## [0.2.0] — 2026-12-23 (UI/UX Overhaul & POCO X6 5G Testing)
### Added
- Design tokens (`design_tokens.dart`), High-Contrast accessibility mode, Reduced Motion & Animation Speed controls.
- Temporary stylized vector brand logo (`AscendraLogoMark`), Android adaptive launcher/foreground/background/monochrome/notification icons, and `config/branding_manifest.v1.json`.
- 27 complete Army visual & audio theme manifests (`config/army_themes.v1.json`) and themed chessboards.
- 10-tier permanent achievement **Relic System** (`config/relics.v1.json`, `RelicBadgeWidget`, `RelicShowcaseScreen`).
- **Profile Customization Studio** supporting all 12 piece variants per unlocked Army as profile avatars, separate from equipped chessboard/piece sets.
- Redesigned Home Lobby, Campaign Map (with scroll-to-current & compact list toggle), Dedicated King Challenge Screen (with skippable VS intro), Gameplay Screen (themed board, material advantage, Relics, large clocks), and 8-tab Army Detail screen.
- Live Socket.IO `OnlineGameplayScreen`, live Friend Search & Private Room launch, `network_security_config.xml` (cleartext allowed strictly for `127.0.0.1` / `localhost` / `10.0.2.2`), and centralized `SoundHapticsService` / `AscendraAnimationPolicy`.
- Real-device `integration_test/device_e2e_test.dart`, `UI_DESIGN_SYSTEM.md`, `COSMETICS_SYSTEM.md`, `RELIC_SYSTEM.md`, `DEVICE_TEST_REPORT.md`, and screenshot artifact `testing/screenshots/01_home_initial.png`.

### Fixed
- Real-device Dark ↔ Light `TextStyle.lerp` crash (`Failed to interpolate TextStyles with different inherit values`) by unifying `dark()`, `light()`, and `highContrast` themes under `AscendraTheme._buildTheme(...)` with regression test in `widget_test.dart`.
- Missing `tooltip: 'Settings'` accessibility label on Profile Settings button caught by UIAutomator on POCO X6 5G.
- `SplashIntroScreen` Navigator context bug (moved cleanly inside `GoRoute`).

## [0.2.1] — 2026-12-23 (Multiplayer Socket.IO E2E & APK Size Analysis)
### Added
- Permanent two-client Socket.IO E2E test (`backend/src/tests/socket_multiplayer.test.ts`) covering matchmaking, real-time moves, out-of-turn rejection, disconnect/reconnect state & clock resync, checkmate adjudication, Glicko-2 ratings, verified counters, and XP/AP ledger credits (`16/16` backend tests passing).
- Exact debug APK size breakdown and verified ARM64-only debug build (`170.30 MB` vs `207.41 MB` universal) in `DEVICE_TEST_REPORT.md`, plus documented Windows WDAC block on `--release` `gen_snapshot.exe`/`font-subset.exe`.
- Verified redesigned ARM64 APK live install on POCO X6 5G (`6165 ms` cold start, `441.3 MB` Total PSS, zero Logcat errors) and screenshot `testing/screenshots/02_redesigned_splash_onboarding.png`.

### Fixed
- VS Battle Intro dialog (`campaign_screens.dart`) now skips cleanly when tapping inside the card (not only outside).

## [0.3.0] — 2026-12-23 (CI Pipeline, Persistence, AI Upgrade & Real Audio)
### Added
- Linux GitHub Actions CI workflow (`.github/workflows/ci-android.yml`) building ARM64 release APK, Universal release APK, and Release AAB + uploading artifacts & exact sizes.
- `PostgresPersistence` (`backend/src/database/postgresPersistence.ts`) and `RedisCoordinator` (`backend/src/database/redisCoordinator.ts`) wired into `backend/src/server.ts`, plus `persistence_redis.test.ts` (`18/18` backend tests passing).
- 13 original synthesized WAV audio files (`app/assets/audio/standard/*.wav`, ~166 KB) wired to real playback via `audioplayers` inside `SoundHapticsService`.
- Upgraded `HybridLocalChessEngine` (tiered depth 1/2/3, quiescence captures, bishop pair, rook 7th rank, king safety), completed `StockfishUciAdapter` UCI command builder & `bestmove` parser, `app/test/ai_benchmark_test.dart` (`20/20` Flutter tests passing), and `AI_BENCHMARK_REPORT.md`.
- Optional `-PtestAppIdSuffix` in `app/android/app/build.gradle.kts` for non-destructive side-by-side integration testing.
