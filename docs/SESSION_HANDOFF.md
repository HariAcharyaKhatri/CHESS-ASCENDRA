# CHESS ASCENDRA — Session Handoff (Post Phase 10)

## Live Production State
- **Android Release:** **`v1.0.63`** (`universal=139,816,831` B / `versionCode=2063`, `arm64=64,253,173` B / `versionCode=4063`, `aab=115,772,169` B) — CI **`51761425153`** (`a142b85`), GREEN, `flutter analyze` `0` issues, **`149/149`** Flutter tests passed. Installed in-place (`adb install -r`) on POCO X6 5G (`26d538bd`, `lastUpdateTime=2026-12-25 14:59:15`). `Kingdoms` (`phone_phase10_home.png`) and live Campaign Conquest `Victory!` sheet vs Piko `500 Elo` (`phone_p10_result_landscape.png`) visually confirmed.
- **Website:** `https://hariacharyakhatri.github.io/CHESS-ASCENDRA/` — live on `a142b85` / `d34e8fb` (Obsidian & Emerald, Pointer-Event drag+tap+premove, outcome-specific Victory/Defeat/Draw/Abort modal, 3-category leaderboards, fixed `match:join` loop, `0` overflows across `1920..360`).
- **Backend:** `https://chess-ascendra.onrender.com` — live on `d34e8fb` (`postgresql_connected`, `redis_connected`, `botsCount: 27`, migrations `001`–`008`, fixed 220 AI ratings, durable `ensurePersisted()` register/avatar upload, deduplicated/TTL-pruned challenges, `npm audit --omit=dev: 0`).

## Quick 5-Step Owner Physical Verification (PC ↔ POCO X6 5G)
1. Open **PC browser** (hard refresh) and **POCO X6 5G (`v1.0.63`)** signed into two mutually friended accounts; verify Android `Social → Friends` shows **no duplicate incoming challenges** and `Social → Challenges` shows at most 1 live entry per sender with countdown.
2. Send a **`5+0`** challenge from PC to Android; accept on Android; confirm **both** enter the same match, both clocks show **`5:00`**, PC is **White**, Android is **Black**, and custom profile photo renders on Android.
3. On PC, test **Drag & Drop**, **Tap to Move**, and a **single Premove** while waiting for Android's reply (right-click/`Esc`/tap cancels premove).
4. Complete the game (or lose to an AI opponent) and confirm Defeat renders in **muted red (`#D76B70`)** — never green — with **`X moves`** (not `ply`), human-readable termination text, rating delta (or `AI · Fixed` for AI games), and balanced buttons.
5. Open **`Ranks`** on PC and **`Social → Ranks`** on Android; confirm all 3 categories (**Human Competitive**, **AI Competitive**, **AI Opponents (`Fixed`)**) match expected data.

## Remaining Follow-Ups
1. **P3 Polish (observed on device `phone_p10_result_landscape.png`):** Widen username slot slightly / reduce padding so `hariacharyakhatri` doesn't truncate next to `1 – 0` on narrow screens, and pass cached player avatar URL into offline Campaign result sheet.
2. **Legal Publish Details (Owner):** `legalOperatorName`, `officialSupportEmail`, `officialPrivacyContact`, `governingJurisdiction`, `effectiveDate`, `minimumAgeConfirmation`, `retentionPeriodDays` (6 of 7 docs remain `draft`; `open_source_licenses` is `published`).
3. **Future Scale / Upgrades:** Cloudflare R2 account setup past ~20k avatars (stay on PG BYTEA today); Maia-2 integration (MIT, `~22.7 MB` quantized ONNX); retire `runtime_state_sync` JSONB blob (`835,584` B relation) past hundreds of active users; upgrade from Neon Free (`512 MB`) before ~10k games (`~515.5 MB` linear projection); free SMTP password reset; COOP/COEP host eval; investigate/re-run historical `PENDING` `analysis_job` `5ff567dc` (`12-24`).
