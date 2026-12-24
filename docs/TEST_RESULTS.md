# CHESS ASCENDRA — Test Results

## Backend (Vitest + TypeScript)
- `npm run lint` (`tsc --noEmit`): PASS
- `npm run build` (`tsc` + SQL migrations copy): PASS
- `npm test`: **8/8 files, 29/29 tests PASS**
  - `socket_multiplayer.test.ts` (1)
  - `persistence_redis.test.ts` (3)
  - `chess_glicko_fairplay.test.ts` (5)
  - `friends_and_rooms.test.ts` (1)
  - `progression_economy.test.ts` (10)
  - `rules_parity_and_clocks.test.ts` (3)
  - `master_features.test.ts` (4)
  - `phase2_fixes.test.ts` (2) — 8-ply match with participant names/flags, duplicate resignation idempotency, single reward credit, automatic Normal Review job creation/claim/submit/cache reuse, username validation rules, password change/reset session invalidation, private room isolation
- `npm audit`: **0 vulnerabilities**

## Flutter (GitHub Actions Linux CI)
- Previous green run `51586313149` (`d02664d`, release `v1.0.38`): `flutter analyze` clean, **126 tests passed**.
- Phase 2 adds `app/test/phase2_fixes_test.dart` (3 regression tests for `UsernameValidator`, `MatchParticipant`, and 110-country catalog). Full CI run results updated after push.

## Real-Device Status
- `adb devices -l` showed no Android device attached over USB during Phase 2.
- Debug-signed device APK was **not** uninstalled automatically.
