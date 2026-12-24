# CHESS ASCENDRA — Test Results

## Phase 2 Baseline (Deployed `v1.0.42`, commit `4ab57c1`)
- Backend Vitest: **8/8 files, 29/29 tests PASS**, `tsc --noEmit` clean, `npm audit`: **0 vulnerabilities**.
- Flutter CI run `51602752177`: `flutter analyze` clean (0 issues), **129 tests passed**.
- POCO X6 5G (`26d538bd`, `arm64-v8a`): `v1.0.42` (`versionCode 4042`) installed in-place via `adb install -r` with SHA-256 verified (`334f2440...c1d2`).

## Phase 3 Added Tests (`app/test/phase3_voice_and_theme_test.dart`)
- Time-control eligibility boundary checks (`60/120/180/300/600` ineligible; `0/601/900/1200/1800/3600` eligible; `10+0` / `10+5` false; `15+0` / `Untimed` true).
- `VoicePreferences` default ALL announcements & auto-listen OFF + legacy migration reset (`autoListenVersion: 3`, `voiceSpeechDefaultsVersion: 3`).
- Ephemeral manual consent strictly blocks both mic listening and voice TTS until `activateHandsFreeSession()` and re-blocks on `deactivateSession()`.
- Saying `"pawn"` alone at initial position returns ALL 8 legal pawns (`a2..h2`).
- Unified `"Bishop D2"`, `"BD2"`, `"B D2"`, `"Bishop to D2"`, `"Move bishop to D2"` resolve identically to `c1d2`.
- Explicit piece mismatch `"Knight H4"` with bare-square alternative `"h4"` rejects cleanly and never plays pawn `h2h4`.
- All castling aliases (`short castle`, `kingside castle`, `O-O`, `zero zero`, `oh oh`, `long castle`, `queenside castle`, `O-O-O`, `zero zero zero`, `oh oh oh`) and bare `"castle"` clarification.
- Graphite & Sage design tokens + ineligible `5+0` gameplay hides mic button completely.
- Updated superseded `VoiceControlPanel` height test in `voice_parser_and_resolver_test.dart` to verify compact Phase 3 status strip.

## Real-Audio / Human-Performed Verification Needed
- Real spoken-audio microphone tests on POCO X6 5G (accent accuracy, speech-to-move latency, Hands-Free rearming in quiet/noisy environments) require user speech on device.
