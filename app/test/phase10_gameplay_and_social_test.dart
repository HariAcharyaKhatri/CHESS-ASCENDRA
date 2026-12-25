import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/shared/widgets/post_game_result_modal.dart';
import 'package:chess_ascendra/core/theme/design_tokens.dart';

void main() {
  group('Phase 10 — Human-Readable Termination Copy & Obsidian Palette', () {
    test('formats termination reasons cleanly from player perspective', () {
      expect(formatTerminationReason('resignation', isDraw: false, isWin: false), 'You resigned');
      expect(formatTerminationReason('resignation', isDraw: false, isWin: true), 'Your opponent resigned');
      expect(formatTerminationReason('timeout', isDraw: false, isWin: false), 'You lost on time');
      expect(formatTerminationReason('checkmate', isDraw: false, isWin: true), 'You won by checkmate');
      expect(formatTerminationReason('stalemate', isDraw: true, isWin: false), 'Draw by stalemate');
      expect(formatTerminationReason('threefold_repetition', isDraw: true, isWin: false), 'Draw by repetition');
      expect(formatTerminationReason('readiness_timeout', isDraw: false, isWin: false, isAbort: true),
          'Game aborted before play began');
    });

    test('Ascendra Blue-Dark tokens expose distinct victory and defeat semantics', () {
      expect(AscendraColors.bgDark.toARGB32(), 0xFF101722);
      expect(AscendraColors.surfaceDark.toARGB32(), 0xFF202D3F);
      expect(AscendraColors.primaryBlue.toARGB32(), 0xFF3978DC);
      expect(AscendraColors.danger.toARGB32(), isNot(equals(AscendraColors.success.toARGB32())));
    });
  });
}
