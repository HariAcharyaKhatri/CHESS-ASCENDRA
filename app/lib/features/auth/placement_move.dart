import '../../domain/chess/chess_game_controller.dart';

/// Validate locally for feedback only. The server still scores the answers.
bool isLegalPlacementMove(String fen, String uci) {
  try {
    return ChessGameController(initialFen: fen).playUci(uci);
  } catch (_) {
    return false;
  }
}
