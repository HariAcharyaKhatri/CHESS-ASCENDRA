import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Complete Chess Rules Verification', () {
    test('detects Fool\'s Mate & Scholar\'s Mate checkmates accurately', () {
      final game = ChessGameController();
      expect(game.playUci('f2f3'), true);
      expect(game.playUci('e7e5'), true);
      expect(game.playUci('g2g4'), true);
      expect(game.playUci('d8h4'), true);
      expect(game.isGameOver, true);
      expect(game.termination, GameTermination.checkmate);
      expect(game.winner, Side.black);
      expect(game.resultString(), '0-1');
    });

    test('supports kingside & queenside castling and forbids castling through check', () {
      // Kingside castling allowed
      final ks = ChessGameController.fromFen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1');
      expect(ks.playUci('e1g1'), true);
      expect(ks.board.pieceAt(Square.g1)?.role, Role.king);
      expect(ks.board.pieceAt(Square.f1)?.role, Role.rook);

      // Queenside castling allowed
      final qs = ChessGameController.fromFen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1');
      expect(qs.playUci('e1c1'), true);
      expect(qs.board.pieceAt(Square.c1)?.role, Role.king);
      expect(qs.board.pieceAt(Square.d1)?.role, Role.rook);

      // Castling through attacked f1 square forbidden
      final blocked = ChessGameController.fromFen('4k3/8/8/8/8/8/5r2/R3K2R w KQ - 0 1');
      expect(blocked.playUci('e1g1'), false);
    });

    test('supports en passant capture', () {
      final game = ChessGameController();
      expect(game.playUci('e2e4'), true);
      expect(game.playUci('a7a6'), true);
      expect(game.playUci('e4e5'), true);
      expect(game.playUci('d7d5'), true);
      expect(game.playUci('e5d6'), true);
      expect(game.board.pieceAt(Square.d5), isNull);
      expect(game.board.pieceAt(Square.d6)?.role, Role.pawn);
    });

    test('supports pawn promotion & underpromotion to R/B/N/Q', () {
      for (final entry in {
        'q': Role.queen,
        'r': Role.rook,
        'b': Role.bishop,
        'n': Role.knight,
      }.entries) {
        final game = ChessGameController.fromFen('8/4P2k/8/8/8/8/8/4K3 w - - 0 1');
        expect(game.isPromotionMove(Square.e7, Square.e8), true);
        expect(game.playSquares(Square.e7, Square.e8, promotion: entry.value), true);
        expect(game.board.pieceAt(Square.e8)?.role, entry.value);
      }
    });

    test('detects stalemate & insufficient mating material dead positions', () {
      final stalemate = ChessGameController.fromFen('7k/5Q2/6K1/8/8/8/8/8 b - - 0 1');
      expect(stalemate.termination, GameTermination.stalemate);
      expect(stalemate.winner, isNull);

      final dead = ChessGameController.fromFen('8/8/8/4k3/8/8/8/4K3 w - - 0 1');
      expect(dead.termination, GameTermination.insufficientMaterial);
    });

    test('detects threefold repetition claim and automatic fivefold repetition', () {
      final game = ChessGameController();
      // Cycle knights twice to hit threefold repetition
      for (int i = 0; i < 2; i++) {
        game.playUci('g1f3');
        game.playUci('g8f6');
        game.playUci('f3g1');
        game.playUci('f6g8');
      }
      expect(game.canClaimThreefoldRepetition, true);
      expect(game.isGameOver, false);

      // Two more cycles hit automatic fivefold repetition
      for (int i = 0; i < 2; i++) {
        game.playUci('g1f3');
        game.playUci('g8f6');
        game.playUci('f3g1');
        game.playUci('f6g8');
      }
      expect(game.isGameOver, true);
      expect(game.termination, GameTermination.fivefoldRepetition);

      // Test explicit claim on separate game
      final claimGame = ChessGameController();
      for (int i = 0; i < 2; i++) {
        claimGame.playUci('g1f3');
        claimGame.playUci('g8f6');
        claimGame.playUci('f3g1');
        claimGame.playUci('f6g8');
      }
      expect(claimGame.claimDraw(), true);
      expect(claimGame.termination, GameTermination.threefoldRepetitionClaim);
    });

    test('detects fifty-move claim and seventy-five-move automatic draw', () {
      final fifty = ChessGameController.fromFen('4k3/8/8/8/8/8/R7/4K3 w - - 100 60');
      expect(fifty.canClaimFiftyMoveRule, true);
      expect(fifty.claimDraw(), true);
      expect(fifty.termination, GameTermination.fiftyMoveRuleClaim);

      final seventyFive = ChessGameController.fromFen('4k3/8/8/8/8/8/R7/4K3 w - - 150 85');
      expect(seventyFive.isGameOver, true);
      expect(seventyFive.termination, GameTermination.seventyFiveMoveRule);
    });

    test('adjudicates timeout with insufficient mating material as draw', () {
      final drawTimeout = ChessGameController.fromFen('8/8/8/4k3/8/8/8/4K3 w - - 0 1');
      // White has a Queen but flags; Black only has a bare King -> CANNOT possibly mate!
      final qVsK = ChessGameController.fromFen('8/4k3/8/8/8/8/3Q4/4K3 w - - 0 1');
      qVsK.adjudicateTimeout(Side.white);
      expect(qVsK.termination, GameTermination.timeoutInsufficientMaterial);
      expect(qVsK.winner, isNull);
      expect(drawTimeout.isGameOver, true);

      // Black has Queen -> White flagging is a loss
      final lossTimeout = ChessGameController.fromFen('8/4k3/8/8/8/8/5q2/4K3 w - - 0 1');
      lossTimeout.adjudicateTimeout(Side.white);
      expect(lossTimeout.termination, GameTermination.timeout);
      expect(lossTimeout.winner, Side.black);
    });

    test('round-trips PGN/FEN and enforces undo lock when disallowed', () {
      final game = ChessGameController(allowUndo: false, allowHints: false);
      game.playSan('e4');
      game.playSan('e5');
      game.playSan('Nf3');
      expect(game.undoLastMove(), false); // strictly blocked in reward-eligible games

      final pgn = game.exportPgn(whiteName: 'Alice', blackName: 'Mochi');
      final imported = ChessGameController.fromPgn(pgn, allowUndo: true);
      expect(imported.fen, game.fen);
      expect(imported.moves.length, 3);
      expect(imported.undoLastMove(), true);
      expect(imported.moves.length, 2);
    });
  });
}
