# CHESS ASCENDRA — Test Results (Phase 4)

- **Flutter Analyze (`bd0561a`, CI `51619926492`):** 0 issues.
- **Flutter Tests (`bd0561a`, CI `51619926492`):** **142 passed** (includes `phase4_voice_recovery_test.dart`, `phase3_voice_and_theme_test.dart`, `voice_parser_and_resolver_test.dart`, `rules_and_review_fixes_test.dart`).
- **Backend TypeScript + Build + Vitest (`30d6bab`, CI `51619207681` & local):** **9/9 files, 33/33 tests passed**. `npm audit`: **0 vulnerabilities**.
- **Website TypeScript + Vitest + Vite Build (`30d6bab`, CI `51619207681` & local):** **1/1 file, 4/4 tests passed**, `tsc --noEmit`: 0 errors, `dist/`: **9,236,290 B (26 files, incl. 7.29 MB Stockfish 18 Lite single-thread WASM)**, runtime `npm audit --omit=dev`: **0 vulnerabilities** (`react-router-dom@^7.18.8`).
- **Live Render E2E (`verify_live_phase4.mjs`):**
  - `GET /api/v1/health` → `200` (`postgresql_connected`, `redis_connected`)
  - `GET /api/v1/leaderboards/blitz?category=ai&limit=10` → `200` (`total: 220`, `#1 ai_0174 2530`)
  - `GET /api/v1/leaderboards/blitz?category=ai&scope=pilot` → `200` (`1:ai_0086(2400), 2:ai_0017(2000), 3:ai_0186(1600), 4:ai_0052(1200), 5:ai_0048(810)`)
  - `GET /api/v1/leaderboards/blitz` → `200` (`category: humans`, `total: 6`, `disclaimer: null`)
  - `GET /api/v1/leaderboards/blitz?category=all` → `200` (`total: 226`, disclaimer present)
  - `GET /api/v1/legal/documents` → `200` (`7` docs, `terms_of_service: draft`)
  - Disposable user register → `legal/status` (`enforceAcceptance: false`) → `legal/acceptances` (idempotent across `web` + `android`) → `DELETE /api/v1/account` (`200`, anonymized `deleted_f77094ba`) → post-delete `/auth/me` (`401`).
- **Not Executed / Honest Limits:** Real spoken-audio microphone tests on POCO X6 5G (requires user voice); live browser screenshot visual audit across every website page; live two-device Android↔Web manual game; continuous background server-side Stockfish worker (Render Free sleeps after 15m idle); multithread WASM (`SharedArrayBuffer` requires COOP/COEP headers unavailable on GitHub Pages Free); Maia model not bundled; automated email delivery disabled (no free SMTP configured).
