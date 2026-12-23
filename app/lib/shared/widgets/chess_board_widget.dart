import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import '../../domain/cosmetics/cosmetics_models.dart';
import '../../domain/services/asset_resolver.dart';
import 'piece_asset_widget.dart';

class BoardArrow {
  final Square from;
  final Square to;
  final Color color;
  const BoardArrow({required this.from, required this.to, this.color = const Color(0xCC4CA873)});
}

/// Interactive responsive chessboard supporting:
/// - Touch tap-to-move AND drag-and-drop
/// - Legal move dot/ring highlights
/// - Last move highlighting
/// - Check highlighting
/// - Board flipping & coordinates
/// - Promotion/underpromotion modal picker
/// - Post-game review arrows
/// - Unified `PieceAssetWidget` rendering with automatic fallback
class ChessBoardWidget extends StatefulWidget {
  final Board board;
  final Side sideToMove;
  final PieceAssetResolver resolver;
  final String whiteArmyId;
  final String blackArmyId;
  final bool flipped;
  final bool interactive;
  final Square? lastFrom;
  final Square? lastTo;
  final Square? checkedKingSquare;
  final Set<Square> Function(Square from) legalDestinationsFor;
  final bool Function(Square from, Square to) isPromotionMove;
  final void Function(Square from, Square to, Role? promotion)? onMove;
  final List<BoardArrow> arrows;
  final ArmyThemeManifest boardTheme;
  final bool showCoordinates;
  final bool showLegalHighlights;

  const ChessBoardWidget({
    super.key,
    required this.board,
    required this.sideToMove,
    required this.resolver,
    required this.whiteArmyId,
    required this.blackArmyId,
    this.flipped = false,
    this.interactive = true,
    this.lastFrom,
    this.lastTo,
    this.checkedKingSquare,
    required this.legalDestinationsFor,
    required this.isPromotionMove,
    this.onMove,
    this.arrows = const [],
    this.boardTheme = ArmyThemeManifest.standard,
    this.showCoordinates = true,
    this.showLegalHighlights = true,
  });

  @override
  State<ChessBoardWidget> createState() => _ChessBoardWidgetState();
}

class _ChessBoardWidgetState extends State<ChessBoardWidget> {
  Square? _selectedSquare;
  Set<Square> _legalTargets = const {};

