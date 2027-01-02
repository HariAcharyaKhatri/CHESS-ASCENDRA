import 'package:dartchess/dartchess.dart';

class QueuedPremove {
  final Square from, to;
  final Role? promotion;
  const QueuedPremove(this.from, this.to, [this.promotion]);
  String get uci => '${from.name}${to.name}${promotion?.letter ?? ''}';
}

/// A bounded speculative plan, never a substitute for a legal server position.
/// Projection applies ONLY the user's future moves. Opponent responses, check,
/// castling rights and en passant are resolved against fresh authoritative FEN.
class PremoveQueue {
  // Persisted 5 is a legacy marker for the multiple-premove mode, not a count.
  static const capacity = 256; // Internal memory/work guard, not a gameplay setting.
  static const multipleMode = 5;
  int _limit;
  PremoveQueue({int limit=1}): _limit = limit == multipleMode ? multipleMode : 1;
  int get limit => _limit;
  void setLimit(int value) {
    final next = value == multipleMode ? multipleMode : 1;
    if (next != _limit) {
      clear();
      _limit = next;
    }
  }

  final List<QueuedPremove> _moves = [];
  List<QueuedPremove> get moves => List.unmodifiable(_moves);
  bool get isEmpty => _moves.isEmpty;
  bool get isNotEmpty => _moves.isNotEmpty;
  bool get isFull => _moves.length >= (_limit == 1 ? 1 : capacity);
  void clear() => _moves.clear();

  Board projected(Board board, Side side) {
    for (final move in _moves) {
      final next = _project(board, side, move);
      if (next == null) break;
      board = next;
    }
    return board;
  }

  bool enqueue(Board board, Side side, QueuedPremove move) {
    if (isFull || _project(projected(board, side), side, move) == null) return false;
    _moves.add(move);
    return true;
  }

  /// Called only on a fresh, contiguous authoritative move event. A stale,
  /// skipped or illegal head invalidates dependent moves. Never leapfrog it.
  QueuedPremove? takeForTurn({
    required int previousPly, required int currentPly,
    required Side previousTurn, required Side currentTurn, required Side mySide,
    required bool active, required bool Function(QueuedPremove) legal,
  }) {
    if (!active || currentPly != previousPly + 1) {
      clear();
      return null;
    }
    if (previousTurn == mySide || currentTurn != mySide || _moves.isEmpty) return null;
    final head = _moves.first;
    if (!legal(head)) {
      clear();
      return null;
    }
    _moves.removeAt(0);
    return head;
  }

  static Board? _project(Board board, Side side, QueuedPremove move) {
    final piece = board.pieceAt(move.from);
    final target = board.pieceAt(move.to);
    if (piece == null || piece.color != side || move.from == move.to ||
        target?.color == side || target?.role == Role.king) { return null; }
    final dx = move.to.file.value - move.from.file.value;
    final dy = move.to.rank.value - move.from.rank.value;
    var castle = false;
    final dir = side == Side.white ? 1 : -1;
    bool clearPath() {
      final steps = dx.abs() > dy.abs() ? dx.abs() : dy.abs();
      for (var i=1; i<steps; i++) {
        final sq = Square.fromCoords(File(move.from.file.value + dx.sign*i),
            Rank(move.from.rank.value + dy.sign*i));
        if (board.pieceAt(sq) != null) return false;
      }
      return true;
    }
    switch (piece.role) {
      case Role.pawn:
        final start = side == Side.white ? 1 : 6;
        final allowed = dx == 0 && target == null &&
            (dy == dir || (dy == 2*dir && move.from.rank.value == start && clearPath())) ||
            dx.abs() == 1 && dy == dir;
        if (!allowed) return null;
        break;
      case Role.knight:
        if (dx.abs()*dy.abs() != 2) return null;
        break;
      case Role.bishop:
        if (dx.abs() != dy.abs() || !clearPath()) return null;
        break;
      case Role.rook:
        if (dx != 0 && dy != 0 || !clearPath()) return null;
        break;
      case Role.queen:
        if (dx != 0 && dy != 0 && dx.abs() != dy.abs() || !clearPath()) return null;
        break;
      case Role.king:
        if (dx.abs() <= 1 && dy.abs() <= 1) break;
        final home = side == Side.white ? Rank.first : Rank.eighth;
        castle = move.from.file == File.e && move.from.rank == home && dy == 0 &&
            dx.abs() == 2 && target == null && clearPath();
        if (!castle) return null;
        final rookSquare = Square.fromCoords(dx > 0 ? File.h : File.a,home);
        final rook = board.pieceAt(rookSquare);
        if (rook?.color != side || rook?.role != Role.rook) return null;
        if (dx < 0 && board.pieceAt(Square.fromCoords(File.b,home)) != null) return null;
        board = board.removePieceAt(rookSquare)
            .setPieceAt(Square.fromCoords(dx > 0 ? File.f : File.d,home),rook!);
        break;
    }
    final promotes = piece.role == Role.pawn &&
        move.to.rank == (side == Side.white ? Rank.eighth : Rank.first);
    if (move.promotion != null && (!promotes ||
        ![Role.queen, Role.rook, Role.bishop, Role.knight].contains(move.promotion))) { return null; }
    final placed = promotes ? Piece(color: side,role: move.promotion ?? Role.queen,promoted:true) : piece;
    // A diagonal empty pawn square may become a capture on the opponent's
    // next move. Do not remove an unconfirmed en-passant victim speculatively.
    return board.removePieceAt(move.from).setPieceAt(move.to, placed);
  }
}

/// A full snapshot can arrive before match:moved (or as a duplicate). Only a
/// verified, contiguous opponent ply may consume a queued move.
enum PremoveSnapshotAction { keep, consume, confirmPending, clear }

PremoveSnapshotAction classifyPremoveSnapshot({
  required bool syncing,
  required bool active,
  required bool samePosition,
  required bool extendsOnePly,
  required Side previousTurn,
  required Side currentTurn,
  required Side mySide,
  required int previousPly,
  required int? pendingPly,
  required bool pendingPositionMatches,
}) {
  if (syncing || !active) return PremoveSnapshotAction.clear;
  if (pendingPly != null) {
    if (samePosition && pendingPly == previousPly) return PremoveSnapshotAction.keep;
    if (extendsOnePly && pendingPly == previousPly && pendingPositionMatches) {
      return PremoveSnapshotAction.confirmPending;
    }
    return PremoveSnapshotAction.clear;
  }
  if (samePosition) return PremoveSnapshotAction.keep;
  if (extendsOnePly && previousTurn != mySide && currentTurn == mySide) {
    return PremoveSnapshotAction.consume;
  }
  return PremoveSnapshotAction.clear;
}
