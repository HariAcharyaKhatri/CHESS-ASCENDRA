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
/// - Smooth interruptible sliding move animation (including castling rook glide)
/// - Pulsing red check alarm around checked king square
/// - Legal move dot/ring highlights (including en passant empty capture square)
/// - Bigger pieces (96% of square box, never overflowing)
/// - Outside rank/file coordinates when `externalCoordinates` is true
/// - Floating square badge overlay (used for Game Review quality badges)
/// - Last move highlighting, promotion picker, review arrows & fallback assets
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
  final bool externalCoordinates;
  final bool showLegalHighlights;
  final Duration moveAnimationDuration;
  final bool reducedMotion;
  final Widget? Function(Square sq, double sqSize)? squareBadgeBuilder;
  final bool blindfoldHidePieces;
  final bool blindfoldHideBoard;
  final Square? confirmFrom;
  final Square? confirmTo;
  final bool allowPremove;
  final Board? premoveBoard;
  final Set<Square> premoveSquares;
  final Map<Square, int> premoveOrder;
  final Square? premoveFrom;
  final Square? premoveTo;
  final void Function(Square from, Square to, Role? promotion)? onPremove;
  final VoidCallback? onCancelPremove;
  final Map<Square, int> numberedSquares;
  final ValueChanged<Square>? onNumberedSquareTap;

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
    this.externalCoordinates = false,
    this.showLegalHighlights = true,
    this.moveAnimationDuration = const Duration(milliseconds: 220),
    this.reducedMotion = false,
    this.squareBadgeBuilder,
    this.blindfoldHidePieces = false,
    this.blindfoldHideBoard = false,
    this.confirmFrom,
    this.confirmTo,
    this.allowPremove = false,
    this.premoveBoard,
    this.premoveSquares = const {},
    this.premoveOrder = const {},
    this.premoveFrom,
    this.premoveTo,
    this.onPremove,
    this.onCancelPremove,
    this.numberedSquares = const {},
    this.onNumberedSquareTap,
  });

  @override
  State<ChessBoardWidget> createState() => _ChessBoardWidgetState();
}

class _ChessBoardWidgetState extends State<ChessBoardWidget> with TickerProviderStateMixin {
  static const double _pieceScale = 0.96;
  static const double _coordGutter = 13.0;

  Square? _selectedSquare;
  Set<Square> _legalTargets = const {};

  late final AnimationController _moveAnimCtrl;
  late final AnimationController _checkPulseCtrl;

  Square? _animFrom;
  Square? _animTo;
  Piece? _animPiece;
  Square? _animRookFrom;
  Square? _animRookTo;
  Piece? _animRookPiece;

