import React, { useMemo, useState } from 'react';
import { Chess, type Square } from 'chess.js';

const FILES = ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'];
const RANKS = ['8', '7', '6', '5', '4', '3', '2', '1'];

function pieceUrl(color: 'w' | 'b', type: string): string {
  return `./pieces/cburnett/${color}${type.toUpperCase()}.svg`;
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
  lastMove?: { from: string; to: string } | null;
  bestMoveArrow?: { from: string; to: string } | null;
  onMove?: (from: string, to: string, promotion?: string) => boolean | void;
}

export const ChessBoard: React.FC<ChessBoardProps> = ({
  fen,
  flipped = false,
  interactive = true,
  lastMove,
  bestMoveArrow,
  onMove,
}) => {
  const [selected, setSelected] = useState<Square | null>(null);
  const [pendingPromo, setPendingPromo] = useState<{ from: Square; to: Square; color: 'w' | 'b' } | null>(null);

  const game = useMemo(() => {
    try {
      return new Chess(fen);
    } catch {
      return new Chess();
    }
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
    if (!interactive || pendingPromo) return;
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
    if (piece && piece.color === game.turn()) {
      setSelected(sq);
    } else {
      setSelected(null);
    }
  };

  const handleDrop = (from: Square, to: Square) => {
    if (!interactive || from === to) return;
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
    <div className="chess-board-wrap">
      <div className="chess-board-grid">
        {displayRanks.map((r, rIdx) =>
          displayFiles.map((f, fIdx) => {
            const sq = `${f}${r}` as Square;
            const piece = game.get(sq);
            const isLight = (FILES.indexOf(f) + RANKS.indexOf(r)) % 2 === 0;
            const isLast = lastMove && (lastMove.from === sq || lastMove.to === sq);
            const isSel = selected === sq;
            const isChk = kingInCheckSq === sq;
            const target = legalTargets.get(sq);
            return (
              <div
                key={sq}
                data-square={sq}
                className={`sq ${isLight ? 'light' : 'dark'} ${isLast ? 'last' : ''} ${isSel ? 'selected' : ''} ${isChk ? 'check' : ''}`}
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
                    alt={`${piece.color}${piece.type}`}
                    className="piece"
                    draggable={interactive && piece.color === game.turn()}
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
            <marker id="sfArrow" markerWidth="3.5" markerHeight="3.5" refX="2.5" refY="1.75" orient="auto">
              <polygon points="0 0, 3.5 1.75, 0 3.5" fill="rgba(127, 168, 138, 0.9)" />
            </marker>
          </defs>
          <line
            x1={arrow.from.x}
            y1={arrow.from.y}
            x2={arrow.to.x}
            y2={arrow.to.y}
            stroke="rgba(127, 168, 138, 0.88)"
            strokeWidth="1.9"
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
