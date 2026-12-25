# CHESS ASCENDRA — Test Results (Phase 6)

- **Backend (`539263d`):** `tsc --noEmit` (0 errors), `npm run build` (OK), **`npm test`: 10/10 files, 36/36 tests passed** (includes `phase6_avatars.test.ts` & updated `master_features.test.ts` automatic Bullet AI fallback). `npm audit`: **0 vulnerabilities**.
- **Website (`539263d`):** `tsc --noEmit` (0 errors), **`npm test`: 3/3 files, 12/12 tests passed** (`phase6.test.ts`, `reviewAndLegal.test.ts`, `classifier.test.ts`), `vite build` clean (`index-Dxulg5ks.js` `162.29 kB` / `45.58 kB` gzipped, `index-Bix7cZhJ.css` `19.60 kB` / `5.02 kB` gzipped). `npm audit --omit=dev`: **0 vulnerabilities** (`8` dev-only advisories in `vitest`/`jsdom`).
- **Android CI (`f2317ed`, Run `51737641506`):** `flutter analyze` (0 issues), **`flutter test`: 142/142 passed**, signed **`v1.0.53`** release published atomically (`CHESS-ASCENDRA-arm64.apk` `64,187,321` B, SHA-256 `c7797d28...cbf2`).
- **Live Render + Neon Phase 6 E2E (`e2e_phase6_live.mjs`):**
  - SVG upload blocked (`400`).
  - Textured `640×480` JPEG (`56,643` B) with fake EXIF GPS/Camera metadata -> **`256×256` WebP `7,900` B** (`exif: false`, `CORP: cross-origin`) + **`64×64` WebP thumb `748` B**.
  - Bullet `1+0` human-first automatic matchmaking -> `matchmaking:ai_matched` in **`5,475 ms`** (`autoFallback: true`, `isAi: true`, `Theo Tiwari`, `NP`).
  - Account deletion `200` -> avatar endpoint `404`.
- **Measured Avatar Storage Projections (`7,900 B` master + `748 B` thumb + `128 B` meta):**
  - `100` users: `0.84 MB` | `1,000` users: `8.37 MB` | `10,000` users: `83.69 MB` | `100,000` users: `836.94 MB` | `1,000,000` users: `8,369.45 MB` (~`8.17 GB`).
- **Controlled Local 100-Player Loopback Load Test (`loadtest_100_local.mjs` — zero production impact):**
  - `100` concurrent Bullet WebSocket clients (`50` live matches), paired all in `20 ms`, `100` simultaneous moves ACKed in `59 ms`.
  - Move latency: `p50: 26.02 ms`, `p95: 32.29 ms`, `p99: 33.07 ms`, `max: 33.07 ms`.
  - Memory: `+28.41 MB` RSS delta, `32.04 MB` heap used, `111.88 MB` total RSS.
- **Live GitHub Pages Playwright Audit (`https://hariacharyakhatri.github.io/CHESS-ASCENDRA/`):**
  - `360×800`, `390×844`, `768×1024`, `1280×720`, `1366×768`, `1920×1080`: `OVERFLOW_FAILURES= []`, `CONSOLE_ERRORS= []`, `FAILED_REQUESTS= []`.
  - Verified SVG flag hover tooltip (`Australia`), mandatory login redirect preserving `?next=/play&tc=15%2B10&mode=ranked`, 3D Kingdoms banner/cards, and zero external username imports or `Play Computer (220 AI)` ads.
- **Honest Limits / Not Executed:** Live browser download test of full `113 MB` `stockfish-18-single.wasm` from `unpkg` (HEAD `200` + `CORS: *` verified; Full NNUE downloads lazily in user browser only on explicit selection with Lite fallback); Android profile-photo picker UI (backend endpoints & Web cropper live, Android photo upload UI pending next iteration); spoken-audio Voice Chess mic test (requires user voice); Maia-3 not bundled; COOP/COEP multithread WASM unavailable on GitHub Pages Free; SMTP email delivery unconfigured.
