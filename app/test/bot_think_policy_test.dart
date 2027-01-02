import 'package:chess_ascendra/domain/ai/bot_think_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('background thinking is restricted to long offline GM games', () {
    expect(canPonderGm(grandmaster: true, initialSeconds: 900, incrementSeconds: 0, remainingMs: 20000), isTrue);
    expect(canPonderGm(grandmaster: false, initialSeconds: 900, incrementSeconds: 0), isFalse);
    expect(canPonderGm(grandmaster: true, initialSeconds: 60, incrementSeconds: 0), isFalse);
    expect(canPonderGm(grandmaster: true, initialSeconds: 900, incrementSeconds: 0, remainingMs: 1000), isFalse);
  });
  test('pace respects time control, 50-point bands and remaining clock', () {
    BotThinkPlan plan(int rating, int seconds, {int? remaining, bool gm = false}) =>
      offlineBotThinkPlan(rating: rating, initialSeconds: seconds, incrementSeconds: 0,
        remainingMs: remaining, grandmaster: gm, roll: .5);
    expect(plan(500, 60).thinkMs, lessThan(plan(500, 900).thinkMs));
    expect(plan(500, 900).thinkMs, lessThan(plan(2500, 900, gm: true).thinkMs));
    expect(plan(500, 900).ratingBand, 500);
    expect(plan(549, 900).ratingBand, 500);
    expect(plan(550, 900).ratingBand, 550);
    expect(plan(550, 900).mistakeChance, lessThan(plan(500, 900).mistakeChance));
    expect(plan(2500, 900, remaining: 1000, gm: true).thinkMs, lessThanOrEqualTo(80));
    expect(plan(2500, 900, remaining: 100, gm: true).thinkMs, 0);
    expect(plan(2500, 900, gm: true).mistakeChance, 0);
    BotThinkPlan multi(int seconds, int human, int remaining) => offlineBotThinkPlan(
      rating: 2500, initialSeconds: seconds, incrementSeconds: 0,
      humanThinkMs: human, remainingMs: remaining, grandmaster: true);
    expect(multi(900, 6000, 300000).multiPv, 3);
    expect(multi(60, 6000, 30000).multiPv, 1);
    expect(multi(900, 6000, 3000).multiPv, 1);
    expect(multi(900, 1000, 300000).multiPv, 2);
  });
}
