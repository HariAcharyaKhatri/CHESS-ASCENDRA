import { Chess } from 'chess.js';

export type ReviewOpeningGraph = Record<string, [string | null, string | null, string[]]>;
export const REVIEW_CLASSIFICATION_VERSION = 'ascendra-web-v5';
let loading: Promise<ReviewOpeningGraph | null> | undefined;

export function loadReviewOpeningGraph(): Promise<ReviewOpeningGraph | null> {
  return loading ??= (async () => {
    try {
      const res = await fetch('./openings/openingGraph.v1.json.gz');
      if (!res.ok) throw new Error('Opening catalogue unavailable');
      const bytes = new Uint8Array(await res.arrayBuffer());
      // Some hosts transparently decode gzip. Never decompress twice.
      const response = new Response(bytes);
      const text = bytes[0] === 0x1f && bytes[1] === 0x8b
        ? await new Response(response.body!.pipeThrough(new DecompressionStream('gzip'))).text()
        : await response.text();
      return JSON.parse(text) as ReviewOpeningGraph;
    } catch {
      loading = undefined; // Allow a later review to retry.
      return null;
    }
  })();
}

export function matchReviewOpenings(
  graph: ReviewOpeningGraph | null, fens: readonly string[], moves: readonly string[],
) {
  const book = moves.map(() => false);
  let opening: { eco: string; name: string } | null = null;
  if (!graph || fens[0] !== new Chess().fen()) return { book, opening };
  const key = (fen: string) => fen.split(' ').slice(0, 4).join(' ');
  for (let i = 0; i < moves.length; i++) {
    book[i] = Boolean(graph[key(fens[i])]?.[2].includes(moves[i]));
    const reached = graph[key(fens[i + 1])];
    if (reached?.[0] && reached[1]) opening = { eco: reached[0], name: reached[1].slice(0, 120) };
  }
  return { book, opening };
}
