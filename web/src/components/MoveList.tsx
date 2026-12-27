import React, { useEffect, useRef } from 'react';
import { LABEL_META, type MoveLabel } from '../chess/classifier';
import { MoveBadgeGlyph } from './MoveBadge';

export interface MoveListItem {
  ply: number;
  san: string;
  label?: MoveLabel;
}

interface MoveListProps {
  moves: MoveListItem[];
  initialMoveNumber?: number;
  initialTurn?: 'w' | 'b';
  selectedPly?: number; // 1-indexed ply; 0 or undefined = none
  onSelectPly?: (ply: number) => void;
  autoFollowLatest?: boolean;
  height?: number;
  emptyText?: string;
}

/**
 * Top-aligned, fixed-row (30px) move notation table.
 * - Zero dynamic vertical stretching regardless of ply count (0, 1, 2, ..., 200+).
 * - Consistent 3-column grid: move number | White | Black.
 * - Smart auto-scroll: only scrolls to bottom on new moves when the user is
 *   already near the bottom (never yanks back while reviewing earlier moves).
 */
export const MoveList: React.FC<MoveListProps> = ({
  moves,
  selectedPly,
  initialMoveNumber = 1,
  initialTurn = 'w',
  onSelectPly,
  autoFollowLatest = true,
  height = 220,
  emptyText = 'No moves yet',
}) => {
  const scrollRef = useRef<HTMLDivElement | null>(null);
  const pinnedBottomRef = useRef(true);
  const prevCountRef = useRef(moves.length);

  const handleScroll = () => {
    const el = scrollRef.current;
    if (!el) return;
    pinnedBottomRef.current = el.scrollHeight - el.scrollTop - el.clientHeight < 44;
  };

  useEffect(() => {
    const el = scrollRef.current;
    if (!el) return;
    if (autoFollowLatest && moves.length > prevCountRef.current && pinnedBottomRef.current) {
      el.scrollTop = el.scrollHeight;
    }
    prevCountRef.current = moves.length;
  }, [moves.length, autoFollowLatest]);

  const offset = initialTurn === 'b' ? 1 : 0;
  const rows = Math.ceil((moves.length + offset) / 2);

  return (
    <div
      ref={scrollRef}
      onScroll={handleScroll}
      className="move-strip"
      style={{ height, maxHeight: height }}
      data-testid="move-list"
      data-ply-count={moves.length}
    >
      {moves.length === 0 ? (
        <div className="move-empty muted tiny">{emptyText}</div>
      ) : (
        Array.from({ length: rows }).map((_, i) => {
          const w = moves[i * 2 - offset];
          const b = moves[i * 2 + 1 - offset];
          return (
            <React.Fragment key={`m-${i + initialMoveNumber}-${w?.ply??b?.ply}`}>
              <div className="move-num">{i + initialMoveNumber}.</div>
              {w ? <button
                type="button"
                className={`move-cell ${selectedPly === w.ply ? 'active' : ''}`}
                onClick={() => onSelectPly?.(w.ply)}
                disabled={!onSelectPly}
                title={w.san}
              >
                <span className="move-san">{w.san}</span>
                {w.label && LABEL_META[w.label] && w.label !== 'forced' && (
                  <span className="move-badge" style={{ color: LABEL_META[w.label].color, display: 'inline-flex', alignItems: 'center' }} title={LABEL_META[w.label].name}>
                    <MoveBadgeGlyph label={w.label} size={11} color={LABEL_META[w.label].color} />
                  </span>
                )}
              </button> : <div className="move-cell-spacer"/>}
              {b ? (
                <button
                  type="button"
                  className={`move-cell ${selectedPly === b.ply ? 'active' : ''}`}
                  onClick={() => onSelectPly?.(b.ply)}
                  disabled={!onSelectPly}
                  title={b.san}
                >
                  <span className="move-san">{b.san}</span>
                  {b.label && LABEL_META[b.label] && b.label !== 'forced' && (
                    <span className="move-badge" style={{ color: LABEL_META[b.label].color, display: 'inline-flex', alignItems: 'center' }} title={LABEL_META[b.label].name}>
                      <MoveBadgeGlyph label={b.label} size={11} color={LABEL_META[b.label].color} />
                    </span>
                  )}
                </button>
              ) : (
                <div className="move-cell-spacer" />
              )}
            </React.Fragment>
          );
        })
      )}
    </div>
  );
};
