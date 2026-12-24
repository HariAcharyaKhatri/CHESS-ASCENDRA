import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/domain/voice/chess_voice_command_parser.dart';
import 'package:chess_ascendra/domain/voice/speech_recognition_service.dart';
import 'package:chess_ascendra/domain/voice/voice_dictionary.dart';
import 'package:chess_ascendra/domain/voice/voice_move_resolver.dart';
import 'package:chess_ascendra/domain/voice/voice_permission_manager.dart';
import 'package:chess_ascendra/domain/voice/voice_preferences.dart';
import 'package:chess_ascendra/domain/voice/voice_session_controller.dart';
import 'package:chess_ascendra/features/gameplay/gameplay_screen.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SilentFakeBridge implements VoicePlatformBridge {
  final _ctrl = StreamController<VoicePlatformEvent>.broadcast();
  final List<String> spoken = [];
  int startListeningCalls = 0;

  @override
  Stream<VoicePlatformEvent> get events => _ctrl.stream;

  @override
  Future<VoicePermissionStatus> checkStatus() async => const VoicePermissionStatus(
        micGranted: true,
        speechServiceAvailable: true,
        onDeviceAvailable: true,
        headsetConnected: false,
      );

  @override
  Future<bool> requestMicrophonePermission() async => true;

  @override
  Future<bool> startListening({
    required String locale,
    required bool preferOffline,
    List<String> biasingStrings = const [],
    String engine = 'android',
    List<String> grammar = const [],
  }) async {
    startListeningCalls++;
    return true;
  }

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> cancelListening() async {}

  @override
  Future<void> updateGrammar(List<String> phrases) async {}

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
  Future<List<Map<String, String>>> getAvailableVoices() async => const [];

  @override
  void dispose() {
    _ctrl.close();
  }
}

