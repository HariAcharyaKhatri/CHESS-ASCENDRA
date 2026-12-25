# CHESS ASCENDRA — Session Handoff (Post Phase 15)

## Live Production State
- **Backend (`https://chess-ascendra.onrender.com`):** LIVE on `9a8d977` — `postgresql_connected`, `redis_connected`, `botsCount: 27`, `worker_threads` bot engine pool live, Neon migration `011` (`bot_move_idempotency` + active bot index) applied and verified. Unverified client replays are strictly blocked from granting trusted XP, AP, conquest wins, or Kingdom unlocks.
- **Website (`https://hariacharyakhatri.github.io/CHESS-ASCENDRA/`):** Deployed via CI `51817692557` (`27/27` tests). `CampaignPage` now plays/resumes server-authoritative campaign games and custom-FEN practice without redesigning the UI.
- **Android:** **`v1.0.81`** (`arm64VersionCode=4081`, SHA-256 `268ff3cd31b83d21bd17c452b15f047b79f8a5cb209e7f2c130420cd53fc8137`) installed in-place (`adb install -r`) on POCO X6 5G (`26d538bd`), preserving all user data. `GameplayScreen` runs authoritative campaign games online, resumes active matches, syncs server progression, and falls back gracefully to clearly-labeled offline provisional practice when disconnected.

## Remaining Trade-Offs & Follow-Ups
1. **Render Free worker count:** `/health` reports `botEngine.maxWorkers: 2` because Render container exposes >=4 host logical CPUs. Optionally set env var `BOT_ENGINE_WORKERS=1` on Render if CPU contention ever appears under load.
2. **Engine strength vs configured Elo:** server bot engine is bounded classical alpha-beta + quiescence + opening book over `chess.js` (~depth 1–2, ~1k–1.5k nodes in 280 ms). Configured Elo labels (`100`–`3200`) are progression tiers, NOT Stockfish NNUE or FIDE/CCRL-measured ratings. True high-strength server Stockfish requires paid CPU/RAM headroom (not enabled on free tier).
3. **HyperOS manual device checks (`v1.0.81`):** tap through a full Conquest win (confirm exact server XP/AP/unlock), kill & reopen mid-match to confirm resume, toggle airplane mode for offline provisional practice, test custom FEN practice, Voice Chess turn, Game Review, and Android↔Web human multiplayer.
4. **Still deferred from earlier phases:** free-tier transactional email provider for password recovery; 8 dev-only web `vitest@2.1.9`/`jsdom@25.0.1` advisories (0 runtime); Docker CLI container build check; owner review of 6 draft legal docs; optional `presence:update` live listener on web.
5. **Rollback safety:** migrations `010` and `011` are strictly additive (`IF NOT EXISTS`); `runtime_state_sync` remains intact (rollback SQL documented inside `011_campaign_protocol.sql`).
