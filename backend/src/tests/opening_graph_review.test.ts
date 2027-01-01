import { describe, expect, it } from 'vitest';
import { Chess } from 'chess.js';
import { matchOpeningGraph, openingPositionKey } from '../modules/reviews/openingGraph.js';
import { moveAccuracyV4, aggregateAccuracyV4 } from '../modules/reviews/accuracyV4.js';

function replay(sans: string[]) {
  const chess = new Chess(), fens = [chess.fen()], moves: string[] = [];
  for (const san of sans) { const move = chess.move(san); moves.push(move.lan); fens.push(chess.fen()); }
  return { fens, moves };
}

describe('review opening catalogue', () => {
  it('recognizes deep Sicilian and Ruy Lopez variations, not arbitrary opening moves', () => {
    const game = replay(['e4','c5','Nf3','d6','d4','cxd4','Nxd4','Nf6','Nc3','a6','a3']);
    const match = matchOpeningGraph(game.fens, game.moves);
    expect(match.book.slice(0, 10).every(Boolean)).toBe(true);
    expect(match.book[10]).toBe(false);
    expect(match.opening?.name).toMatch(/Sicilian/i);
    const ruy = replay(['e4','e5','Nf3','Nc6','Bb5','a6','Ba4','Nf6','O-O','Be7']);
    expect(matchOpeningGraph(ruy.fens, ruy.moves).book.every(Boolean)).toBe(true);
  });
  it('recognizes transpositions by position and retains castling/turn rights', () => {
    const a = replay(['Nf3','d5','d4','Nf6','c4','e6']);
    const b = replay(['d4','d5','c4','Nf6','Nf3','e6']);
    expect(openingPositionKey(a.fens[5])).toBe(openingPositionKey(b.fens[5]));
    expect(matchOpeningGraph(a.fens, a.moves).book[5]).toBe(true);
    expect(matchOpeningGraph(b.fens, b.moves).book[5]).toBe(true);
    expect(openingPositionKey(a.fens[5].replace(' KQkq ', ' - '))).not.toBe(openingPositionKey(a.fens[5]));
  });
  it('does not award accuracy for book moves or hide opening mistakes', () => {
    const perfect = moveAccuracyV4({best:{type:'cp',value:30},played:{type:'cp',value:30},depth:12});
    const error = moveAccuracyV4({best:{type:'cp',value:30},played:{type:'cp',value:-250},depth:12});
    expect(perfect).toBe(100);
    expect(error).toBeLessThan(90);
    expect(aggregateAccuracyV4([perfect,error])).toBeLessThan(100);
  });
  it('never applies a standard catalogue to a custom starting position', () => {
    expect(matchOpeningGraph(['4k3/8/8/8/8/8/4P3/4K3 w - - 0 1'], ['e2e4']).book).toEqual([false]);
  });
});