void main() {
  late VoiceDictionary dict;
  late ChessVoiceCommandParser parser;
  late VoiceMoveResolver resolver;

  setUpAll(() async {
    String read(String name) => io.File('assets/voice/$name').readAsStringSync();
    dict = VoiceDictionary.fromJsonMaps(
      commands: jsonDecode(read('commands.json')) as Map<String, dynamic>,
      captureCommands: jsonDecode(read('capture_commands.json')) as Map<String, dynamic>,
      aliases: jsonDecode(read('voice_aliases.json')) as Map<String, dynamic>,
    );
    parser = ChessVoiceCommandParser(dict);
    resolver = VoiceMoveResolver(dict);
  });

  test('Time-control eligibility strictly requires untimed or base time > 600s', () {
    for (final ineligible in [60, 120, 180, 300, 600]) {
      expect(isVoiceEligibleInitialSeconds(ineligible), isFalse, reason: '$ineligible s');
    }
    for (final eligible in [0, 601, 900, 1200, 1800, 3600]) {
      expect(isVoiceEligibleInitialSeconds(eligible), isTrue, reason: '$eligible s');
    }
    expect(isVoiceEligibleTimeControl(const TimeControlPreset(label: '10+0', category: TimeCategory.rapid, initialSeconds: 600, incrementSeconds: 0)), isFalse);
    expect(isVoiceEligibleTimeControl(const TimeControlPreset(label: '10+5', category: TimeCategory.rapid, initialSeconds: 600, incrementSeconds: 5)), isFalse);
    expect(isVoiceEligibleTimeControl(const TimeControlPreset(label: '15+0', category: TimeCategory.rapid, initialSeconds: 900, incrementSeconds: 0)), isTrue);
    expect(isVoiceEligibleTimeControl(TimeControlPreset.untimed), isTrue);
  });

  test('VoicePreferences default ALL speech/auto-listen flags OFF and reset legacy saves', () {
    const def = VoicePreferences();
    expect(def.mode, VoiceMode.off);
    expect(def.autoListenOnMyTurn, isFalse);
    expect(def.announceMyMoves, isFalse);
    expect(def.announceOpponentMoves, isFalse);
    expect(def.announceChecks, isFalse);
    expect(def.announceCaptures, isFalse);
    expect(def.announceTime, isFalse);

    final upgraded = VoicePreferences.fromJson({
      'mode': 'handsFree',
      'autoListenVersion': 2,
      'autoListenOnMyTurn': true,
      'announceOpponentMoves': true,
      'announceChecks': true,
      'announceCaptures': true,
    });
    expect(upgraded.autoListenOnMyTurn, isFalse);
    expect(upgraded.announceOpponentMoves, isFalse);
    expect(upgraded.announceChecks, isFalse);
    expect(upgraded.announceCaptures, isFalse);
  });

  test('Manual consent strictly blocks mic recording and voice TTS until activated', () async {
    final game = ChessGameController();
    final bridge = _SilentFakeBridge();
    final ctrl = VoiceSessionController(
      speech: SpeechRecognitionService(bridge: bridge),
      permissions: VoicePermissionManager(bridge),
      parser: parser,
      resolver: resolver,
      initialSessionConsent: false,
      initialPreferences: const VoicePreferences(
        mode: VoiceMode.handsFree,
        autoListenOnMyTurn: true,
        announceOpponentMoves: true,
        announceChecks: true,
        announceCaptures: true,
      ),
      callbacks: VoiceSessionCallbacks(
        currentSnapshot: () => VoiceTurnSnapshot(gameId: 'p3', fen: game.fen, ply: game.moves.length, turn: game.turn),
        currentGame: () => game,
        playerSide: () => Side.white,
        isMyTurn: () => true,
        myTimeMs: () => 900000,
        opponentTimeMs: () => 900000,
        canUndo: () => false,
        canRestart: () => false,
        submitMove: (from, to, promo) => game.playSquares(from, to, promotion: promo),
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
      await ctrl.startListeningTurn();
      ctrl.onTurnChanged();
      await ctrl.announceGameOutcome('Checkmate');
      expect(bridge.startListeningCalls, 0);
      expect(bridge.spoken, isEmpty);

      await ctrl.activateHandsFreeSession();
      expect(ctrl.sessionConsentActive, isTrue);
      expect(bridge.startListeningCalls, 1);

      await ctrl.deactivateSession();
      expect(ctrl.sessionConsentActive, isFalse);
      await ctrl.announceGameOutcome('Draw');
      expect(bridge.spoken, isEmpty);
    } finally {
      ctrl.dispose();
    }
  });

  test('Saying only "pawn" at start position lists ALL 8 legal pawns (never just G2/D2)', () {
    final pos = Chess.initial;
    final parsed = parser.parse('pawn') as ParsedMoveCommand;
    final res = resolver.resolve(pos: pos, command: parsed);
    expect(res.status, VoiceMoveResolutionStatus.ambiguous);
    expect(res.candidates.length, 8);
    expect(res.candidates.map((m) => m.from.name).toSet(), {'a2', 'b2', 'c2', 'd2', 'e2', 'f2', 'g2', 'h2'});
  });

  test('Unified piece formats resolve identically and explicit piece mismatch never falls back to pawn', () async {
    final game = ChessGameController(initialFen: 'rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR w KQkq - 0 1');
    final results = <String>{};
    for (final phrase in ['Bishop D2', 'BD2', 'B D2', 'Bishop to D2', 'Move bishop to D2']) {
      final p = parser.parse(phrase) as ParsedMoveCommand;
      final r = resolver.resolve(pos: game.position, command: p);
      expect(r.status, VoiceMoveResolutionStatus.resolved, reason: phrase);
      results.add(r.singleMove!.uci);
    }
    expect(results, {'c1d2'});

    // Explicit piece mismatch ("Knight H4" with bare square alt "h4") MUST reject, never play pawn h2->h4!
    final start = ChessGameController();
    final bridge = _SilentFakeBridge();
    final played = <String>[];
    final ctrl = VoiceSessionController(
      speech: SpeechRecognitionService(bridge: bridge),
      permissions: VoicePermissionManager(bridge),
      parser: parser,
      resolver: resolver,
      initialSessionConsent: true,
      initialPreferences: const VoicePreferences(mode: VoiceMode.handsFree, confirmPolicy: VoiceConfirmPolicy.instant),
      callbacks: VoiceSessionCallbacks(
        currentSnapshot: () => VoiceTurnSnapshot(gameId: 'mm', fen: start.fen, ply: start.moves.length, turn: start.turn),
        currentGame: () => start,
        playerSide: () => Side.white,
        isMyTurn: () => true,
        myTimeMs: () => 900000,
        opponentTimeMs: () => 900000,
        canUndo: () => false,
        canRestart: () => false,
        submitMove: (from, to, promo) => played.add('${from.name}${to.name}'),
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
      await ctrl.processTranscript('Knight H4', alternatives: ['h4'], confidence: 0.95);
      expect(played, isEmpty);
      expect(ctrl.lastError, contains('Illegal move'));
    } finally {
      ctrl.dispose();
    }
  });

  test('All castling aliases and bare "castle" clarification work cleanly', () {
    final pos = Chess.fromSetup(Setup.parseFen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1'));
    for (final ks in ['short castle', 'castle short', 'kingside castle', 'king side castle', 'O-O', 'zero zero', 'oh oh']) {
      final p = parser.parse(ks) as ParsedMoveCommand;
      final r = resolver.resolve(pos: pos, command: p);
      expect(r.singleMove?.uci, 'e1g1', reason: ks);
    }
    for (final qs in ['long castle', 'castle long', 'queenside castle', 'queen side castle', 'O-O-O', 'zero zero zero', 'oh oh oh']) {
      final p = parser.parse(qs) as ParsedMoveCommand;
      final r = resolver.resolve(pos: pos, command: p);
      expect(r.singleMove?.uci, 'e1c1', reason: qs);
    }
    final bare = resolver.resolve(pos: pos, command: parser.parse('castle') as ParsedMoveCommand);
    expect(bare.status, VoiceMoveResolutionStatus.ambiguous);
    expect(bare.message, 'Kingside or Queenside?');
    final picked = resolver.resolveClarification(
      pending: bare.candidates,
      clarification: parser.parse('queenside', awaitingClarification: true) as ParsedClarificationSource,
    );
    expect(picked.singleMove?.uci, 'e1c1');
  });

  test('Ascendra Graphite & Sage design tokens and ineligible Blitz UI gating', () {
    expect(AscendraColors.bgDark, const Color(0xFF1C2024));
    expect(AscendraColors.surfaceDark, const Color(0xFF282E34));
    expect(AscendraColors.cardElevatedDark, const Color(0xFF343B41));
    expect(AscendraColors.sage, const Color(0xFF779E8C));
    expect(AscendraColors.sageButton, const Color(0xFF426C59));
    expect(AscendraColors.boardLightDefault, const Color(0xFFDCE3D5));
    expect(AscendraColors.boardDarkDefault, const Color(0xFF789587));
    expect(AscendraColors.gold, const Color(0xFFC8AB72));
  });

  testWidgets('Ineligible 5+0 game completely hides the Voice Chess mic button', (tester) async {
    SharedPreferences.setMockInitialValues({});
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final config = AppRegistryConfig.parseFromJsonStrings(
      registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
      economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
      gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
      manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
    );
    final boot = AppBootstrapData(
      config: config,
      resolver: PieceAssetResolver(availableAssets: const {}),
      database: LocalDriftDatabase(NativeDatabase.memory()),
      prefs: LocalPreferences(),
      darkMode: true,
      onboarded: true,
      autoRotate: false,
      soundEnabled: false,
      aiDepthCap: 2,
      backendUrl: 'https://chess-ascendra.onrender.com',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: MaterialApp(
          theme: AscendraTheme.dark(),
          home: const GameplayScreen(
            config: GameplayConfig(
              mode: GameModeType.passAndPlay,
              timeControl: TimeControlPreset(
                label: '5+0',
                category: TimeCategory.blitz,
                initialSeconds: 300,
                incrementSeconds: 0,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byTooltip('Show Voice Controls'), findsNothing);
    expect(find.byIcon(Icons.mic), findsNothing);
    expect(find.byIcon(Icons.mic_off_outlined), findsNothing);
  });
}
