import 'package:dartchess/dartchess.dart';
import 'voice_preferences.dart';

/// Converts accepted chess moves, outcomes, clocks, and board queries into natural,
/// pronounceable English phrases. NEVER sends raw SAN like `Nf3`, `Bxf4+`,
/// or `O-O-O` straight to TextToSpeech, and NEVER includes engine evaluation or hints.
class VoiceAnnouncementService {
  static const _enRanks = ['One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight'];

  static String _enRole(Role r) => switch (r) {
        Role.king => 'King',
        Role.queen => 'Queen',
        Role.rook => 'Rook',
        Role.bishop => 'Bishop',
        Role.knight => 'Knight',
        Role.pawn => 'Pawn',
      };


  static String _letterCode(Role r) => switch (r) {
        Role.king => 'K',
        Role.queen => 'Q',
        Role.rook => 'R',
        Role.bishop => 'B',
        Role.knight => 'N',
        Role.pawn => '',
      };

  static String spokenSquareEn(Square sq) => '${sq.name[0].toUpperCase()} ${_enRanks[sq.rank.value]}';

  static String formatMove({
    required VoiceAnnouncementStyle style,
    required Side movedBy,
    required Role movedRole,
    required Square from,
    required Square to,
    Role? capturedRole,
    bool isEnPassant = false,
    bool isCastle = false,
    bool isCastleQueenside = false,
    Role? promotion,
    bool isCheck = false,
    bool isCheckmate = false,
    bool includeDisambiguation = false,
    bool announceCaptures = true,
    bool announceChecks = true,
  }) {
    final buf = StringBuffer();

    if (isCastle) {
      if (style == VoiceAnnouncementStyle.detailed) {
        final side = movedBy == Side.white ? 'White' : 'Black';
        buf.write('$side castles ${isCastleQueenside ? "queenside" : "kingside"}');
      } else {
        buf.write(isCastleQueenside ? 'Castle queenside' : 'Castle kingside');
      }
    } else if (style == VoiceAnnouncementStyle.shortNotation) {
      final code = _letterCode(movedRole);
      if (code.isNotEmpty) buf.write('$code ');
      if (includeDisambiguation) buf.write('${from.name[0].toUpperCase()} ');
      if (capturedRole != null && announceCaptures) {
        if (movedRole == Role.pawn && !includeDisambiguation) {
          buf.write('${from.name[0].toUpperCase()} ');
        }
        buf.write('takes ');
      }
      buf.write(spokenSquareEn(to));
      if (promotion != null) buf.write(' equals ${_enRole(promotion)}');
    } else if (style == VoiceAnnouncementStyle.detailed) {
      final side = movedBy == Side.white ? 'White' : 'Black';
      buf.write('$side ${_enRole(movedRole)} from ${spokenSquareEn(from)} ');
      if (capturedRole != null && announceCaptures) {
        buf.write('takes ${_enRole(capturedRole)} on ${spokenSquareEn(to)}');
        if (isEnPassant) buf.write(' en passant');
      } else {
        buf.write('to ${spokenSquareEn(to)}');
      }
      if (promotion != null) {
        buf.write(', promoting to ${_enRole(promotion)}');
      }
    } else {
      // Standard style
      if (movedRole == Role.pawn) {
        if (capturedRole != null && announceCaptures) {
          buf.write('${from.name[0].toUpperCase()} takes ${spokenSquareEn(to)}');
          if (isEnPassant) buf.write(' en passant');
        } else {
          buf.write(spokenSquareEn(to));
        }
      } else {
        buf.write('${_enRole(movedRole)} ');
        if (includeDisambiguation) buf.write('from ${spokenSquareEn(from)} ');
        if (capturedRole != null && announceCaptures) {
          buf.write('takes ');
        }
        buf.write(spokenSquareEn(to));
      }
      if (promotion != null) {
        buf.write(', promotes to ${_enRole(promotion)}');
      }
    }

    if (isCheckmate) {
      buf.write(', checkmate');
    } else if (isCheck && announceChecks) {
      buf.write(', check');
    }
    return buf.toString().trim();
  }

  static String formatGameOutcome({
    required VoiceAnnouncementStyle style,
    required String outcomeLabel,
    String? winnerName,
  }) {
    final lower = outcomeLabel.toLowerCase();
    if (lower.contains('checkmate')) {
      return 'Checkmate. ${winnerName ?? ""} wins.';
    }
    if (lower.contains('stalemate')) {
      return 'Stalemate. The game is a draw.';
    }
    if (lower.contains('resign')) {
      return 'Resignation. ${winnerName ?? ""} wins.';
    }
    if (lower.contains('timeout')) {
      return 'Time out. $outcomeLabel.';
    }
    if (lower.contains('draw')) {
      return 'Draw. $outcomeLabel.';
    }
    return outcomeLabel;
  }

  static String formatClockSeconds(int ms, {required VoiceAnnouncementStyle style}) {
    final total = (ms / 1000).ceil().clamp(0, 99999);
    final mins = total ~/ 60;
    final secs = total % 60;
    if (mins == 0) return '$secs seconds';
    if (secs == 0) return '$mins ${mins == 1 ? "minute" : "minutes"}';
    return '$mins ${mins == 1 ? "minute" : "minutes"} $secs seconds';
  }

  static String formatLowTimeWarning(int ms, {required VoiceAnnouncementStyle style}) {
    final secs = (ms / 1000).ceil().clamp(0, 999);
    return 'Low time: $secs seconds remaining.';
  }

  static String describePiecesForSide(Board board, Side side, {required VoiceAnnouncementStyle style}) {
    final entries = <String>[];
    for (final role in const [Role.king, Role.queen, Role.rook, Role.bishop, Role.knight, Role.pawn]) {
      final sqs = board.piecesOf(side, role).squares.toList();
      if (sqs.isEmpty) continue;
      final label = _enRole(role);
      final coords = sqs.map((s) => spokenSquareEn(s)).join(', ');
      entries.add('$label: $coords');
    }
    final sideName = (side == Side.white ? 'White' : 'Black');
    if (entries.isEmpty) {
      return 'No $sideName pieces on board.';
    }
    return '$sideName pieces: ${entries.join(". ")}';
  }

  static String describeKingSquare(Board board, Side side, {required VoiceAnnouncementStyle style}) {
    final sq = board.kingOf(side);
    if (sq == null) {
      return 'King not found.';
    }
    return 'Your king is on ${spokenSquareEn(sq)}.';
  }

  static String describeWhoseTurn(Side turn, {required VoiceAnnouncementStyle style}) {
    return turn == Side.white ? 'It is White to move.' : 'It is Black to move.';
  }
}
