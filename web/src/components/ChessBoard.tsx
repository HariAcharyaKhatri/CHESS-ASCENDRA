import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Chess, type Square } from 'chess.js';
import { plausiblePremove, projectPremoves, type Premove } from '../chess/premove';

const FILES = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'];
const RANKS = ['8', '7', '6', '5', '4', '3', '2', '1'];
const START_COUNTS: Record<string, number> = { p: 8, n: 2, b: 2, r: 2, q: 1 };
const MAT_VAL: Record<string, number> = { p: 1, n: 3, b: 3, r: 5, q: 9 };

export function pieceUrl(color: 'w' | 'b', type: string): string {
  return `./pieces/cburnett/${color}${type.toUpperCase()}.svg`;
}

export function computeCapturedMaterial(fen: string): {
  whiteCaptured: string[];
  blackCaptured: string[];
  whiteAdv: number;
  blackAdv: number;
} {
  const counts: Record<'w' | 'b', Record<string, number>> = {
    w: { p: 0, n: 0, b: 0, r: 0, q: 0 },
    b: { p: 0, n: 0, b: 0, r: 0, q: 0 },
  };
  try {
    const g = new Chess(fen);
    for (const row of g.board()) {
      for (const cell of row) {
        if (cell && cell.type !== 'k') counts[cell.color][cell.type]++;
      }
    }
  } catch {
    return { whiteCaptured: [], blackCaptured: [], whiteAdv: 0, blackAdv: 0 };
  }
  const whiteCaptured: string[] = [];
  const blackCaptured: string[] = [];
  let wMat = 0;
  let bMat = 0;
  for (const t of ['q', 'r', 'b', 'n', 'p']) {
    wMat += counts.w[t] * MAT_VAL[t];
    bMat += counts.b[t] * MAT_VAL[t];
    const lostBlack = Math.max(0, START_COUNTS[t] - counts.b[t]);
    const lostWhite = Math.max(0, START_COUNTS[t] - counts.w[t]);
    for (let i = 0; i < lostBlack; i++) whiteCaptured.push(t);
    for (let i = 0; i < lostWhite; i++) blackCaptured.push(t);
  }
  return {
    whiteCaptured,
    blackCaptured,
    whiteAdv: wMat > bMat ? wMat - bMat : 0,
    blackAdv: bMat > wMat ? bMat - wMat : 0,
  };
}

function squareCoords(sq: string, flipped: boolean): { x: number; y: number } {
  const f = FILES.indexOf(sq[0]);
  const r = RANKS.indexOf(sq[1]);
  const cx = flipped ? 7 - f : f;
  const cy = flipped ? 7 - r : r;
  return { x: (cx + 0.5) * 12.5, y: (cy + 0.5) * 12.5 };
}

function squareFromPoint(rect: DOMRect, clientX: number, clientY: number, flipped: boolean): Square | null {
  const rx = (clientX - rect.left) / rect.width;
  const ry = (clientY - rect.top) / rect.height;
  if (rx < 0 || rx >= 1 || ry < 0 || ry >= 1) return null;
  const col = Math.min(7, Math.max(0, Math.floor(rx * 8)));
  const row = Math.min(7, Math.max(0, Math.floor(ry * 8)));
  const f = flipped ? FILES[7 - col] : FILES[col];
  const r = flipped ? RANKS[7 - row] : RANKS[row];
  return `${f}${r}` as Square;
}

export type BoardInteractionMode = 'both' | 'tap' | 'drag';

export interface ChessBoardProps {
  fen: string;
  flipped?: boolean;
  interactive?: boolean;
  allowPremove?: boolean;
  premove?: Premove | null;
  premoves?: Premove[];
  projectQueuedMoves?: boolean;
  lastMove?: { from: string; to: string } | null;
  bestMoveArrow?: { from: string; to: string } | null;
  squareBadge?: { square: string; symbol: string; color: string; title?: string; icon?: React.ReactNode } | null;
  interactionMode?: BoardInteractionMode;
  autoQueen?: boolean;
  animateMoves?: boolean;
  onMove?: (from: string, to: string, promotion?: string) => boolean | void;
  onPremove?: (from: string, to: string, promotion?: string) => void;
  onCancelPremove?: () => void;
}

