import 'package:chess_ascendra/core/audio/sound_haptics_service.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('quiet, capture and check use consistent cues for every piece and army', () {
    final resolver = PieceAssetResolver(availableAssets: const {});
    String? cue({bool capture = false, bool castle = false, bool check = false,
      Role role = Role.knight}) => SoundHapticsService.resolveMoveSoundPlan(
        resolver: resolver, matchId: 'test', ply: 1, armyId: 'custom',
        movingRoleBeforeMove: role, isCapture: capture, isCastle: castle,
        isPromotion: false, isCheck: check, isCheckmate: false,
      ).audioPlayerAssetKey;
    expect(cue(), 'audio/standard/move.wav');
    expect(cue(role: Role.queen), 'audio/standard/move.wav');
    expect(cue(castle: true), 'audio/standard/move.wav');
    expect(cue(capture: true), 'audio/standard/capture.wav');
    expect(cue(capture: true, check: true), 'audio/standard/check.wav');
  });
}
