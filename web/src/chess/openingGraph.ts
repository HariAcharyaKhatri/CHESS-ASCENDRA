import { Chess } from 'chess.js';

export type ReviewOpeningGraph = Record<string, [string | null, string | null, string[]]>;
export const REVIEW_CLASSIFICATION_VERSION = 'ascendra-web-v5';
let loading: Promise<ReviewOpeningGraph | null> | undefined;

// Bound both the response headers and body. Some browsers or proxies can
// leave a fetch pending indefinitely even when the engine is already ready.
export function loadReviewOpeningGraph(): Promise<ReviewOpeningGraph | null> {
  if (loading) return loading;
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout>;
  const timeout = new Promise<null>(resolve => {
    timer = setTimeout(() => { controller.abort(); resolve(null); }, 4000);
  });
  const request = (async (): Promise<ReviewOpeningGraph | null> => {
    try {
      const res = await fetch('./openings/openingGraph.v1.json.gz', { signal: controller.signal });
      if (!res.ok) return null;
      const bytes = new Uint8Array(await res.arrayBuffer());
      const response = new Response(bytes);
      const text = bytes[0] === 0x1f && bytes[1] === 0x8b
        ? await new Response(response.body!.pipeThrough(new DecompressionStream('gzip'))).text()
        : await response.text();
      const parsed: unknown = JSON.parse(text);
      return parsed && typeof parsed === 'object' && !Array.isArray(parsed)
        ? parsed as ReviewOpeningGraph : null;
    } catch {
      return null;
    }
  })();
  const pending = Promise.race([request, timeout]).finally(() => clearTimeout(timer));
  loading = pending;
  void pending.then(graph => { if (!graph && loading === pending) loading = undefined; });
  return pending;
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
