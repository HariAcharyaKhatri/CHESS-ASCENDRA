import 'dart:async';
import 'dart:io' as io;
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/voice/chess_voice_command_parser.dart';
import 'package:chess_ascendra/domain/voice/speech_recognition_service.dart';
import 'package:chess_ascendra/domain/voice/voice_dictionary.dart';
import 'package:chess_ascendra/domain/voice/voice_move_resolver.dart';
import 'package:chess_ascendra/domain/voice/voice_permission_manager.dart';
import 'package:chess_ascendra/domain/voice/voice_preferences.dart';
import 'package:chess_ascendra/domain/voice/voice_session_controller.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _TestVoiceBridge implements VoicePlatformBridge {
  final _ctrl = StreamController<VoicePlatformEvent>.broadcast();
  final List<String> spoken = [];
  @override
  Stream<VoicePlatformEvent> get events => _ctrl.stream;
  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<bool> isSpeechAvailable() async => true;
  @override
  Future<bool> isOnDeviceAvailable() async => true;
  @override
  Future<bool> isHeadsetConnected() async => false;
  @override
  Future<bool> startListening({
    required String locale,
    required bool preferOffline,
    List<String> biasingStrings = const [],
    String engine = 'android',
    List<String> grammar = const [],
  }) async =>
      true;
  @override
  Future<void> stopListening() async {}
  @override
  Future<void> cancelListening() async {}
  @override
  Future<void> updateGrammar(List<String> grammar) async {}
  @override
  Future<bool> speak({
    required String text,
    required String locale,
    String? voiceName,
    required double rate,
    required double pitch,
    required double volume,
  }) async {
    spoken.add(text);
    _ctrl.add(const VoicePlatformEvent(type: 'tts_start'));
    _ctrl.add(const VoicePlatformEvent(type: 'tts_done'));
    return true;
  }

  @override
  Future<void> stopSpeaking() async {}
  @override
  Future<List<VoiceDeviceOption>> listVoices() async => const [];
  @override
  Future<void> release() async => _ctrl.close();
}

