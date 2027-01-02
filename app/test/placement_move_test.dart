import 'package:chess_ascendra/features/auth/placement_move.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const fen = '6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1';
  test('placement rejects illegal taps without advancing', () {
    expect(isLegalPlacementMove(fen, 'g1a8'), isFalse);
    expect(isLegalPlacementMove(fen, 'a1a8'), isTrue);
    expect(isLegalPlacementMove('invalid', 'a1a8'), isFalse);
  });
}
