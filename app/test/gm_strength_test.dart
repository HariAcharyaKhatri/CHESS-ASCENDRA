import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:chess_ascendra/domain/models/local_bot_roster.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('local GM uses a modest 50-point Stockfish target boost', () {
    final gm = localBotForId('local-pentala-harikrishna')!.toBot();
    final commands = StockfishUciAdapter.buildUciCommands(
      fen: Chess.initial.fen, uciHistory: const [], bot: gm);
    expect(commands, contains('setoption name UCI_LimitStrength value true'));
    expect(commands, contains('setoption name Skill Level value 20'));
    expect(commands, contains('go movetime 3000'));
    final three = StockfishUciAdapter.buildUciCommands(
      fen: Chess.initial.fen, uciHistory: const [], bot: gm, gmMultiPv: 3);
    expect(three, contains('setoption name MultiPV value 3'));
    expect(commands, contains('setoption name UCI_Elo value 2650'));
    final short = StockfishUciAdapter.buildUciCommands(
      fen: Chess.initial.fen, uciHistory: const [], bot: gm, gmMoveTimeMs: 400);
    expect(short, contains('go movetime 400'));
  });
  test('non-GM bots retain their configured handicap', () {
    final bot = localBotForId('local-hari-khatri')!.toBot();
    final commands = StockfishUciAdapter.buildUciCommands(
      fen: Chess.initial.fen, uciHistory: const [], bot: bot);
    expect(commands, contains('setoption name UCI_LimitStrength value true'));
    expect(commands, contains('setoption name UCI_Elo value 1600'));
  });
}
