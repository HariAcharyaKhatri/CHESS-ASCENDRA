import 'package:dartchess/dartchess.dart';

enum GameTermination {
  none,
  checkmate,
  stalemate,
  insufficientMaterial,
  threefoldRepetitionClaim,
  fivefoldRepetition,
  fiftyMoveRuleClaim,
  seventyFiveMoveRule,
  resignation,
  drawAgreement,
  timeout,
  timeoutInsufficientMaterial,
}

class MoveRecord {
  final int ply;
  final String uci;
  final String san;
  final String fenAfter;
  final Square from;
  final Square to;
  final Side movedBy;
  final Role movedRole;
  final Role? capturedRole;
  final bool isEnPassant;
  final bool isCastle;
  final Role? promotionRole;

  const MoveRecord({
    required this.ply,
    required this.uci,
    required this.san,
    required this.fenAfter,
    required this.from,
    required this.to,
    required this.movedBy,
    required this.movedRole,
    this.capturedRole,
    this.isEnPassant = false,
    this.isCastle = false,
    this.promotionRole,
  });
}

/// Complete standard chess rules controller built on `dartchess`.
/// Supports: legal move generation/highlighting, castling, en passant,
/// promotion/underpromotion, 3-fold/5-fold repetition, 50-move/75-move rules,
/// dead positions, resignation, draw offers/claims, timeout + FIDE Art 6.9
/// insufficient mating material, FEN/PGN import/export, SAN & UCI notation.
class ChessGameController {
  final String initialFen;
  final bool allowUndo;
  final bool allowHints;

  late Position _position;
  final List<Position> _positionStack = [];
  final List<String> _fenHistory = [];
  final List<MoveRecord> _moves = [];

  GameTermination termination = GameTermination.none;
  Side? winner;
  Side? pendingDrawOfferBy;

  ChessGameController({
    String? initialFen,
    this.allowUndo = false,
    this.allowHints = false,
  }) : initialFen = initialFen ?? Chess.initial.fen {
    if (initialFen != null && initialFen.trim().isNotEmpty) {
      _position = Chess.fromSetup(Setup.parseFen(initialFen.trim()));
    } else {
      _position = Chess.initial;
    }
    _positionStack.add(_position);
    _fenHistory.add(_position.fen);
    _syncAutomaticEnding();
  }

  Position get position => _position;
  Board get board => _position.board;
  Side get turn => _position.turn;
  String get fen => _position.fen;
  List<MoveRecord> get moves => List.unmodifiable(_moves);
  List<String> get fenHistory => List.unmodifiable(_fenHistory);
  List<String> get uciMoves => _moves.map((m) => m.uci).toList(growable: false);
  /// Read-only copy of the recorded mainline through a ply. The live controller
  /// and its repetition/clock state are never changed by inspection.
  ChessGameController? copyAtPly(int ply) {
    if (ply < 0 || ply > _moves.length) return null;
    final copy = ChessGameController(initialFen: initialFen);
    for (final move in _moves.take(ply)) {
      if (!copy.playUci(move.uci)) return null;
    }
    return copy;
  }

  bool get isCheck => _position.isCheck;
  bool get isGameOver => termination != GameTermination.none;
  bool get isWhiteToMove => _position.turn == Side.white;

  MoveRecord? get lastMove => _moves.isEmpty ? null : _moves.last;

  Square? get checkedKingSquare {
    if (!_position.isCheck) return null;
    return _position.board.kingOf(_position.turn);
  }

  /// Normalizes repetition key (board + turn + castling + en-passant).
  static String repetitionKey(String fen) {
    final parts = fen.trim().split(RegExp(r'\s+'));
    return parts.length >= 4 ? parts.sublist(0, 4).join(' ') : fen;
  }

  int get currentRepetitionCount {
    final key = repetitionKey(_position.fen);
    int count = 0;
    for (final f in _fenHistory) {
      if (repetitionKey(f) == key) count++;
    }
    return count;
  }

  bool get canClaimThreefoldRepetition => !isGameOver && currentRepetitionCount >= 3;
  bool get canClaimFiftyMoveRule => !isGameOver && _position.halfmoves >= 100;

