# Chess Ascendra — AI Architecture & Calibration Benchmark Report

**Last Updated:** 2026-12-23  
**Disclaimer:** Configured Bot ELO values (100–3200) are **target difficulty labels**, NOT empirically certified FIDE/Lichess human ratings.

## Active Engine Stack

1. **`HybridLocalChessEngine` (Working Offline Default — Pure Dart Isolate)**
   - Runs strictly outside the Flutter UI thread via `Isolate.run(...)`.
   - Differentiates all 27 official bots via:
     - **Tiered Search Depth:** 100–800 ELO (`depth 1`), 1000–1700 ELO (`depth 2`), 1800–3200 ELO (`depth 3` with quiescence capture extension).
     - **Evaluation:** Piece values + center control + pawn advancement + bishop pair (+32 cp) + rook 7th rank (+22 cp) + castled king safety (+30 cp) + mobility + personality weights.
     - **Humanization:** Opening book depth scaling, controlled blunder pools (wider/deeper for novice bots), inaccuracy sampling, softmax temperature, and realistic think-time ranges.
   - **Estimated Practical Strength Ceiling:** Club-level tactical awareness (~1200–1600 practical strength on depth 3 local pure-Dart search — strong differentiation between novice 100 ELO and top-tier 3200 ELO, while true 2400–3200 superhuman strength requires the native Stockfish adapter!).

2. **`StockfishUciAdapter` (Protocol Framing Complete — Binary Optional)**
   - Exact UCI command builder (`Threads`, `Hash`, `Skill Level`, `UCI_LimitStrength`, `UCI_Elo`, `position`, `go movetime depth`) and `bestmove` parser implemented and unit-tested (`app/test/ai_benchmark_test.dart`).
   - Native binary NOT bundled by default to avoid unverified binary redistribution and preserve transparent GPL-3.0 licensing compliance (`LICENSES.md`).

3. **`MaiaHumanPolicyAdapter` (Modular ONNX Hook)**
   - Clean interface retained for Maia human move-probability inference once licensed ONNX Runtime weights are supplied by the owner.

## Calibration Test Suite
- Run `flutter test test/ai_benchmark_test.dart` to verify `StockfishUciAdapter` UCI command generation/parsing and head-to-head playing strength separation (Aetherion vs Mochi).
- Full empirical calibration requires playing round-robin matches against fixed Stockfish/Maia reference ratings once native binaries are installed.
