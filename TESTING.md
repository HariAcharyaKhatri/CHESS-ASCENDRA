# Chess Ascendra — Testing Strategy & Mandatory Test Matrix

## Test Suites

1. **Flutter / Dart Tests (`app/test/`):**
   - `chess_rules_test.dart`: legal movement, check, checkmate, stalemate, kingside/queenside castling restrictions, en passant, promotion & underpromotion, threefold/fivefold repetition, 50-move/75-move rule, insufficient mating material / dead positions, timeout & timeout with insufficient mating material, FEN/PGN/SAN/UCI round-trips.
   - `progression_and_armies_test.dart`: all 18 mandatory progression, online-gate, Aetherion final boss, duplicate-reward, short checkmate, and asset fallback tests.
   - `bot_ai_test.dart`: Hybrid AI legality, deterministic blunder bounds, personality influence, non-zero think time, no UI blocking, benchmarking harness smoke test.
   - `asset_resolver_test.dart`: missing fantasy army falls back to standard `cburnett` SVG, per-piece fallback, manifest loading for all 27 armies.
   - `puzzles_and_review_test.dart`: validated puzzle solutions, move classification, evaluation graph math, active ranked game hint lock.
   - `widget_smoke_test.dart`: navigation shell (5 destinations), chessboard interaction, promotion picker, army collection filtering/search.
2. **Backend Tests (`backend/src/tests/` via Vitest):**
   - `rules_and_clock.test.ts`: independent server chess validation, timeout adjudication, timeout insufficient-material draw.
   - `glicko2.test.ts`: provisional rating updates, wins/draws/losses, category isolation.
   - `progression_economy.test.ts`: ALL mandatory progression invariants (100→1500 no online gate, 1600 gate practice-only non-retroactive, AP purchase never skips campaign, Aetherion 3 conquest wins, Veteran 10,000/3,999 fail, 10,000/4,000 pass, 20,000/4,000 pass, zero win-rate rule, duplicate reward idempotency, economy anti-inflation simulation).
   - `fair_play.test.ts`: repeated quick resignations, collusion flag, reward hold, confirmed-cheat ban + XP/AP/army revocation + rating rollback + opponent compensation + appeal submission.
   - `api_integration.test.ts`: end-to-end REST flow (auth, bot match lifecycle, army unlock, friends, private rooms, leaderboards excluding banned accounts).

## Running Tests

```powershell
# Flutter tests (from app/)
C:\src\flutter\bin\flutter.bat test

# Backend tests (from backend/)
npm test
```
