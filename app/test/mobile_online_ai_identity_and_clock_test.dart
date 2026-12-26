import 'dart:convert';
import 'dart:io' as io;

import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/features/gameplay/gameplay_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dartchess/dartchess.dart';

void main() {
  test('campaign resume honors stored Black even if picker defaults White', () {
    expect(resolveCampaignPlayerSide('black', Side.white), Side.black);
    expect(resolveCampaignPlayerSide('white', Side.black), Side.white);
    expect(resolveCampaignPlayerSide(null, Side.black), Side.black);
  });

  test('undo to the bot turn schedules a new move only for active bot games', () {
    expect(shouldContinueBotTurn(hasBot: true, gameOver: false, turn: Side.white, playerSide: Side.black), isTrue);
    expect(shouldContinueBotTurn(hasBot: true, gameOver: false, turn: Side.black, playerSide: Side.black), isFalse);
    expect(shouldContinueBotTurn(hasBot: true, gameOver: true, turn: Side.white, playerSide: Side.black), isFalse);
    expect(shouldContinueBotTurn(hasBot: false, gameOver: false, turn: Side.white, playerSide: Side.black), isFalse);
  });

  test('a delayed tick deducts every elapsed millisecond, not five seconds', () {
    expect(consumeClockMs(60000, 30000), 30000);
    expect(consumeClockMs(1000, 1500), 0);
    expect(consumeClockMs(1000, -10), 1000);
  });

  test('same-strength fallback identities remain distinct and cannot use practice cheats', () {
    final registry = jsonDecode(io.File('assets/config/bot_army_registry.v1.json').readAsStringSync()) as Map;
    final entries = registry['bots'] as List;
    final template = BotEntry.fromJson(Map<String, dynamic>.from(entries.first as Map));
    final alice = BotEntry.forOnlineAi({
      'id': 'ai-first', 'displayName': 'Ananya',
      'calibratedStrengthElo': 1200, 'rating': 1250,
      'engineConfig': {'searchDepth': 3, 'movetimeMs': 100},
    }, template);
    final bob = BotEntry.forOnlineAi({
      'id': 'ai-second', 'displayName': 'Rohan',
      'calibratedStrengthElo': 1200, 'rating': 1250,
    }, template);
    expect(alice.id, 'ai-first');
    expect(alice.kingName, 'Ananya');
    expect(bob.id, 'ai-second');
    expect(bob.kingName, 'Rohan');
    expect(alice.armyId, 'standard');
    expect(alice.engineProfile.searchDepth, 3);
    expect(alice.engineProfile.movetimeMs, 100);
    const config = GameplayConfig(mode: GameModeType.botPractice,
      onlineAiOpponent: {'id': 'ai-first'}, forcePracticeOnly: true);
    expect(config.allowHints, isFalse);
    expect(config.allowUndo, isFalse);
    expect(config.isRewardEligibleConquest, isFalse);
  });
}
