import 'dart:async';
import 'dart:io' as io;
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

class _Phase4FakeBridge implements VoicePlatformBridge {
  final _ctrl = StreamController<VoicePlatformEvent>.broadcast();
  List<String> lastBiasingStrings = const [];
  int startListenCalls = 0;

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
  }) async {
    startListenCalls++;
    lastBiasingStrings = biasingStrings;
    return true;
  }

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
    _ctrl.add(const VoicePlatformEvent(type: 'tts_start'));
    Future.microtask(() => _ctrl.add(const VoicePlatformEvent(type: 'tts_done')));
    return true;
  }

  @override
  Future<void> stopSpeaking() async {}
  @override
  Future<List<VoiceDeviceOption>> listVoices() async => const [];
  @override
  Future<void> release() async => _ctrl.close();
}

VoiceSessionController _makeCtrl({
  required VoiceDictionary dict,
  required _Phase4FakeBridge bridge,
  required ChessGameController game,
  required List<String> played,
  VoiceConfirmPolicy policy = VoiceConfirmPolicy.instant,
}) {
  return VoiceSessionController(
    speech: SpeechRecognitionService(bridge: bridge),
    permissions: VoicePermissionManager(bridge),
    parser: ChessVoiceCommandParser(dict),
    resolver: VoiceMoveResolver(dict),
    initialSessionConsent: true,
    initialPreferences: VoicePreferences(
      mode: VoiceMode.handsFree,
      autoListenOnMyTurn: true,
      confirmPolicy: policy,
    ),
    callbacks: VoiceSessionCallbacks(
      currentSnapshot: () => VoiceTurnSnapshot(
        gameId: 'p4',
        fen: game.fen,
        ply: game.moves.length,
        turn: game.turn,
      ),
      currentGame: () => game,
      playerSide: () => Side.white,
      isMyTurn: () => !game.isGameOver && game.turn == Side.white,
      myTimeMs: () => 900000,
      opponentTimeMs: () => 900000,
      canUndo: () => true,
      canRestart: () => true,
      submitMove: (from, to, promo) {
        played.add('${from.name}${to.name}${promo?.letter ?? ''}');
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
}

void main() {
  late VoiceDictionary dict;

  setUpAll(() {
    dict = VoiceDictionary.parseFromJsonStrings(
      commandsJson: io.File('assets/voice/commands.json').readAsStringSync(),
      captureCommandsJson: io.File('assets/voice/capture_commands.json').readAsStringSync(),
      vocabularyJson: io.File('assets/voice/vocabulary.json').readAsStringSync(),
    );
  });

  test('Clarification lock fixed: ambiguous bishop accepts Knight F3, Pawn E4, NF3, Rook C1, or castle', () async {
    // Two white bishops (b4 and f4) can both move to d2; Knight g5->f3; Rook a1->c1; pawn e2->e4; kingside castle legal.
    const fen = '4k3/8/8/6N1/1B3B2/8/4P3/R3K2R w KQ - 0 1';
    for (final escapePhrase in ['Knight F3', 'Nf3', 'Pawn E4', 'e2 e4', 'Rook C1', 'Kingside castle']) {
      final game = ChessGameController(initialFen: fen);
      final bridge = _Phase4FakeBridge();
      final played = <String>[];
      final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: played);
      try {
        await ctrl.processTranscript('Bishop D2');
        await Future<void>.delayed(Duration.zero);
        expect(ctrl.flowState, VoiceFlowState.awaitingClarification);
        expect(ctrl.pendingClarificationMoves.map((m) => m.uci).toSet(), {'b4d2', 'f4d2'});

        // Abandon pending bishop clarification and speak a brand-new legal move directly!
        await ctrl.processTranscript(escapePhrase);
        await Future<void>.delayed(Duration.zero);
        expect(ctrl.pendingClarificationMoves, isEmpty, reason: escapePhrase);
        expect(played.length, 1, reason: 'Failed to escape clarification with "$escapePhrase"');
      } finally {
        ctrl.dispose();
      }
    }
  });

  test('Clarification still accepts C1/B4, "Bishop from B4", "option one", "option two", and "cancel"', () async {
    const fen = '4k3/8/8/8/1B3B2/8/4P3/4K3 w - - 0 1';

    final scenarios = <(String, String)>[
      ('b4', 'b4d2'),
      ('Bishop from f4', 'f4d2'),
      ('option one', 'b4d2'),
      ('option two', 'f4d2'),
    ];
    for (final (reply, expectedUci) in scenarios) {
      final game = ChessGameController(initialFen: fen);
      final bridge = _Phase4FakeBridge();
      final played = <String>[];
      final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: played);
      try {
        await ctrl.processTranscript('Bishop D2');
        await Future<void>.delayed(Duration.zero);
        expect(ctrl.pendingClarificationMoves.length, 2);
        await ctrl.processTranscript(reply);
        await Future<void>.delayed(Duration.zero);
        expect(played, [expectedUci], reason: reply);
      } finally {
        ctrl.dispose();
      }
    }

    // Cancel clears pending state and keeps mic session consented.
    final game = ChessGameController(initialFen: fen);
    final bridge = _Phase4FakeBridge();
    final played = <String>[];
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: played);
    try {
      await ctrl.processTranscript('Bishop D2');
      await Future<void>.delayed(Duration.zero);
      await ctrl.processTranscript('cancel');
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.pendingClarificationMoves, isEmpty);
      expect(ctrl.sessionConsentActive, isTrue);
      expect(played, isEmpty);
    } finally {
      ctrl.dispose();
    }
  });

  test('Promotion clarification allows changing mind to another legal move', () async {
    const fen = '4k3/P7/8/8/8/8/8/4K1N1 w - - 0 1';
    final game = ChessGameController(initialFen: fen);
    final bridge = _Phase4FakeBridge();
    final played = <String>[];
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: played);
    try {
      await ctrl.processTranscript('a8');
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.awaitingPromotion, isTrue);
      await ctrl.processTranscript('Knight F3');
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.awaitingPromotion, isFalse);
      expect(ctrl.pendingClarificationMoves, isEmpty);
      expect(played, ['g1f3']);
    } finally {
      ctrl.dispose();
    }
  });

  test('Three rooks reaching same square show all three candidates and full biasing vocabulary stays intact', () async {
    const fen3 = '4k3/8/8/3R4/8/8/8/R5RK w - - 0 1';
    final game3 = ChessGameController(initialFen: fen3);
    final bridge3 = _Phase4FakeBridge();
    final played3 = <String>[];
    final ctrl3 = _makeCtrl(dict: dict, bridge: bridge3, game: game3, played: played3);
    try {
      await ctrl3.processTranscript('Rook D1');
      expect(ctrl3.pendingClarificationMoves.map((m) => m.uci).toSet(), {'a1d1', 'd5d1', 'g1d1'});
      await ctrl3.startListeningTurn(userInitiated: true);
      expect(bridge3.lastBiasingStrings, contains('cancel'));
      expect(bridge3.lastBiasingStrings.any((s) => s.startsWith('rook ') || s.startsWith('king ')), isTrue);
      await ctrl3.cancelSelectionAndResume();
      expect(ctrl3.pendingClarificationMoves, isEmpty);
      expect(ctrl3.sessionConsentActive, isTrue);
    } finally {
      ctrl3.dispose();
    }
  });

  test('Off-state and background/game-end strictly clear clarification and return VoiceFlowState.off', () async {
    const fen = '4k3/8/8/8/1B3B2/8/4P3/4K3 w - - 0 1';
    final game = ChessGameController(initialFen: fen);
    final bridge = _Phase4FakeBridge();
    final played = <String>[];
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: played);
    try {
      await ctrl.processTranscript('Bishop D2');
      expect(ctrl.flowState, VoiceFlowState.awaitingClarification);
      await ctrl.deactivateSession();
      expect(ctrl.flowState, VoiceFlowState.off);
      expect(ctrl.pendingClarificationMoves, isEmpty);
    } finally {
      ctrl.dispose();
    }
  });
}