/**
 * Phase 10 Pointer-Event Chessboard:
 * - Simultaneous Drag & Drop + Tap to Move (mouse, trackpad, mobile touch, tablet)
 * - Prevents page scrolling during intentional piece drag via touch-action: none + pointer capture
 * - Suppresses trailing click after drag so no move is ever submitted twice
 * - Lightweight 125ms piece glide animation (castling rook, captures, opponent moves)
 * - Single premove queueing + Esc / right-click / re-tap cancellation
 * - Compact anchored promotion dialog with keyboard shortcuts (q/r/b/n/Esc) & Auto-Queen
 */
export const ChessBoard: React.FC<ChessBoardProps> = ({
  fen,
  flipped = false,
  interactive = true,
  allowPremove = false,
  premove = null,
  premoves,
  projectQueuedMoves = false,
  lastMove,
  bestMoveArrow,
  squareBadge = null,
  interactionMode = 'both',
  autoQueen = false,
  animateMoves = true,
  onMove,
  onPremove,
  onCancelPremove,
}) => {
  const wrapRef = useRef<HTMLDivElement | null>(null);
  const [selected, setSelected] = useState<Square | null>(null);
  const [pendingPromo, setPendingPromo] = useState<{
    from: Square;
    to: Square;
    color: 'w' | 'b';
    isPremove?: boolean;
  } | null>(null);

  const [dragState, setDragState] = useState<{
    from: Square;
    color: 'w' | 'b';
    type: string;
    x: number;
    y: number;
    hoverSq: Square | null;
    sizePx: number;
    startedMoving: boolean;
  } | null>(null);
  const dragOriginRef = useRef<{ x: number; y: number; from: Square; pointerId: number } | null>(null);
  const suppressClickRef = useRef(false);

  const [glide, setGlide] = useState<{
    to: string;
    from: string;
    color: 'w' | 'b';
    type: string;
    active: boolean;
  } | null>(null);
  const prevFenRef = useRef(fen);

  const game = useMemo(() => {
    try { return new Chess(fen); } catch { return new Chess(); }
  }, [fen]);

  const queued = premoves ?? (premove ? [premove] : []);
  const queuePresent = queued.length > 0;
  const preview = useMemo(() => projectQueuedMoves && !interactive && allowPremove && queued.length
    ? projectPremoves(game.fen(), queued) : null,
    [game, projectQueuedMoves, interactive, allowPremove, queued]);
  const boardPiece = (sq: Square) => preview ? preview.get(sq) : game.get(sq);

  // Clear selection when position changes out from under us
  useEffect(() => {
    if (prevFenRef.current !== fen) {
      setSelected(null);
      setPendingPromo(null);
      dragOriginRef.current = null;
      setDragState(null);
      if (animateMoves && lastMove && lastMove.from && lastMove.to) {
        const landed = game.get(lastMove.to as Square);
        if (landed) {
          setGlide({ from: lastMove.from, to: lastMove.to, color: landed.color, type: landed.type, active: false });
          requestAnimationFrame(() => {
            requestAnimationFrame(() => {
              setGlide((g) => (g ? { ...g, active: true } : null));
            });
          });
          const t = setTimeout(() => setGlide(null), 150);
          prevFenRef.current = fen;
          return () => {
            clearTimeout(t);
            setGlide(null);
          };
        }
      }
      setGlide(null);
      prevFenRef.current = fen;
    }
  }, [fen, lastMove, animateMoves, game]);

  useEffect(() => {
    if (!interactive && !allowPremove) {
      setSelected(null); setPendingPromo(null); setDragState(null); dragOriginRef.current = null;
    }
  }, [interactive, allowPremove]);
  // Keyboard shortcuts: Escape cancels premove/promo/selection; q/r/b/n picks promotion
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        if (pendingPromo) setPendingPromo(null);
        setSelected(null);
        if (queuePresent) onCancelPremove?.();
      } else if (pendingPromo) {
        const k = e.key.toLowerCase();
        if (k === 'q' || k === 'r' || k === 'b' || k === 'n') {
          e.preventDefault();
          if (pendingPromo.isPremove) onPremove?.(pendingPromo.from, pendingPromo.to, k);
          else onMove?.(pendingPromo.from, pendingPromo.to, k);
          setPendingPromo(null);
          setSelected(null);
        }
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [pendingPromo, selected, queuePresent, onCancelPremove, onMove, onPremove]);

  const legalTargets = useMemo(() => {
    if (!selected || !interactive) return new Map<string, { capture: boolean; promo: boolean }>();
    const map = new Map<string, { capture: boolean; promo: boolean }>();
    for (const m of game.moves({ square: selected, verbose: true })) {
      const existing = map.get(m.to);
      map.set(m.to, {
        capture: Boolean(m.captured || m.flags.includes('e')) || Boolean(existing?.capture),
        promo: Boolean(m.promotion) || Boolean(existing?.promo),
      });
    }
    return map;
  }, [game, selected, interactive]);

  const kingInCheckSq = useMemo(() => {
    if (!game.inCheck()) return null;
    const turn = game.turn();
    for (const row of game.board()) {
      for (const cell of row) {
        if (cell && cell.type === 'k' && cell.color === turn) return cell.square;
      }
    }
    return null;
  }, [game]);

  const canPickForPremove = (sq: Square): boolean => {
    if (!allowPremove) return false;
    const p = boardPiece(sq);
    // While waiting for opponent, our color is opposite of current turn
    return Boolean(p && p.color !== game.turn());
  };

  const submitMoveOrPromo = (from: Square, to: Square, isPremoveMode: boolean) => {
    const piece = boardPiece(from);
    if (!piece) return;
    if (isPremoveMode) {
      if (!allowPremove || !plausiblePremove(piece, {from, to})) { setSelected(null); return; }
      const isPawnPromo =
        piece.type === 'p' && ((piece.color === 'w' && to[1] === '8') || (piece.color === 'b' && to[1] === '1'));
      if (isPawnPromo && !autoQueen) {
        setPendingPromo({ from, to, color: piece.color, isPremove: true });
      } else {
        onPremove?.(from, to, isPawnPromo ? 'q' : undefined);
      }
      setSelected(null);
      return;
    }
    const moves = game.moves({ square: from, verbose: true }).filter((m) => m.to === to);
    if (moves.length === 0) return;
    if (moves.some((m) => m.promotion)) {
      if (autoQueen) {
        onMove?.(from, to, 'q');
      } else {
        setPendingPromo({ from, to, color: piece.color });
      }
      setSelected(null);
      return;
    }
    onMove?.(from, to);
    setSelected(null);
  };

  const handleTap = (sq: Square, coarse: boolean, keyboard = false) => {
    if ((!keyboard && interactionMode === 'drag') || pendingPromo) return;
    if (!interactive) {
      if (!allowPremove) return;
      if (queuePresent && queued.some(m => sq === m.from || sq === m.to) && !selected && (!projectQueuedMoves || !canPickForPremove(sq))) {
        onCancelPremove?.();
        return;
      }
      if (selected && selected !== sq) {
        submitMoveOrPromo(selected, sq, true);
      } else if (canPickForPremove(sq)) {
        setSelected(sq);
      } else {
        setSelected(null);
        if (queuePresent && coarse) onCancelPremove?.();
      }
      return;
    }
    if (selected) {
      if (sq === selected) { setSelected(null); return; }
      if (legalTargets.has(sq)) { submitMoveOrPromo(selected, sq, false); return; }
    }
    const piece = game.get(sq);
    if (piece && piece.color === game.turn()) setSelected(sq);
    else setSelected(null);
  };

  const onBoardPointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (e.button === 2) {
      // Right-click cancels premove or selection
      setSelected(null);
      if (queuePresent) onCancelPremove?.();
      return;
    }
    if (e.button !== 0 || pendingPromo || !wrapRef.current || interactionMode === 'tap') return;
    const rect = wrapRef.current.getBoundingClientRect();
    const sq = squareFromPoint(rect, e.clientX, e.clientY, flipped);
    if (!sq) return;
    const piece = boardPiece(sq);
    const eligible = interactive
      ? Boolean(piece && piece.color === game.turn())
      : canPickForPremove(sq);
    if (!eligible || !piece) return;

    dragOriginRef.current = { x: e.clientX, y: e.clientY, from: sq, pointerId: e.pointerId };
    // Capturing a tap on the wrapper prevents the child's square click.
    // Capture only after a real drag; selection for ordinary taps is handled by onClick.
    setDragState({
      from: sq,
      color: piece.color,
      type: piece.type,
      x: e.clientX,
      y: e.clientY,
      hoverSq: sq,
      sizePx: rect.width / 8,
      startedMoving: false,
    });
  };

  const onBoardPointerMove = (e: React.PointerEvent<HTMLDivElement>) => {
    const origin = dragOriginRef.current;
    if (!origin || origin.pointerId !== e.pointerId || !wrapRef.current) return;
    const dist = Math.hypot(e.clientX - origin.x, e.clientY - origin.y);
    if (dist > 5 && !dragState?.startedMoving) {
      try { wrapRef.current.setPointerCapture?.(e.pointerId); } catch { /* browser may have released pointer */ }
      setSelected(origin.from);
    }
    const rect = wrapRef.current.getBoundingClientRect();
    const hoverSq = squareFromPoint(rect, e.clientX, e.clientY, flipped);
    setDragState((prev) =>
      prev ? { ...prev, x: e.clientX, y: e.clientY, hoverSq, startedMoving: prev.startedMoving || dist > 5 } : null,
    );
  };

  const onBoardPointerUp = (e: React.PointerEvent<HTMLDivElement>) => {
    const origin = dragOriginRef.current;
    if (!origin || origin.pointerId !== e.pointerId) return;
    try { if (wrapRef.current?.hasPointerCapture?.(e.pointerId)) wrapRef.current.releasePointerCapture(e.pointerId); } catch {}
    const moved = Boolean(dragState?.startedMoving) || Math.hypot(e.clientX - origin.x, e.clientY - origin.y) > 5;
    const targetSq = wrapRef.current
      ? squareFromPoint(wrapRef.current.getBoundingClientRect(), e.clientX, e.clientY, flipped)
      : null;

    dragOriginRef.current = null;
    setDragState(null);

    if (moved && targetSq && targetSq !== origin.from && (interactive || allowPremove)) {
      suppressClickRef.current = true;
      setTimeout(() => { suppressClickRef.current = false; }, 120);
      submitMoveOrPromo(origin.from, targetSq, !interactive && allowPremove);
    } else if (moved) {
      // Invalid / out-of-board release cancels drag cleanly without moving
      suppressClickRef.current = true;
      setTimeout(() => { suppressClickRef.current = false; }, 120);
      setSelected(null);
    }
  };

  const onBoardPointerCancel = () => {
    dragOriginRef.current = null;
    setDragState(null);
  };

  const displayFiles = flipped ? [...FILES].reverse() : FILES;
  const displayRanks = flipped ? [...RANKS].reverse() : RANKS;
  const arrow = bestMoveArrow
    ? { from: squareCoords(bestMoveArrow.from, flipped), to: squareCoords(bestMoveArrow.to, flipped) }
    : null;

  const promoPos = pendingPromo ? squareCoords(pendingPromo.to, flipped) : null;
  const glideFrom = glide ? squareCoords(glide.from, flipped) : null;
  const glideTo = glide ? squareCoords(glide.to, flipped) : null;

  return (
    <div
      ref={wrapRef}
      className="chess-board-wrap"
      role="grid"
      aria-label="Chessboard"
      onContextMenu={(e) => {
        e.preventDefault();
        setSelected(null);
        if (queuePresent) onCancelPremove?.();
      }}
      onPointerDown={onBoardPointerDown}
      onPointerMove={onBoardPointerMove}
      onPointerUp={onBoardPointerUp}
      onPointerCancel={onBoardPointerCancel}
    >
      <div className="chess-board-grid">
        {displayRanks.map((r, rIdx) =>
          displayFiles.map((f, fIdx) => {
            const sq = `${f}${r}` as Square;
            const piece = boardPiece(sq);
            const isLight = (FILES.indexOf(f) + RANKS.indexOf(r)) % 2 === 0;
            const isLast = lastMove && (lastMove.from === sq || lastMove.to === sq);
            const isPre = queued.some(m => m.from === sq || m.to === sq);
            const isPreDest = queued.some(m => m.to === sq);
            const preDepth = queued.reduce((depth, m, i) => m.from === sq || m.to === sq ? i : depth, -1);
            const latestPre = queued.length > 0 && queued[queued.length - 1].to === sq;
            const isSel = selected === sq;
            const isChk = kingInCheckSq === sq;
            const isHover = Boolean(dragState?.startedMoving && dragState.hoverSq === sq);
            const isDragSrc = Boolean(dragState?.startedMoving && dragState.from === sq);
            const hideForGlide = Boolean(glide && glide.to === sq);
            const target = legalTargets.get(sq);
            return (
              <div
                key={sq}
                data-square={sq}
                role="gridcell"
                aria-label={`${sq}${piece ? ' ' + (piece.color==='w'?'White':'Black')+' '+piece.type : ' empty'}`}
                aria-selected={isSel}
                tabIndex={interactive || allowPremove ? ((rIdx===0&&fIdx===0)?0:-1) : -1}
                onKeyDown={e=>{
                  if(e.key==='Enter'||e.key===' '){e.preventDefault();handleTap(sq,false,true);return;}
                  const step:Record<string,[number,number]>={ArrowUp:[-1,0],ArrowDown:[1,0],ArrowLeft:[0,-1],ArrowRight:[0,1]};
                  const d=step[e.key];if(!d)return;
                  e.preventDefault();
                  const nextRank=displayRanks[rIdx+d[0]],nextFile=displayFiles[fIdx+d[1]];
                  if(nextRank&&nextFile)wrapRef.current?.querySelector<HTMLElement>(`[data-square="${nextFile}${nextRank}"]`)?.focus();
                }}
                style={preDepth >= 0 ? { backgroundImage: latestPre
                  ? 'linear-gradient(rgba(12,119,119,.58),rgba(12,119,119,.58))'
                  : `linear-gradient(rgba(72,32,95,${0.28 + Math.min(preDepth, 4)*0.12}),rgba(72,32,95,${0.28 + Math.min(preDepth, 4)*0.12}))`,
                  boxShadow: latestPre ? 'inset 0 0 0 2px #78e2cd' : undefined } : undefined}
                className={`sq ${isLight ? 'light' : 'dark'} ${isLast ? 'last' : ''} ${isPre ? 'premove' : ''} ${isPreDest ? 'premove-destination' : ''} ${isSel ? 'selected' : ''} ${isChk ? 'check' : ''} ${isHover ? 'hover-target' : ''}`}
                onClick={(e) => {
                  if (suppressClickRef.current) { suppressClickRef.current = false; return; }
                  const pointerType = (e.nativeEvent as PointerEvent).pointerType;
                  const coarse = pointerType === 'touch' || (!pointerType && window.matchMedia?.('(pointer: coarse)').matches);
                  handleTap(sq, Boolean(coarse));
                }}
              >
                {fIdx === 0 && <span className="coord-rank">{r}</span>}
                {rIdx === 7 && <span className="coord-file">{f}</span>}
                {piece && !hideForGlide && (
                  <img
                    src={pieceUrl(piece.color, piece.type)}
                    alt={`${piece.color === 'w' ? 'White' : 'Black'} ${piece.type}`}
                    className={`piece ${isDragSrc ? 'dragging-src' : ''}`}
                    draggable={false}
                  />
                )}
                {target && !target.capture && <span className="legal-dot" />}
                {target && target.capture && <span className="legal-ring" />}
                {squareBadge && squareBadge.square === sq && (
                  <span
                    className="sq-review-badge"
                    style={{ background: squareBadge.color }}
                    title={squareBadge.title}
                    aria-label={squareBadge.title}
                  >
                    {squareBadge.icon ?? squareBadge.symbol}
                  </span>
                )}
              </div>
            );
          }),
        )}
      </div>

      {glide && glideFrom && glideTo && (
        <img
          src={pieceUrl(glide.color, glide.type)}
          alt=""
          className="piece-glide"
          style={{
            left: 0,
            top: 0,
            width: '12.5%',
            height: '12.5%',
            padding: '0.7%',
            transform: `translate(${((glide.active ? glideTo.x : glideFrom.x) / 12.5 - 0.5) * 100}%, ${((glide.active ? glideTo.y : glideFrom.y) / 12.5 - 0.5) * 100}%)`,
          }}
        />
      )}

      {dragState?.startedMoving && (
        <img
          src={pieceUrl(dragState.color, dragState.type)}
          alt=""
          className="drag-ghost"
          style={{
            left: dragState.x,
            top: dragState.y,
            width: dragState.sizePx * 1.12,
            height: dragState.sizePx * 1.12,
          }}
        />
      )}

      {arrow && (
        <svg viewBox="0 0 100 100" className="arrow-overlay">
          <defs>
            <marker id="sfArrow" markerWidth="3.6" markerHeight="3.6" refX="2.5" refY="1.8" orient="auto">
              <polygon points="0 0, 3.6 1.8, 0 3.6" fill="rgba(111, 173, 131, 0.95)" />
            </marker>
          </defs>
          <line
            x1={arrow.from.x}
            y1={arrow.from.y}
            x2={arrow.to.x}
            y2={arrow.to.y}
            stroke="rgba(111, 173, 131, 0.92)"
            strokeWidth="2.0"
            strokeLinecap="round"
            markerEnd="url(#sfArrow)"
          />
        </svg>
      )}

      {pendingPromo && promoPos && (
        <div className="promo-overlay" onClick={() => setPendingPromo(null)}>
          <div
            className="promo-box"
            style={{
              position: 'absolute',
              left: `${Math.min(72, Math.max(28, promoPos.x))}%`,
              top: `${promoPos.y < 50 ? 22 : 78}%`,
              transform: 'translate(-50%, -50%)',
            }}
            onClick={(e) => e.stopPropagation()}
          >
            {(['q', 'r', 'b', 'n'] as const).map((p) => (
              <button
                key={p}
                type="button"
                className="promo-btn"
                title={`Promote to ${p.toUpperCase()} (shortcut: ${p})`}
                onClick={() => {
                  if (pendingPromo.isPremove) onPremove?.(pendingPromo.from, pendingPromo.to, p);
                  else onMove?.(pendingPromo.from, pendingPromo.to, p);
                  setPendingPromo(null);
                  setSelected(null);
                }}
              >
                <img src={pieceUrl(pendingPromo.color, p)} alt={p.toUpperCase()} />
              </button>
            ))}
          </div>
        </div>
      )}
    </div>
  );
};
