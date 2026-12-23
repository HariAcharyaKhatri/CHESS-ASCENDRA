# Chess Ascendra — Brilliant Move Classification System

## Overview
Chess Ascendra includes an original post-game move classification system (`app/lib/domain/analysis/game_review_service.dart`) with 12 distinct tiers and transparent analysis source reporting.

> **Honest Engine Disclosure:** Native Stockfish MultiPV analysis is not yet bundled in the Android binary. Current post-game analysis runs pure-Dart `hybrid_local_depth3` search (fixed depth 3 + quiescence, zero blunder temperature) off the UI isolate via `Isolate.spawn` with streaming progress and immediate cancellation on exit. Every analyzed move explicitly records `analysisSource: 'hybrid_local_depth3'`.

## Classification Tiers

| Tier | Badge | Color | Rule Summary |
|---|---|---|---|
| **Brilliant** | `!!` | `#1ECAD3` (Turquoise) | Sound material sacrifice (`>= 100 cp` net offered against opponent's best immediate capture), minimal win% drop (`<= 2.0%`), `>= 3` legal moves, not book, deep reply verification (depth-3 reply + depth-2 follow-up) staying strong (`>= -30 cp` or forced mate), and clear gap over alternatives. |
| **Great** | `!` | `#43B0F1` | Minimal win% drop (`<= 2.0%`) and the only continuation keeping a decisive gap (`>= 12.0%` win%) over the second-best move. |
| **Best** | `★` | `#56C271` | Matches the top engine candidate. |
| **Excellent** | `◎` | `#7FD18E` | Non-top move with `<= 2.0%` win% drop. |
| **Good** | `✓` | `#A0D5A6` | `<= 5.0%` win% drop. |
| **Book** | `B` | `#C29B6B` | Recognized opening book move (excluded from accuracy mean). |
| **Inaccuracy** | `?!` | `#F3C94A` | `5.0% < winLoss <= 10.0%`. |
| **Mistake** | `?` | `#F2994A` | `10.0% < winLoss <= 20.0%`. |
| **Blunder** | `??` | `#EF5350` | `winLoss > 20.0%`. |
| **Missed Opportunity** | `⊗` | `#FF7043` | Top move had `>= 18.0%` win% gap and played move lost `>= 12.0%` win%. |
| **Forced Move** | `→` | `#8FA3B5` | Only 1 legal move in position (excluded from accuracy mean & Brilliant). |
| **Checkmate** | `#` | `#F7C971` | Delivers checkmate (non-sacrificing checkmate; sacrificial mate is classified `Brilliant`). |

## Configurable Thresholds (`BrilliantMoveConfig`)
- `minMaterialSacrificeCp`: `100`
- `maxWinLossPct`: `2.0`
- `minAfterEvalForMoverCp`: `-30`
- `minGapOverAlternativeWinPct`: `6.0`
- `minLegalMoves`: `3`
- `missedOppGapWinPct`: `18.0`
- `missedOppLossWinPct`: `12.0`

## Accuracy Formula (Lichess Win% Curve)
- `win% = 50 + 50 * (2 / (1 + exp(-0.00368208 * cp)) - 1)`
- `moveAccuracy = clamp(103.1668 * exp(-0.04354 * (winBefore - winAfter)) - 3.1669, 0, 100)`
- Side accuracy is the mean of eligible White/Black moves (excluding Book and Forced moves).

## Fair Play Lock
Calling `GameReviewService.analyzeGame`, `analyzeGameAsync`, or `analyzeGameStream` with `isActiveRankedGame: true` throws `StateError`. No engine evaluations, classifications, or hints are ever surfaced during active ranked play.

## UI Integration
- **Game Review Screen:** Tap any move card to open the detail bottom sheet with pre-move mini-board, arrow, turquoise `!!` badge, evaluation swing, net material sacrifice, principal variation continuation, top alternatives, and `analysisSource`.
- **Summary Table:** Displays per-side White and Black counts for Brilliant, Great, Best, Excellent, Good, Book, Inaccuracy, Mistake, Blunder, Missed Opportunity, and Forced Move.
- **Profile Stats:** Persists cumulative reviewed `Brilliant (!!)` and `Great (!)` counts.
