import React, { useMemo, useState } from 'react';
import { Chess, type Square } from 'chess.js';

const FILES = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'];
const RANKS = ['8', '7', '6', '5', '4', '3', '2', '1'];
const START_COUNTS: Record<string, number> = { p: 8, n: 2, b: 2, r: 2, q: 1 };
const MAT_VAL: Record<string, number> = { p: 1, n: 3, b: 3, r: 5, q: 9 };

export function pieceUrl(color: 'w' | 'b', type: string): string {
  return `./pieces/cburnett/${color}${type.toUpperCase()}.svg`;
}

/**
 * Computes captured pieces and net material advantage for both sides from a FEN.
 */
export function computeCapturedMaterial(fen: string): {
  whiteCaptured: string[]; // black pieces captured by White
  blackCaptured: string[]; // white pieces captured by Black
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

export interface ChessBoardProps {
  fen: string;
  flipped?: boolean;
  interactive?: boolean;
  allowPremove?: boolean;
  premove?: { from: string; to: string } | null;
  lastMove?: { from: string; to: string } | null;
  bestMoveArrow?: { from: string; to: string } | null;
  onMove?: (from: string, to: string, promotion?: string) => boolean | void;
  onPremove?: (from: string, to: string) => void;
}

export const ChessBoard: React.FC<ChessBoardProps> = ({
  fen,
  flipped = false,
  interactive = true,
  allowPremove = false,
  premove = null,
  lastMove,
  bestMoveArrow,
  onMove,
  onPremove,
}) => {
  const [selected, setSelected] = useState<Square | null>(null);
  const [pendingPromo, setPendingPromo] = useState<{ from: Square; to: Square; color: 'w' | 'b' } | null>(null);

  const game = useMemo(() => {
    try { return new Chess(fen); } catch { return new Chess(); }
  }, [fen]);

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

  const handleSquareClick = (sq: Square) => {
    if (pendingPromo) return;
    if (!interactive) {
      if (allowPremove && onPremove) {
        if (selected && selected !== sq) {
          onPremove(selected, sq);
          setSelected(null);
        } else {
          setSelected(sq);
        }
      }
      return;
    }
    if (selected) {
      if (sq === selected) {
        setSelected(null);
        return;
      }
      const targetMeta = legalTargets.get(sq);
      if (targetMeta) {
        const piece = game.get(selected);
        if (targetMeta.promo && piece) {
          setPendingPromo({ from: selected, to: sq, color: piece.color });
          return;
        }
        onMove?.(selected, sq);
        setSelected(null);
        return;
      }
    }
    const piece = game.get(sq);
    if (piece && piece.color === game.turn()) setSelected(sq);
    else setSelected(null);
  };

  const handleDrop = (from: Square, to: Square) => {
    if (from === to) return;
    if (!interactive) {
      if (allowPremove && onPremove) onPremove(from, to);
      setSelected(null);
      return;
    }
    const moves = game.moves({ square: from, verbose: true }).filter((m) => m.to === to);
    if (moves.length === 0) return;
    if (moves.some((m) => m.promotion)) {
      const p = game.get(from);
      if (p) setPendingPromo({ from, to, color: p.color });
      return;
    }
    onMove?.(from, to);
    setSelected(null);
  };

  const displayFiles = flipped ? [...FILES].reverse() : FILES;
  const displayRanks = flipped ? [...RANKS].reverse() : RANKS;
  const arrow = bestMoveArrow ? { from: squareCoords(bestMoveArrow.from, flipped), to: squareCoords(bestMoveArrow.to, flipped) } : null;

  return (
    <div className="chess-board-wrap" role="grid" aria-label="Chessboard">
      <div className="chess-board-grid">
        {displayRanks.map((r, rIdx) =>
          displayFiles.map((f, fIdx) => {
            const sq = `${f}${r}` as Square;
            const piece = game.get(sq);
            const isLight = (FILES.indexOf(f) + RANKS.indexOf(r)) % 2 === 0;
            const isLast = lastMove && (lastMove.from === sq || lastMove.to === sq);
            const isPre = premove && (premove.from === sq || premove.to === sq);
            const isSel = selected === sq;
            const isChk = kingInCheckSq === sq;
            const target = legalTargets.get(sq);
            return (
              <div
                key={sq}
                data-square={sq}
                className={`sq ${isLight ? 'light' : 'dark'} ${isLast ? 'last' : ''} ${isPre ? 'premove' : ''} ${isSel ? 'selected' : ''} ${isChk ? 'check' : ''}`}
                onClick={() => handleSquareClick(sq)}
                onDragOver={(e) => e.preventDefault()}
                onDrop={(e) => {
                  e.preventDefault();
                  const from = e.dataTransfer.getData('text/plain') as Square;
                  if (from) handleDrop(from, sq);
                }}
              >
                {fIdx === 0 && <span className="coord-rank">{r}</span>}
                {rIdx === 7 && <span className="coord-file">{f}</span>}
                {piece && (
                  <img
                    src={pieceUrl(piece.color, piece.type)}
                    alt={`${piece.color === 'w' ? 'White' : 'Black'} ${piece.type}`}
                    className="piece"
                    draggable={allowPremove || (interactive && piece.color === game.turn())}
                    onDragStart={(e) => {
                      e.dataTransfer.setData('text/plain', sq);
                      setSelected(sq);
                    }}
                  />
                )}
                {target && !target.capture && <span className="legal-dot" />}
                {target && target.capture && <span className="legal-ring" />}
              </div>
            );
          }),
        )}
      </div>

      {arrow && (
        <svg viewBox="0 0 100 100" className="arrow-overlay">
          <defs>
            <marker id="sfArrow" markerWidth="3.6" markerHeight="3.6" refX="2.5" refY="1.8" orient="auto">
              <polygon points="0 0, 3.6 1.8, 0 3.6" fill="rgba(112, 181, 139, 0.95)" />
            </marker>
          </defs>
          <line
            x1={arrow.from.x}
            y1={arrow.from.y}
            x2={arrow.to.x}
            y2={arrow.to.y}
            stroke="rgba(112, 181, 139, 0.92)"
            strokeWidth="2.0"
            strokeLinecap="round"
            markerEnd="url(#sfArrow)"
          />
        </svg>
      )}

      {pendingPromo && (
        <div className="promo-overlay" onClick={() => setPendingPromo(null)}>
          <div className="promo-box" onClick={(e) => e.stopPropagation()}>
            {(['q', 'r', 'b', 'n'] as const).map((p) => (
              <button
                key={p}
                className="promo-btn"
                title={`Promote to ${p.toUpperCase()}`}
                onClick={() => {
                  onMove?.(pendingPromo.from, pendingPromo.to, p);
                  setPendingPromo(null);
                  setSelected(null);
                }}
              >
                <img src={pieceUrl(pendingPromo.color, p)} alt={p} />
              </button>
            ))}
          </div>
        </div>
      )}
    </div>
  );
};