  /// Translates dartchess's internal king-onto-friendly-rook castling destination
  /// into the standard king landing square (`g1`/`c1`/`g8`/`c8`).
  static Square toLandingSquare(Position pos, Square from, Square to) {
    final moving = pos.board.pieceAt(from);
    final target = pos.board.pieceAt(to);
    if (moving != null &&
        moving.role == Role.king &&
        target != null &&
        target.color == moving.color &&
        target.role == Role.rook) {
      return Square.fromCoords(
        to.file.value > from.file.value ? File.g : File.c,
        from.rank,
      );
    }
    return to;
  }

  /// Returns standard UCI notation (emitting `e1g1`/`e1c1`/`e8g8`/`e8c8`, never `e1h1`).
  static String toStandardUci(Position pos, NormalMove mv) {
    final landing = toLandingSquare(pos, mv.from, mv.to);
    return '${mv.from.name}${landing.name}${mv.promotion?.letter ?? ''}';
  }

  /// Translates a landing-square castle move back into dartchess's internal rook destination.
  NormalMove? _toDartchessMove(Square from, Square to, {Role? promotion}) {
    final moving = _position.board.pieceAt(from);
    final target = _position.board.pieceAt(to);
    if (moving == null || moving.color != _position.turn) return null;

    // NEVER accept king-onto-own-rook directly from UI or playSquares.
    if (moving.role == Role.king &&
        target != null &&
        target.color == moving.color &&
        target.role == Role.rook) {
      return null;
    }

    if (moving.role == Role.king &&
        from.rank == to.rank &&
        (to.file.value - from.file.value).abs() == 2) {
      final isKingside = to.file == File.g;
      final rookSq = Square.fromCoords(isKingside ? File.h : File.a, from.rank);
      final rookPiece = _position.board.pieceAt(rookSq);
      if (rookPiece != null &&
          rookPiece.color == moving.color &&
          rookPiece.role == Role.rook &&
          _position.legalMovesOf(from).has(rookSq)) {
        return NormalMove(from: from, to: rookSq);
      }
      return null;
    }

    if (!_position.legalMovesOf(from).has(to)) return null;
    return NormalMove(from: from, to: to, promotion: promotion);
  }

  int get initialFullmoveNumber {
    final parts = initialFen.trim().split(RegExp(r'\s+'));
    if (parts.length >= 6) {
      return int.tryParse(parts[5]) ?? 1;
    }
    return 1;
  }

