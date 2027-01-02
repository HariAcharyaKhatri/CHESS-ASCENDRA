import { Chess } from 'chess.js';
import { describe, expect, it } from 'vitest';
import { starterOpeningMove, useStarterOpening } from '../chess/starterOpening';
import roster from '../data/localBotRoster.json';

describe('starter opening policy', () => {
  it('protects five full moves only for weak non-GM bots', () => {
    expect(useStarterOpening(400, false, 0)).toBe(true);
    expect(useStarterOpening(1200, false, 9)).toBe(true);
    expect(useStarterOpening(400, false, 10)).toBe(false);
    expect(useStarterOpening(1600, false, 0)).toBe(false);
    expect(useStarterOpening(2600, true, 0)).toBe(false);
  });
  it('plays legal book moves and handles an off-book position without random blunders', () => {
    const g = new Chess();
    for (let i = 0; i < 10; i++) {
      const u = starterOpeningMove(g.fen(), 'local-kajal-khatri')!;
      expect(() => g.move({ from: u.slice(0,2), to: u.slice(2,4), promotion: u[4] })).not.toThrow();
    }
    const off = new Chess(); off.move('a3'); off.move('h6');
    const u = starterOpeningMove(off.fen())!;
    expect(() => off.move({from:u.slice(0,2),to:u.slice(2,4),promotion:u[4]})).not.toThrow();
  });
  it('keeps GM peaks, named exception and stable renamed IDs', () => {
    expect(roster.find(b => b.id === 'local-viswanathan-anand')).toMatchObject({targetElo:2817, displayElo:'2817'});
    expect(roster.find(b => b.id === 'local-ishani-rajput')).toMatchObject({targetElo:3000});
    expect(roster.find(b => b.id === 'local-kajal-khatri')?.kingName).toBe('Kajal');
    expect(roster.find(b => b.id === 'local-manish-rana')?.kingName).toBe('Manish');
    expect(roster.filter(b => 'title' in b && b.title === 'GM').every(b => b.targetElo === b.peakElo)).toBe(true);
  });
});
