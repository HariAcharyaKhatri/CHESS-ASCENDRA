import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('owner unlock is an independent cosmetic-access overlay, not an earned win', () {
    const base = BotProgressState(botId: 'king-test', unlocked: false);
    final granted = base.copyWith(ownerUnlocked: true);
    expect(granted.unlocked, isTrue);
    expect(granted.defeatedOnce, isFalse);
    expect(granted.conquestWins, 0);
    final persisted = BotProgressState.fromJson(granted.toJson());
    expect(persisted.unlocked, isTrue);
    expect(persisted.copyWith(ownerUnlocked: false).unlocked, isFalse);
    final actual = persisted.copyWith(unlocked: true, defeatedOnce: true, conquestWins: 1);
    expect(actual.copyWith(ownerUnlocked: false).unlocked, isTrue);
    expect(actual.copyWith(ownerUnlocked: false).conquestWins, 1);
  });
}
