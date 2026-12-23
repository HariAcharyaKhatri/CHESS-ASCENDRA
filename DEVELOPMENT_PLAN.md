# Chess Ascendra — Development Plan

| Phase | Scope | Status |
|---|---|---|
| Phase 0 | Environment audit, Flutter SDK setup, Git init, configs, asset scaffold, standard `cburnett` SVGs, architecture & docs | In Progress |
| Phase 1 | Core Flutter Android app (`com.haryx.chessascendra`), Material 3 design system, complete chess rules (`dartchess`), interactive board (tap + drag-and-drop), clocks, promotion/underpromotion, repetition/50-move/dead-position/timeout adjudication, Pass & Play, game history, PGN/FEN import/export | Pending |
| Phase 2 | Modular AI engine interface (`HybridLocalChessEngine` in Dart Isolate + `StockfishUciAdapter` + `MaiaHumanPolicyAdapter`), opening book, personalities, all 27 bots, sequential campaign (Rise of Kings), bot detail screens, Practice Mode (hints/undo/restart/flip/FEN position practice), engine benchmarking harness | Pending |
| Phase 3 | XP/Level/AP systems, Drift SQLite persistence, centralized 27-army collection, Army details, Inventory, Equip & Favorites, 3-path unlock logic, Online progression gate (>1500 ELO), `PieceAssetResolver` fallback pipeline | Pending |
| Phase 4 | Modular TypeScript backend, PostgreSQL schema & migrations, Redis matchmaking/locks/presence, Auth (JWT + Firebase adapter + Guest), Socket.IO multiplayer, server-authoritative chess validation & clocks, Glicko-2 ratings, verified counters, idempotent reward ledger | Pending |
| Phase 5 | Social features: player IDs, username search, friends, requests, blocking, online presence, friend challenges, private rooms & codes, notifications (FCM adapter + inbox) | Pending |
| Phase 6 | Fair Play subsystem: multi-signal screening, anti-farming checks, reward holds, investigation workflow, confirmed-cheat sanctions & rollbacks, opponent compensation, player reports, appeals | Pending |
| Phase 7 | Post-game review & AI coaching (eval graph, classifications, accuracy, best move, arrows, opening ID, PGN/FEN export) + Puzzles & Training (validated tactical puzzles, puzzle rating, streak, openings, endgames, checkmate patterns, beginner tutorials) | Pending |
| Phase 8 | Leaderboards, Achievements & titles (`Godslayer`, `Ascendant`, `Eternal Veteran`, `Absolute Sovereign`), Daily/Weekly/Monthly Challenges, extensible Tournaments (Arena/Swiss/Knockout) | Pending |
| Phase 9 | Security & performance audit, linting, full test suites, Android debug APK build, release AAB configuration, emulator verification, docs & Git commits | Pending |
