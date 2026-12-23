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

  Set<Square> legalDestinationsFrom(Square from) {
    if (isGameOver) return const {};
    final set = _position.legalMovesOf(from);
    return set.squares.toSet();
  }

  bool isPromotionMove(Square from, Square to) {
    final piece = _position.board.pieceAt(from);
    if (piece == null || piece.role != Role.pawn) return false;
    final rank = to.rank;
    return (piece.color == Side.white && rank == Rank.eighth) ||
        (piece.color == Side.black && rank == Rank.first);
  }

  /// Returns all legal UCI moves (expanding promotions to q/r/b/n).
  List<String> allLegalUciMoves() {
    if (isGameOver) return const [];
    final out = <String>[];
    for (final entry in _position.legalMoves.entries) {
      final from = entry.key;
      for (final to in entry.value.squares) {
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
    if (!_position.legalMovesOf(from).has(to)) return false;

    Role? effectivePromo = promotion;
    if (isPromotionMove(from, to) && effectivePromo == null) {
      effectivePromo = Role.queen;
    }

    final move = NormalMove(from: from, to: to, promotion: effectivePromo);
    return _applyMove(move);
  }

  bool playUci(String uci) {
    if (isGameOver) return false;
    try {
      final parsed = NormalMove.fromUci(uci.trim().toLowerCase());
      return _applyMove(parsed);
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
    Role? captured = (targetPiece != null && targetPiece.color != movingSide) ? targetPiece.role : null;
    if (captured == null &&
        movingPiece?.role == Role.pawn &&
        normalized.from.file != normalized.to.file) {
      captured = Role.pawn; // en passant capture
    }

    final (nextPos, san) = _position.makeSan(normalized);
    _position = nextPos;
    _positionStack.add(_position);
    _fenHistory.add(_position.fen);
    pendingDrawOfferBy = null;

    _moves.add(MoveRecord(
      ply: _moves.length + 1,
      uci: normalized.uci,
      san: san,
      fenAfter: _position.fen,
      from: normalized.from,
      to: normalized.to,
      movedBy: movingSide,
      movedRole: isCastle ? Role.king : movedRole,
      capturedRole: captured,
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
  bool hasPossibleMatingSequence(Side side) {
    if (!_position.hasInsufficientMaterial(side)) {
      return true;
    }
    // Check cross-side helpmate cases where `dartchess`'s strict dead-position check may return false
    final b = _position.board;
    final opp = side.opposite;
    final ownKnights = b.piecesOf(side, Role.knight).size;
    final ownBishops = b.piecesOf(side, Role.bishop);
    final oppPawns = b.piecesOf(opp, Role.pawn).size;
    final oppRooks = b.piecesOf(opp, Role.rook).size;
    final oppQueens = b.piecesOf(opp, Role.queen).size;
    final oppKnights = b.piecesOf(opp, Role.knight).size;
    final oppBishops = b.piecesOf(opp, Role.bishop);

    if (ownKnights == 0 && ownBishops.isEmpty) return false;
    if (oppPawns > 0 || oppRooks > 0 || oppQueens > 0) return true;
    if (ownKnights == 1 && (oppKnights > 0 || oppBishops.isNotEmpty)) return true;
    if (ownBishops.size >= 1) {
      if (oppKnights > 0) return true;
      final ownLight = ownBishops.squares.any((s) => (s.file.value + s.rank.value) % 2 == 1);
      final ownDark = ownBishops.squares.any((s) => (s.file.value + s.rank.value) % 2 == 0);
      final oppLight = oppBishops.squares.any((s) => (s.file.value + s.rank.value) % 2 == 1);
      final oppDark = oppBishops.squares.any((s) => (s.file.value + s.rank.value) % 2 == 0);
      if ((ownLight && oppDark) || (ownDark && oppLight)) return true;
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

  bool claimDraw() {
    if (isGameOver) return false;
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
  }) {
    final buffer = StringBuffer();
    final now = DateTime.now();
    final date =
        '${now.year.toString().padLeft(4, '0')}.${now.month.toString().padLeft(2, '0')}.${now.day.toString().padLeft(2, '0')}';
    buffer.writeln('[Event "$event"]');
    buffer.writeln('[Site "Chess Ascendra Android"]');
    buffer.writeln('[Date "$date"]');
    buffer.writeln('[White "$whiteName"]');
    buffer.writeln('[Black "$blackName"]');
    buffer.writeln('[Result "${resultString()}"]');
    if (initialFen != Chess.initial.fen) {
      buffer.writeln('[SetUp "1"]');
      buffer.writeln('[FEN "$initialFen"]');
    }
    buffer.writeln();
    for (int i = 0; i < _moves.length; i++) {
      if (i % 2 == 0) {
        buffer.write('${(i ~/ 2) + 1}. ${_moves[i].san} ');
      } else {
        buffer.write('${_moves[i].san} ');
      }
    }
    buffer.write(resultString());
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
