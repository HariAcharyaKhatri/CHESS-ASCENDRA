import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/domain/voice/chess_voice_command_parser.dart';
import 'package:chess_ascendra/domain/voice/speech_recognition_service.dart';
import 'package:chess_ascendra/domain/voice/voice_announcement_service.dart';
import 'package:chess_ascendra/domain/voice/voice_attempt_log.dart';
import 'package:chess_ascendra/domain/voice/voice_dictionary.dart';
import 'package:chess_ascendra/domain/voice/voice_move_resolver.dart';
import 'package:chess_ascendra/domain/voice/voice_permission_manager.dart';
import 'package:chess_ascendra/domain/voice/voice_preferences.dart';
import 'package:chess_ascendra/domain/voice/voice_session_controller.dart';
import 'package:chess_ascendra/features/voice/voice_bar_widget.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeVoiceBridge implements VoicePlatformBridge {
  final _ctrl = StreamController<VoicePlatformEvent>.broadcast();
  bool permGranted = true;
  Completer<bool>? permissionDialog;
  int permissionCalls = 0;
  bool speechAvail = true;
  bool onDeviceAvail = true;
  bool headset = false;
  bool lastPreferOffline = true;
  String lastEngine = 'android';
  List<String> lastGrammar = const [];
  List<List<String>> updatedGrammars = [];
  List<String> lastBiasingStrings = const [];
  int startListenCalls = 0;
  int cancelListenCalls = 0;
  final List<String> spoken = [];
  bool simulateAutoTtsDone = false;

  @override
  Stream<VoicePlatformEvent> get events => _ctrl.stream;

  void emit(VoicePlatformEvent evt) => _ctrl.add(evt);

  @override
  Future<bool> hasPermission() async => permGranted;

  @override
  Future<bool> requestPermission() async {
    permissionCalls++;
    final dialog = permissionDialog;
    if (dialog != null) permGranted = await dialog.future;
    return permGranted;
  }

  @override
  Future<bool> isSpeechAvailable() async => speechAvail;

  @override
  Future<bool> isOnDeviceAvailable() async => onDeviceAvail;

  @override
  Future<bool> isHeadsetConnected() async => headset;

  @override
  Future<bool> startListening({
    required String locale,
    required bool preferOffline,
    List<String> biasingStrings = const [],
    String engine = 'android',
    List<String> grammar = const [],
  }) async {
    lastPreferOffline = preferOffline;
    lastEngine = engine;
    lastGrammar = grammar;
    lastBiasingStrings = biasingStrings;
    startListenCalls++;
    return permGranted && speechAvail;
  }

  @override
  Future<void> updateGrammar(List<String> grammar) async {
    updatedGrammars.add(grammar);
  }

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> cancelListening() async {
    cancelListenCalls++;
  }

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
    if (simulateAutoTtsDone) {
      Future.microtask(() => _ctrl.add(const VoicePlatformEvent(type: 'tts_done')));
    }
    return true;
  }

  @override
  Future<void> stopSpeaking() async {}

  @override
  Future<List<VoiceDeviceOption>> listVoices() async => const [
        VoiceDeviceOption(name: 'en-in-default', locale: 'en-IN'),
        VoiceDeviceOption(name: 'hi-in-default', locale: 'hi-IN'),
      ];

  @override
  Future<void> release() async {
    await _ctrl.close();
  }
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

  test('Move history and speech agree on captures, castling, promotions and checks', () async {
    // The first two pairs have identical SAN and UCI but different capture types.
    final cases = <(String, String, String, bool, Role?)>[
      ('rnbqkbnr/1pp1pppp/p2p4/4P3/8/8/PPPP1PPP/RNBQKBNR w KQkq - 0 3', 'e5d6', 'exd6', false, Role.pawn),
      ('rnbqkbnr/1pp1pppp/p7/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 3', 'e5d6', 'exd6', true, Role.pawn),
      ('rnbqkbnr/pppp1ppp/8/8/P3p3/3P4/1PP1PPPP/RNBQKBNR b KQkq - 0 3', 'e4d3', 'exd3', false, Role.pawn),
      ('rnbqkbnr/pppp1ppp/8/8/P2Pp3/8/1PP1PPPP/RNBQKBNR b KQkq d3 0 3', 'e4d3', 'exd3', true, Role.pawn),
      ('rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2', 'e4d5', 'exd5', false, Role.pawn),
      ('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1', 'e2e4', 'e4', false, null),
      ('rnbqkb1r/1ppppppp/p4n2/4P3/8/8/PPPP1PPP/RNBQKBNR w KQkq - 0 3', 'e5f6', 'exf6', false, Role.knight),
      ('rnbqkbnr/pppp1ppp/8/8/3P1p2/8/PPP1P1PP/RNBQKBNR w KQkq - 0 3', 'c1f4', 'Bxf4', false, Role.pawn),
      ('r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3', 'f3e5', 'Nxe5', false, Role.pawn),
      ('rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR b KQkq - 0 2', 'd8d5', 'Qxd5', false, Role.pawn),
      ('4k3/8/8/8/8/8/p7/R3K3 w - - 0 1', 'a1a2', 'Rxa2', false, Role.pawn),
      ('4k3/8/8/8/8/8/3p4/4K3 w - - 0 1', 'e1d2', 'Kxd2', false, Role.pawn),
      ('r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/8/PPPP1PPP/RNBQK1NR w KQkq - 2 3', 'c4f7', 'Bxf7+', false, Role.pawn),
      ('rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2', 'd8h4', 'Qh4#', false, null),
      ('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1', 'e1g1', 'O-O', false, null),
      ('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1', 'e1c1', 'O-O-O', false, null),
      ('r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1', 'e8g8', 'O-O', false, null),
      ('r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1', 'e8c8', 'O-O-O', false, null),
      ('k6r/6P1/8/8/8/8/8/K7 w - - 0 1', 'g7h8q', 'gxh8=Q+', false, Role.rook),
      ('k7/6P1/8/8/8/8/8/K7 w - - 0 1', 'g7g8q', 'g8=Q+', false, null),
      ('k6r/6P1/8/8/8/8/8/K7 w - - 0 1', 'g7h8r', 'gxh8=R+', false, Role.rook),
      ('k7/6P1/8/8/8/8/8/K7 w - - 0 1', 'g7g8r', 'g8=R+', false, null),
      ('k6r/6P1/8/8/8/8/8/K7 w - - 0 1', 'g7h8b', 'gxh8=B', false, Role.rook),
      ('k7/6P1/8/8/8/8/8/K7 w - - 0 1', 'g7g8b', 'g8=B', false, null),
      ('k6r/6P1/8/8/8/8/8/K7 w - - 0 1', 'g7h8n', 'gxh8=N', false, Role.rook),
      ('k7/6P1/8/8/8/8/8/K7 w - - 0 1', 'g7g8n', 'g8=N', false, null),
    ];
    for (final (fen, uci, san, ep, captured) in cases) {
      final game = ChessGameController(initialFen: fen);
      final preview = VoiceMoveResolver.legalMovesFromPosition(game.position)
          .singleWhere((move) => move.uci == uci);
      expect(game.playUci(uci), isTrue, reason: fen);
      final record = game.lastMove!;
      expect(record.san, san, reason: fen);
      expect(record.isEnPassant, ep, reason: fen);
      expect(record.capturedRole, captured, reason: fen);
      expect(record.isCastle, san.startsWith('O-O'));
      expect(record.promotionRole, preview.promotion);
      expect(preview.isEnPassant, ep);
      expect(preview.capturedRole, captured);
      expect(preview.isCastle, record.isCastle);
      expect(preview.isCheck, game.isCheck);
      expect(preview.isCheckmate, san.endsWith('#'));

      final bridge = _FakeVoiceBridge()..simulateAutoTtsDone = true;
      final ctrl = VoiceSessionController(
        speech: SpeechRecognitionService(bridge: bridge),
        permissions: VoicePermissionManager(bridge),
        parser: parser,
        resolver: resolver,
        initialPreferences: const VoicePreferences(mode: VoiceMode.tapToSpeak),
        callbacks: VoiceSessionCallbacks(
          currentSnapshot: () => VoiceTurnSnapshot(
            gameId: 'test', fen: game.fen, ply: game.moves.length, turn: game.turn,
          ),
          currentGame: () => game,
          playerSide: () => game.turn,
          isMyTurn: () => true,
          myTimeMs: () => 10000,
          opponentTimeMs: () => 10000,
          canUndo: () => false,
          canRestart: () => false,
          submitMove: (from, to, promo) => fail('Unexpected move'),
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
        await ctrl.announceMoveRecord(record,
            isCheck: game.isCheck, isCheckmate: game.termination == GameTermination.checkmate);
        await Future<void>.delayed(Duration.zero);
        final phrase = bridge.spoken.single;
        expect(phrase.contains('en passant'), ep, reason: fen);
        expect(phrase.contains('takes'), captured != null, reason: fen);
        if (record.isCastle) {
          expect(phrase, contains(san == 'O-O' ? 'kingside' : 'queenside'));
        }
        if (san.endsWith('+')) expect(phrase, endsWith('check'));
        if (san.endsWith('#')) expect(phrase, endsWith('checkmate'));
        if (uci.length == 5) {
          const names = {'q': 'Queen', 'r': 'Rook', 'b': 'Bishop', 'n': 'Knight'};
          expect(phrase, contains('promotes to ${names[uci[4]]}'));
        }
        await ctrl.processTranscript('last move');
        await Future<void>.delayed(Duration.zero);
        expect(bridge.spoken, [phrase, phrase], reason: fen);
      } finally {
        ctrl.dispose();
      }
    }
  });

  test('Expired, pinned and impossible pawn captures stay illegal', () {
    for (final (fen, uci) in [
      ('rnbqkbnr/1pp1ppp1/p6p/3pP3/8/7P/PPPP1PP1/RNBQKBNR w KQkq - 0 4', 'e5d6'),
      ('k3r3/8/8/3pP3/8/8/8/4K3 w - - 0 1', 'e5d6'),
      ('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1', 'e2d3'),
      ('rnbqkbnr/pppp1pp1/7p/8/P2Pp3/7P/1PP1PPP1/RNBQKBNR b KQkq - 0 4', 'e4d3'),
    ]) {
      final game = ChessGameController(initialFen: fen);
      final legal = VoiceMoveResolver.legalMovesFromPosition(game.position);
      expect(legal.any((m) => m.uci == uci), isFalse, reason: fen);
      expect(game.playUci(uci), isFalse, reason: fen);
      expect(game.lastMove, isNull);
    }
  });

  test('All 23 supplied positions.json fixtures match expectedLegalUci exactly', () {
    final fixtures = jsonDecode(io.File('test/fixtures/positions.json').readAsStringSync()) as List<dynamic>;
    expect(fixtures.length, 23);
    for (int i = 0; i < fixtures.length; i++) {
      final f = fixtures[i] as Map<String, dynamic>;
      final fen = f['fen'] as String;
      final voiceKey = f['voiceKey'] as String;
      final expected = (f['expectedLegalUci'] as List<dynamic>).map((e) => e.toString()).toSet();
      final pos = Chess.fromSetup(Setup.parseFen(fen));
      final res = resolver.resolveByVoiceKey(pos: pos, voiceKey: voiceKey);
      final actual = res.candidates.map((m) => m.uci).toSet();
      expect(actual, expected, reason: 'Fixture #$i ($voiceKey) on $fen');
    }
  });

  test('150+ automated parser test cases (English, Hindi, Hinglish, NATO, Devanagari, SAN, captures, utilities)', () {
    final moveCases = <(String input, Role? role, String? target, {bool capture, Role? promo, bool ks, bool qs})>[
      // 1..64: All 64 squares compact & spoken (pawn default)
      for (final f in ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'])
        for (int r = 1; r <= 8; r++)
          ('$f$r', Role.pawn, '$f$r', capture: false, promo: null, ks: false, qs: false),
      // 65..72: Spoken English ranks 1..8
      ('e one', Role.pawn, 'e1', capture: false, promo: null, ks: false, qs: false),
      ('e two', Role.pawn, 'e2', capture: false, promo: null, ks: false, qs: false),
      ('e three', Role.pawn, 'e3', capture: false, promo: null, ks: false, qs: false),
      ('e four', Role.pawn, 'e4', capture: false, promo: null, ks: false, qs: false),
      ('e five', Role.pawn, 'e5', capture: false, promo: null, ks: false, qs: false),
      ('e six', Role.pawn, 'e6', capture: false, promo: null, ks: false, qs: false),
      ('e seven', Role.pawn, 'e7', capture: false, promo: null, ks: false, qs: false),
      ('e eight', Role.pawn, 'e8', capture: false, promo: null, ks: false, qs: false),
      // 73..80: NATO phonetic Alpha..Hotel
      ('alpha three', Role.pawn, 'a3', capture: false, promo: null, ks: false, qs: false),
      ('bravo four', Role.pawn, 'b4', capture: false, promo: null, ks: false, qs: false),
      ('charlie five', Role.pawn, 'c5', capture: false, promo: null, ks: false, qs: false),
      ('delta four', Role.pawn, 'd4', capture: false, promo: null, ks: false, qs: false),
      ('echo four', Role.pawn, 'e4', capture: false, promo: null, ks: false, qs: false),
      ('foxtrot five', Role.pawn, 'f5', capture: false, promo: null, ks: false, qs: false),
      ('golf six', Role.pawn, 'g6', capture: false, promo: null, ks: false, qs: false),
      ('hotel three', Role.pawn, 'h3', capture: false, promo: null, ks: false, qs: false),
      // 81..94: Case sensitivity & piece names
      ('B4', Role.pawn, 'b4', capture: false, promo: null, ks: false, qs: false),
      ('B F four', Role.bishop, 'f4', capture: false, promo: null, ks: false, qs: false),
      ('Bishop f4', Role.bishop, 'f4', capture: false, promo: null, ks: false, qs: false),
      ('Bf4', Role.bishop, 'f4', capture: false, promo: null, ks: false, qs: false),
      ('Knight f3', Role.knight, 'f3', capture: false, promo: null, ks: false, qs: false),
      ('N f three', Role.knight, 'f3', capture: false, promo: null, ks: false, qs: false),
      ('Horse f3', Role.knight, 'f3', capture: false, promo: null, ks: false, qs: false),
      ('Queen h5', Role.queen, 'h5', capture: false, promo: null, ks: false, qs: false),
      ('King e2', Role.king, 'e2', capture: false, promo: null, ks: false, qs: false),
      ('Rook d1', Role.rook, 'd1', capture: false, promo: null, ks: false, qs: false),
      ('Pawn e4', Role.pawn, 'e4', capture: false, promo: null, ks: false, qs: false),
      ('Nbd2', Role.knight, 'd2', capture: false, promo: null, ks: false, qs: false),
      ('N1d2', Role.knight, 'd2', capture: false, promo: null, ks: false, qs: false),
      ('knight from b1 to d2', Role.knight, 'd2', capture: false, promo: null, ks: false, qs: false),
      // 95..106: Hindi & Hinglish moves + Devanagari digits
      ('ई फोर', Role.pawn, 'e4', capture: false, promo: null, ks: false, qs: false),
      ('डी फोर', Role.pawn, 'd4', capture: false, promo: null, ks: false, qs: false),
      ('घोड़ा एफ थ्री', Role.knight, 'f3', capture: false, promo: null, ks: false, qs: false),
      ('ऊँट एफ फोर', Role.bishop, 'f4', capture: false, promo: null, ks: false, qs: false),
      ('हाथी डी वन', Role.rook, 'd1', capture: false, promo: null, ks: false, qs: false),
      ('रानी एच फाइव', Role.queen, 'h5', capture: false, promo: null, ks: false, qs: false),
      ('वज़ीर एच फाइव', Role.queen, 'h5', capture: false, promo: null, ks: false, qs: false),
      ('राजा ई टू', Role.king, 'e2', capture: false, promo: null, ks: false, qs: false),
      ('प्यादा ई फोर', Role.pawn, 'e4', capture: false, promo: null, ks: false, qs: false),
      ('सिपाही सी चार', Role.pawn, 'c4', capture: false, promo: null, ks: false, qs: false),
      ('ई ४', Role.pawn, 'e4', capture: false, promo: null, ks: false, qs: false),
      ('घोड़ा एफ ३', Role.knight, 'f3', capture: false, promo: null, ks: false, qs: false),
      // 107..118: Captures (English + Hindi)
      ('exd5', Role.pawn, 'd5', capture: true, promo: null, ks: false, qs: false),
      ('Bxc4', Role.bishop, 'c4', capture: true, promo: null, ks: false, qs: false),
      ('bxc4', Role.pawn, 'c4', capture: true, promo: null, ks: false, qs: false),
      ('bishop takes c6', Role.bishop, 'c6', capture: true, promo: null, ks: false, qs: false),
      ('knight captures e5', Role.knight, 'e5', capture: true, promo: null, ks: false, qs: false),
      ('queen kills f7', Role.queen, 'f7', capture: true, promo: null, ks: false, qs: false),
      ('rook takes on d8', Role.rook, 'd8', capture: true, promo: null, ks: false, qs: false),
      ('king takes e2', Role.king, 'e2', capture: true, promo: null, ks: false, qs: false),
      ('pawn takes f4', Role.pawn, 'f4', capture: true, promo: null, ks: false, qs: false),
      ('e takes d5', Role.pawn, 'd5', capture: true, promo: null, ks: false, qs: false),
      ('ऊँट मारो सी सिक्स', Role.bishop, 'c6', capture: true, promo: null, ks: false, qs: false),
      ('घोड़ा ले लो ई फाइव', Role.knight, 'e5', capture: true, promo: null, ks: false, qs: false),
      // 119..128: Castling
      ('O-O', Role.king, null, capture: false, promo: null, ks: true, qs: false),
      ('0-0', Role.king, null, capture: false, promo: null, ks: true, qs: false),
      ('short castle', Role.king, null, capture: false, promo: null, ks: true, qs: false),
      ('castle kingside', Role.king, null, capture: false, promo: null, ks: true, qs: false),
      ('छोटी कैसलिंग', Role.king, null, capture: false, promo: null, ks: true, qs: false),
      ('O-O-O', Role.king, null, capture: false, promo: null, ks: false, qs: true),
      ('0-0-0', Role.king, null, capture: false, promo: null, ks: false, qs: true),
      ('long castle', Role.king, null, capture: false, promo: null, ks: false, qs: true),
      ('castle queenside', Role.king, null, capture: false, promo: null, ks: false, qs: true),
      ('बड़ी कैसलिंग', Role.king, null, capture: false, promo: null, ks: false, qs: true),
      // 129..136: Promotions & coordinate UCI
      ('e8=Q', Role.pawn, 'e8', capture: false, promo: Role.queen, ks: false, qs: false),
      ('e8=N', Role.pawn, 'e8', capture: false, promo: Role.knight, ks: false, qs: false),
      ('e7e8q', null, 'e8', capture: false, promo: Role.queen, ks: false, qs: false),
      ('e7e8n', null, 'e8', capture: false, promo: Role.knight, ks: false, qs: false),
      ('a7b8r', null, 'b8', capture: false, promo: Role.rook, ks: false, qs: false),
      ('e2 to e4', null, 'e4', capture: false, promo: null, ks: false, qs: false),
      ('e8 promote to knight', Role.pawn, 'e8', capture: false, promo: Role.knight, ks: false, qs: false),
      ('h1 promote to bishop', Role.pawn, 'h1', capture: false, promo: Role.bishop, ks: false, qs: false),
      ('e8 promote to rook', Role.pawn, 'e8', capture: false, promo: Role.rook, ks: false, qs: false),
      ('e8 promote to queen', Role.pawn, 'e8', capture: false, promo: Role.queen, ks: false, qs: false),
      ('a8=Q', Role.pawn, 'a8', capture: false, promo: Role.queen, ks: false, qs: false),
      ('b8=B', Role.pawn, 'b8', capture: false, promo: Role.bishop, ks: false, qs: false),
    ];

    int count = 0;
    for (final c in moveCases) {
      final parsed = parser.parse(c.$1);
      expect(parsed, isA<ParsedMoveCommand>(), reason: 'Failed move parse: "${c.$1}"');
      final mv = (parsed as ParsedMoveCommand).interpretations.first;
      expect(mv.role, c.$2, reason: 'Role mismatch for "${c.$1}"');
      if (c.$3 != null) expect(mv.targetSquare?.name, c.$3, reason: 'Target mismatch for "${c.$1}"');
      expect(mv.requiresCapture, c.capture, reason: 'Capture flag mismatch for "${c.$1}"');
      expect(mv.promotion, c.promo, reason: 'Promotion mismatch for "${c.$1}"');
      expect(mv.isCastleKingside, c.ks, reason: 'KS castle mismatch for "${c.$1}"');
      expect(mv.isCastleQueenside, c.qs, reason: 'QS castle mismatch for "${c.$1}"');
      count++;
    }

    // 141..164: Utility commands in English & Hindi/Hinglish (24 cases!)
    final utilCases = <(String, VoiceUtilityCommand)>[
      ('repeat', VoiceUtilityCommand.repeat),
      ('दोहराओ', VoiceUtilityCommand.repeat),
      ('last move', VoiceUtilityCommand.lastMove),
      ('पिछली चाल', VoiceUtilityCommand.lastMove),
      ('my time', VoiceUtilityCommand.myTime),
      ('मेरा समय', VoiceUtilityCommand.myTime),
      ('opponent time', VoiceUtilityCommand.opponentTime),
      ('whose turn', VoiceUtilityCommand.whoseTurn),
      ('किसकी बारी', VoiceUtilityCommand.whoseTurn),
      ('read board', VoiceUtilityCommand.readBoard),
      ('read white pieces', VoiceUtilityCommand.readWhitePieces),
      ('read black pieces', VoiceUtilityCommand.readBlackPieces),
      ('where is my king', VoiceUtilityCommand.whereIsMyKing),
      ('flip board', VoiceUtilityCommand.flipBoard),
      ('cancel', VoiceUtilityCommand.cancel),
      ('रद्द', VoiceUtilityCommand.cancel),
      ('confirm', VoiceUtilityCommand.confirm),
      ('हाँ', VoiceUtilityCommand.confirm),
      ('stop listening', VoiceUtilityCommand.stopListening),
      ('offer draw', VoiceUtilityCommand.offerDraw),
      ('accept draw', VoiceUtilityCommand.acceptDraw),
      ('decline draw', VoiceUtilityCommand.declineDraw),
      ('resign', VoiceUtilityCommand.resign),
      ('undo', VoiceUtilityCommand.undo),
      ('restart', VoiceUtilityCommand.restart),
    ];
    for (final u in utilCases) {
      final parsed = parser.parse(u.$1);
      expect(parsed, isA<ParsedUtilityCommand>(), reason: 'Utility failed: "${u.$1}"');
      expect((parsed as ParsedUtilityCommand).command, u.$2);
      count++;
    }

    // 166..169: Rejects "e to" (never confuses "to" with "two") and garbage
    for (final bad in ['e to', '', '   ', 'banana sandwich']) {
      expect(parser.parse(bad), isA<ParsedUnrecognized>(), reason: 'Should reject "$bad"');
      count++;
    }

    expect(count, greaterThanOrEqualTo(150));
    expect(VoiceUtilityCommand.resign.requiresConfirmation, isTrue);
    expect(VoiceUtilityCommand.acceptDraw.requiresConfirmation, isTrue);
    expect(VoiceUtilityCommand.restart.requiresConfirmation, isTrue);
  });

  test('Capture rules: en passant, false capture rejection, B takes C4 ambiguity, promotion prompt', () {
    // 1. En passant via explicit capture phrase AND plain destination
    final epPos = Chess.fromSetup(Setup.parseFen('4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1'));
    final epCapParsed = parser.parse('e takes d6') as ParsedMoveCommand;
    final epCapRes = resolver.resolve(pos: epPos, command: epCapParsed);
    expect(epCapRes.singleMove?.uci, 'e5d6');
    expect(epCapRes.singleMove?.isEnPassant, isTrue);
    expect(epCapRes.singleMove?.capturedRole, Role.pawn);

    // 2. False capture request rejected on empty square
    final startPos = Chess.initial;
    final falseCapParsed = parser.parse('pawn takes e4') as ParsedMoveCommand;
    expect(resolver.resolve(pos: startPos, command: falseCapParsed).status, VoiceMoveResolutionStatus.notFound);

    // 3. "B takes C four" considers BOTH Bishop (Bxc4) and b-file pawn (bxc4) -> ambiguous!
    final ambigPos = Chess.fromSetup(Setup.parseFen('4k3/8/8/8/2p5/1P1B4/8/4K3 w - - 0 1'));
    final bTakes = parser.parse('B takes C four') as ParsedMoveCommand;
    expect(bTakes.interpretations.length, 2);
    final ambigRes = resolver.resolve(pos: ambigPos, command: bTakes);
    expect(ambigRes.status, VoiceMoveResolutionStatus.ambiguous);
    expect(ambigRes.candidates.map((m) => m.uci).toSet(), {'d3c4', 'b3c4'});

    // 4. Case-sensitive written SAN distinguishes Bxc4 vs bxc4
    final sanBishop = resolver.resolve(pos: ambigPos, command: parser.parse('Bxc4') as ParsedMoveCommand);
    expect(sanBishop.singleMove?.uci, 'd3c4');
    final sanPawn = resolver.resolve(pos: ambigPos, command: parser.parse('bxc4') as ParsedMoveCommand);
    expect(sanPawn.singleMove?.uci, 'b3c4');

    // 5. Missing promotion target asks clarification (never auto-promotes to Queen!)
    final promoPos = Chess.fromSetup(Setup.parseFen('k7/4P3/8/8/8/8/8/4K3 w - - 0 1'));
    final noPromoRes = resolver.resolve(pos: promoPos, command: parser.parse('e8') as ParsedMoveCommand);
    expect(noPromoRes.status, VoiceMoveResolutionStatus.needsPromotionChoice);
    expect(noPromoRes.candidates.length, 4);
    final chosenN = resolver.resolvePromotionChoice(pending: noPromoRes.candidates, promotion: Role.knight);
    expect(chosenN.singleMove?.uci, 'e7e8n');
  });

  test('VoiceAnnouncementService outputs pronounceable English & Hindi without raw SAN', () {
    final shortB = VoiceAnnouncementService.formatMove(
      style: VoiceAnnouncementStyle.shortNotation,
      movedBy: Side.white,
      movedRole: Role.bishop,
      from: Square.c1,
      to: Square.f4,
    );
    expect(shortB, 'B F Four');
    expect(shortB.contains('Bf4'), isFalse);

    final detailed = VoiceAnnouncementService.formatMove(
      style: VoiceAnnouncementStyle.detailed,
      movedBy: Side.black,
      movedRole: Role.bishop,
      from: Square.c8,
      to: Square.f5,
    );
    expect(detailed, 'Black Bishop from C Eight to F Five');

    final hindi = VoiceAnnouncementService.formatMove(
      style: VoiceAnnouncementStyle.hindi,
      movedBy: Side.black,
      movedRole: Role.bishop,
      from: Square.c8,
      to: Square.f5,
    );
    expect(hindi, 'काले का ऊँट एफ पाँच पर');

    final castle = VoiceAnnouncementService.formatMove(
      style: VoiceAnnouncementStyle.standard,
      movedBy: Side.white,
      movedRole: Role.king,
      from: Square.e1,
      to: Square.g1,
      isCastle: true,
    );
    expect(castle, 'Castle kingside');
    expect(castle.contains('O-O'), isFalse);
  });

  test('Instant is the default and saved confirmation choices round-trip', () {
    expect(const VoicePreferences().confirmPolicy, VoiceConfirmPolicy.instant);
    expect(const VoicePreferences().autoListenOnMyTurn, isFalse);
    expect(VoicePreferences.fromJson({}).confirmPolicy, VoiceConfirmPolicy.instant);
    expect(VoicePreferences.fromJson({}).autoListenOnMyTurn, isFalse);
    final legacy = VoicePreferences.fromJson({
      'mode': 'handsFree',
      'language': 'hi-IN',
      'autoListenOnMyTurn': true,
      'confirmPolicy': 'uncertainOnly',
    });
    expect(legacy.confirmPolicy, VoiceConfirmPolicy.instant);
    expect(legacy.autoListenOnMyTurn, isFalse);
    expect(legacy.mode, VoiceMode.handsFree);
    expect(legacy.language, 'hi-IN');
    final savedV2Auto = legacy.copyWith(autoListenOnMyTurn: true).toJson();
    expect(savedV2Auto['autoListenVersion'], 2);
    expect(VoicePreferences.fromJson(savedV2Auto).autoListenOnMyTurn, isTrue);
    expect(VoicePreferences.fromJson({'confirmPolicy': 'always'}).confirmPolicy,
        VoiceConfirmPolicy.always);
    for (final policy in VoiceConfirmPolicy.values) {
      final saved = legacy.copyWith(confirmPolicy: policy).toJson();
      expect(VoicePreferences.fromJson(saved).confirmPolicy, policy);
    }
  });

  test('VoiceSessionController enforces stale guard, duplicate dedup, TTS echo block, confirmations & fallback', () async {
    final game = ChessGameController(allowUndo: true, allowHints: false);
    final bridge = _FakeVoiceBridge();
    final playedMoves = <String>[];
    bool resigned = false;

    final ctrl = VoiceSessionController(
      speech: SpeechRecognitionService(bridge: bridge),
      permissions: VoicePermissionManager(bridge),
      parser: parser,
      resolver: resolver,
      initialPreferences: const VoicePreferences(
        mode: VoiceMode.handsFree,
        autoListenOnMyTurn: true,
        preferOnDeviceRecognition: true,
      ),
      callbacks: VoiceSessionCallbacks(
        currentSnapshot: () => VoiceTurnSnapshot(
          gameId: 'g1',
          fen: game.fen,
          ply: game.moves.length,
          turn: game.turn,
        ),
        currentGame: () => game,
        playerSide: () => Side.white,
        isMyTurn: () => !game.isGameOver && game.turn == Side.white,
        myTimeMs: () => 180000,
        opponentTimeMs: () => 180000,
        canUndo: () => true,
        canRestart: () => true,
        submitMove: (from, to, promo) {
          playedMoves.add('${from.name}${to.name}${promo?.letter ?? ""}');
          game.playSquares(from, to, promotion: promo);
        },
        onFlipBoard: () {},
        onOfferDraw: () {},
        onAcceptDraw: () {},
        onDeclineDraw: () {},
        onResign: () => resigned = true,
        onUndo: () => game.undoLastMove(),
        onRestart: () {},
      ),
    );

    // 1. Permission denied stops cleanly without crashing
    bridge.permGranted = false;
    await ctrl.startListeningTurn();
    expect(ctrl.state, VoiceSessionState.stopped);
    expect(ctrl.lastError, contains('denied'));

    // 2. Partial results never execute moves
    bridge.permGranted = true;
    bridge.onDeviceAvail = false; // offline fallback check
    await ctrl.startListeningTurn();
    expect(ctrl.onDeviceAvailable, isFalse);
    bridge.emit(const VoicePlatformEvent(type: 'partial', text: 'e4'));
    await Future<void>.delayed(Duration.zero);
    expect(playedMoves, isEmpty);

    // 3. Stale snapshot rejected!
    final staleSnap = VoiceTurnSnapshot(gameId: 'g1', fen: game.fen, ply: 0, turn: Side.white);
    game.playSan('d4');
    await ctrl.processTranscript('e5', snapshotOverride: staleSnap);
    expect(playedMoves, isEmpty);
    expect(ctrl.lastError, contains('Board changed'));

    // 4. Duplicate speech callback suppression
    game.undoLastMove();
    bridge.emit(const VoicePlatformEvent(type: 'tts_done'));
    await Future<void>.delayed(Duration.zero);
    final freshSnap = VoiceTurnSnapshot(gameId: 'g1', fen: game.fen, ply: 0, turn: Side.white);
    // Even below the Uncertain Only threshold, a unique final move plays once.
    await ctrl.processTranscript('e4', confidence: 0.45, snapshotOverride: freshSnap);
    expect(ctrl.hasPendingConfirmation, isFalse);
    expect(playedMoves, ['e2e4']);
    await ctrl.processTranscript('e4', snapshotOverride: freshSnap);
    expect(playedMoves, ['e2e4']);

    // 5. TTS echo prevention discards transcript fired while speaking
    bridge.emit(const VoicePlatformEvent(type: 'tts_start'));
    await Future<void>.delayed(Duration.zero);
    bridge.emit(const VoicePlatformEvent(type: 'final', text: 'd4', confidence: 0.99));
    await Future<void>.delayed(Duration.zero);
    expect(playedMoves.length, 1);

    // 6. Irreversible command (`resign`) ALWAYS requires confirmation even in instant mode!
    bridge.emit(const VoicePlatformEvent(type: 'tts_done'));
    await Future<void>.delayed(Duration.zero);
    game.playSan('e5'); // now White's turn again
    final snap2 = VoiceTurnSnapshot(gameId: 'g1', fen: game.fen, ply: game.moves.length, turn: Side.white);
    await ctrl.processTranscript('resign', snapshotOverride: snap2);
    expect(resigned, isFalse);
    expect(ctrl.pendingConfirmUtility, VoiceUtilityCommand.resign);
    await ctrl.confirmPending();
    expect(resigned, isTrue);

    ctrl.dispose();
  });

  VoiceSessionController session(
    _FakeVoiceBridge bridge,
    ChessGameController game, {
    VoiceMode mode = VoiceMode.handsFree,
    bool autoListenOnMyTurn = false,
    VoiceConfirmPolicy confirmPolicy = VoiceConfirmPolicy.instant,
  }) {
    final ctrl = VoiceSessionController(
      speech: SpeechRecognitionService(bridge: bridge),
      permissions: VoicePermissionManager(bridge),
      parser: parser,
      resolver: resolver,
      initialPreferences: VoicePreferences(
        mode: mode,
        autoListenOnMyTurn: autoListenOnMyTurn,
        confirmPolicy: confirmPolicy,
      ),
      callbacks: VoiceSessionCallbacks(
        currentSnapshot: () => VoiceTurnSnapshot(
          gameId: 'voice', fen: game.fen, ply: game.moves.length, turn: game.turn,
        ),
        currentGame: () => game,
        playerSide: () => Side.white,
        isMyTurn: () => !game.isGameOver && game.turn == Side.white,
        myTimeMs: () => 180000,
        opponentTimeMs: () => 180000,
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
    return ctrl;
  }

  testWidgets('Only native readiness reports listening and only the final plays a move', (tester) async {
    final bridge = _FakeVoiceBridge()..onDeviceAvail = false;
    final game = ChessGameController();
    final ctrl = session(bridge, game);
    ctrl.updatePreferences(ctrl.preferences.copyWith(recognitionEngine: VoiceRecognitionEngine.android));
    await ctrl.startListeningTurn();
    expect(ctrl.state, VoiceSessionState.starting);
    expect(ctrl.statusMessage, isNot('Speak now'));
    expect(bridge.lastPreferOffline, isFalse);
    expect(bridge.lastEngine, 'android');
    bridge.emit(const VoicePlatformEvent(type: 'status', status: 'listening'));
    await tester.pump();
    expect(ctrl.state, VoiceSessionState.listening);
    expect(ctrl.statusMessage, 'Speak now');
    bridge.emit(const VoicePlatformEvent(type: 'partial', text: 'd4'));
    await tester.pump();
    expect(ctrl.state, VoiceSessionState.recognizing);
    expect(ctrl.partialText, 'd4');
    expect(game.moves, isEmpty);
    bridge.emit(const VoicePlatformEvent(type: 'status', status: 'processing'));
    await tester.pump();
    expect(ctrl.state, VoiceSessionState.resolving);
    bridge.emit(const VoicePlatformEvent(type: 'final', text: 'e four'));
    await tester.pump();
    expect(game.uciMoves, ['e2e4']);
    expect(ctrl.micActive, isFalse);
    await tester.pump(const Duration(seconds: 20));
    expect(bridge.startListenCalls, 1);
    ctrl.dispose();
  });

  testWidgets('Silent startup is cancelled and falls back once even in tap mode', (tester) async {
    final bridge = _FakeVoiceBridge();
    final game = ChessGameController();
    final ctrl = session(bridge, game, mode: VoiceMode.tapToSpeak);
    ctrl.updatePreferences(ctrl.preferences.copyWith(recognitionEngine: VoiceRecognitionEngine.android));
    await ctrl.startListeningTurn(userInitiated: true);
    expect(bridge.lastPreferOffline, isTrue);
    await tester.pump(const Duration(seconds: 5));
    expect(ctrl.state, VoiceSessionState.recovering);
    expect(bridge.cancelListenCalls, 1);
    bridge.emit(const VoicePlatformEvent(type: 'final', text: 'a4'));
    await tester.pump();
    expect(game.moves, isEmpty);
    await tester.pump(const Duration(milliseconds: 400));
    expect(bridge.startListenCalls, 2);
    expect(bridge.lastPreferOffline, isFalse);
    await tester.pump(const Duration(seconds: 6));
    expect(ctrl.micActive, isFalse);
    expect(ctrl.lastError, contains('did not start'));
    await tester.pump(const Duration(seconds: 20));
    expect(bridge.startListenCalls, 2);
    ctrl.dispose();
  });

  testWidgets('Missing speech model falls back and recovers after TTS', (tester) async {
    final bridge = _FakeVoiceBridge();
    final game = ChessGameController();
    final ctrl = session(bridge, game, autoListenOnMyTurn: true);
    ctrl.updatePreferences(
      ctrl.preferences.copyWith(recognitionEngine: VoiceRecognitionEngine.android),
      autoStart: false,
    );
    ctrl.onTurnChanged();
    await tester.pump();
    expect(bridge.startListenCalls, 1);
    bridge.emit(const VoicePlatformEvent(type: 'error', errorMessage: 'language_unavailable'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(bridge.lastPreferOffline, isFalse);
    expect(bridge.startListenCalls, 2);
    bridge.emit(const VoicePlatformEvent(type: 'tts_start'));
    bridge.emit(const VoicePlatformEvent(type: 'final', text: 'd4'));
    await tester.pump();
    expect(ctrl.micActive, isFalse);
    expect(game.moves, isEmpty);
    bridge.emit(const VoicePlatformEvent(type: 'tts_done'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(bridge.startListenCalls, 3);
    bridge.emit(const VoicePlatformEvent(type: 'final', text: 'e4'));
    await tester.pump();
    expect(game.uciMoves, ['e2e4']);
    ctrl.dispose();
  });

  testWidgets('No audio or missing final never leaves the mic stuck', (tester) async {
    final bridge = _FakeVoiceBridge()..onDeviceAvail = false;
    final game = ChessGameController();
    final ctrl = session(bridge, game, mode: VoiceMode.tapToSpeak);
    ctrl.updatePreferences(
      ctrl.preferences.copyWith(recognitionEngine: VoiceRecognitionEngine.android),
      autoStart: false,
    );
    for (final status in ['listening', 'recognizing', 'processing']) {
      await ctrl.startListeningTurn(userInitiated: true);
      bridge.emit(VoicePlatformEvent(type: 'status', status: status));
      await tester.pump();
      await tester.pump(const Duration(seconds: 16));
      expect(ctrl.state, VoiceSessionState.idle);
      expect(ctrl.micActive, isFalse);
      expect(ctrl.lastError, isNotNull);
    }
    expect(game.moves, isEmpty);
    expect(bridge.cancelListenCalls, 3);
    ctrl.dispose();
  });

  testWidgets('Background and stop suppress stale results, errors and retries', (tester) async {
    final bridge = _FakeVoiceBridge();
    final game = ChessGameController();
    final ctrl = session(bridge, game, autoListenOnMyTurn: true);
    await ctrl.startListeningTurn();
    await ctrl.pauseForBackground();
    bridge.emit(const VoicePlatformEvent(type: 'final', text: 'd4'));
    await tester.pump(const Duration(seconds: 15));
    expect(bridge.startListenCalls, 1);
    ctrl.resumeFromBackground();
    await tester.pump();
    expect(bridge.startListenCalls, 2);
    bridge.emit(const VoicePlatformEvent(type: 'error', errorMessage: 'speech_timeout'));
    await tester.pump();
    await ctrl.stopSession();
    bridge.emit(const VoicePlatformEvent(type: 'status', status: 'listening'));
    bridge.emit(const VoicePlatformEvent(type: 'final', text: 'e4'));
    await tester.pump(const Duration(seconds: 20));
    expect(game.moves, isEmpty);
    expect(ctrl.state, VoiceSessionState.stopped);
    expect(bridge.startListenCalls, 2);
    ctrl.dispose();
  });

  testWidgets('Muted microphone gives actionable feedback instead of looping', (tester) async {
    final bridge = _FakeVoiceBridge();
    final ctrl = session(bridge, ChessGameController());
    await ctrl.startListeningTurn();
    bridge.emit(const VoicePlatformEvent(type: 'partial', text: 'old text'));
    bridge.emit(const VoicePlatformEvent(type: 'error', errorMessage: 'mic_muted'));
    await tester.pump();
    expect(ctrl.partialText, isEmpty);
    expect(ctrl.state, VoiceSessionState.stopped);
    expect(ctrl.statusMessage, contains('muted'));
    await tester.pump(const Duration(seconds: 20));
    expect(bridge.startListenCalls, 1);
    ctrl.dispose();
  });

  testWidgets('Permission dialog resumes the original tap once and honours manual stop', (tester) async {
    for (final stop in [false, true]) {
      final bridge = _FakeVoiceBridge()
        ..permGranted = false
        ..permissionDialog = Completer<bool>();
      final ctrl = session(bridge, ChessGameController(), mode: VoiceMode.tapToSpeak);
      final pending = ctrl.startListeningTurn(userInitiated: true);
      await tester.pump();
      await ctrl.pauseForBackground();
      if (stop) await ctrl.stopSession();
      ctrl.resumeFromBackground();
      bridge.permissionDialog!.complete(true);
      await pending;
      await tester.pump();
      expect(bridge.startListenCalls, stop ? 0 : 1);
      expect(bridge.permissionCalls, 1);
      ctrl.dispose();
    }
  });

  testWidgets('Permission result before resume never records in the background or re-prompts', (tester) async {
    for (final granted in [true, false]) {
      final bridge = _FakeVoiceBridge()
        ..permGranted = false
        ..permissionDialog = Completer<bool>();
      final ctrl = session(bridge, ChessGameController(), mode: VoiceMode.tapToSpeak);
      final pending = ctrl.startListeningTurn(userInitiated: true);
      await tester.pump();
      await ctrl.pauseForBackground();
      bridge.permissionDialog!.complete(granted);
      await tester.pump();
      expect(bridge.startListenCalls, 0);
      ctrl.resumeFromBackground();
      await pending;
      expect(bridge.startListenCalls, granted ? 1 : 0, reason: ctrl.statusMessage);
      expect(bridge.permissionCalls, 1);
      if (!granted) expect(ctrl.lastError, contains('denied'));
      ctrl.dispose();
    }
  });

  test('n-best alternatives match legal move, manual tap breaks stuck TTS, and quiet retries persist', () async {
    final game = ChessGameController(allowUndo: true, allowHints: false);
    final bridge = _FakeVoiceBridge();
    final playedMoves = <String>[];

    final ctrl = VoiceSessionController(
      speech: SpeechRecognitionService(bridge: bridge),
      permissions: VoicePermissionManager(bridge),
      parser: parser,
      resolver: resolver,
      initialPreferences: const VoicePreferences(
        mode: VoiceMode.handsFree,
        confirmPolicy: VoiceConfirmPolicy.instant,
        autoListenOnMyTurn: true,
      ),
      callbacks: VoiceSessionCallbacks(
        currentSnapshot: () => VoiceTurnSnapshot(
          gameId: 'g2',
          fen: game.fen,
          ply: game.moves.length,
          turn: game.turn,
        ),
        currentGame: () => game,
        playerSide: () => Side.white,
        isMyTurn: () => !game.isGameOver && game.turn == Side.white,
        myTimeMs: () => 180000,
        opponentTimeMs: () => 180000,
        canUndo: () => true,
        canRestart: () => true,
        submitMove: (from, to, promo) {
          playedMoves.add('${from.name}${to.name}${promo?.letter ?? ""}');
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

    // 1. Overlapping startListening calls are serialized (only 1 session opened!)
    final before = bridge.startListenCalls;
    await Future.wait([ctrl.startListeningTurn(), ctrl.startListeningTurn()]);
    expect(bridge.startListenCalls - before, 1);

    // 2. Manual mic tap (`userInitiated: true`) clears stuck `_isSpeaking` and reopens mic!
    bridge.emit(const VoicePlatformEvent(type: 'tts_start'));
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.isSpeaking, isTrue);
    await ctrl.startListeningTurn(userInitiated: true);
    expect(ctrl.isSpeaking, isFalse);
    expect(ctrl.state, VoiceSessionState.starting);
    bridge.emit(const VoicePlatformEvent(type: 'status', status: 'listening'));
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.state, VoiceSessionState.listening);

    // 3. n-best alternatives: primary misheard "if I", alt #2 "e four" -> executes e2e4!
    final snap = VoiceTurnSnapshot(gameId: 'g2', fen: game.fen, ply: 0, turn: Side.white);
    await ctrl.processTranscript(
      'if I',
      alternatives: const ['if I', 'e four', 'a five'],
      snapshotOverride: snap,
    );
    expect(playedMoves, ['e2e4']);

    // 4. Quiet speech_timeout retries do NOT stop after 3 retries (up to maxQuietTurnRetries = 12).
    game.playSan('c5'); // White's turn again
    for (int i = 0; i < 4; i++) {
      await ctrl.startListeningTurn();
      bridge.emit(const VoicePlatformEvent(type: 'error', errorCode: 6, errorMessage: 'speech_timeout'));
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.state, VoiceSessionState.recovering);
    }

    ctrl.dispose();
  });

  testWidgets('Mic never auto-starts when autoListen is off, but reopens once after questions in Tap to Speak', (tester) async {
    // 1. No auto-listen on game start, turn change, resume, or updatePreferences
    final bridge = _FakeVoiceBridge();
    final game = ChessGameController();
    final ctrl = session(bridge, game, mode: VoiceMode.handsFree, autoListenOnMyTurn: false);
    ctrl.onTurnChanged();
    await ctrl.pauseForBackground();
    ctrl.resumeFromBackground();
    ctrl.updatePreferences(ctrl.preferences.copyWith(language: 'en-US'));
    await tester.pump(const Duration(seconds: 2));
    expect(bridge.startListenCalls, 0);
    ctrl.dispose();

    // 2. Clarification ("Which rook?") reopens mic ONCE in Tap to Speak
    final ambigBridge = _FakeVoiceBridge();
    final ambigGame = ChessGameController(
      initialFen: '4k3/8/8/8/8/8/4K3/R6R w - - 0 1',
    );
    final ambigCtrl = session(ambigBridge, ambigGame, mode: VoiceMode.tapToSpeak);
    await ambigCtrl.processTranscript('rook d1');
    expect(ambigCtrl.pendingClarificationMoves.length, 2);
    expect(ambigCtrl.state, VoiceSessionState.speaking);
    ambigBridge.emit(const VoicePlatformEvent(type: 'tts_done'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(ambigBridge.startListenCalls, 1);
    ambigBridge.emit(const VoicePlatformEvent(type: 'error', errorMessage: 'no_match'));
    await tester.pump(const Duration(seconds: 2));
    expect(ambigBridge.startListenCalls, 1);
    // Unrecognized utterance TTS must NOT reopen mic
    await ambigCtrl.processTranscript('banana');
    ambigBridge.emit(const VoicePlatformEvent(type: 'tts_done'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(ambigBridge.startListenCalls, 1);
    ambigCtrl.dispose();

    // 3. Confirmation ("Confirm?") reopens mic ONCE in Tap to Speak
    final confirmBridge = _FakeVoiceBridge();
    final confirmCtrl = session(
      confirmBridge,
      ChessGameController(),
      mode: VoiceMode.tapToSpeak,
      confirmPolicy: VoiceConfirmPolicy.always,
    );
    await confirmCtrl.processTranscript('e4');
    expect(confirmCtrl.hasPendingConfirmation, isTrue);
    expect(confirmCtrl.state, VoiceSessionState.speaking);
    confirmBridge.emit(const VoicePlatformEvent(type: 'tts_done'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(confirmBridge.startListenCalls, 1);
    confirmCtrl.dispose();

    // 4. Promotion question reopens mic ONCE in Tap to Speak
    final promoBridge = _FakeVoiceBridge();
    final promoGame = ChessGameController(initialFen: 'k7/4P3/8/8/8/8/8/4K3 w - - 0 1');
    final promoCtrl = session(promoBridge, promoGame, mode: VoiceMode.tapToSpeak);
    await promoCtrl.processTranscript('e8');
    expect(promoCtrl.awaitingPromotion, isTrue);
    promoBridge.emit(const VoicePlatformEvent(type: 'tts_done'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(promoBridge.startListenCalls, 1);
    promoCtrl.dispose();
  });

  test('Android STT capitalized/lowercased/punctuated SAN and post-undo replay work cleanly', () async {
    final samples = <(String, Role, String, bool)>[
      ('Nf3.', Role.knight, 'f3', false),
      ('nf3', Role.knight, 'f3', false),
      ('nxd4', Role.knight, 'd4', true),
      ('Cxd4', Role.pawn, 'd4', true),
      ('Cxd4.', Role.pawn, 'd4', true),
      ('Exd5', Role.pawn, 'd5', true),
      ('Dxc5', Role.pawn, 'c5', true),
      ('Fxe5', Role.pawn, 'e5', true),
      ('Gxf6', Role.pawn, 'f6', true),
      ('Hxg5', Role.pawn, 'g5', true),
      ('Axb4', Role.pawn, 'b4', true),
      ('qf7', Role.queen, 'f7', false),
      ('rd1', Role.rook, 'd1', false),
      ('ke2', Role.king, 'e2', false),
      ('c cross d4', Role.pawn, 'd4', true),
      ('knight cuts d4', Role.knight, 'd4', true),
    ];
    for (final (raw, role, sq, cap) in samples) {
      final parsed = parser.parse(raw);
      expect(parsed, isA<ParsedMoveCommand>(), reason: 'Failed to parse "$raw"');
      final mv = (parsed as ParsedMoveCommand).interpretations.first;
      expect(mv.role, role, reason: raw);
      expect(mv.targetSquare?.name, sq, reason: raw);
      expect(mv.requiresCapture, cap, reason: raw);
    }
    // Written case-sensitive B vs b still stays strictly distinct!
    expect((parser.parse('Bxc4') as ParsedMoveCommand).interpretations.first.role, Role.bishop);
    expect((parser.parse('bxc4') as ParsedMoveCommand).interpretations.first.role, Role.pawn);

    // Undo back to ply 0 must allow re-speaking a move at ply 0 (never dropped by duplicate guard)!
    final game = ChessGameController(allowUndo: true);
    final bridge = _FakeVoiceBridge();
    final ctrl = session(bridge, game, mode: VoiceMode.tapToSpeak);
    await ctrl.processTranscript('e4');
    expect(game.uciMoves, ['e2e4']);
    game.undoLastMove();
    ctrl.onTurnChanged();
    await ctrl.processTranscript('d4');
    expect(game.uciMoves, ['d2d4']);
    ctrl.dispose();
  });

  testWidgets('Never guesses pawn on unknown words, ranks clear alternatives first, and confirms fuzzy aliases', (tester) async {
    // 1. "it g4" does NOT move; asks "Knight g4?" when Knight is the only legal move to g4
    // (Include a7 pawn so the position is not automatically drawn by K+N vs K insufficient material.)
    final kBridge = _FakeVoiceBridge();
    final kGame = ChessGameController(initialFen: '4k3/p7/8/8/8/4N3/8/4K3 w - - 0 1');
    final kCtrl = session(kBridge, kGame, mode: VoiceMode.tapToSpeak);
    await kCtrl.processTranscript('it g4');
    expect(kGame.moves, isEmpty);
    expect(kCtrl.hasPendingConfirmation, isTrue);
    expect(kCtrl.pendingConfirmMove?.uci, 'e3g4');
    expect(kBridge.spoken.last, 'Knight g4?');
    kBridge.emit(const VoicePlatformEvent(type: 'tts_done'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(kBridge.startListenCalls, 1);
    kCtrl.dispose();

    // 2. "knight g4" moves the knight even when pawn g2->g4 is also legal
    final kgBridge = _FakeVoiceBridge();
    final kgGame = ChessGameController(initialFen: '4k3/8/8/8/8/4N3/6P1/4K3 w - - 0 1');
    final kgCtrl = session(kgBridge, kgGame, mode: VoiceMode.tapToSpeak);
    await kgCtrl.processTranscript('knight g4');
    expect(kgGame.uciMoves, ['e3g4']);
    kgCtrl.dispose();

    // 3. "it g4" when BOTH pawn and knight can reach g4 asks clarification and does NOT move
    final bothBridge = _FakeVoiceBridge();
    final bothGame = ChessGameController(initialFen: '4k3/8/8/8/8/4N3/6P1/4K3 w - - 0 1');
    final bothCtrl = session(bothBridge, bothGame, mode: VoiceMode.tapToSpeak);
    await bothCtrl.processTranscript('it g4');
    expect(bothGame.moves, isEmpty);
    expect(bothCtrl.pendingClarificationMoves.map((m) => m.uci).toSet(), {'e3g4', 'g2g4'});
    bothCtrl.dispose();

    // 4. "look d1" asks for confirmation even in instant mode
    final rBridge = _FakeVoiceBridge();
    final rGame = ChessGameController(initialFen: '4k3/8/8/8/8/8/4K3/R7 w - - 0 1');
    final rCtrl = session(rBridge, rGame, mode: VoiceMode.tapToSpeak);
    await rCtrl.processTranscript('look d1');
    expect(rGame.moves, isEmpty);
    expect(rCtrl.hasPendingConfirmation, isTrue);
    expect(rCtrl.pendingConfirmMove?.uci, 'a1d1');
    await rCtrl.confirmPending();
    expect(rGame.uciMoves, ['a1d1']);
    rCtrl.dispose();

    // 5. All fuzzy aliases set usedUncertainAlias and require confirmation
    final fuzzyCases = <(String, Role, String)>[
      ('nite f3', Role.knight, 'f3'),
      ('knife f3', Role.knight, 'f3'),
      ('knit f3', Role.knight, 'f3'),
      ('look d1', Role.rook, 'd1'),
      ('rock d1', Role.rook, 'd1'),
      ('brook d1', Role.rook, 'd1'),
      ('rukh d1', Role.rook, 'd1'),
      ('ruk d1', Role.rook, 'd1'),
      ('ruk even', Role.rook, 'e1'),
      ('rook even', Role.rook, 'e1'),
      ('ruk e1', Role.rook, 'e1'),
      ('bishup f4', Role.bishop, 'f4'),
      ('be shop f4', Role.bishop, 'f4'),
      ('jee four', Role.pawn, 'g4'),
      ('ji four', Role.pawn, 'g4'),
    ];
    for (final (phrase, role, target) in fuzzyCases) {
      final parsed = parser.parse(phrase) as ParsedMoveCommand;
      final interp = parsed.interpretations.single;
      expect(interp.role, role, reason: phrase);
      expect(interp.targetSquare?.name, target, reason: phrase);
      expect(interp.usedUncertainAlias, isTrue, reason: phrase);
    }

    // 6. Clear piece word beats bare square across alternatives
    final altBridge = _FakeVoiceBridge();
    final altGame = ChessGameController(initialFen: '4k3/8/8/8/8/4N3/6P1/4K3 w - - 0 1');
    final altCtrl = session(altBridge, altGame, mode: VoiceMode.tapToSpeak);
    await altCtrl.processTranscript('g4', alternatives: const ['g4', 'knight g4']);
    expect(altGame.uciMoves, ['e3g4']);
    altCtrl.dispose();

    // 7. Conflicting legal bare-square alternatives ask which one instead of guessing
    final clashBridge = _FakeVoiceBridge();
    final clashGame = ChessGameController();
    final clashCtrl = session(clashBridge, clashGame, mode: VoiceMode.tapToSpeak);
    await clashCtrl.processTranscript('e4', alternatives: const ['e4', 'd4']);
    expect(clashGame.moves, isEmpty);
    expect(clashCtrl.pendingClarificationMoves.map((m) => m.uci).toSet(), {'e2e4', 'd2d4'});
    clashCtrl.dispose();

    // 8. Bare square secondary alternative does NOT override primary unknown-word phrase
    final mixBridge = _FakeVoiceBridge();
    final mixGame = ChessGameController(initialFen: '4k3/8/8/8/8/4N3/6P1/4K3 w - - 0 1');
    final mixCtrl = session(mixBridge, mixGame, mode: VoiceMode.tapToSpeak);
    await mixCtrl.processTranscript('it g4', alternatives: const ['it g4', 'g4']);
    expect(mixGame.moves, isEmpty);
    expect(mixCtrl.pendingClarificationMoves.map((m) => m.uci).toSet(), {'e3g4', 'g2g4'});
    mixCtrl.dispose();

    // 9. Known filler words still default cleanly to pawn
    final fillBridge = _FakeVoiceBridge();
    final fillGame = ChessGameController();
    final fillCtrl = session(fillBridge, fillGame, mode: VoiceMode.tapToSpeak);
    await fillCtrl.processTranscript('please move to e4');
    expect(fillGame.uciMoves, ['e2e4']);
    fillCtrl.dispose();
  });

  test('Builds and forwards spoken legal move biasing strings (incl. knight g4 & rook a d1)', () async {
    final pos = Chess.fromSetup(Setup.parseFen('4k3/8/8/8/8/4N3/4K3/R6R w - - 0 1'));
    final hints = VoiceMoveResolver.buildBiasingStrings(pos);
    expect(hints, contains('knight g4'));
    expect(hints, contains('rook a d1'));
    expect(hints, contains('rook h d1'));
    expect(hints.length, lessThanOrEqualTo(100));

    final castlePos = Chess.fromSetup(Setup.parseFen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1'));
    final castleHints = VoiceMoveResolver.buildBiasingStrings(castlePos);
    expect(castleHints, contains('castle kingside'));
    expect(castleHints, contains('castle queenside'));

    final bridge = _FakeVoiceBridge();
    final game = ChessGameController(initialFen: '4k3/8/8/8/8/4N3/4K3/R6R w - - 0 1');
    final ctrl = session(bridge, game, mode: VoiceMode.tapToSpeak);
    await ctrl.startListeningTurn(userInitiated: true);
    expect(bridge.lastBiasingStrings, contains('knight g4'));
    expect(bridge.lastBiasingStrings, contains('rook a d1'));
    ctrl.dispose();
  });

  testWidgets('VoiceControlPanel renders fixed-height 72dp mic, >=48dp buttons, 4 states, no mode chips, and numbered board tap picks candidate', (tester) async {
    final bridge = _FakeVoiceBridge();
    final game = ChessGameController(initialFen: '4k3/8/8/8/8/8/4K3/R6R w - - 0 1');
    final ctrl = session(bridge, game, mode: VoiceMode.tapToSpeak, confirmPolicy: VoiceConfirmPolicy.always);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceControlPanel(
            controller: ctrl,
            prefs: ctrl.preferences,
            onMicTap: () {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );
    expect(find.text('Hands-Free'), findsNothing);
    expect(find.text('Tap'), findsNothing);
    expect(find.text('Blindfold'), findsNothing);
    expect(find.byTooltip('Voice Settings'), findsOneWidget);
    expect(tester.getSize(find.byType(VoiceControlPanel)).height, VoiceControlPanel.panelHeight);
    expect(tester.getSize(find.byType(AnimatedContainer)).width, VoiceControlPanel.micButtonSize);
    expect(tester.getSize(find.byType(AnimatedContainer)).height, VoiceControlPanel.micButtonSize);

    // Speak now state
    await ctrl.startListeningTurn(userInitiated: true);
    bridge.emit(const VoicePlatformEvent(type: 'status', status: 'listening'));
    await tester.pump();
    expect(find.text('Speak now'), findsOneWidget);

    // Confirm state (>=48dp buttons)
    await ctrl.processTranscript('rook a2');
    bridge.emit(const VoicePlatformEvent(type: 'tts_done'));
    await tester.pump();
    expect(find.text('Confirm'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(tester.getSize(find.widgetWithText(ElevatedButton, 'Confirm')).height, greaterThanOrEqualTo(48.0));
    expect(tester.getSize(find.widgetWithText(OutlinedButton, 'Cancel')).height, greaterThanOrEqualTo(48.0));
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(ctrl.hasPendingConfirmation, isFalse);

    // Which piece state (button + numbered square tap on board)
    await ctrl.processTranscript('rook d1');
    bridge.emit(const VoicePlatformEvent(type: 'tts_done'));
    await tester.pump();
    expect(find.text('Which piece?'), findsOneWidget);
    expect(find.text('1 · A1'), findsOneWidget);
    expect(find.text('2 · H1'), findsOneWidget);
    expect(tester.getSize(find.widgetWithText(ElevatedButton, '1 · A1')).height, greaterThanOrEqualTo(48.0));

    final clarify = ctrl.pendingClarificationMoves;
    final numbered = <Square, int>{
      for (int i = 0; i < clarify.length; i++) clarify[i].from: i + 1,
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 320,
            child: ChessBoardWidget(
              board: game.board,
              sideToMove: game.turn,
              resolver: PieceAssetResolver(availableAssets: const {}),
              whiteArmyId: 'standard',
              blackArmyId: 'standard',
              showCoordinates: false,
              numberedSquares: numbered,
              onNumberedSquareTap: (sq) {
                final m = clarify.where((c) => c.from == sq).firstOrNull;
                if (m != null) ctrl.chooseClarificationCandidate(m);
              },
              legalDestinationsFor: game.legalDestinationsFrom,
              isPromotionMove: game.isPromotionMove,
              onMove: (from, to, promo) => game.playSquares(from, to, promotion: promo),
            ),
          ),
        ),
      ),
    );
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.text('2'));
    await tester.pump();
    expect(game.uciMoves, ['h1d1']);
    ctrl.dispose();
  });

  testWidgets('Vosk grammar includes legal moves, controls, [unk], updates every move, never moves on [unk], and routes Hindi to Android', (tester) async {
    final pos = Chess.fromSetup(Setup.parseFen('4k3/8/8/8/8/4N3/4K3/R6R w - - 0 1'));
    final grammar = VoiceMoveResolver.buildVoskGrammar(pos);
    for (final expected in [
      'knight g four',
      'rook a d one',
      'king',
      'queen',
      'rook',
      'bishop',
      'knight',
      'pawn',
      'a',
      'h',
      'one',
      'eight',
      'yes',
      'no',
      'cancel',
      'resign',
      'undo',
      '[unk]',
    ]) {
      expect(grammar, contains(expected), reason: 'Missing "$expected" in Vosk grammar');
    }

    // "[unk]" must never move a piece (alone or inside a phrase).
    expect(parser.parse('[unk]'), isA<ParsedUnrecognized>());
    expect(parser.parse('[unk] e four'), isA<ParsedUnrecognized>());

    final bridge = _FakeVoiceBridge();
    final game = ChessGameController();
    final ctrl = session(bridge, game, mode: VoiceMode.tapToSpeak);
    await ctrl.startListeningTurn(userInitiated: true);
    expect(bridge.lastEngine, 'vosk');
    expect(bridge.lastGrammar, contains('e four'));
    expect(bridge.lastGrammar, contains('[unk]'));

    // "[unk]" never plays a move.
    bridge.emit(const VoicePlatformEvent(type: 'final', text: '[unk]', alternatives: ['[unk]']));
    await tester.pump();
    expect(game.moves, isEmpty);

    // Move updates grammar automatically on onTurnChanged().
    game.playSan('e4');
    ctrl.onTurnChanged();
    expect(bridge.updatedGrammars, isNotEmpty);
    expect(bridge.updatedGrammars.last, contains('e five'));
    expect(bridge.updatedGrammars.last, contains('[unk]'));

    // Hindi always routes to Android SpeechRecognizer.
    ctrl.updatePreferences(
      ctrl.preferences.copyWith(language: 'hi-IN', recognitionEngine: VoiceRecognitionEngine.vosk),
      autoStart: false,
    );
    game.playSan('e5');
    await ctrl.startListeningTurn(userInitiated: true);
    expect(bridge.lastEngine, 'android');

    // Vosk unavailability falls back cleanly to Android SpeechRecognizer.
    ctrl.updatePreferences(
      ctrl.preferences.copyWith(language: 'en-IN', recognitionEngine: VoiceRecognitionEngine.vosk),
      autoStart: false,
    );
    await ctrl.startListeningTurn(userInitiated: true);
    expect(bridge.lastEngine, 'vosk');
    bridge.emit(const VoicePlatformEvent(type: 'error', errorMessage: 'vosk_unavailable'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(bridge.lastEngine, 'android');
    ctrl.dispose();
  });

  test('VoiceAttemptLog caps at 30 entries, stores alternatives/move/result, and records controller events', () async {
    final log = VoiceAttemptLog(persist: false);
    for (int i = 0; i < 35; i++) {
      log.record(
        engine: 'vosk',
        alternatives: ['alt $i', 'alt b $i'],
        chosenMove: 'e4 (e2e4)',
        result: 'played',
      );
    }
    expect(log.entries.length, 30);
    expect(log.entries.first.alternatives, ['alt 34', 'alt b 34']);
    expect(log.entries.last.alternatives, ['alt 5', 'alt b 5']);
    expect(log.formatForClipboard(), contains('alt 34'));
    expect(log.formatForClipboard(), contains('e4 (e2e4)'));
    expect(log.formatForClipboard(), contains('played'));
    expect(log.entries.first.toJson().containsKey('audio'), isFalse);

    final bridge = _FakeVoiceBridge();
    final game = ChessGameController();
    final log2 = VoiceAttemptLog(persist: false);
    final ctrl = VoiceSessionController(
      speech: SpeechRecognitionService(bridge: bridge),
      permissions: VoicePermissionManager(bridge),
      parser: parser,
      resolver: resolver,
      initialPreferences: const VoicePreferences(mode: VoiceMode.tapToSpeak),
      attemptLog: log2,
      callbacks: VoiceSessionCallbacks(
        currentSnapshot: () => VoiceTurnSnapshot(
          gameId: 'log-g', fen: game.fen, ply: game.moves.length, turn: game.turn,
        ),
        currentGame: () => game,
        playerSide: () => Side.white,
        isMyTurn: () => !game.isGameOver && game.turn == Side.white,
        myTimeMs: () => 60000,
        opponentTimeMs: () => 60000,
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
    await ctrl.processTranscript('e4', alternatives: const ['e4', 'e four']);
    expect(log2.entries.first.result, 'played');
    expect(log2.entries.first.chosenMove, 'e4 (e2e4)');
    expect(log2.entries.first.alternatives, ['e4', 'e four']);

    game.playSan('e5');
    ctrl.onTurnChanged();
    await ctrl.processTranscript('[unk]', alternatives: const ['[unk]']);
    expect(log2.entries.first.result, 'unk_rejected');
    expect(log2.entries.first.chosenMove, isNull);
    ctrl.dispose();
  });
}