  @override
  void initState() {
    super.initState();
    _moveAnimCtrl = AnimationController(vsync: this, duration: widget.moveAnimationDuration)
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed && mounted) {
          setState(() {
            _animFrom = null;
            _animTo = null;
            _animPiece = null;
            _animRookFrom = null;
            _animRookTo = null;
            _animRookPiece = null;
          });
        }
      });
    _checkPulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _syncCheckPulse();
  }

  void _syncCheckPulse() {
    if (widget.checkedKingSquare != null && !widget.reducedMotion) {
      if (!_checkPulseCtrl.isAnimating) {
        _checkPulseCtrl.repeat(reverse: true);
      }
    } else {
      if (_checkPulseCtrl.isAnimating) _checkPulseCtrl.stop();
      _checkPulseCtrl.value = 0.0;
    }
  }

  @override
  void didUpdateWidget(covariant ChessBoardWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.board != widget.board || oldWidget.sideToMove != widget.sideToMove || oldWidget.premoveBoard != widget.premoveBoard || oldWidget.flipped != widget.flipped || (!widget.interactive && !widget.allowPremove)) {
      _selectedSquare = null;
      _legalTargets = const {};
    }

    if (oldWidget.checkedKingSquare != widget.checkedKingSquare ||
        oldWidget.reducedMotion != widget.reducedMotion) {
      _syncCheckPulse();
    }

    final moveChanged = widget.lastFrom != null &&
        widget.lastTo != null &&
        (widget.lastFrom != oldWidget.lastFrom || widget.lastTo != oldWidget.lastTo);
    if (moveChanged && !widget.reducedMotion && widget.moveAnimationDuration > Duration.zero) {
      final movedPiece = widget.board.pieceAt(widget.lastTo!);
      if (movedPiece != null) {
        _animFrom = widget.lastFrom;
        _animTo = widget.lastTo;
        _animPiece = movedPiece;
        _animRookFrom = null;
        _animRookTo = null;
        _animRookPiece = null;

        // Also smoothly glide the rook when castling!
        if (movedPiece.role == Role.king &&
            widget.lastFrom!.rank == widget.lastTo!.rank &&
            (widget.lastTo!.file.value - widget.lastFrom!.file.value).abs() == 2) {
          final isKs = widget.lastTo!.file.value > widget.lastFrom!.file.value;
          final rFrom = Square.fromCoords(isKs ? File.h : File.a, widget.lastFrom!.rank);
          final rTo = Square.fromCoords(isKs ? File.f : File.d, widget.lastFrom!.rank);
          final rPiece = widget.board.pieceAt(rTo);
          if (rPiece != null && rPiece.role == Role.rook && rPiece.color == movedPiece.color) {
            _animRookFrom = rFrom;
            _animRookTo = rTo;
            _animRookPiece = rPiece;
          }
        }
        _moveAnimCtrl.duration = widget.moveAnimationDuration;
        _moveAnimCtrl.forward(from: 0.0);
      }
    } else if (widget.lastFrom == null || widget.lastTo == null) {
      _moveAnimCtrl.stop();
      _animFrom = null;
      _animTo = null;
      _animPiece = null;
      _animRookFrom = null;
      _animRookTo = null;
      _animRookPiece = null;
    }
  }

  @override
  void dispose() {
    _moveAnimCtrl.dispose();
    _checkPulseCtrl.dispose();
    super.dispose();
  }

  Board get _displayBoard => widget.allowPremove
      ? widget.premoveBoard ?? widget.board : widget.board;

  void _selectOrMove(Square sq) {
    if (widget.numberedSquares.containsKey(sq) && widget.onNumberedSquareTap != null) {
      widget.onNumberedSquareTap!(sq);
      return;
    }
    final piece = _displayBoard.pieceAt(sq);
    if (!widget.interactive) {
      if (!widget.allowPremove || widget.onPremove == null) return;
      if (_selectedSquare != null && _selectedSquare != sq) {
        final moving = _displayBoard.pieceAt(_selectedSquare!);
        final isPawnPromo = moving?.role == Role.pawn &&
            ((moving?.color == Side.white && sq.rank == Rank.eighth) ||
                (moving?.color == Side.black && sq.rank == Rank.first));
        Role? promo;
        if (isPawnPromo && moving != null) {
          promo = Role.queen;
        }
        widget.onPremove!.call(_selectedSquare!, sq, promo);
        setState(() {
          _selectedSquare = null;
          _legalTargets = const {};
        });
        return;
      }
      if (piece != null && piece.color == widget.sideToMove.opposite) {
        setState(() {
          _selectedSquare = sq;
          _legalTargets = const {};
        });
      } else {
        setState(() {
          _selectedSquare = null;
          _legalTargets = const {};
        });
      }
      return;
    }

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

  Widget _buildBoardGrid(BuildContext context, double boardSide) {
    if (widget.blindfoldHideBoard) {
      return Container(
        width: boardSide,
        height: boardSide,
        decoration: BoxDecoration(
          color: const Color(0xFF0E1726),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: widget.boardTheme.boardBorder, width: 2.0),
        ),
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.visibility_off_outlined, size: 42, color: Color(0xFF8FA8C8)),
              SizedBox(height: 10),
              Text(
                'Blindfold Mode Active',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Color(0xFFE6ECF5)),
              ),
              SizedBox(height: 4),
              Text(
                'Play by voice or tap Reveal Board',
                style: TextStyle(fontSize: 12, color: Color(0xFF8FA8C8)),
              ),
            ],
          ),
        ),
      );
    }
    final sqSize = boardSide / 8.0;
    final animActive = !widget.blindfoldHidePieces && !(widget.allowPremove && widget.premoveSquares.isNotEmpty) &&
        _moveAnimCtrl.isAnimating &&
        _animPiece != null &&
        _animFrom != null &&
        _animTo != null;

    return Container(
      width: boardSide,
      height: boardSide,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: widget.boardTheme.boardBorder, width: 2.0),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4.0),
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
                      final isPremoveSq = widget.premoveSquares.contains(sq) || widget.premoveFrom == sq || widget.premoveTo == sq;
                      final premoveNumber = widget.premoveOrder[sq];
                      final isConfirmFrom = widget.confirmFrom == sq;
                      final isConfirmTo = widget.confirmTo == sq;
                      final numberLabel = widget.numberedSquares[sq];
                      final isCheck = widget.checkedKingSquare == sq;
                      final isLegalTarget = widget.showLegalHighlights && _legalTargets.contains(sq);
                      final piece = _displayBoard.pieceAt(sq);
                      final hideForAnim = animActive && (sq == _animTo || sq == _animRookTo);

                      Color bg = isLight
                          ? widget.boardTheme.lightSquare
                          : widget.boardTheme.darkSquare;
                      if (isConfirmFrom) {
                        bg = Color.lerp(bg, const Color(0xFF1ECAD3), 0.55)!;
                      } else if (isConfirmTo) {
                        bg = Color.lerp(bg, const Color(0xFF4CA873), 0.60)!;
                      } else if (isPremoveSq) {
                        bg = Color.lerp(bg, const Color(0xFF9B43D9), 0.78)!;
                      } else if (isSelected) {
                        bg = Color.lerp(bg, widget.boardTheme.selectedSquare, 0.72)!;
                      } else if (isLast) {
                        bg = Color.lerp(bg, widget.boardTheme.lastMoveHighlight, 0.50)!;
                      }

                      return Expanded(
                        child: DragTarget<Square>(
                          onWillAcceptWithDetails: (details) {
                            if (widget.interactive) {
                              return widget.legalDestinationsFor(details.data).contains(sq);
                            }
                            return widget.allowPremove && details.data != sq;
                          },
                          onAcceptWithDetails: (details) {
                            if (widget.interactive) {
                              _executeMove(details.data, sq);
                            } else if (widget.allowPremove && widget.onPremove != null) {
                              final moving = _displayBoard.pieceAt(details.data);
                              final isPawnPromo = moving?.role == Role.pawn &&
                                  ((moving?.color == Side.white && sq.rank == Rank.eighth) ||
                                      (moving?.color == Side.black && sq.rank == Rank.first));
                              widget.onPremove!.call(details.data, sq, isPawnPromo ? Role.queen : null);
                              setState(() {
                                _selectedSquare = null;
                                _legalTargets = const {};
                              });
                            }
                          },
                          builder: (context, candidateData, _) {
                            final isDragHover = candidateData.isNotEmpty;
                            final cellContent = Stack(
                              children: [
                                // Inside-square coordinates (only when externalCoordinates is false)
                                if (widget.showCoordinates && !widget.externalCoordinates && col == 0)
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
                                if (widget.showCoordinates && !widget.externalCoordinates && row == 7)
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
                                // Piece widget (bigger 96% fill inside box, hidden during slide animation or blindfold)
                                if (piece != null && !hideForAnim && !widget.blindfoldHidePieces)
                                  Center(
                                    child: ((widget.interactive && piece.color == widget.sideToMove) ||
                                            (!widget.interactive && widget.allowPremove && piece.color == widget.sideToMove.opposite))
                                        ? Draggable<Square>(
                                            data: sq,
                                            onDragStarted: () {
                                              setState(() {
                                                _selectedSquare = sq;
                                                _legalTargets = widget.interactive
                                                    ? widget.legalDestinationsFor(sq)
                                                    : const {};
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
                                                size: sqSize * _pieceScale,
                                              ),
                                            ),
                                            child: PieceAssetWidget(
                                              resolver: widget.resolver,
                                              armyId: piece.color == Side.white
                                                  ? widget.whiteArmyId
                                                  : widget.blackArmyId,
                                              color: piece.color,
                                              role: piece.role,
                                              size: sqSize * _pieceScale,
                                            ),
                                          )
                                        : PieceAssetWidget(
                                            resolver: widget.resolver,
                                            armyId: piece.color == Side.white
                                                ? widget.whiteArmyId
                                                : widget.blackArmyId,
                                            color: piece.color,
                                            role: piece.role,
                                            size: sqSize * _pieceScale,
                                          ),
                                  ),
                                if (premoveNumber != null)
                                  Positioned(right: 2, top: 2, child: IgnorePointer(
                                    child: Container(
                                      key: ValueKey('premove-order-${sq.name}'),
                                      width: (sqSize * .42).clamp(17.0,24.0),
                                      height: (sqSize * .42).clamp(17.0,24.0),
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(color: const Color(0xFF40116D),
                                        shape: BoxShape.circle, border: Border.all(color: Colors.white,width: 1.5)),
                                      child: Text('$premoveNumber',style: const TextStyle(color:Colors.white,fontWeight:FontWeight.w900,fontSize:11)),
                                    ),
                                  )),
                                // Optional floating badge (Game Review quality indicator)
                                if (widget.squareBadgeBuilder != null)
                                  if (widget.squareBadgeBuilder!(sq, sqSize) case final badge?)
                                    Positioned(right: 1, top: 1, child: IgnorePointer(child: badge)),
                                // Numbered badge for ambiguous voice disambiguation ("Which piece?")
                                if (numberLabel != null)
                                  Positioned(
                                    left: 2,
                                    top: 2,
                                    child: IgnorePointer(
                                      child: Container(
                                        width: (sqSize * 0.44).clamp(18.0, 26.0),
                                        height: (sqSize * 0.44).clamp(18.0, 26.0),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF1ECAD3),
                                          shape: BoxShape.circle,
                                          border: Border.all(color: const Color(0xFF0A141E), width: 1.5),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          '$numberLabel',
                                          style: TextStyle(
                                            fontSize: (sqSize * 0.25).clamp(11.0, 14.0),
                                            fontWeight: FontWeight.w900,
                                            color: const Color(0xFF0A141E),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            );

                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _selectOrMove(sq),
                              child: isCheck
                                  ? AnimatedBuilder(
                                      animation: _checkPulseCtrl,
                                      builder: (_, child) {
                                        final t = widget.reducedMotion ? 0.55 : _checkPulseCtrl.value;
                                        final intensity = 0.65 + 0.30 * t;
                                        return Container(
                                          decoration: BoxDecoration(
                                            color: bg,
                                            gradient: RadialGradient(
                                              colors: [
                                                Color.fromRGBO(239, 55, 55, intensity),
                                                Color.fromRGBO(220, 38, 38, 0.35 + 0.25 * t),
                                                bg,
                                              ],
                                              stops: const [0.0, 0.62, 1.0],
                                            ),
                                            border: Border.all(
                                              color: Color.fromRGBO(255, 70, 70, 0.6 + 0.35 * t),
                                              width: 2.0,
                                            ),
                                          ),
                                          child: child,
                                        );
                                      },
                                      child: cellContent,
                                    )
                                  : Container(
                                      decoration: BoxDecoration(
                                        color: bg,
                                        border: isDragHover
                                            ? Border.all(color: widget.boardTheme.accentColor, width: 2.5)
                                            : isConfirmFrom
                                                ? Border.all(color: const Color(0xFF1ECAD3), width: 3.0)
                                                : isConfirmTo
                                                    ? Border.all(color: const Color(0xFF4CA873), width: 3.0)
                                                    : isPremoveSq
                                                        ? Border.all(color: const Color(0xFFF3BCFF), width: 2.4)
                                                        : numberLabel != null
                                                        ? Border.all(color: const Color(0xFF1ECAD3), width: 2.5)
                                                        : null,
                                      ),
                                      child: cellContent,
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
            // Smooth gliding overlay for the most recently moved piece (+ rook on castle)
            if (animActive)
              AnimatedBuilder(
                animation: _moveAnimCtrl,
                builder: (_, _) {
                  final p = Curves.easeOutCubic.transform(_moveAnimCtrl.value);
                  final fromCenter = _squareCenter(_animFrom!, sqSize);
                  final toCenter = _squareCenter(_animTo!, sqSize);
                  final cur = Offset.lerp(fromCenter, toCenter, p)!;
                  final pieceSize = sqSize * _pieceScale;

                  return IgnorePointer(
                    child: Stack(
                      children: [
                        if (_animRookPiece != null && _animRookFrom != null && _animRookTo != null)
                          () {
                            final rCur = Offset.lerp(
                              _squareCenter(_animRookFrom!, sqSize),
                              _squareCenter(_animRookTo!, sqSize),
                              p,
                            )!;
                            return Positioned(
                              left: rCur.dx - pieceSize / 2,
                              top: rCur.dy - pieceSize / 2,
                              width: pieceSize,
                              height: pieceSize,
                              child: PieceAssetWidget(
                                resolver: widget.resolver,
                                armyId: _animRookPiece!.color == Side.white
                                    ? widget.whiteArmyId
                                    : widget.blackArmyId,
                                color: _animRookPiece!.color,
                                role: _animRookPiece!.role,
                                size: pieceSize,
                              ),
                            );
                          }(),
                        Positioned(
                          left: cur.dx - pieceSize / 2,
                          top: cur.dy - pieceSize / 2,
                          width: pieceSize,
                          height: pieceSize,
                          child: PieceAssetWidget(
                            resolver: widget.resolver,
                            armyId: _animPiece!.color == Side.white
                                ? widget.whiteArmyId
                                : widget.blackArmyId,
                            color: _animPiece!.color,
                            role: _animPiece!.role,
                            size: pieceSize,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            if (widget.arrows.isNotEmpty)
              IgnorePointer(
                child: CustomPaint(
                  size: Size(boardSide, boardSide),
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
  }

  @override
  Widget build(BuildContext context) {
    final useExt = widget.externalCoordinates && widget.showCoordinates;
    final labelColor = Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: 0.78);

    if (!useExt) {
      return AspectRatio(
        aspectRatio: 1,
        child: LayoutBuilder(
          builder: (context, constraints) => _buildBoardGrid(context, constraints.maxWidth),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final maxH = constraints.hasBoundedHeight ? constraints.maxHeight : maxW;
        final boardSide = (maxW - _coordGutter < maxH - _coordGutter
                ? maxW - _coordGutter
                : maxH - _coordGutter)
            .clamp(120.0, 900.0);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(
                  width: _coordGutter,
                  height: boardSide,
                  child: Column(
                    children: List.generate(8, (row) {
                      final rank = widget.flipped ? row + 1 : 8 - row;
                      return Expanded(
                        child: Center(
                          child: Text(
                            '$rank',
                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: labelColor),
                          ),
                        ),
                      );
                    }),
                  ),
                ),
                _buildBoardGrid(context, boardSide),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: _coordGutter),
              child: SizedBox(
                width: boardSide,
                height: _coordGutter,
                child: Row(
                  children: List.generate(8, (col) {
                    final fileIdx = widget.flipped ? 7 - col : col;
                    return Expanded(
                      child: Center(
                        child: Text(
                          String.fromCharCode(97 + fileIdx),
                          style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: labelColor),
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ),
          ],
        );
      },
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
