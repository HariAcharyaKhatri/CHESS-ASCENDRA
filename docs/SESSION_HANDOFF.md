# CHESS ASCENDRA — Session Handoff (Post Phase 4)

## Live Production State
- **Android Release:** `v1.0.47` (`universal=2047` / 138.6 MB, `arm64=4047` / 63.4 MB, AAB 114.6 MB) — CI `51619926492` (`bd0561a`).
- **Website:** `https://hariacharyakhatri.github.io/CHESS-ASCENDRA/` (React + TS + Vite + Stockfish 18 Lite single-thread WASM + MIT Chess-Review modules + shared legal policies + APK download portal).
- **Backend:** `https://chess-ascendra.onrender.com` (Render Free, Neon PostgreSQL migrations `001`–`004`, Upstash Redis TLS).
- **Database:** `11,952,128` B (11.40 MB), `220` active AI identities, `880` initialized AI rating slots, exact 5-bot pilot verified.

## Pending Owner Decisions Before Publishing Final Legal Policies
1. Legal operator name
2. Official support email & privacy contact email
3. Governing jurisdiction
4. Effective date
5. Minimum age & parental consent text confirmation
6. Exact retention period days for anonymized competitive records & security logs

Once provided, update `config/legal_documents.v1.json`, change `publicationStatus` from `draft` to `published`, push, and versioned acceptance will enforce cleanly on Android & Web without interrupting active games.

## Suggested Next Steps
1. Perform live spoken-audio Voice Chess clarification tests on POCO X6 5G (say `"Bishop D2"`, then escape with `"Knight F3"` or `"cancel"`).
2. Play a live Android ↔ Website ranked match and verify cross-platform rating/PGN/review-cache sync.
3. Capture & visually inspect screenshots of the new web pages (desktop + mobile) and Android `v1.0.47` Legal/Settings/Graphite & Sage screens.
4. Optional future upgrades: move website to Cloudflare Pages/Vercel free tier if COOP/COEP multithread Stockfish WASM is desired; evaluate optional downloadable Maia model; connect free-tier transactional SMTP for password reset delivery.
