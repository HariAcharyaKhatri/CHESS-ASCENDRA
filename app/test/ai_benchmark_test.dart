import 'dart:io' as io;
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('StockfishUciAdapter generates exact UCI commands & parses bestmove', () {
    final cfg = AppRegistryConfig.parseFromJsonStrings(
      registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
      economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
      gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
      manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
    );

    final aetherion = cfg.bots.last;
    final cmds = StockfishUciAdapter.buildUciCommands(
      fen: Chess.initial.fen,
      uciHistory: const ['e2e4', 'e7e5'],
      bot: aetherion,
    );
    expect(cmds.any((c) => c.contains('Skill Level value 20')), true);
    expect(cmds.any((c) => c.contains('UCI_LimitStrength value false')), true);
    expect(StockfishUciAdapter.parseBestMove('bestmove g1f3 ponder b8c6'), 'g1f3');
    expect(StockfishUciAdapter.parseBestMove('bestmove e7e8q'), 'e7e8q');
  });

  test('Higher-tier bot (Aetherion) consistently outperforms novice bot (Mochi) head-to-head', () async {
    final cfg = AppRegistryConfig.parseFromJsonStrings(
      registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
      economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
      gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
      manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
    );

    final mochi = cfg.bots.first; // 100 ELO
    final aetherion = cfg.bots.last; // 3200 ELO
    const engine = HybridLocalChessEngine();

    int aetherionEvalAdvantage = 0;
    const games = 2;
    for (int g = 0; g < games; g++) {
      final ctrl = ChessGameController();
      for (int ply = 0; ply < 24 && !ctrl.isGameOver; ply++) {
        final isWhite = ctrl.turn == Side.white;
        final aethIsWhite = g == 0;
        final activeBot = (isWhite == aethIsWhite) ? aetherion : mochi;
        final mv = await engine.chooseMove(
          fen: ctrl.fen,
          uciHistory: ctrl.uciMoves,
          bot: activeBot,
        );
        expect(mv, isNotNull);
        expect(ctrl.playUci(mv!.uci), true);
      }
      final whiteEval = evaluatePositionCentipawns(ctrl.position);
      aetherionEvalAdvantage += (g == 0) ? whiteEval : -whiteEval;
    }

    // Assert strong tier achieved a clear positive cumulative evaluation vs 100 ELO
    expect(aetherionEvalAdvantage, greaterThan(0));
  });
}
