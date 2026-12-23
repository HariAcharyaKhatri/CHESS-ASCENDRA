# Chess Ascendra — Changelog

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
