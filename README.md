# Chess Ascendra

**Defeat. Unlock. Ascend.**

A native Android competitive chess application (`com.haryx.chessascendra`) built with Flutter/Dart and a modular TypeScript backend (PostgreSQL + Redis + Socket.IO). Combines traditional competitive chess, sequential 27-boss fantasy campaign progression, human-like computer AI, 27 collectible fantasy armies (using standard `cburnett` SVG placeholders until custom artwork is provided), real-time ranked multiplayer with Glicko-2 ratings, social features, post-game analysis, puzzles, and a server-authoritative Fair Play subsystem.

## Key Highlights

- **Exact 27 Official Bots & Armies:** Mochi (100 ELO, Sprout Slimes) through Aetherion (3200 ELO, Celestial Court).
- **Zero Generated Fantasy Art:** All 27 army folders are scaffolded and empty; missing custom assets automatically fall back to the licensed standard `cburnett` SVG set.
- **Complete Chess Rules:** Castling, en passant, promotion/underpromotion, 3-fold/5-fold repetition, 50-move/75-move rules, dead positions, timeout & insufficient-material timeout draws, FEN/PGN/SAN/UCI.
- **Three Independent Progressions:** Glicko-2 online ratings (Bullet/Blitz/Rapid/Classical), unbounded non-spendable XP/Level, and integer-only spendable Ascendra Points (AP).
- **Three Army Unlock Paths:** Conquest wins, AP purchase, or Online Veteran cumulative ranked games & wins (no percentage win-rate rule).
- **Online Gates After 1500 ELO:** Bots 100–1500 playable without online games; 1600–3200 require cumulative ranked online games (practice-only until satisfied; never retroactively rewarded).
- **Fair Play & Anti-Farming:** Multi-signal screening, reward holds, investigations, confirmed-cheat bans & rollbacks, opponent compensation, and appeals.
- **No Pay-to-Win:** All 27 armies are earnable strictly through gameplay.

## Quick Start

### Prerequisites Found / Configured on This Machine
- Flutter SDK: `C:\src\flutter` (Dart bundled)
- Java: OpenJDK 17 (Temurin)
- Android SDK: `%LOCALAPPDATA%\Android\Sdk` (API 35 & 36, emulator `Pixel_7_API_35`)
- Node.js: v24.19.0 / npm 11.17.0
- Optional for local containers: Docker Desktop (for PostgreSQL 16 & Redis 7 via `docker-compose.yml`)

### Running the Android App
```powershell
cd app
C:\src\flutter\bin\flutter.bat pub get
C:\src\flutter\bin\flutter.bat test
C:\src\flutter\bin\flutter.bat build apk --debug
```

### Running the Backend
```powershell
cd backend
npm install
npm test
npm run build
# With Docker Desktop installed:
# docker compose up --build
# Without Docker (local dev in-memory mode with full API + Socket.IO):
npm run dev
```

## Documentation Index

- [ARCHITECTURE.md](ARCHITECTURE.md)
- [DEVELOPMENT_PLAN.md](DEVELOPMENT_PLAN.md)
- [PROGRESS.md](PROGRESS.md)
- [ASSET_INTEGRATION.md](ASSET_INTEGRATION.md)
- [BOT_REGISTRY.md](BOT_REGISTRY.md)
- [REWARD_ECONOMY.md](REWARD_ECONOMY.md)
- [FAIR_PLAY.md](FAIR_PLAY.md)
- [DATABASE_SCHEMA.md](DATABASE_SCHEMA.md)
- [API_DOCUMENTATION.md](API_DOCUMENTATION.md)
- [TESTING.md](TESTING.md)
- [SECURITY.md](SECURITY.md)
- [LICENSES.md](LICENSES.md)
- [CHANGELOG.md](CHANGELOG.md)