  Side get initialSideToMove {
    final parts = initialFen.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2 && parts[1] == 'b') {
      return Side.black;
    }
    return Side.white;
  }

  String moveLabelAt(int index) {
    final mv = _moves[index];
    if (index == 0 && initialSideToMove == Side.black) {
      return '$initialFullmoveNumber... ${mv.san}';
    }
    if (mv.movedBy == Side.white) {
      final offset = initialSideToMove == Side.black ? 1 : 0;
      final moveNum = initialFullmoveNumber + ((index + offset) ~/ 2);
      return '$moveNum. ${mv.san}';
    }
    return mv.san;
  }

  Set<Square> legalDestinationsFrom(Square from) {
    if (isGameOver) return const {};
    final set = _position.legalMovesOf(from);
    return set.squares.map((to) => toLandingSquare(_position, from, to)).toSet();
  }

  bool isPromotionMove(Square from, Square to) {
    final piece = _position.board.pieceAt(from);
    if (piece == null || piece.role != Role.pawn) return false;
    final rank = to.rank;
    return (piece.color == Side.white && rank == Rank.eighth) ||
        (piece.color == Side.black && rank == Rank.first);
  }

  /// Returns all legal standard UCI moves (expanding promotions to q/r/b/n, castling as e1g1/e1c1/e8g8/e8c8).
  List<String> allLegalUciMoves() {
    if (isGameOver) return const [];
    final out = <String>[];
    for (final entry in _position.legalMoves.entries) {
      final from = entry.key;
      for (final rawTo in entry.value.squares) {
        final to = toLandingSquare(_position, from, rawTo);
        if (isPromotionMove(from, to)) {
          for (final p in ['q', 'r', 'b', 'n']) {
            out.add('${from.name}${to.name}$p');
          }
        } else {
          out.add('${from.name}${to.name}');
        }
      }
    }
    return out;
  }

  bool playSquares(Square from, Square to, {Role? promotion}) {
    if (isGameOver) return false;
    Role? effectivePromo = promotion;
    if (isPromotionMove(from, to) && effectivePromo == null) {
      effectivePromo = Role.queen;
    }

    final move = _toDartchessMove(from, to, promotion: effectivePromo);
    if (move == null) return false;
    return _applyMove(move);
  }

  bool playUci(String uci) {
    if (isGameOver) return false;
    try {
      final parsed = NormalMove.fromUci(uci.trim().toLowerCase());
      final moving = _position.board.pieceAt(parsed.from);
      final target = _position.board.pieceAt(parsed.to);
      if (moving != null &&
          moving.role == Role.king &&
          target != null &&
          target.color == moving.color &&
          target.role == Role.rook) {
        return false;
      }
      final internal = _toDartchessMove(parsed.from, parsed.to, promotion: parsed.promotion);
      if (internal == null) return false;
      return _applyMove(internal);
    } catch (_) {
      return false;
    }
  }

  bool playSan(String san) {
    if (isGameOver) return false;
    final parsed = _position.parseSan(san.trim());
    if (parsed is! NormalMove) return false;
    return _applyMove(parsed);
  }

  /// Only for legal moves in standard chess. Legality already rules out
  /// expired or pinned captures. Inspect the board before moving the pawn.
  static bool isEnPassantForLegalMove(Position position, Square from, Square to) =>
      position.board.pieceAt(from)?.role == Role.pawn &&
      from.file != to.file &&
      position.board.pieceAt(to) == null;

  bool _applyMove(NormalMove rawMove) {
    final normalizedRaw = _position.normalizeMove(rawMove);
    if (normalizedRaw is! NormalMove) return false;
    final normalized = normalizedRaw;
    if (!_position.isLegal(normalized)) return false;
    final movingSide = _position.turn;
    final targetPiece = _position.board.pieceAt(normalized.to);
    final movingPiece = _position.board.pieceAt(normalized.from);
    final movedRole = movingPiece?.role ?? Role.pawn;
    final isCastle = movingPiece?.role == Role.king &&
        ((targetPiece != null && targetPiece.color == movingSide && targetPiece.role == Role.rook) ||
            (normalized.from.file.value - normalized.to.file.value).abs() > 1);
    final landingTo = toLandingSquare(_position, normalized.from, normalized.to);
    final standardUci = '${normalized.from.name}${landingTo.name}${normalized.promotion?.letter ?? ''}';
    final isEnPassant = isEnPassantForLegalMove(_position, normalized.from, normalized.to);
    final captured = isEnPassant
        ? Role.pawn
        : (targetPiece != null && targetPiece.color != movingSide ? targetPiece.role : null);

    final (nextPos, san) = _position.makeSan(normalized);
    _position = nextPos;
    _positionStack.add(_position);
    _fenHistory.add(_position.fen);
    pendingDrawOfferBy = null;

    _moves.add(MoveRecord(
      ply: _moves.length + 1,
      uci: standardUci,
      san: san,
      fenAfter: _position.fen,
      from: normalized.from,
      to: landingTo,
      movedBy: movingSide,
      movedRole: isCastle ? Role.king : movedRole,
      capturedRole: captured,
      isEnPassant: isEnPassant,
      isCastle: isCastle,
      promotionRole: normalized.promotion,
    ));

    _syncAutomaticEnding();
    return true;
  }

  void _syncAutomaticEnding() {
    if (_position.isCheckmate) {
      termination = GameTermination.checkmate;
      winner = _position.turn.opposite;
    } else if (_position.isStalemate) {
      termination = GameTermination.stalemate;
      winner = null;
    } else if (currentRepetitionCount >= 5) {
      termination = GameTermination.fivefoldRepetition;
      winner = null;
    } else if (_position.halfmoves >= 150) {
      termination = GameTermination.seventyFiveMoveRule;
      winner = null;
    } else if (_position.isInsufficientMaterial) {
      termination = GameTermination.insufficientMaterial;
      winner = null;
    }
  }

  /// Checks whether `side` can possibly construct a checkmate via any legal sequence (FIDE Art. 6.9).
  /// Mirrors `backend/src/modules/chess/chessRules.ts::hasPossibleMatingSequence` exactly.
  bool hasPossibleMatingSequence(Side side) {
    final b = _position.board;
    final opp = side.opposite;

    final ownPawns = b.piecesOf(side, Role.pawn).size;
    final ownRooks = b.piecesOf(side, Role.rook).size;
    final ownQueens = b.piecesOf(side, Role.queen).size;
    if (ownPawns > 0 || ownRooks > 0 || ownQueens > 0) return true;

    final ownKnights = b.piecesOf(side, Role.knight).size;
    final ownBishops = b.piecesOf(side, Role.bishop);
    final ownLight = ownBishops.squares.where((s) => (s.file.value + s.rank.value) % 2 == 1).length;
    final ownDark = ownBishops.squares.where((s) => (s.file.value + s.rank.value) % 2 == 0).length;
    final ownMinors = ownKnights + ownLight + ownDark;

    if (ownMinors == 0) return false;
    if (ownLight > 0 && ownDark > 0) return true;
    if (ownKnights >= 2) return true;
    if (ownKnights >= 1 && (ownLight + ownDark) >= 1) return true;

    final oppPawns = b.piecesOf(opp, Role.pawn).size;
    final oppRooks = b.piecesOf(opp, Role.rook).size;
    final oppQueens = b.piecesOf(opp, Role.queen).size;
    final oppHasBlockers = oppPawns > 0 || oppRooks > 0 || oppQueens > 0;
    final oppKnights = b.piecesOf(opp, Role.knight).size;
    final oppBishops = b.piecesOf(opp, Role.bishop);
    final oppLight = oppBishops.squares.where((s) => (s.file.value + s.rank.value) % 2 == 1).length;
    final oppDark = oppBishops.squares.where((s) => (s.file.value + s.rank.value) % 2 == 0).length;
    final oppMinors = oppKnights + oppLight + oppDark;

    if (ownMinors == 1) {
      if (oppHasBlockers) return true;
      if (ownKnights == 1 && oppMinors >= 1) return true;
      if (ownLight == 1 && (oppKnights >= 1 || oppDark >= 1)) return true;
      if (ownDark == 1 && (oppKnights >= 1 || oppLight >= 1)) return true;
      return false;
    }

    if (ownLight > 0 && ownDark == 0) {
      return oppHasBlockers || oppKnights > 0 || oppDark > 0;
    }
    if (ownDark > 0 && ownLight == 0) {
      return oppHasBlockers || oppKnights > 0 || oppLight > 0;
    }
    return false;
  }

  void adjudicateTimeout(Side flaggedSide) {
    if (isGameOver) return;
    final claimant = flaggedSide.opposite;
    if (!hasPossibleMatingSequence(claimant)) {
      termination = GameTermination.timeoutInsufficientMaterial;
      winner = null;
    } else {
      termination = GameTermination.timeout;
      winner = claimant;
    }
  }

  void resign(Side side) {
    if (isGameOver) return;
    termination = GameTermination.resignation;
    winner = side.opposite;
  }

  void offerDraw(Side side) {
    if (isGameOver) return;
    pendingDrawOfferBy = side;
  }

  void declineDraw() {
    pendingDrawOfferBy = null;
  }

  bool acceptDraw(Side side) {
    if (isGameOver || pendingDrawOfferBy == null || pendingDrawOfferBy == side) {
      return false;
    }
    termination = GameTermination.drawAgreement;
    winner = null;
    pendingDrawOfferBy = null;
    return true;
  }

  /// Apply only the authoritative completed draw response from the server.
  void applyServerDraw(String? reason) {
    termination = switch (reason) {
      'threefold_repetition' => GameTermination.threefoldRepetitionClaim,
      'fifty_move_rule' => GameTermination.fiftyMoveRuleClaim,
      'fivefold_repetition' => GameTermination.fivefoldRepetition,
      'seventy_five_move_rule' => GameTermination.seventyFiveMoveRule,
      'stalemate' => GameTermination.stalemate,
      'insufficient_material' => GameTermination.insufficientMaterial,
      _ => GameTermination.drawAgreement,
    };
    winner = null;
    pendingDrawOfferBy = null;
  }

  bool claimDraw({Side? bySide}) {
    if (isGameOver) return false;
    if (bySide != null && bySide != _position.turn) return false;
    if (canClaimThreefoldRepetition) {
      termination = GameTermination.threefoldRepetitionClaim;
      winner = null;
      return true;
    }
    if (canClaimFiftyMoveRule) {
      termination = GameTermination.fiftyMoveRuleClaim;
      winner = null;
      return true;
    }
    return false;
  }

  /// Undo is STRICTLY gated to non-reward games (Practice / Pass & Play).
  bool undoLastMove({int plies = 1}) {
    if (!allowUndo) return false;
    if (_moves.isEmpty) return false;
    final steps = plies.clamp(1, _moves.length);
    for (int i = 0; i < steps; i++) {
      _moves.removeLast();
      _positionStack.removeLast();
      _fenHistory.removeLast();
    }
    _position = _positionStack.last;
    termination = GameTermination.none;
    winner = null;
    pendingDrawOfferBy = null;
    _syncAutomaticEnding();
    return true;
  }

  List<Role> capturedPiecesBy(Side side) {
    final out = <Role>[];
    for (final m in _moves) {
      if (m.movedBy == side && m.capturedRole != null) {
        out.add(m.capturedRole!);
      }
    }
    return out;
  }

  String resultString() {
    if (!isGameOver) return '*';
    if (winner == Side.white) return '1-0';
    if (winner == Side.black) return '0-1';
    return '1/2-1/2';
  }

  String terminationLabel() => switch (termination) {
        GameTermination.none => 'In progress',
        GameTermination.checkmate => 'Checkmate',
        GameTermination.stalemate => 'Stalemate',
        GameTermination.insufficientMaterial => 'Draw — Insufficient material',
        GameTermination.threefoldRepetitionClaim => 'Draw — Threefold repetition',
        GameTermination.fivefoldRepetition => 'Draw — Fivefold repetition',
        GameTermination.fiftyMoveRuleClaim => 'Draw — Fifty-move rule',
        GameTermination.seventyFiveMoveRule => 'Draw — Seventy-five-move rule',
        GameTermination.resignation => 'Resignation',
        GameTermination.drawAgreement => 'Draw by agreement',
        GameTermination.timeout => 'Timeout',
        GameTermination.timeoutInsufficientMaterial =>
          'Draw — Timeout with insufficient mating material',
      };

  String exportPgn({
    String whiteName = 'White',
    String blackName = 'Black',
    String event = 'Chess Ascendra Game',
    DateTime? playedAt,
    String? resultOverride,
    int? initialSeconds,
    int? incrementSeconds,
  }) {
    final buffer = StringBuffer();
    final now = (playedAt ?? DateTime.now()).toUtc();
    final result = const {'1-0', '0-1', '1/2-1/2', '*'}.contains(resultOverride)
        ? resultOverride! : resultString();
    String escape(String value) => value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')
        .replaceAll(RegExp(r'[\r\n]+'), ' ');
    final date =
        '${now.year.toString().padLeft(4, '0')}.${now.month.toString().padLeft(2, '0')}.${now.day.toString().padLeft(2, '0')}';
    buffer.writeln('[Event "${escape(event)}"]');
    buffer.writeln('[Site "Chess Ascendra Android"]');
    buffer.writeln('[Date "$date"]');
    buffer.writeln('[White "${escape(whiteName)}"]');
    buffer.writeln('[Black "${escape(blackName)}"]');
    buffer.writeln('[Result "$result"]');
    if (initialSeconds != null && initialSeconds > 0 && incrementSeconds != null && incrementSeconds >= 0) {
      buffer.writeln('[TimeControl "$initialSeconds+$incrementSeconds"]');
    }
    if (initialFen != Chess.initial.fen) {
      buffer.writeln('[SetUp "1"]');
      buffer.writeln('[FEN "$initialFen"]');
    }
    buffer.writeln();
    for (int i = 0; i < _moves.length; i++) {
      buffer.write('${moveLabelAt(i)} ');
    }
    buffer.write(result);
    return buffer.toString().trim();
  }

  static ChessGameController fromPgn(String pgnText, {bool allowUndo = true, bool allowHints = true}) {
    final parsed = PgnGame.parsePgn(pgnText);
    final startFen = parsed.headers['FEN'];
    final controller = ChessGameController(
      initialFen: startFen,
      allowUndo: allowUndo,
      allowHints: allowHints,
    );
    for (final node in parsed.moves.mainline()) {
      controller.playSan(node.san);
    }
    return controller;
  }

  static ChessGameController fromFen(String fen, {bool allowUndo = true, bool allowHints = true}) {
    return ChessGameController(
      initialFen: fen,
      allowUndo: allowUndo,
      allowHints: allowHints,
    );
  }
}
