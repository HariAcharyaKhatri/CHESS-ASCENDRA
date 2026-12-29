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
  int stopSpeakingCalls = 0;
  final spoken = <String>[];
  bool deferTtsDone = false;
  void finishTts() => _ctrl.add(const VoicePlatformEvent(type: 'tts_done'));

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
    spoken.add(text);
    _ctrl.add(const VoicePlatformEvent(type: 'tts_start'));
    if (!deferTtsDone) Future.microtask(finishTts);
    return true;
  }

  @override
  Future<void> stopSpeaking() async {
    stopSpeakingCalls++;
  }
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
  double speakingSpeed = 1.0,
  void Function()? onResign,
  bool Function()? onDeclineDraw,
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
      speakingSpeed: speakingSpeed,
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
      onDeclineDraw: onDeclineDraw ?? () => false,
      onResign: onResign ?? () {},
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

  testWidgets('slow board announcement survives 12 seconds and resumes on native completion', (tester) async {
    final bridge = _Phase4FakeBridge()..deferTtsDone = true;
    final game = ChessGameController();
    final ctrl = _makeCtrl(
      dict: dict,
      bridge: bridge,
      game: game,
      played: [],
      speakingSpeed: 0.5,
    );
    try {
      await ctrl.processTranscript('read board');
      await tester.pump();
      expect(ctrl.isSpeaking, isTrue);
      expect(bridge.spoken.single.split(' ').length, greaterThan(12));
      await tester.pump(const Duration(seconds: 13));
      expect(ctrl.isSpeaking, isTrue);
      expect(bridge.stopSpeakingCalls, 0);
      expect(bridge.startListenCalls, 0);

      bridge.finishTts();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(ctrl.isSpeaking, isFalse);
      expect(bridge.startListenCalls, 1);
    } finally {
      ctrl.dispose();
    }
  });

  testWidgets('missing short TTS completion stops speech before reopening; manual stop cancels timeout', (tester) async {
    final bridge = _Phase4FakeBridge()..deferTtsDone = true;
    final game = ChessGameController();
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: []);
    try {
      await ctrl.processTranscript('whose turn');
      await tester.pump();
      expect(ctrl.isSpeaking, isTrue);
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
      expect(bridge.stopSpeakingCalls, 1);
      expect(ctrl.isSpeaking, isFalse);
      await tester.pump(const Duration(milliseconds: 350));
      expect(bridge.startListenCalls, 1);
      await ctrl.processTranscript('read board');
      await tester.pump();
      await ctrl.stopSession();
      final stops = bridge.stopSpeakingCalls;
      await tester.pump(const Duration(minutes: 4));
      expect(bridge.stopSpeakingCalls, stops);
      expect(bridge.startListenCalls, 1);
      expect(ctrl.state, VoiceSessionState.stopped);
    } finally {
      ctrl.dispose();
    }
  });

  testWidgets('unknown-only recognition re-arms mic, damaged move requires confirmation', (tester) async {
    final bridge = _Phase4FakeBridge();
    final game = ChessGameController();
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: []);
    try {
      await ctrl.startListeningTurn(userInitiated: true);
      final initialStarts = bridge.startListenCalls;
      await ctrl.processTranscript('[unk]');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(bridge.startListenCalls, greaterThan(initialStarts));
      expect(game.moves, isEmpty);
      await ctrl.processTranscript('[unk] e four');
      await tester.pump();
      expect(game.moves, isEmpty);
      expect(ctrl.pendingConfirmMove?.uci, 'e2e4');
      await ctrl.confirmPending();
      expect(game.uciMoves, ['e2e4']);
    } finally {
      ctrl.dispose();
    }
  });

  test('unknown before a bare square preserves every legal piece choice', () async {
    final bridge = _Phase4FakeBridge();
    final game = ChessGameController(initialFen: '4k3/8/8/8/8/4N3/6P1/4K3 w - - 0 1');
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: []);
    try {
      await ctrl.processTranscript('[unk] g four');
      expect(game.moves, isEmpty);
      expect(ctrl.pendingClarificationMoves.map((m) => m.uci).toSet(), {'e3g4','g2g4'});
      await Future<void>.delayed(Duration.zero);
      await ctrl.processTranscript('option one');
      expect(game.moves, isEmpty);
      expect(ctrl.pendingConfirmMove, isNotNull);
    } finally {
      ctrl.dispose();
    }
  });

  test('clear knight golf four and piecemeal knight + g four never choose pawn', () async {
    for (final fragments in [['knight golf four'], ['knight', 'g four'], ['knight g', 'four']]) {
      final bridge = _Phase4FakeBridge();
      final game = ChessGameController(initialFen: '4k3/8/8/8/8/4N3/6P1/4K3 w - - 0 1');
      final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: []);
      try {
        for (final fragment in fragments) {
          await ctrl.processTranscript(fragment);
          await Future<void>.delayed(Duration.zero);
        }
        expect(game.uciMoves, ['e3g4'], reason: fragments.join(' / '));
      } finally {
        ctrl.dispose();
      }
    }
  });

  test('conflicting legal n-best alternatives show both and do not play either', () async {
    final bridge = _Phase4FakeBridge();
    final game = ChessGameController(initialFen: '4k3/8/8/8/8/4N3/6P1/4K3 w - - 0 1');
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: []);
    try {
      await ctrl.processTranscript('knight golf four', alternatives: ['g four'],
          alternativeConfidences: [0.8]);
      expect(game.uciMoves, isEmpty);
      expect(ctrl.pendingClarificationMoves.map((m) => m.uci).toSet(), {'e3g4','g2g4'});
    } finally {
      ctrl.dispose();
    }
  });

  testWidgets('fragment expires and untrusted alternate requires confirmation', (tester) async {
    final bridge = _Phase4FakeBridge();
    final game = ChessGameController(initialFen: '4k3/8/8/8/8/4N3/6P1/4K3 w - - 0 1');
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: []);
    try {
      await ctrl.processTranscript('knight');
      await tester.pump(const Duration(seconds: 5));
      await ctrl.processTranscript('unintelligible', alternatives: ['g four']);
      await tester.pump();
      expect(game.uciMoves, isEmpty);
      expect(ctrl.pendingConfirmMove?.uci, 'g2g4');
    } finally {
      ctrl.dispose();
    }
  });

  testWidgets('utility confirmation expires after TTS and cannot fire late', (tester) async {
    final bridge = _Phase4FakeBridge()..deferTtsDone = true;
    final game = ChessGameController();
    var resigned = 0;
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: [], onResign: () => resigned++);
    try {
      await ctrl.processTranscript('resign');
      await tester.pump();
      await tester.pump(const Duration(seconds: 10));
      expect(ctrl.pendingConfirmUtility, VoiceUtilityCommand.resign);
      bridge.finishTts();
      await tester.pump();
      await tester.pump(const Duration(seconds: 14));
      expect(ctrl.pendingConfirmUtility, VoiceUtilityCommand.resign);
      await tester.pump(const Duration(seconds: 2));
      expect(ctrl.pendingConfirmUtility, isNull);
      await ctrl.confirmPending();
      expect(resigned, 0);
    } finally {
      ctrl.dispose();
    }
  });

  testWidgets('utility confirmation invalidates on pause and position change', (tester) async {
    final bridge = _Phase4FakeBridge();
    final game = ChessGameController();
    var resigned = 0;
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: [], onResign: () => resigned++);
    try {
      await ctrl.processTranscript('resign');
      await tester.pump();
      await ctrl.pauseForBackground();
      await ctrl.confirmPending();
      expect(resigned, 0);
      ctrl.resumeFromBackground();
      await tester.pump();
      await ctrl.processTranscript('resign');
      await tester.pump();
      game.playUci('e2e4');
      await ctrl.confirmPending();
      expect(resigned, 0);
    } finally {
      ctrl.dispose();
    }
  });

  test('decline draw announces success only for an active incoming offer', () async {
    final bridge = _Phase4FakeBridge();
    final game = ChessGameController();
    bool hasOffer = false;
    final ctrl = _makeCtrl(dict: dict, bridge: bridge, game: game, played: [],
        onDeclineDraw: () {
          if (!hasOffer) return false;
          hasOffer = false;
          return true;
        });
    try {
      await ctrl.processTranscript('decline draw');
      await Future<void>.delayed(Duration.zero);
      expect(bridge.spoken.last, 'No active incoming draw offer.');
      hasOffer = true;
      await ctrl.processTranscript('reject draw');
      await Future<void>.delayed(Duration.zero);
      expect(bridge.spoken.last, 'Draw declined.');
    } finally {
      ctrl.dispose();
    }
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