  @override
  void didUpdateWidget(covariant ChessBoardWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.board != widget.board || oldWidget.sideToMove != widget.sideToMove || !widget.interactive) {
      _selectedSquare = null;
      _legalTargets = const {};
    }
  }

  void _selectOrMove(Square sq) {
    if (!widget.interactive || widget.onMove == null) return;

    final piece = widget.board.pieceAt(sq);
    if (_selectedSquare != null && _legalTargets.contains(sq)) {
      _executeMove(_selectedSquare!, sq);
      return;
    }

    if (piece != null && piece.color == widget.sideToMove) {
      setState(() {
        _selectedSquare = sq;
        _legalTargets = widget.legalDestinationsFor(sq);
      });
    } else {
      setState(() {
        _selectedSquare = null;
        _legalTargets = const {};
      });
    }
  }

  Future<void> _executeMove(Square from, Square to) async {
    Role? promo;
    if (widget.isPromotionMove(from, to)) {
      promo = await _showPromotionPicker(widget.sideToMove);
      if (promo == null) {
        setState(() {
          _selectedSquare = null;
          _legalTargets = const {};
        });
        return;
      }
    }
    setState(() {
      _selectedSquare = null;
      _legalTargets = const {};
    });
    widget.onMove?.call(from, to, promo);
  }

  Future<Role?> _showPromotionPicker(Side color) {
    final armyId = color == Side.white ? widget.whiteArmyId : widget.blackArmyId;
    return showDialog<Role>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        title: const Text('Promote Pawn'),
        content: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [Role.queen, Role.rook, Role.bishop, Role.knight].map((r) {
            return InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => Navigator.of(ctx).pop(r),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PieceAssetWidget(
                      resolver: widget.resolver,
                      armyId: armyId,
                      color: color,
                      role: r,
                      size: 46,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      r.name[0].toUpperCase() + r.name.substring(1),
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Square _squareAt(int displayRow, int displayCol) {
    final rankIndex = widget.flipped ? displayRow : (7 - displayRow);
    final fileIndex = widget.flipped ? (7 - displayCol) : displayCol;
    return Square.fromCoords(File(fileIndex), Rank(rankIndex));
  }

  Offset _squareCenter(Square sq, double sqSize) {
    final displayCol = widget.flipped ? (7 - sq.file.value) : sq.file.value;
    final displayRow = widget.flipped ? sq.rank.value : (7 - sq.rank.value);
    return Offset((displayCol + 0.5) * sqSize, (displayRow + 0.5) * sqSize);
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.maxWidth;
          final sqSize = size / 8.0;

          return Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: widget.boardTheme.boardBorder, width: 2.5),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5.5),
              child: Stack(
                children: [
                  Column(
                    children: List.generate(8, (row) {
                      return Expanded(
                        child: Row(
                          children: List.generate(8, (col) {
                            final sq = _squareAt(row, col);
                            final isLight = (sq.file.value + sq.rank.value) % 2 == 1;
                            final isSelected = _selectedSquare == sq;
                            final isLast = widget.lastFrom == sq || widget.lastTo == sq;
                            final isCheck = widget.checkedKingSquare == sq;
                            final isLegalTarget = widget.showLegalHighlights && _legalTargets.contains(sq);
                            final piece = widget.board.pieceAt(sq);

                            Color bg = isLight
                                ? widget.boardTheme.lightSquare
                                : widget.boardTheme.darkSquare;
                            if (isSelected) {
                              bg = Color.lerp(bg, widget.boardTheme.selectedSquare, 0.72)!;
                            } else if (isLast) {
                              bg = Color.lerp(bg, widget.boardTheme.lastMoveHighlight, 0.50)!;
                            }

                            return Expanded(
                              child: DragTarget<Square>(
                                onWillAcceptWithDetails: (details) {
                                  return widget.interactive &&
                                      widget.legalDestinationsFor(details.data).contains(sq);
                                },
                                onAcceptWithDetails: (details) {
                                  _executeMove(details.data, sq);
                                },
                                builder: (context, candidateData, _) {
                                  final isDragHover = candidateData.isNotEmpty;
                                  return GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _selectOrMove(sq),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: bg,
                                        gradient: isCheck
                                            ? RadialGradient(
                                                colors: [
                                                  widget.boardTheme.checkHighlight,
                                                  widget.boardTheme.checkHighlight.withValues(alpha: 0.7),
                                                  bg,
                                                ],
                                                stops: const [0.0, 0.55, 1.0],
                                              )
                                            : null,
                                        border: isDragHover
                                            ? Border.all(color: widget.boardTheme.accentColor, width: 2.5)
                                            : null,
                                      ),
                                      child: Stack(
                                        children: [
                                          // Rank coordinate on left column
                                          if (widget.showCoordinates && col == 0)
                                            Positioned(
                                              left: 2,
                                              top: 1,
                                              child: Text(
                                                '${sq.rank.value + 1}',
                                                style: TextStyle(
                                                  fontSize: sqSize * 0.21,
                                                  fontWeight: FontWeight.w700,
                                                  color: isLight
                                                      ? widget.boardTheme.darkSquare
                                                      : widget.boardTheme.lightSquare,
                                                ),
                                              ),
                                            ),
                                          // File coordinate on bottom row
                                          if (widget.showCoordinates && row == 7)
                                            Positioned(
                                              right: 2,
                                              bottom: 1,
                                              child: Text(
                                                String.fromCharCode(97 + sq.file.value),
                                                style: TextStyle(
                                                  fontSize: sqSize * 0.21,
                                                  fontWeight: FontWeight.w700,
                                                  color: isLight
                                                      ? widget.boardTheme.darkSquare
                                                      : widget.boardTheme.lightSquare,
                                                ),
                                              ),
                                            ),
                                        // Legal move dot or capture ring (incl. en passant empty destination)
                                        if (isLegalTarget)
                                          Center(
                                            child: () {
                                              final moving = _selectedSquare != null
                                                  ? widget.board.pieceAt(_selectedSquare!)
                                                  : null;
                                              final isEnPassant = moving?.role == Role.pawn &&
                                                  _selectedSquare != null &&
                                                  _selectedSquare!.file != sq.file &&
                                                  piece == null;
                                              final isCaptureTarget =
                                                  (piece != null && moving != null && piece.color != moving.color) ||
                                                      isEnPassant;
                                              return isCaptureTarget
                                                  ? Container(
                                                      width: sqSize * 0.88,
                                                      height: sqSize * 0.88,
                                                      decoration: BoxDecoration(
                                                        borderRadius: BorderRadius.circular(sqSize),
                                                        border: Border.all(
                                                          color: Colors.black.withValues(alpha: 0.35),
                                                          width: sqSize * 0.09,
                                                        ),
                                                      ),
                                                    )
                                                  : Container(
                                                      width: sqSize * 0.30,
                                                      height: sqSize * 0.30,
                                                      decoration: BoxDecoration(
                                                        color: Colors.black.withValues(alpha: 0.28),
                                                        shape: BoxShape.circle,
                                                      ),
                                                    );
                                            }(),
                                          ),
                                        // Piece widget (supports both drag-and-drop & tap)
                                        if (piece != null)
                                          Center(
                                            child: widget.interactive && piece.color == widget.sideToMove
                                                ? Draggable<Square>(
                                                    data: sq,
                                                    onDragStarted: () {
                                                      setState(() {
                                                        _selectedSquare = sq;
                                                        _legalTargets = widget.legalDestinationsFor(sq);
                                                      });
                                                    },
                                                    feedback: Material(
                                                      color: Colors.transparent,
                                                      child: PieceAssetWidget(
                                                        resolver: widget.resolver,
                                                        armyId: piece.color == Side.white
                                                            ? widget.whiteArmyId
                                                            : widget.blackArmyId,
                                                        color: piece.color,
                                                        role: piece.role,
                                                        size: sqSize * 1.15,
                                                      ),
                                                    ),
                                                    childWhenDragging: Opacity(
                                                      opacity: 0.25,
                                                      child: PieceAssetWidget(
                                                        resolver: widget.resolver,
                                                        armyId: piece.color == Side.white
                                                            ? widget.whiteArmyId
                                                            : widget.blackArmyId,
                                                        color: piece.color,
                                                        role: piece.role,
                                                        size: sqSize * 0.88,
                                                      ),
                                                    ),
                                                    child: PieceAssetWidget(
                                                      resolver: widget.resolver,
                                                      armyId: piece.color == Side.white
                                                          ? widget.whiteArmyId
                                                          : widget.blackArmyId,
                                                      color: piece.color,
                                                      role: piece.role,
                                                      size: sqSize * 0.88,
                                                    ),
                                                  )
                                                : PieceAssetWidget(
                                                    resolver: widget.resolver,
                                                    armyId: piece.color == Side.white
                                                        ? widget.whiteArmyId
                                                        : widget.blackArmyId,
                                                    color: piece.color,
                                                    role: piece.role,
                                                    size: sqSize * 0.88,
                                                  ),
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          );
                        }),
                      ),
                    );
                  }),
                ),
                if (widget.arrows.isNotEmpty)
                  IgnorePointer(
                    child: CustomPaint(
                      size: Size(size, size),
                      painter: _ArrowsPainter(
                        arrows: widget.arrows,
                        sqSize: sqSize,
                        centerOf: (sq) => _squareCenter(sq, sqSize),
                      ),
                    ),
                  ),
              ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ArrowsPainter extends CustomPainter {
  final List<BoardArrow> arrows;
  final double sqSize;
  final Offset Function(Square) centerOf;

  const _ArrowsPainter({
    required this.arrows,
    required this.sqSize,
    required this.centerOf,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final a in arrows) {
      final start = centerOf(a.from);
      final end = centerOf(a.to);
      final paint = Paint()
        ..color = a.color
        ..strokeWidth = sqSize * 0.14
        ..strokeCap = StrokeCap.round;
      final dir = end - start;
      final len = dir.distance;
      if (len < 1) continue;
      final unit = dir / len;
      final headBack = end - unit * (sqSize * 0.24);
      canvas.drawLine(start, headBack, paint);

      final perp = Offset(-unit.dy, unit.dx) * (sqSize * 0.20);
      final path = Path()
        ..moveTo(end.dx, end.dy)
        ..lineTo(headBack.dx + perp.dx, headBack.dy + perp.dy)
        ..lineTo(headBack.dx - perp.dx, headBack.dy - perp.dy)
        ..close();
      canvas.drawPath(path, Paint()..color = a.color);
    }
  }

  @override
  bool shouldRepaint(covariant _ArrowsPainter oldDelegate) => oldDelegate.arrows != arrows;
}