void main() {
  late VoiceDictionary dict;
  late ChessVoiceCommandParser parser;
  late VoiceMoveResolver resolver;

  setUpAll(() {
    dict = VoiceDictionary.parseFromJsonStrings(
      commandsJson: io.File('assets/voice/commands.json').readAsStringSync(),
      captureCommandsJson: io.File('assets/voice/capture_commands.json').readAsStringSync(),
      vocabularyJson: io.File('assets/voice/vocabulary.json').readAsStringSync(),
    );
    parser = ChessVoiceCommandParser(dict);
    resolver = VoiceMoveResolver(dict);
  });

  test('Queen on d1 with multiple legal destinations NEVER emits duplicate D1 labels', () {
    // Open diagonal & d-file so queen on d1 has >6 legal moves (Fang-like position).
    const fen = 'rnb1kbnr/pppp1ppp/8/4p3/3P4/4P3/PPP2PPP/RNBQKBNR w KQkq - 0 3';
    final pos = Chess.fromSetup(Setup.parseFen(fen));
    final res = resolver.resolve(pos: pos, command: parser.parse('queen') as ParsedMoveCommand);
    expect(res.status, VoiceMoveResolutionStatus.ambiguous);
    expect(res.candidates.length, greaterThan(2));
    expect(VoiceMoveResolver.isSameSourceClarification(res.candidates), isTrue);
    expect(res.message, contains('Where should the queen on D1 go?'));
    expect(res.message.contains('D One or D One'), isFalse);

    final labels = [
      for (int i = 0; i < res.candidates.length; i++)
        VoiceMoveResolver.clarificationChipLabel(
          res.candidates[i],
          index: i,
          allSameFrom: true,
          awaitingPromotion: false,
        ),
    ];
    // Every single label must be unique and show destination SAN (never repeated "D1")!
    expect(labels.toSet().length, labels.length);
    for (final lbl in labels) {
      expect(lbl.endsWith('D1'), isFalse, reason: 'Duplicate source label found: $lbl');
    }

    // Destination clarification ("e2" or "d2") resolves accurately.
    final picked = resolver.resolveClarification(
      pending: res.candidates,
      clarification: parser.parse('d2', awaitingClarification: true) as ParsedClarificationSource,
    );
    expect(picked.singleMove?.uci, 'd1d2');
  });

  test('Single legal bishop to destination resolves immediately without clarification', () {
    const fen = 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 1';
    final pos = Chess.fromSetup(Setup.parseFen(fen));
    final res = resolver.resolve(pos: pos, command: parser.parse('bishop e2') as ParsedMoveCommand);
    expect(res.status, VoiceMoveResolutionStatus.resolved);
    expect(res.singleMove?.uci, 'f1e2');
  });

  test('Clarification mode immediately escapes on a new complete legal or illegal command and exposes heard/parsed/status', () async {
    const fen = 'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2';
    final game = ChessGameController(initialFen: fen);
    final bridge = _TestVoiceBridge();
    final played = <String>[];
    final ctrl = VoiceSessionController(
      speech: SpeechRecognitionService(bridge: bridge),
      permissions: VoicePermissionManager(bridge),
      parser: parser,
      resolver: resolver,
      initialSessionConsent: true,
      initialPreferences: const VoicePreferences(
        mode: VoiceMode.handsFree,
        confirmPolicy: VoiceConfirmPolicy.instant,
      ),
      callbacks: VoiceSessionCallbacks(
        currentSnapshot: () => VoiceTurnSnapshot(gameId: 'p11', fen: game.fen, ply: game.moves.length, turn: game.turn),
        currentGame: () => game,
        playerSide: () => Side.white,
        isMyTurn: () => true,
        myTimeMs: () => 900000,
        opponentTimeMs: () => 900000,
        canUndo: () => false,
        canRestart: () => false,
        submitMove: (from, to, promo) {
          played.add('${from.name}${to.name}');
          game.playSquares(from, to, promotion: promo);
        },
        onFlipBoard: () {},
        onOfferDraw: () {},
        onAcceptDraw: () {},
        onDeclineDraw: () {},
        onResign: () {},
        onUndo: () {},
        onRestart: () {},
      ),
    );
    try {
      // Trigger queen destination clarification (d1 -> e2/f3/g4/h5).
      await ctrl.processTranscript('queen');
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.pendingClarificationMoves.isNotEmpty, isTrue);
      expect(ctrl.lastOutcomeStatus, VoiceOutcomeStatus.clarification);
      expect(ctrl.lastRecognizedText, 'queen');

      // Escape with ILLEGAL complete command "Queen a1": must clear clarification, record transcript + rejected!
      await ctrl.processTranscript('Queen a1');
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.pendingClarificationMoves, isEmpty);
      expect(ctrl.lastRecognizedText, 'Queen a1');
      expect(ctrl.lastInterpretedMove, contains('Queen'));
      expect(ctrl.lastOutcomeStatus, VoiceOutcomeStatus.rejected);
      expect(played, isEmpty);

      // Re-enter clarification, then escape with LEGAL complete command "Knight f3"!
      await ctrl.processTranscript('queen');
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.pendingClarificationMoves.isNotEmpty, isTrue);
      await ctrl.processTranscript('Knight f3');
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.pendingClarificationMoves, isEmpty);
      expect(played, ['g1f3']);
      expect(ctrl.lastRecognizedText, 'Knight f3');
      expect(ctrl.lastInterpretedMove, contains('Nf3'));
      expect(ctrl.lastOutcomeStatus, VoiceOutcomeStatus.executed);
    } finally {
      ctrl.dispose();
    }
  });

  test('All 6 shared app themes build distinct valid ThemeData palettes', () {
    expect(AscendraThemePalette.all.length, 6);
    final bgColors = <Color>{};
    for (final p in AscendraThemePalette.all) {
      final td = AscendraTheme.fromPaletteId(p.id);
      expect(td.scaffoldBackgroundColor, p.bg);
      expect(td.brightness, p.brightness);
      bgColors.add(p.bg);
    }
    expect(bgColors.length, 6);
    expect(AscendraThemeIdMeta.fromKey('classic_olive'), AscendraThemeId.classicOlive);
    expect(AscendraThemeIdMeta.fromKey('ivory_light').isLight, isTrue);
  });
}
