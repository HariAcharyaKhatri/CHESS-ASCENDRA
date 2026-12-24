import 'package:dartchess/dartchess.dart';
import 'voice_dictionary.dart';

enum VoiceUtilityCommand {
  repeat,
  lastMove,
  myTime,
  opponentTime,
  whoseTurn,
  readBoard,
  readWhitePieces,
  readBlackPieces,
  whereIsMyKing,
  flipBoard,
  cancel,
  confirm,
  stopListening,
  offerDraw,
  acceptDraw,
  declineDraw,
  resign,
  undo,
  restart,
}

extension VoiceUtilityMeta on VoiceUtilityCommand {
  bool get requiresConfirmation =>
      this == VoiceUtilityCommand.resign ||
      this == VoiceUtilityCommand.acceptDraw ||
      this == VoiceUtilityCommand.restart;
}

sealed class ParsedVoiceInput {
  final String rawTranscript;
  const ParsedVoiceInput(this.rawTranscript);
}

class ParsedUtilityCommand extends ParsedVoiceInput {
  final VoiceUtilityCommand command;
  const ParsedUtilityCommand(super.rawTranscript, this.command);
}

class ParsedClarificationSource extends ParsedVoiceInput {
  final String? sourceFile;
  final int? sourceRank;
  final Square? sourceSquare;
  final Role? promotion;
  final int? optionIndex; // 1-based choice ("option one", "number two")
  final String? sideHint; // 'left' | 'right' | 'kingside' | 'queenside'
  const ParsedClarificationSource(
    super.rawTranscript, {
    this.sourceFile,
    this.sourceRank,
    this.sourceSquare,
    this.promotion,
    this.optionIndex,
    this.sideHint,
  });
}

/// One candidate interpretation of a spoken move command.
/// Multiple interpretations happen legitimately for phrases like `"B takes C four"`
/// (could be Bishop `Bxc4` OR b-file pawn `bxc4`).
class MoveCommandInterpretation {
  final String? voiceKey; // case-sensitive key matching commands.json / capture_commands.json
  final Role? role; // null for explicit coordinate-only moves (e.g. "e2 to e4")
  final Square? sourceSquare;
  final String? sourceFile; // 'a'..'h'
  final int? sourceRank; // 1..8
  final Square? targetSquare;
  final bool requiresCapture;
  final Role? promotion;
  final bool isCastleKingside;
  final bool isCastleQueenside;
  final bool isCastleAny;
  final bool isEnPassantOnly;
  final bool hasExplicitPieceWord;
  final bool hasUnknownWord;
  final List<String> unknownWords;
  final bool usedUncertainAlias;

  const MoveCommandInterpretation({
    this.voiceKey,
    this.role,
    this.sourceSquare,
    this.sourceFile,
    this.sourceRank,
    this.targetSquare,
    this.requiresCapture = false,
    this.promotion,
    this.isCastleKingside = false,
    this.isCastleQueenside = false,
    this.isCastleAny = false,
    this.isEnPassantOnly = false,
    this.hasExplicitPieceWord = false,
    this.hasUnknownWord = false,
    this.unknownWords = const [],
    this.usedUncertainAlias = false,
  });
}

class ParsedMoveCommand extends ParsedVoiceInput {
  final List<MoveCommandInterpretation> interpretations;
  const ParsedMoveCommand(super.rawTranscript, this.interpretations);
}

class ParsedUnrecognized extends ParsedVoiceInput {
  final String reason;
  const ParsedUnrecognized(super.rawTranscript, this.reason);
}

/// Complete English / Hindi / Hinglish / NATO phonetic voice parser strictly preserving
/// case-sensitive distinctions (`B4` pawn vs `B F four` Bishop to f4, `N` Knight, `K` King),
/// `to` vs `two`, mandatory capture flags (`takes`, `x`, `kills`, `मारो`, `ले लो`),
/// explicit coordinates, source disambiguation, castling, and promotions.
class ChessVoiceCommandParser {
  final VoiceDictionary dictionary;

  static const Map<String, Role> _uncertainRoleAliases = {
    'nite': Role.knight,
    'knife': Role.knight,
    'knit': Role.knight,
    'look': Role.rook,
    'rock': Role.rook,
    'brook': Role.rook,
    'rukh': Role.rook,
    'ruk': Role.rook,
    'bishup': Role.bishop,
    '__bishop_fuzzy__': Role.bishop,
  };

  static const Map<String, String> _uncertainFileAliases = {
    'jee': 'g',
    'ji': 'g',
  };

  static const Map<String, Square> _uncertainSquareAliases = {
    'even': Square.e1,
  };

  static const Set<String> _knownFillerWords = {
    'move',
    'play',
    'please',
    'pls',
    'go',
    'put',
    'place',
    'an',
    'the',
    'my',
    'your',
    'in',
    'into',
    'onto',
    'at',
    'on',
    'to',
    'step',
    'chal',
    'chalo',
    'khel',
    'khelo',
    'karo',
    'pe',
    'par',
    'bhai',
    'yaar',
    'कृपया',
    'चलो',
    'चाल',
    'खेलो',
  };

  late final Map<String, Role> _roleLookup;
  late final Map<String, String> _fileLookup;
  late final Map<String, int> _rankLookup;

