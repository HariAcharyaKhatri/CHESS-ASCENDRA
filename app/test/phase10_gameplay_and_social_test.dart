import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/shared/widgets/post_game_result_modal.dart';
import 'package:chess_ascendra/core/theme/design_tokens.dart';

void main() {
  group('Phase 10 — Human-Readable Termination Copy & Obsidian Palette', () {
    test('formats termination reasons cleanly from player perspective', () {
      expect(formatTerminationReason('resignation', isDraw: false, isWin: false), 'You resigned');
      expect(formatTerminationReason('resignation', isDraw: false, isWin: true), 'Your opponent resigned');
      expect(formatTerminationReason('timeout', isDraw: false, isWin: false), 'You lost on time');
      expect(formatTerminationReason('timeout_insufficient_material', isDraw: true, isWin: false),
        'Draw on time · insufficient mating material');
      expect(formatTerminationReason('checkmate', isDraw: false, isWin: false, neutral: true), 'Checkmate');
      expect(formatTerminationReason('checkmate', isDraw: false, isWin: true), 'You won by checkmate');
      expect(formatTerminationReason('disconnect_timeout', isDraw: false, isWin: true), 'Opponent disconnected');
      expect(formatTerminationReason('disconnect_timeout', isDraw: true, isWin: false), 'Draw by disconnection');
      expect(formatTerminationReason('seventy_five_move_rule', isDraw: true, isWin: false), 'Draw by move rule');
      expect(formatTerminationReason('stalemate', isDraw: true, isWin: false), 'Draw by stalemate');
      expect(formatTerminationReason('threefold_repetition', isDraw: true, isWin: false), 'Draw by repetition');
      expect(formatTerminationReason('ai_engine_unavailable', isDraw: false, isWin: false, isAbort: true),
          'Game interrupted by server engine. No rating change.');
      expect(formatTerminationReason('ai_engine_timeout', isDraw: false, isWin: false, isAbort: true),
          'Game interrupted by server engine. No rating change.');
      expect(formatTerminationReason('disconnect_abort', isDraw: false, isWin: false, isAbort: true),
        'Game aborted due to disconnection. No rating change.');
      expect(formatTerminationReason('aborted', isDraw: false, isWin: false, isAbort: true),
          'Game aborted. No rating change.');
      expect(formatTerminationReason('readiness_timeout', isDraw: false, isWin: false, isAbort: true),
          'Game aborted before play began');
    });

    test('Ascendra Emerald tokens expose distinct victory and defeat semantics', () {
      expect(AscendraColors.bgDark.toARGB32(), 0xFF081419);
      expect(AscendraColors.surfaceDark.toARGB32(), 0xFF112329);
      expect(AscendraColors.primaryBlue.toARGB32(), 0xFF18B981);
      expect(AscendraColors.danger.toARGB32(), isNot(equals(AscendraColors.success.toARGB32())));
    });
  });
}
