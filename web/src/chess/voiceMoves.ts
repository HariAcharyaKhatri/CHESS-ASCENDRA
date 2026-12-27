import { Chess, type Move } from 'chess.js';

const spokenPieces: Record<string,string> = { king:'k', queen:'q', bishop:'b', rook:'r', knight:'n', night:'n', horse:'n', pawn:'p' };
const spokenFiles: Record<string,string> = {
 a:'a', ay:'a', alpha:'a', b:'b', bee:'b', bravo:'b', c:'c', see:'c', sea:'c', charlie:'c', d:'d', dee:'d', delta:'d',
 e:'e', ee:'e', echo:'e', f:'f', ef:'f', foxtrot:'f', g:'g', gee:'g', golf:'g', h:'h', aitch:'h', hotel:'h',
};
const spokenRanks: Record<string,string> = { one:'1',two:'2',to:'2',too:'2',three:'3',four:'4',for:'4',five:'5',six:'6',seven:'7',eight:'8',ate:'8' };
const compactSan = (s: string) => s.toLowerCase().replace(/[\s+#=\-]/g,'');
const uci = (m: Move) => m.from + m.to + (m.promotion ?? '');

/** Match only the current legal move list, never infer a move from an illegal
 * destination. Ambiguous commands return all plausible legal candidates. */
export function resolveVoiceMove(fen: string, transcript: string): Move[] {
  let legal: Move[];
  try { legal = new Chess(fen).moves({verbose:true}); } catch { return []; }
  const raw = transcript.toLowerCase().trim().replace(/[.,!]/g,'');
  if (!raw) return [];
  if (/^(?:o-o-o|0-0-0|long castle|castle (?:long|queen\s*side)|queen\s*side castle)$/.test(raw)) return legal.filter(m => m.san.startsWith('O-O-O'));
  if (/^(?:o-o|0-0|short castle|castle (?:short|king\s*side)|king\s*side castle)$/.test(raw)) return legal.filter(m => m.san.startsWith('O-O') && !m.san.startsWith('O-O-O'));
  const direct = compactSan(raw);
  let exact = legal.filter(m => compactSan(m.san) === direct || uci(m) === direct);
  if (exact.length) return exact;

  let text = raw.replace(/\b(?:move|play|the|piece|on|at|square|please|from)\b/g,' ');
  const promoMatch = text.match(/(?:promote(?:s|d)?(?:\s+to)?|promotion(?:\s+to)?|equals)\s+(queen|rook|bishop|knight|night|q|r|b|n)\b/);
  let promotion = promoMatch ? (spokenPieces[promoMatch[1]] ?? promoMatch[1]) : undefined;
  if (promoMatch) text = text.replace(promoMatch[0], ' ');
  const words = text.split(/\s+/).filter(Boolean);
  const pieceWord = words[0] && spokenPieces[words[0]] ? words.shift()! : undefined;
  let piece = pieceWord ? spokenPieces[pieceWord] : undefined;
  const capture = /\b(takes?|captures?)\b/.test(text) || /x/.test(text);
  const coords: string[] = [];
  const coordTokenIndices:number[]=[];
  const relevant = words.filter(w => !/^(?:take|takes|capture|captures|x|to)$/.test(w));
  // Explicit files/ranks include phonetic words; tolerate "to" as spoken two.
  for (let i=0;i<words.length;i++) {
    const word = words[i];
    if (/^[a-h][1-8]$/.test(word)) { coords.push(word);coordTokenIndices.push(i); continue; }
    const file = spokenFiles[word], rank = spokenRanks[words[i+1]] ?? (/^[1-8]$/.test(words[i+1] ?? '') ? words[i+1] : '');
    if (file && rank) { coords.push(file+rank);coordTokenIndices.push(i); i++; }
  }
  // "N f three" / "b d2" / exact SAN-like strings; do not assume a
  // starting 'b' means bishop if the only coordinate is b2.
  const compact = relevant.join('').replace(/takes?|captures?/g,'x');
  const sanLike = compact.match(/^([kqrbnp])x?([a-h][1-8])(?:([qrbn]))?$/);
  if (coords.length === 0 && sanLike) {
    piece = sanLike[1]; coords.push(sanLike[2]);promotion=promotion??sanLike[3];
  } else if (!piece && coords.length === 1 && /^[kqrbnp]$/.test(words[0] ?? '') && coordTokenIndices[0]>0) {
    piece = words[0];
  }
  // "e four" (a pawn), "e2 e4" (explicit source), and piece+target.
  if (coords.length === 0 || coords.length > 2) return [];
  const from = coords.length === 2 ? coords[0] : null;
  const to = coords[coords.length - 1];
  const lastWord=words[words.length-1]; const lastPiece=spokenPieces[lastWord]??lastWord;
  if (!promotion && /[18]$/.test(to) && ['q','r','b','n'].includes(lastPiece) && coordTokenIndices[coordTokenIndices.length-1]<words.length-1) promotion=lastPiece;
  const candidates = legal.filter(m => m.to === to && (!from || m.from === from)
    && (!piece || m.piece === piece) && (!capture || Boolean(m.captured))
    && (!promotion || m.promotion === promotion));
  return candidates;
}