  ChessVoiceCommandParser(this.dictionary) {
    _roleLookup = {
      'k': Role.king,
      'king': Role.king,
      'राजा': Role.king,
      'किंग': Role.king,
      'बादशाह': Role.king,
      'q': Role.queen,
      'queen': Role.queen,
      'रानी': Role.queen,
      'वजीर': Role.queen,
      'वज़ीर': Role.queen,
      'क्वीन': Role.queen,
      'r': Role.rook,
      'rook': Role.rook,
      'हाथी': Role.rook,
      'रुक': Role.rook,
      'रूक': Role.rook,
      'b': Role.bishop,
      'bishop': Role.bishop,
      'ऊंट': Role.bishop,
      'ऊँट': Role.bishop,
      'बिशप': Role.bishop,
      'n': Role.knight,
      'knight': Role.knight,
      'horse': Role.knight,
      'night': Role.knight,
      'घोड़ा': Role.knight,
      'घोडा': Role.knight,
      'नाइट': Role.knight,
      'p': Role.pawn,
      'pawn': Role.pawn,
      'pon': Role.pawn,
      'प्यादा': Role.pawn,
      'सिपाही': Role.pawn,
      'पॉन': Role.pawn,
    };
    for (final entry in dictionary.roleAliases.entries) {
      final r = _roleFromCode(entry.key);
      if (r == null) continue;
      for (final a in entry.value) {
        _roleLookup[a.trim().toLowerCase()] = r;
      }
    }

    _fileLookup = {
      'a': 'a', 'alpha': 'a', 'alfa': 'a', 'ay': 'a', 'ए': 'a',
      'b': 'b', 'bravo': 'b', 'bee': 'b', 'be': 'b', 'बी': 'b',
      'c': 'c', 'charlie': 'c', 'see': 'c', 'sea': 'c', 'सी': 'c',
      'd': 'd', 'delta': 'd', 'dee': 'd', 'डी': 'd',
      'e': 'e', 'echo': 'e', 'ee': 'e', 'ई': 'e',
      'f': 'f', 'foxtrot': 'f', 'eff': 'f', 'एफ': 'f',
      'g': 'g', 'golf': 'g', 'gee': 'g', 'जी': 'g',
      'h': 'h', 'hotel': 'h', 'aitch': 'h', 'एच': 'h',
    };
    for (final entry in dictionary.fileAliases.entries) {
      for (final a in entry.value) {
        _fileLookup[a.trim().toLowerCase()] = entry.key;
      }
    }

    _rankLookup = {
      '1': 1, 'one': 1, 'won': 1, 'एक': 1, 'वन': 1, '१': 1,
      '2': 2, 'two': 2, 'too': 2, 'दो': 2, 'टू': 2, '२': 2,
      '3': 3, 'three': 3, 'tree': 3, 'तीन': 3, 'थ्री': 3, '३': 3,
      '4': 4, 'four': 4, 'for': 4, 'fore': 4, 'चार': 4, 'फोर': 4, '४': 4,
      '5': 5, 'five': 5, 'पाँच': 5, 'पांच': 5, 'फाइव': 5, '५': 5,
      '6': 6, 'six': 6, 'छह': 6, 'छ': 6, 'सिक्स': 6, '६': 6,
      '7': 7, 'seven': 7, 'सात': 7, 'सेवन': 7, '७': 7,
      '8': 8, 'eight': 8, 'ate': 8, 'आठ': 8, 'एट': 8, '८': 8,
    };
    for (final entry in dictionary.rankAliases.entries) {
      final num = int.tryParse(entry.key);
      if (num == null) continue;
      for (final a in entry.value) {
        _rankLookup[a.trim().toLowerCase()] = num;
      }
    }
  }

  static Role? _roleFromCode(String c) => switch (c.toUpperCase()) {
        'K' => Role.king,
        'Q' => Role.queen,
        'R' => Role.rook,
        'B' => Role.bishop,
        'N' => Role.knight,
        'P' => Role.pawn,
        _ => null,
      };

  static String _codeForRole(Role r) => switch (r) {
        Role.king => 'K',
        Role.queen => 'Q',
        Role.rook => 'R',
        Role.bishop => 'B',
        Role.knight => 'N',
        Role.pawn => 'P',
      };

