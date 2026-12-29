import React from 'react';

/** Decorative board/player placeholders; status is announced by the parent. */
export function ChessWaitingSkeleton({ compact = false }: { compact?: boolean }) {
  return (
    <div className={`chess-waiting-skeleton${compact ? ' is-compact' : ''}`} aria-hidden="true" data-testid="chess-waiting-skeleton">
      {!compact && <div className="chess-waiting-player"><i /><span /></div>}
      <div className="chess-waiting-board">
        {Array.from({ length: 16 }, (_, i) => (
          <span key={i} className={(Math.floor(i / 4) + i % 4) % 2 === 0 ? 'lit' : ''} />
        ))}
      </div>
      {!compact && <div className="chess-waiting-player reverse"><i /><span /></div>}
    </div>
  );
}
