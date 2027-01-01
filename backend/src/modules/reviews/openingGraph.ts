import { readFileSync } from 'node:fs';
import { gunzipSync } from 'node:zlib';
import { Chess } from 'chess.js';

type Node = [string | null, string | null, string[]];
export type OpeningGraph = Record<string, Node>;
let cached: OpeningGraph | undefined;
function graph(): OpeningGraph {
  return cached ??= JSON.parse(gunzipSync(readFileSync(
    new URL('./openingGraph.v1.json.gz', import.meta.url),
  )).toString('utf8')) as OpeningGraph;
}
export function openingPositionKey(fen: string): string {
  // chess.js fen() includes an en-passant square only if the capture is legal.
  return fen.split(' ').slice(0, 4).join(' ');
}
export function matchOpeningGraph(fens: readonly string[], moves: readonly string[]) {
  const book = moves.map(() => false);
  if (!fens.length || fens[0] !== new Chess().fen()) return { book, opening: null };
  const nodes = graph();
  let opening: { eco: string; name: string } | null = null;
  for (let i = 0; i < moves.length; i++) {
    const node = nodes[openingPositionKey(fens[i])];
    book[i] = Boolean(node?.[2].includes(moves[i]));
    const reached = nodes[openingPositionKey(fens[i + 1])];
    if (reached?.[0] && reached[1]) opening = { eco: reached[0], name: reached[1].slice(0, 120) };
  }
  return { book, opening };
}
