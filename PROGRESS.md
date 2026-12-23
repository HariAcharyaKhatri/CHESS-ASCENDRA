# Chess Ascendra — Progress Tracker

**Last Updated:** 2026-12-23  
**Current Milestone:** Priorities 1–8 implementation + Linux GitHub Actions CI + PostgreSQL/Redis persistence + Upgraded AI + Synthesized WAV Audio + Non-destructive test workflow

## Completed
- [x] **Priority 1 (Non-Destructive Device Testing Workflow):** Added optional `-PtestAppIdSuffix=.test` support in `app/android/app/build.gradle.kts` so instrumented tests can run side-by-side without overwriting or uninstalling `com.haryx.chessascendra`. Live POCO X6 5G screenshots (`01_home_initial.png`, `02_redesigned_splash_onboarding.png`), cold start (`6165 ms`), and memory (`441.3 MB Total PSS`, `24.4 MB Native Heap`, `83.6 MB Graphics`) verified.
- [x] **Priority 2 (Linux GitHub Actions CI Pipeline):** Added `.github/workflows/ci-android.yml` (Node 22 backend lint/build/test, Flutter 3.50.4 analyze/test, zero-fantasy-art check, ARM64 release APK, Universal release APK, Release AAB, Gradle/pub/npm caching, artifact uploads + exact sizes in Step Summary, clear dev-signing notice). Bypasses local Windows WDAC/Smart App Control cleanly without disabling OS security.
- [x] **Priority 3 (Chess AI Integration & Calibration):** Upgraded `HybridLocalChessEngine` (Isolate execution, tiered depth 1/2/3, quiescence capture extension, bishop pair, rook 7th rank, king safety, personality weights, blunder/temperature humanization). Completed `StockfishUciAdapter` UCI command builder & `bestmove` parser + `MaiaHumanPolicyAdapter` hook. Added head-to-head benchmark test (`app/test/ai_benchmark_test.dart`) and `AI_BENCHMARK_REPORT.md`.
- [x] **Priority 4 (Production Backend Persistence):** Added `PostgresPersistence` (`backend/src/database/postgresPersistence.ts` — applies `001_initial_schema.sql`, seeds 27 bots/armies, hydrates & flushes atomically inside SQL transactions) and `RedisCoordinator` (`backend/src/database/redisCoordinator.ts` — distributed presence & locks with clean local fallback). Wired into `backend/src/server.ts`. Added restart-persistence & lock tests (`persistence_redis.test.ts`).
- [x] **Priority 5 (Online Multiplayer Verification):** Real two-client Socket.IO E2E test (`socket_multiplayer.test.ts`) passing: matchmaking, real-time moves, out-of-turn rejection, disconnect/reconnect state & clock resync, checkmate, Glicko-2 rating deltas, verified ranked counters, XP/AP ledger credits. Live Android `OnlineGameplayScreen` wired to Socket.IO & `network_security_config.xml`.
- [x] **Priority 6 (Premium UI & Cosmetics):** Brand vector logo (`AscendraLogoMark`), Android adaptive launcher/monochrome/notification icons, design tokens, Dark/Light/High-Contrast themes with `TextStyle.lerp` fix, 27 Army theme manifests & themed boards, 10-tier Relic system, Profile Customization Studio (12 piece variants per unlocked Army), Campaign Map, Dedicated King Challenge Screen with fixed tap-to-skip VS intro, 8-tab Army Detail.
- [x] **Priority 7 (Synthesized Audio & Haptics):** Generated **13 original lightweight WAV files** (`app/assets/audio/standard/*.wav`, ~166 KB total, zero copyrighted audio) and wired real playback via `audioplayers` (`SoundHapticsService`) respecting independent volumes, Android AudioFocus, and haptics.
- [x] **Priority 8 (Performance):** Measured debug baseline improvements (`7256 → 6165 ms` cold start, `513 → 441.3 MB` Total PSS, `43.4 → 24.4 MB` Native Heap); release AOT metrics tracked via Linux GitHub Actions CI.

## Test & Build Status
- **Backend (`tsc --noEmit`, `tsc`, Vitest):** **18/18 PASS**
- **Flutter (`flutter analyze`, `flutter test`):** **No issues found | 20/20 PASS**
- **Local Release APK/AAB:** Blocked locally by Windows Smart App Control / WDAC → **automated on Linux via `.github/workflows/ci-android.yml`!**

## Remaining External / Owner Items
- [ ] Approve HyperOS "Install via USB" prompt on POCO X6 5G to install latest APK with `audioplayers` & synthesized WAVs (plus capture live screenshots of remaining tabs)
- [ ] Owner-supplied custom artwork (27 armies × 12 pieces, King portraits, backgrounds, Relic icons, final logo, optional WAV/OGG army packs)
- [ ] Production PostgreSQL & Redis instance (`DATABASE_URL` / `REDIS_URL`), Firebase Auth/FCM credentials, and Play Store release signing keystore (never commit secrets)
- [ ] Optional GPL-3.0 Stockfish native binary & licensed Maia ONNX weights + empirical round-robin ELO calibration
