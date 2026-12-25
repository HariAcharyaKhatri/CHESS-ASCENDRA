# CHESS ASCENDRA — Master Requirements Tracker (Phase 6)

| ID | Area | Requirement | Priority | Status |
|---|---|---|---|---|
| P0-1 | Security & Data Integrity | SEC-1..SEC-5, migration `005` (`users_status_check` allows `'deleted'`), `requireAuth` rejects deleted/banned users, SVG upload blocked, EXIF stripped | P0 | DEPLOYED & VERIFIED (Render + Neon) |
| P0-2 | Mandatory Login Online Play | Logged-out Play Online redirects to `/login?next=/play&tc=<tc>&mode=<mode>` preserving destination, time control & mode; server-side auth enforced | P0 | DEPLOYED & PLAYWRIGHT-VERIFIED |
| P0-3 | Human-First Auto Matchmaking | Bullet 5s, Blitz 10s, Rapid 15s, Classical 30s -> atomic dequeue & automatic `matchmaking:ai_matched` inside `/play` (no repeat AI); `Human Only` toggle disables fallback | P0 | DEPLOYED & LIVE-VERIFIED (`5.475s` Bullet) |
| P1-1 | Subtle 2.1D Cross-Platform UI | Unified Midnight Slate & Emerald palette (`#191E25`, `#13171D`, `#242C35`, `#2C3540`, `#397C59`, `#70B58B`, `#C8AB72`), selective raised primary buttons, flat secondary controls | P1 | DEPLOYED (`v1.0.53` + Pages) |
| P1-2 | Symbol-Only Logo & Variants | Zero text inside launcher/favicon/header/splash symbol; transparent master, light, dark, monochrome PNG+SVG, adaptive icon safe zone (68%), notification icon | P1 | DEPLOYED (`v1.0.53` + Pages) |
| P1-3 | Simplified Web Navigation | 8 primary + 5 secondary nav items; `"Play Computer (220 AI)"` removed from Quick Start, nav, and Play Online; `/computer` redirects to `/play`; AI records preserved | P1 | DEPLOYED & TESTED (`phase6.test.ts`) |
| P1-4 | SVG Country Flags + Tooltips | 110 `flag-icons` (MIT) SVGs on Web + Android (`flutter_svg`), desktop hover/focus & mobile tap full country name tooltips, neutral globe for `UN` | P1 | DEPLOYED & PLAYWRIGHT-VERIFIED |
| P1-5 | Custom Profile Photos | Interactive square crop/zoom/drag circular modal; server `sharp` validation, EXIF/GPS strip, SVG block, WebP `256×256` (`<=40 KB`) + `64×64` (`<=12 KB`) in isolated `user_avatars` table (`006`); `AvatarStorageProvider` seam ready for R2 | P1 | DEPLOYED & LIVE-VERIFIED (`7.9 KB` + `748 B`) |
| P1-6 | PGN/FEN-Only Analysis | Removed Chess.com & Lichess username imports from `GameReviewPage` & `AnalysisPage` (separate `Chess-Review` repo untouched); native PGN/FEN copy/upload/export retained | P1 | DEPLOYED & TESTED (`phase6.test.ts`) |
| P2-1 | 3-Mode Stockfish Engine | `Quick` (bundled Lite `7.29 MB`, d10–12), `Full` (lazy CORS unpkg Full NNUE `~113 MB`, CacheStorage, d22, MultiPV 2, Lite fallback), `Maximum` (d30+, Stop/config). Never loaded on homepage | P2 | DEPLOYED (Pages) |
| P2-2 | Lightweight 3D Kingdoms | GPU-composited CSS 3D tilt, floating crown crest, golden dashed campaign SVG path, relic sweep sheen (Web) + `KingdomDepthEntrance` Flutter transform (Android); reduced-motion paused | P2 | DEPLOYED (`v1.0.53` + Pages) |
| P2-3 | Voice Chess Safety | Mic OFF by default, `isUntimed || base > 600s`, no auto-TTS, `4ab57c1` Vosk `SIGABRT` fix preserved | P0 | DEPLOYED (`v1.0.53`) |
| P3-1 | Ad-Free & Zero-Cost Policy | `advertisementsEnabled = false`, `reviewAccessMode = FREE`, zero ad SDKs/paid services | P3 | DEPLOYED |
| BLK-1 | Final Legal Publish | Operator name, support email, privacy contact, governing jurisdiction, effective date, retention days | P1 | BLOCKED (Owner confirmation) |
| BLK-2 | R2 Bucket / COOP-COEP / SMTP | Cloudflare R2 account auth (for >~20k avatars), multithread WASM hosting headers, free transactional SMTP | P3 | BLOCKED (Owner / free-tier limits) |