  static const _utilityPhrases = <String, VoiceUtilityCommand>{
    'repeat': VoiceUtilityCommand.repeat,
    'say again': VoiceUtilityCommand.repeat,
    'दोहराओ': VoiceUtilityCommand.repeat,
    'फिर से बोलो': VoiceUtilityCommand.repeat,
    'last move': VoiceUtilityCommand.lastMove,
    'पिछली चाल': VoiceUtilityCommand.lastMove,
    'my time': VoiceUtilityCommand.myTime,
    'how much time': VoiceUtilityCommand.myTime,
    'मेरा समय': VoiceUtilityCommand.myTime,
    'मेरा टाइम': VoiceUtilityCommand.myTime,
    'opponent time': VoiceUtilityCommand.opponentTime,
    'their time': VoiceUtilityCommand.opponentTime,
    'उसका समय': VoiceUtilityCommand.opponentTime,
    'विरोधी का समय': VoiceUtilityCommand.opponentTime,
    'whose turn': VoiceUtilityCommand.whoseTurn,
    'whose move': VoiceUtilityCommand.whoseTurn,
    'किसकी बारी': VoiceUtilityCommand.whoseTurn,
    'किसकी चाल': VoiceUtilityCommand.whoseTurn,
    'read board': VoiceUtilityCommand.readBoard,
    'बोर्ड पढ़ो': VoiceUtilityCommand.readBoard,
    'read white pieces': VoiceUtilityCommand.readWhitePieces,
    'white pieces': VoiceUtilityCommand.readWhitePieces,
    'सफेद मोहरे': VoiceUtilityCommand.readWhitePieces,
    'read black pieces': VoiceUtilityCommand.readBlackPieces,
    'black pieces': VoiceUtilityCommand.readBlackPieces,
    'काले मोहरे': VoiceUtilityCommand.readBlackPieces,
    'where is my king': VoiceUtilityCommand.whereIsMyKing,
    'मेरा राजा कहाँ है': VoiceUtilityCommand.whereIsMyKing,
    'मेरा राजा कहां है': VoiceUtilityCommand.whereIsMyKing,
    'flip board': VoiceUtilityCommand.flipBoard,
    'बोर्ड घुमाओ': VoiceUtilityCommand.flipBoard,
    'बोर्ड पलटो': VoiceUtilityCommand.flipBoard,
    'cancel': VoiceUtilityCommand.cancel,
    'cancel move': VoiceUtilityCommand.cancel,
    'clear selection': VoiceUtilityCommand.cancel,
    'start again': VoiceUtilityCommand.cancel,
    'no': VoiceUtilityCommand.cancel,
    'रद्द': VoiceUtilityCommand.cancel,
    'नहीं': VoiceUtilityCommand.cancel,
    'कैंसल': VoiceUtilityCommand.cancel,
    'confirm': VoiceUtilityCommand.confirm,
    'yes': VoiceUtilityCommand.confirm,
    'haan': VoiceUtilityCommand.confirm,
    'हाँ': VoiceUtilityCommand.confirm,
    'हां': VoiceUtilityCommand.confirm,
    'कन्फर्म': VoiceUtilityCommand.confirm,
    'stop listening': VoiceUtilityCommand.stopListening,
    'stop mic': VoiceUtilityCommand.stopListening,
    'सुनना बंद करो': VoiceUtilityCommand.stopListening,
    'माइक बंद करो': VoiceUtilityCommand.stopListening,
    'offer draw': VoiceUtilityCommand.offerDraw,
    'draw offer': VoiceUtilityCommand.offerDraw,
    'ड्रॉ ऑफर': VoiceUtilityCommand.offerDraw,
    'ड्रॉ': VoiceUtilityCommand.offerDraw,
    'accept draw': VoiceUtilityCommand.acceptDraw,
    'ड्रॉ मंजूर': VoiceUtilityCommand.acceptDraw,
    'ड्रॉ स्वीकार': VoiceUtilityCommand.acceptDraw,
    'decline draw': VoiceUtilityCommand.declineDraw,
    'reject draw': VoiceUtilityCommand.declineDraw,
    'ड्रॉ अस्वीकार': VoiceUtilityCommand.declineDraw,
    'resign': VoiceUtilityCommand.resign,
    'i resign': VoiceUtilityCommand.resign,
    'हार मानता हूँ': VoiceUtilityCommand.resign,
    'हार': VoiceUtilityCommand.resign,
    'रिजाइन': VoiceUtilityCommand.resign,
    'undo': VoiceUtilityCommand.undo,
    'take back': VoiceUtilityCommand.undo,
    'वापस लो': VoiceUtilityCommand.undo,
    'अनडू': VoiceUtilityCommand.undo,
    'restart': VoiceUtilityCommand.restart,
    'new game': VoiceUtilityCommand.restart,
    'फिर से शुरू करो': VoiceUtilityCommand.restart,
  };

  /// Canonical English utility phrases included in Vosk's chess-only grammar.
  static List<String> get englishUtilityPhrases => _utilityPhrases.keys
      .where((k) => RegExp(r'^[a-z ]+$').hasMatch(k) && k != 'haan')
      .toList(growable: false);

