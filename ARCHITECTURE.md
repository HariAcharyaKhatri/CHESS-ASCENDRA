# Chess Ascendra — Architecture

**Tagline:** Defeat. Unlock. Ascend.  
**Package ID:** `com.haryx.chessascendra`  
**Platform:** Native Android (Flutter/Dart) + Modular TypeScript Backend

## High-Level Topology

```text
+-----------------------------------------------------------------------+
|                       Android Client (Flutter)                        |
|  Material 3 Design System | Riverpod | GoRouter | Drift (SQLite)      |
|  flutter_secure_storage | dartchess | Modular Piece Asset Resolver    |
|  Human-Like Engine Interface (Hybrid: Maia Adapter + Stockfish/Minimax)|
+---------------------------+-------------------------------------------+
                            | HTTPS (REST) + WSS (Socket.IO)
                            v
+-----------------------------------------------------------------------+
|                   Backend API (Node.js + TypeScript)                  |
|  Express/Modular Services | Socket.IO Realtime Gateway | chess.js     |
|  Glicko-2 Rating Engine | Reward Ledger | Progression Gate Enforcer   |
|  Matchmaking & Presence | Friends & Private Rooms | Fair Play Service |
+-------------+----------------------------------+----------------------+
              |                                  |
              v                                  v
+-----------------------------+    +------------------------------------+
| PostgreSQL 16 (Authoritative)|   | Redis 7 (Queues, Locks, Presence)  |
| Users, Matches, Moves, XP/AP|    | Matchmaking, Clock Sync, Pub/Sub   |
| Ledger, Ownership, FairPlay |    +------------------------------------+
+-----------------------------+
```

## Repository Structure

```text
CHESS ASCENDRA/
  app/                      Flutter Android app (com.haryx.chessascendra)
    assets/
      chess/standard/       Official cburnett SVG placeholders (12 files)
      chess/armies/         27 empty army directories ready for owner art
      boards/ icons/ audio/ bots/ manifests/
    lib/
      core/                 Theme, routing, constants, config loaders, utils
      data/                 Drift SQLite database, repositories, API client
      domain/               Chess engine rules, bot registry, progression,
                            economy, army unlock logic, Fair Play models,
                            modular AI interface (Stockfish/Maia/fallback)
      features/             Home, Play, Gameplay, Campaign, Practice,
                            Pass & Play, Online, Friends, Private Rooms,
                            Armies, Collection, Inventory, Challenges,
                            Achievements, Leaderboards, Puzzles, Review,
                            Profile, Settings, Fair Play Reports & Appeals
      shared/               Chessboard widget, piece resolver, clocks, UI
    test/                   Unit, widget, and progression tests
  backend/                  Node.js + TypeScript authoritative server
    src/
      config/               Versioned config loader + env validation
      database/             PostgreSQL migrations + pool + repositories
      modules/
        auth/               JWT + Firebase Auth adapter + guest/session
        users/              Profiles, player IDs, search
        bots/               Registry + campaign progression
        armies/             Ownership, equipping, 3-path unlock engine
        economy/            XP/AP integer ledger, idempotent rewards
        chess/              Server-side move validation & PGN/FEN
        matches/            Server-authoritative match lifecycle & clocks
        ratings/            Glicko-2 competitive rating system
        matchmaking/        Redis-backed queues by time category
        social/             Friends, requests, blocks, private rooms
        fairplay/           Detection signals, holds, investigations, appeals
        challenges/         Daily/weekly/monthly verified challenges
        achievements/       Achievements & titles (Godslayer, etc.)
        leaderboards/       Ranked leaderboards (excluding banned accounts)
        tournaments/        Extensible Arena/Swiss/Knockout foundation
        notifications/      FCM adapter + in-app inbox
      realtime/             Socket.IO server with auth & clock ticks
      tests/                Automated backend + economy + progression tests
  config/                   Shared versioned JSON source of truth
    bot_army_registry.v1.json
    reward_economy.v1.json
    progression_gates.v1.json
  docker-compose.yml        Local PostgreSQL + Redis + Backend stack
```

## Key Architectural Principles

1. **Authoritative Server:** All competitive ratings, verified ranked game counters, conquest victories, XP/AP balances, army ownership, Fair Play status, and account sanctions are authoritative on the backend. Offline mobile play uses local Drift records labeled provisional until verified/synced where eligible.
2. **Versioned Central Registry:** Exactly 27 bots and 27 collectible fantasy armies live in `config/bot_army_registry.v1.json` (mirrored into app assets and validated on backend startup). No King names, Army names, or ELO levels are hardcoded across UI widgets.
3. **Zero Fantasy Asset Generation / Graceful Fallback:** `PieceAssetResolver` looks up `assets/chess/armies/<armyId>/<color>/<piece>.{webp,png,svg}` via the runtime asset manifest cache and automatically falls back per piece to `assets/chess/standard/<color>/<piece>.svg`.
4. **Decoupled Chess AI:** `ChessAiEngine` defines an abstract async contract running outside the UI isolate. Implementations include:
   - `MaiaHumanPolicyAdapter` (ONNX Runtime hook — interface retained for human move-probability model)
   - `StockfishUciAdapter` (modular native Stockfish binary / FFI adapter; note GPLv3 compliance in `LICENSES.md`)
   - `HybridLocalChessEngine` (pure-Dart alpha-beta + quiescence + personality weights + opening book + controlled blunder/temperature model executing in a background Dart `Isolate` so the Android app works fully offline on every device/emulator immediately).
5. **Cosmetic Fairness:** Equipped armies affect rendering only. Legal moves, physics, hitboxes, and outcomes are strictly identical for every army.
6. **Three Independent Progressions:** One Online Competitive Overall Elo (Glicko-2 shared across timed ranked human and authoritative AI games), XP/Level (unbounded, non-spendable), and AP (integer spendable ledger).
7. **Zero Active-Game Coaching:** Hints, undo, and engine evaluation are structurally blocked in ranked online games and reward-eligible conquest sessions.
