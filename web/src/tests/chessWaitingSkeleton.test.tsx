import React from 'react';
import { render, screen, cleanup } from '@testing-library/react';
import { afterEach, describe, expect, it } from 'vitest';
import { ChessWaitingSkeleton } from '../components/ChessWaitingSkeleton';

afterEach(cleanup);

describe('ChessWaitingSkeleton', () => {
  it('renders a decorative checkerboard with player placeholders', () => {
    render(<ChessWaitingSkeleton />);
    const loader = screen.getByTestId('chess-waiting-skeleton');
    expect(loader.getAttribute('aria-hidden')).toBe('true');
    expect(loader.querySelectorAll('.chess-waiting-board > span')).toHaveLength(16);
    expect(loader.querySelectorAll('.chess-waiting-board > .lit')).toHaveLength(8);
    expect(loader.querySelectorAll('.chess-waiting-player')).toHaveLength(2);
  });

  it('uses a compact board without placeholder player bars when preparing', () => {
    render(<ChessWaitingSkeleton compact />);
    const loader = screen.getByTestId('chess-waiting-skeleton');
    expect(loader.classList.contains('is-compact')).toBe(true);
    expect(loader.querySelectorAll('.chess-waiting-player')).toHaveLength(0);
  });
});