  ParsedVoiceInput parse(
    String raw, {
    bool awaitingClarification = false,
    bool awaitingPromotion = false,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return ParsedUnrecognized(raw, 'Empty transcript.');
    }
    if (trimmed.toLowerCase().contains('[unk]')) {
      return ParsedUnrecognized(raw, 'Unknown speech marker [unk].');
    }

    // 1. Check exact / normalized utility commands first.
    final loweredClean = trimmed
        .toLowerCase()
        .replaceAll(RegExp(r'[.,!?।]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final util = _utilityPhrases[loweredClean];
    if (util != null) {
      return ParsedUtilityCommand(trimmed, util);
    }

    // 2. If waiting strictly for a promotion piece name ("queen", "knight", "रानी", "घोड़ा").
    if (awaitingPromotion) {
      final promoOnly = _parseStandaloneRole(loweredClean);
      if (promoOnly != null &&
          (promoOnly == Role.queen ||
              promoOnly == Role.rook ||
              promoOnly == Role.bishop ||
              promoOnly == Role.knight)) {
        return ParsedClarificationSource(trimmed, promotion: promoOnly);
      }
    }

    // 2b. If awaiting source/castle clarification, resolve side hints and option indices
    //     ("queenside", "kingside", "short", "long", "left", "right", "option 1") BEFORE
    //     step 4's full castle-move parser can swallow them as standalone move commands.
    if (awaitingClarification) {
      final normClar = loweredClean.replaceAll('-', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (normClar == 'kingside' || normClar == 'king side' || normClar == 'short') {
        return ParsedClarificationSource(trimmed, sideHint: 'kingside');
      }
      if (normClar == 'queenside' || normClar == 'queen side' || normClar == 'long') {
        return ParsedClarificationSource(trimmed, sideHint: 'queenside');
      }
      if (normClar == 'left' || normClar == 'left piece' || normClar == 'the left one') {
        return ParsedClarificationSource(trimmed, sideHint: 'left');
      }
      if (normClar == 'right' || normClar == 'right piece' || normClar == 'the right one') {
        return ParsedClarificationSource(trimmed, sideHint: 'right');
      }
      final optMatch = RegExp(r'^(?:option|number|choice)\s+(\w+)$').firstMatch(normClar);
      if (optMatch != null) {
        final idx = _rankLookup[optMatch.group(1)!];
        if (idx != null) return ParsedClarificationSource(trimmed, optionIndex: idx);
      }
      // Also accept bare source square ("b4", "c1"), bare file ("b"), or bare rank ("4")
      // BEFORE _tryParseCaseSensitiveSan can treat "b4" as a pawn push!
      // If it doesn't match a pending candidate's source square, VoiceSessionController
      // re-parses it with awaitingClarification: false so new moves like "e4" still work!
      final bareSq = _parseCompactSquare(normClar);
      if (bareSq != null) {
        return ParsedClarificationSource(trimmed, sourceSquare: bareSq);
      }
      if (!normClar.contains(' ')) {
        final bareFile = _uncertainFileAliases[normClar] ?? _fileLookup[normClar];
        if (bareFile != null) {
          return ParsedClarificationSource(trimmed, sourceFile: bareFile);
        }
        final bareRank = _rankLookup[normClar];
        if (bareRank != null) {
          return ParsedClarificationSource(trimmed, sourceRank: bareRank);
        }
      }
    }

    // 3. Check exact case-sensitive SAN / short dictionary syntax before aggressive lowercasing!
    final sanResult = _tryParseCaseSensitiveSan(trimmed);
    if (sanResult != null) return sanResult;

    // 4. Castling phrases (English, Hindi, Hinglish, O-O, zero zero, oh oh, bare "castle").
    if (_matchesCastleQueenside(loweredClean)) {
      return ParsedMoveCommand(trimmed, const [
        MoveCommandInterpretation(
          voiceKey: 'O-O-O',
          role: Role.king,
          isCastleQueenside: true,
          hasExplicitPieceWord: true,
        ),
      ]);
    }
    if (_matchesCastleKingside(loweredClean)) {
      return ParsedMoveCommand(trimmed, const [
        MoveCommandInterpretation(
          voiceKey: 'O-O',
          role: Role.king,
          isCastleKingside: true,
          hasExplicitPieceWord: true,
        ),
      ]);
    }
    if (loweredClean == 'castle' || loweredClean == 'castling' || loweredClean == 'कैसल' || loweredClean == 'कैसलिंग') {
      return ParsedMoveCommand(trimmed, const [
        MoveCommandInterpretation(
          role: Role.king,
          isCastleAny: true,
          hasExplicitPieceWord: true,
        ),
      ]);
    }

    // 4b. En passant phrases ("en passant", "en passant d6").
    if (loweredClean == 'en passant' || loweredClean == 'on passant' || loweredClean == 'in passant') {
      return ParsedMoveCommand(trimmed, const [
        MoveCommandInterpretation(
          role: Role.pawn,
          requiresCapture: true,
          isEnPassantOnly: true,
          hasExplicitPieceWord: true,
        ),
      ]);
    }

    // Strip optional trailing check/checkmate spoken descriptors ("Bishop D2 check", "Queen H5 mate").
    final strippedSuffix = loweredClean
        .replaceFirst(RegExp(r'\s+(checkmate|check|mate|plus|hash)$'), '')
        .trim();

    // 5. Tokenized spoken parsing (English, Hindi, Hinglish, NATO phonetic, Devanagari digits).
    final tokens = _tokenize(strippedSuffix.isNotEmpty ? strippedSuffix : trimmed);
    if (tokens.isEmpty) {
      return ParsedUnrecognized(trimmed, 'No recognizable tokens.');
    }

    // 6. If awaiting source clarification, allow option numbers ("option 1", "number 2"),
    //    side hints ("left knight", "kingside", "queenside"), bare file ("d"), rank ("2"), or square ("d2").
    if (awaitingClarification && tokens.length <= 4) {
      final clar = _tryParseClarification(trimmed, tokens);
      if (clar != null) return clar;
    }

    // 7. Piece-only command (e.g. saying only "pawn" at the starting position lists ALL 8 pawns!).
    if (tokens.length == 1) {
      final singleRole = _roleLookup[tokens.first.toLowerCase()];
      if (singleRole != null && tokens.first.length > 1) {
        return ParsedMoveCommand(trimmed, [
          MoveCommandInterpretation(
            role: singleRole,
            hasExplicitPieceWord: true,
          ),
        ]);
      }
    }

    // 8. Full spoken move interpretation (including multi-interpretation for "B takes C4"!).
    final interps = _interpretSpokenTokens(tokens);
    if (interps.isNotEmpty) {
      return ParsedMoveCommand(trimmed, interps);
    }

    return ParsedUnrecognized(trimmed, 'Could not parse a chess move from "$trimmed".');
  }

  Role? _parseStandaloneRole(String lowered) {
    final cleaned = lowered.replaceFirst(RegExp(r'^(promote to|promotion|to|make it|make|बनाओ)\s+'), '').trim();
    return _roleLookup[cleaned];
  }

  ParsedMoveCommand? _tryParseCaseSensitiveSan(String input) {
    // Strip trailing sentence punctuation added by Android SpeechRecognizer (e.g. "Nf3.", "Cxd4.")
    final compact = input.replaceAll(RegExp(r'[.,;:+#!?]+$'), '').trim();
    // Castling
    if (compact == 'O-O' || compact == '0-0' || compact == 'o-o') {
      return ParsedMoveCommand(input, const [
        MoveCommandInterpretation(
          voiceKey: 'O-O',
          role: Role.king,
          isCastleKingside: true,
          hasExplicitPieceWord: true,
        ),
      ]);
    }
    if (compact == 'O-O-O' || compact == '0-0-0' || compact == 'o-o-o') {
      return ParsedMoveCommand(input, const [
        MoveCommandInterpretation(
          voiceKey: 'O-O-O',
          role: Role.king,
          isCastleQueenside: true,
          hasExplicitPieceWord: true,
        ),
      ]);
    }

    // Pure coordinate UCI ("e2e4", "e7e8n", "a7b8Q")
    final uciMatch = RegExp(r'^([a-hA-H][1-8])([a-hA-H][1-8])=?([qrbnQRBN])?$').firstMatch(compact);
    if (uciMatch != null) {
      final from = Square.parse(uciMatch.group(1)!.toLowerCase());
      final to = Square.parse(uciMatch.group(2)!.toLowerCase());
      final promo = uciMatch.group(3) != null ? _roleFromCode(uciMatch.group(3)!) : null;
      return ParsedMoveCommand(input, [
        MoveCommandInterpretation(
          sourceSquare: from,
          targetSquare: to,
          promotion: promo,
          hasExplicitPieceWord: true,
        ),
      ]);
    }

    // Android STT auto-capitalized pawn captures ("Cxd4", "Exd5", "Dxc5", "Axb4", "Fxe5", "Gxf6", "Hxg5").
    // Deliberately excludes 'B' so written "Bxc4" (Bishop) vs "bxc4" (pawn) stays case-sensitive!
    final capPawnMatch = RegExp(r'^([ACDEFGH])x([a-hA-H][1-8])(?:=([QRBNqrbn]))?$').firstMatch(compact);
    if (capPawnMatch != null) {
      final srcFile = capPawnMatch.group(1)!.toLowerCase();
      final dst = Square.parse(capPawnMatch.group(2)!.toLowerCase())!;
      final promoChar = capPawnMatch.group(3);
      final promo = promoChar != null ? _roleFromCode(promoChar) : null;
      final key = _buildVoiceKey(Role.pawn, dst, isCapture: true, promotion: promo);
      return ParsedMoveCommand(input, [
        MoveCommandInterpretation(
          voiceKey: key,
          role: Role.pawn,
          sourceFile: srcFile,
          targetSquare: dst,
          requiresCapture: true,
          promotion: promo,
          hasExplicitPieceWord: true,
        ),
      ]);
    }

    // Standard SAN: optional piece [KQRBN] (plus lowercase [nqrk], which are never file letters),
    // optional source file [a-h], optional source rank [1-8], optional 'x', target [a-h][1-8], optional =[QRBN]
    final sanMatch = RegExp(r'^([KQRBNnqrk])?([a-h])?([1-8])?(x)?([a-hA-H][1-8])(?:=([QRBNqrbn]))?$').firstMatch(compact);
    if (sanMatch != null) {
      final roleChar = sanMatch.group(1);
      final srcFile = sanMatch.group(2);
      final srcRankStr = sanMatch.group(3);
      final isCap = sanMatch.group(4) == 'x';
      final dstStr = sanMatch.group(5)!.toLowerCase();
      final promoChar = sanMatch.group(6);

      final role = roleChar != null ? _roleFromCode(roleChar)! : Role.pawn;
      final srcRank = srcRankStr != null ? int.parse(srcRankStr) : null;
      final dst = Square.parse(dstStr)!;
      final promo = promoChar != null ? _roleFromCode(promoChar) : null;

      Square? srcSq;
      if (srcFile != null && srcRank != null) {
        srcSq = Square.parse('$srcFile$srcRank');
      }

      final key = _buildVoiceKey(role, dst, isCapture: isCap, promotion: promo);
      // Note: single lowercase 'b' before 'x' like 'bxc4' is pawn; uppercase 'Bxc4' is Bishop!
      return ParsedMoveCommand(input, [
        MoveCommandInterpretation(
          voiceKey: key,
          role: role,
          sourceSquare: srcSq,
          sourceFile: srcFile,
          sourceRank: srcRank,
          targetSquare: dst,
          requiresCapture: isCap,
          promotion: promo,
          hasExplicitPieceWord: roleChar != null || isCap || srcFile != null || srcRank != null,
        ),
      ]);
    }

    return null;
  }

  String _buildVoiceKey(Role role, Square target, {bool isCapture = false, Role? promotion}) {
    final promoSuffix = promotion != null ? '=${_codeForRole(promotion)}' : '';
    if (role == Role.pawn) {
      if (isCapture) return 'x${target.name}$promoSuffix';
      return '${target.name}$promoSuffix';
    }
    return '${_codeForRole(role)}${isCapture ? 'x' : ''}${target.name}';
  }

  bool _matchesCastleKingside(String s) {
    final norm = s.replaceAll('-', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final kws = [
      'short castle',
      'castle short',
      'castle kingside',
      'castle king side',
      'king side castle',
      'kingside castle',
      'kingside',
      'o o',
      'zero zero',
      'oh oh',
      '0 0',
      'छोटी कैसलिंग',
      'छोटी कासलिंग',
      'शॉर्ट कैसल',
      'शार्ट कैसल',
      ...?dictionary.castleAliases['O-O']?.map((e) => e.toLowerCase()),
    ];
    return kws.any((k) => norm == k || (k.length > 4 && norm.contains(k)));
  }

  bool _matchesCastleQueenside(String s) {
    final norm = s.replaceAll('-', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final kws = [
      'long castle',
      'castle long',
      'castle queenside',
      'castle queen side',
      'queen side castle',
      'queenside castle',
      'queenside',
      'o o o',
      'zero zero zero',
      'oh oh oh',
      '0 0 0',
      'बड़ी कैसलिंग',
      'बडी कैसलिंग',
      'लॉन्ग कैसल',
      ...?dictionary.castleAliases['O-O-O']?.map((e) => e.toLowerCase()),
    ];
    return kws.any((k) => norm == k || (k.length > 5 && norm.contains(k)));
  }

  List<String> _tokenize(String input) {
    // Preserve letter boundaries while stripping punctuation and Hindi danda.
    var s = input
        .replaceAll('=', ' equals ')
        .replaceAll('-', ' ')
        .replaceAll(RegExp(r'[.,!?।:;()\[\]{}]+'), ' ')
        .trim();

    // Normalize common multi-word Hindi/English phrases into single markers cleanly.
    // Note: Dart RegExp `\b` does not match Devanagari word boundaries, so replace Hindi phrases directly.
    s = s
        .replaceAll(RegExp(r'\b(takes on|take on|captures on|capture on)\b', caseSensitive: false), ' __CAP__ ')
        .replaceAll(RegExp(r'\bbe\s+shop\b', caseSensitive: false), ' __BISHOP_FUZZY__ ')
        .replaceAll('ले लो', ' __CAP__ ')
        .replaceAll(RegExp(r'\b(promote to|promotes to|promoted to|make a|equals)\b', caseSensitive: false), ' __PROMO__ ')
        .replaceAll('बनाओ', ' __PROMO__ ')
        .replaceAll('प्रमोशन', ' __PROMO__ ');

    // Split embedded square+letter tokens cautiously (e.g., "e2e4" or "e4"), keeping words intact.
    final raw = s.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final out = <String>[];
    for (final tok in raw) {
      final low = tok.toLowerCase();
      if (low == 'take' ||
          low == 'takes' ||
          low == 'capture' ||
          low == 'captures' ||
          low == 'kills' ||
          low == 'kill' ||
          low == 'cross' ||
          low == 'cuts' ||
          low == 'x' ||
          low == 'एक्स' ||
          low == 'टेक्स' ||
          low == 'कैप्चर' ||
          low == 'मारो' ||
          low == 'मारना' ||
          low == 'काटो' ||
          tok == '__CAP__') {
        out.add('__CAP__');
      } else if (tok == '__PROMO__') {
        out.add('__PROMO__');
      } else if (low == 'from' || low == 'से') {
        out.add('__FROM__');
      } else if (low == 'on' || low == 'at' || low == 'पर' || low == 'the' || low == 'my' || low == 'to') {
        // NOTE: "to" is intentionally kept as '__TO__' so we never confuse "to" with rank "two"!
        if (low == 'to' || low == 'पर') {
          out.add('__TO__');
        }
      } else if (low == 'equals') {
        out.add('__PROMO__');
      } else if (low == 'and' || low == 'then' || low == 'ko' || low == 'को') {
        continue;
      } else {
        out.add(tok);
      }
    }
    return out;
  }

  Square? _parseCompactSquare(String tok) {
    final low = tok.toLowerCase();
    final m = RegExp(r'^([a-h])([1-8१-८])$').firstMatch(low);
    if (m == null) return null;
    final rank = _rankLookup[m.group(2)!];
    if (rank == null) return null;
    return Square.parse('${m.group(1)!}$rank');
  }

  /// Extracts squares from tokens (handling `"e4"`, `"e four"`, `"ई फोर"`, `"echo four"`, `"jee four"`).
  List<({Square square, int startIdx, int endIdx, bool usedUncertainAlias})> _extractSquares(List<String> tokens) {
    final out = <({Square square, int startIdx, int endIdx, bool usedUncertainAlias})>[];
    int i = 0;
    while (i < tokens.length) {
      final t = tokens[i];
      if (t.startsWith('__')) {
        i++;
        continue;
      }
      final compact = _parseCompactSquare(t);
      if (compact != null) {
        out.add((square: compact, startIdx: i, endIdx: i, usedUncertainAlias: false));
        i++;
        continue;
      }
      final low = t.toLowerCase();
      final uncertainSquare = _uncertainSquareAliases[low];
      if (uncertainSquare != null) {
        out.add((
          square: uncertainSquare,
          startIdx: i,
          endIdx: i,
          usedUncertainAlias: true,
        ));
        i++;
        continue;
      }
      final uncertainFile = _uncertainFileAliases[low];
      final f = uncertainFile ?? _fileLookup[low];
      if (f != null && i + 1 < tokens.length) {
        final r = _rankLookup[tokens[i + 1].toLowerCase()];
        if (r != null) {
          final sq = Square.parse('$f$r');
          if (sq != null) {
            out.add((
              square: sq,
              startIdx: i,
              endIdx: i + 1,
              usedUncertainAlias: uncertainFile != null,
            ));
            i += 2;
            continue;
          }
        }
      }
      i++;
    }
    return out;
  }

  ParsedClarificationSource? _tryParseClarification(String raw, List<String> tokens) {
    final joined = tokens.map((t) => t.toLowerCase()).join(' ');
    if (joined.contains('kingside') || joined.contains('king side') || joined == 'short') {
      return ParsedClarificationSource(raw, sideHint: 'kingside');
    }
    if (joined.contains('queenside') || joined.contains('queen side') || joined == 'long') {
      return ParsedClarificationSource(raw, sideHint: 'queenside');
    }
    if (joined.contains('left')) {
      return ParsedClarificationSource(raw, sideHint: 'left');
    }
    if (joined.contains('right')) {
      return ParsedClarificationSource(raw, sideHint: 'right');
    }
    // "option one", "number two", "first", "second", "1", "2"
    final optMatch = RegExp(r'^(?:option|number|choice)\s+(\w+)$').firstMatch(joined);
    if (optMatch != null) {
      final idx = _rankLookup[optMatch.group(1)!];
      if (idx != null) return ParsedClarificationSource(raw, optionIndex: idx);
    }
    final sqs = _extractSquares(tokens);
    if (sqs.length == 1) {
      return ParsedClarificationSource(raw, sourceSquare: sqs.first.square);
    }
    if (tokens.length == 1) {
      final low = tokens.first.toLowerCase();
      final f = _uncertainFileAliases[low] ?? _fileLookup[low];
      if (f != null) return ParsedClarificationSource(raw, sourceFile: f);
      final r = _rankLookup[low];
      if (r != null) return ParsedClarificationSource(raw, sourceRank: r);
    }
    return null;
  }

  List<MoveCommandInterpretation> _interpretSpokenTokens(List<String> tokens) {
    // Handle Hindi suffix order: e.g. "ई फोर पर प्यादा" or "घोड़ा एफ थ्री पर" -> tokens stay clean!
    final hasCapture = tokens.contains('__CAP__');
    Role? promotion;
    final promoIdx = tokens.indexOf('__PROMO__');
    List<String> mainTokens = tokens;
    if (promoIdx >= 0 && promoIdx + 1 < tokens.length) {
      final pTok = tokens[promoIdx + 1].toLowerCase();
      final pRole = _uncertainRoleAliases[pTok] ?? _roleLookup[pTok];
      if (pRole == Role.queen || pRole == Role.rook || pRole == Role.bishop || pRole == Role.knight) {
        promotion = pRole;
        mainTokens = tokens.sublist(0, promoIdx);
      }
    }

    // Check trailing "queen"/"knight" promotion word when preceded by a pawn target on rank 1 or 8.
    final squares = _extractSquares(mainTokens);
    int? trailingPromoIdx;
    bool usedUncertainAlias = squares.any((s) => s.usedUncertainAlias);
    if (promotion == null && squares.isNotEmpty) {
      final afterLastSq = squares.last.endIdx + 1;
      if (afterLastSq < mainTokens.length) {
        final trailing = mainTokens[afterLastSq].toLowerCase();
        final ur = _uncertainRoleAliases[trailing];
        final pRole = ur ?? _roleLookup[trailing];
        if (pRole == Role.queen || pRole == Role.rook || pRole == Role.bishop || pRole == Role.knight) {
          final rank = squares.last.square.rank.value + 1;
          if (rank == 1 || rank == 8) {
            promotion = pRole;
            trailingPromoIdx = afterLastSq;
            if (ur != null) usedUncertainAlias = true;
          }
        }
      }
    }

    if (squares.isEmpty) return const [];

    final firstSq = squares.first;
    final targetSq = squares.last.square;
    final sourceSq = squares.length >= 2 ? firstSq.square : null;

    // Collect non-square prefix tokens before the first square (or before __CAP__).
    final prefix = mainTokens
        .sublist(0, firstSq.startIdx)
        .where((t) => !t.startsWith('__') || t.toLowerCase() == '__bishop_fuzzy__')
        .toList();

    // Also inspect tokens immediately before the first square to preserve `'B takes C4'` ambiguity!
    final capIdx = mainTokens.indexOf('__CAP__');
    final preCapNonMarker = capIdx >= 0
        ? mainTokens
            .sublist(0, capIdx)
            .where((t) => !t.startsWith('__') || t.toLowerCase() == '__bishop_fuzzy__')
            .toList()
        : const <String>[];

    // Special ambiguity check: "B takes C4" / "b captures c4" (single letter 'b' followed by capture keyword!)
    // Could mean Bishop (`Bxc4`) OR b-file pawn (`bxc4`)! Never silently discard either.
    if (hasCapture &&
        preCapNonMarker.length == 1 &&
        preCapNonMarker.first.toLowerCase() == 'b' &&
        sourceSq == null) {
      final target = targetSq;
      return [
        MoveCommandInterpretation(
          voiceKey: _buildVoiceKey(Role.bishop, target, isCapture: true),
          role: Role.bishop,
          targetSquare: target,
          requiresCapture: true,
          hasExplicitPieceWord: true,
          usedUncertainAlias: usedUncertainAlias,
        ),
        MoveCommandInterpretation(
          voiceKey: _buildVoiceKey(Role.pawn, target, isCapture: true, promotion: promotion),
          role: Role.pawn,
          sourceFile: 'b',
          targetSquare: target,
          requiresCapture: true,
          promotion: promotion,
          hasExplicitPieceWord: true,
          usedUncertainAlias: usedUncertainAlias,
        ),
      ];
    }

    // Check any unknown tokens between source square and target square (when >= 2 squares spoken).
    final unknownWords = <String>[];
    if (squares.length >= 2) {
      for (int i = firstSq.endIdx + 1; i < squares.last.startIdx; i++) {
        final t = mainTokens[i];
        if (t.startsWith('__')) continue;
        final low = t.toLowerCase();
        if (_knownFillerWords.contains(low)) continue;
        if (_uncertainRoleAliases.containsKey(low) ||
            _roleLookup.containsKey(low) ||
            _uncertainFileAliases.containsKey(low) ||
            _fileLookup.containsKey(low) ||
            _rankLookup.containsKey(low)) {
          continue;
        }
        unknownWords.add(low);
      }
    }

    // Explicit source + target coordinates without role word (e.g., "e2 to e4", "e two e four").
    if (sourceSq != null && prefix.isEmpty && unknownWords.isEmpty) {
      return [
        MoveCommandInterpretation(
          sourceSquare: sourceSq,
          targetSquare: targetSq,
          requiresCapture: hasCapture,
          promotion: promotion,
          hasExplicitPieceWord: true,
          usedUncertainAlias: usedUncertainAlias,
        ),
      ];
    }

    // Determine role & optional disambiguating file/rank from prefix tokens.
    Role? role;
    String? srcFile;
    int? srcRank;
    bool hasExplicitPieceWord = sourceSq != null;

    for (int i = 0; i < prefix.length; i++) {
      final low = prefix[i].toLowerCase();
      if (_knownFillerWords.contains(low)) continue;

      final ur = _uncertainRoleAliases[low];
      final r = ur ?? _roleLookup[low];
      final uf = _uncertainFileAliases[low];
      final f = uf ?? _fileLookup[low];
      final rk = _rankLookup[low];

      // IMPORTANT: `"B F four"` -> `prefix = ['B']`, `target = f4` => Bishop, NOT b-file pawn!
      if (role == null && r != null) {
        role = r;
        hasExplicitPieceWord = true;
        if (ur != null) usedUncertainAlias = true;
        continue;
      }
      if (srcFile == null && f != null) {
        srcFile = f;
        if (uf != null) usedUncertainAlias = true;
        continue;
      }
      if (srcRank == null && rk != null) {
        srcRank = rk;
        continue;
      }
      if (r == null && f == null && rk == null) {
        unknownWords.add(low);
      }
    }

    // Check trailing tokens after the last square (Hindi order or fillers or unknown words).
    if (squares.last.endIdx + 1 < mainTokens.length) {
      for (int i = squares.last.endIdx + 1; i < mainTokens.length; i++) {
        if (trailingPromoIdx != null && i == trailingPromoIdx) continue;
        final t = mainTokens[i];
        if (t.startsWith('__') && t.toLowerCase() != '__bishop_fuzzy__') continue;
        final low = t.toLowerCase();
        if (_knownFillerWords.contains(low)) continue;
        final ur = _uncertainRoleAliases[low];
        final r = ur ?? _roleLookup[low];
        if (r != null) {
          if (role == null) {
            role = r;
            hasExplicitPieceWord = true;
            if (ur != null) usedUncertainAlias = true;
          }
          continue;
        }
        if (_uncertainFileAliases.containsKey(low) ||
            _fileLookup.containsKey(low) ||
            _rankLookup.containsKey(low)) {
          continue;
        }
        unknownWords.add(low);
      }
    }

    // If a single letter `'e'`/`'d'`/`'c'`/`'a'`/`'f'`/`'g'`/`'h'` was used before `takes` (e.g. "e takes d5"),
    // treat as a pawn capture from that file!
    if (role == null && srcFile != null) {
      role = Role.pawn;
      if (hasCapture) hasExplicitPieceWord = true;
    }

    final hasUnknownWord = unknownWords.isNotEmpty;
    // Only default to pawn when ALL other words are known (pawn, to, move, please, filler).
    // An unknown word + clear square (e.g. "it g4") must keep role == null so the resolver
    // asks using the legal moves to that square instead of silently guessing a pawn!
    if (!hasUnknownWord) {
      role ??= sourceSq == null ? Role.pawn : null;
    }

    // Handle spoken `"B4"` vs `"B F four"`: if prefix was literally single `'B'` (file 'b')
    // and there is a square `f4`, `role` is already `Role.bishop` above!
    // What about `"pawn takes f4"`? `role == Role.pawn`, `srcFile == null`, `hasCapture == true`
    // -> considers BOTH e-file and g-file pawns and asks clarification if both are legal!
    final results = <MoveCommandInterpretation>[
      MoveCommandInterpretation(
        voiceKey: (!hasUnknownWord && role != null)
            ? _buildVoiceKey(role, targetSq, isCapture: hasCapture, promotion: promotion)
            : null,
        role: role,
        sourceSquare: sourceSq,
        sourceFile: sourceSq == null ? srcFile : null,
        sourceRank: sourceSq == null ? srcRank : null,
        targetSquare: targetSq,
        requiresCapture: hasCapture,
        promotion: promotion,
        hasExplicitPieceWord: hasExplicitPieceWord,
        hasUnknownWord: hasUnknownWord,
        unknownWords: unknownWords,
        usedUncertainAlias: usedUncertainAlias,
      ),
    ];

    return results;
  }
}
