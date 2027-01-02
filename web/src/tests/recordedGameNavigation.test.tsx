import React, { useMemo } from 'react';
import { Chess } from 'chess.js';
import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import { useMoveInspection } from '../chess/useMoveInspection';
import { recordedTimeline } from '../pages/RecordedGamePage';
import { moveStartFromFen } from '../chess/moveStart';

function InspectionHarness() {
  const sans = useMemo(() => ['e4', 'e5', 'Nf3'], []);
  const inspect = useMoveInspection(new Chess().fen(), sans, 'game-1');
  return <>
    <output>{inspect.position?.fen ?? 'live'}</output>
    <button onClick={() => inspect.select(1)}>First move</button>
    <button onClick={() => inspect.select(3)}>Last move</button>
    <button onClick={inspect.live}>Return</button>
  </>;
}

describe('recorded game navigation', () => {
  it('inspects a legal prefix without changing the live game and returns to live', () => {
    render(<InspectionHarness/>);
    fireEvent.click(screen.getByText('First move'));
    expect(screen.getByText(/4P3/).textContent).toContain(' b ');
    fireEvent.click(screen.getByText('Last move'));
    expect(screen.getByText('live')).toBeTruthy();
    fireEvent.click(screen.getByText('First move'));
    fireEvent.click(screen.getByText('Return'));
    expect(screen.getByText('live')).toBeTruthy();
  });
  it('preserves the starting move number and side for custom positions', () => {
    expect(moveStartFromFen('7k/5Q2/6K1/8/8/8/8/8 b - - 0 42'))
      .toEqual({ initialMoveNumber: 42, initialTurn: 'b' });
    expect(moveStartFromFen(new Chess().fen())).toEqual({ initialMoveNumber: 1, initialTurn: 'w' });
  });
  it('replays recorded moves without requesting analysis', () => {
    const result = recordedTimeline({ moves: [{ uci: 'e2e4' }, { uci: 'e7e5' }], totalPlies: 2 });
    expect(result.sans).toEqual(['e4', 'e5']);
    expect(result.fens).toHaveLength(3);
    expect(() => recordedTimeline({ moves: [{ uci: 'e2e5' }] })).toThrow();
    expect(() => recordedTimeline({ moves: [{ uci: 'e2e4' }], totalPlies: 2 })).toThrow();
  });
});
