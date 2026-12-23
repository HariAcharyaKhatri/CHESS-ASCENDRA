# Chess Ascendra — Progress Tracker

**Last Updated:** 2026-12-23  
**Current Phase:** Phases 0–4 foundation complete, verified, and Android debug APK built

## Environment Audit
- **OS:** Windows (PowerShell 5.1)
- **Java:** OpenJDK 17.0.21.1 (Temurin)
- **Android SDK:** `C:\Users\harik\AppData\Local\Android\Sdk` (API 34, 35, 36; Build-Tools 34.0.0, 35.0.0, 36.0.0; CMake 3.22.1; emulator `Pixel_7_API_35`)
- **Node.js / npm:** v24.19.0 / 11.17.0
- **Python:** 3.12.3
- **Git:** 2.56.0.windows.2 (initialized on `main`; awaiting `user.name`/`user.email` & `gh auth login` to commit and push)
- **Flutter SDK:** Flutter 3.50.4 (stable), Dart 3.14.4 installed at `C:\src\flutter`
- **Docker / PostgreSQL / Redis:** Not installed locally (`docker-compose.yml` & SQL migration `001_initial_schema.sql` included; backend runs cleanly in in-memory dev/test mode without Docker)

## Completed
- [x] **Phase 0:** Environment audit, Flutter stable SDK installed, Git initialized, `.gitignore`, versioned configs (`config/bot_army_registry.v1.json`, `config/reward_economy.v1.json`, `config/progression_gates.v1.json`), 12 official `cburnett` standard SVGs downloaded, 27 empty fantasy army folders (zero generated fantasy artwork), `armies_manifest.json`, `asset_fallback_config.json`, `docker-compose.yml`, 14 root markdown docs
- [x] **Phase 1 (Android Core):** Flutter Android app (`com.haryx.chessascendra`, label `Chess Ascendra`, `minSdk 24`), Material 3 charcoal & royal-gold dark/light theme, complete `dartchess` chess rules controller (castling, en passant, promotion/underpromotion, 3-fold/5-fold repetition, 50-move/75-move, dead positions, timeout + FIDE Art. 6.9 insufficient mating material, resignation, draw offers/claims, FEN/PGN/SAN/UCI), interactive chessboard (tap + drag-and-drop, legal/last/check highlights, board flip, coordinates, promotion picker, review arrows), Pass & Play (offline, auto/manual rotate, clocks), Game History
- [x] **Phase 2 (AI & Campaign):** Modular `ChessAiEngine` interface (`MaiaHumanPolicyAdapter`, `StockfishUciAdapter`, working `HybridLocalChessEngine` executing in background Dart `Isolate` with opening book, personalities, controlled blunders/temperature, human think time, `EngineBenchmarkHarness`), Rise of Kings sequential campaign for all 27 bots, Bot Detail screen, Computer Practice (hints, undo, restart, custom FEN, adjustable clocks)
- [x] **Phase 3 (Progression & Collection):** Drift/SQLite local persistence + `flutter_secure_storage` token storage, unbounded XP/Level curve, integer AP arithmetic, 27-army Collection (search, sort, filter, favorites, completion %), Army Details (all 12 white & black previews, 3-path progress bars, AP/Veteran unlock, equip), online progression gate after 1500 ELO (practice-only non-retroactive), `PieceAssetResolver` per-piece fallback
- [x] **Phase 4 (Backend Foundation):** Modular TypeScript + Express + Socket.IO backend (`backend/`), complete PostgreSQL migration (`001_initial_schema.sql`), Redis-ready matchmaking architecture, JWT + `crypto.scrypt` auth (register/login/guest), server-side `chess.js` move & timeout validation, Glicko-2 ratings per time category, idempotent reward claims, XP/AP ledgers, 3-path army unlock & Aetherion final boss titles (`Godslayer`, `Ascendant`, `Eternal Veteran`, `Absolute Sovereign`), zero percentage win-rate rule
- [x] **Phase 5 (Social Foundation):** Player IDs, username search, friend requests/accept/reject/remove/block, online presence, private rooms (casual by default), leaderboards (excluding banned accounts), notifications, UI tabs
- [x] **Phase 6 (Fair Play Foundation):** Multi-signal screening (`screenMatchForFairPlay`), anti-farming rules (no weighted game credits, no daily cap, genuine short checkmates allowed), reward holds, investigation workflow, confirmed-cheat ban + XP/AP/army revocation + rating rollback + opponent compensation, reports & appeals endpoints & UI
- [x] **Phase 7 (Review & Puzzles Foundation):** Post-game review (`GameReviewService` eval graph, classifications, accuracy, best move arrow, opening ID, PGN/FEN copy — blocked in active ranked games), validated tactical puzzles & beginner tutorials
- [x] **Phase 8 (Competitive Foundation):** Challenges, Achievements, Tournament schema/API foundation (Arena/Swiss/Knockout)
- [x] **Build Verification:** Debug APK built cleanly (`app/build/app/outputs/flutter-apk/app-debug.apk`), `kotlin.incremental=false` added to `app/android/gradle.properties` for Windows NTFS cache stability

## Pending / Remaining External Work
- [ ] GitHub push (`gh auth login`, repo URL or name/visibility, Git `user.name` & `user.email`)
- [ ] Test live app run on `Pixel_7_API_35` Android emulator
- [ ] Wire live Android online chessboard screen directly to Socket.IO room events end-to-end against running backend
- [ ] Owner-supplied custom fantasy piece artwork (27 armies × 12 pieces)
- [ ] Full PostgreSQL + Redis repository adapters wired into `server.ts` alongside `inMemoryStore` (schema & `migrate.ts` are ready)
- [ ] Firebase Auth & FCM production credentials
- [ ] Release keystore & Play Store signing config for release AAB (do not commit keystores)
- [ ] Stockfish native binary (review GPL-3.0 obligations in `LICENSES.md`) & licensed Maia ONNX weights + empirical ELO calibration runs

## Test & Build Status
- **Backend Type-Check & Build:** PASS (`tsc --noEmit`, `tsc -p tsconfig.json`)
- **Backend Tests (Vitest):** **15/15 PASS**
- **Flutter Static Analysis (`flutter analyze`):** **No issues found**
- **Flutter Tests (`flutter test`):** **17/17 PASS**
- **Android Debug APK (`flutter build apk --debug`):** **PASS** (`app/build/app/outputs/flutter-apk/app-debug.apk`)
