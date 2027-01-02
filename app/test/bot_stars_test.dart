import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/domain/models/bot_stars.dart';
void main() {
  test('bot stars require a win and reflect assistance', () {
    expect(earnedBotStars(won: false, hints: 0, takebacks: 0), 0);
    expect(earnedBotStars(won: true, hints: 0, takebacks: 0), 3);
    expect(earnedBotStars(won: true, hints: 1, takebacks: 2), 2);
    expect(earnedBotStars(won: true, hints: 2, takebacks: 2), 1);
  });
}
