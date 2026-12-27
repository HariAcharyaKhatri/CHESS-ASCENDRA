import { Chess } from 'chess.js';

export interface ImportedPgnGame {
  id: string;
  index: number;
  headers: Record<string,string>;
  original: string;
  initialFen?: string;
  fens: string[];
  sans: string[];
  ucis: string[];
  warnings: string[];
  error?: string;
  duplicateOf?: number;
}

const TAG = /^\[([A-Za-z0-9_]+)\s+"((?:\\.|[^"\\])*)"\s*\]/;
const RESULT = /^(1\/2-1\/2|1-0|0-1|\*)(?=\s|$|\{|;|\[)/;
const resultValues = new Set(['1-0','0-1','1/2-1/2','*']);

/** Scan top-level PGN tokens; headers in comments/variations and results in
 * variations aren't boundaries. Repeated tags also identify header-only games. */
export function splitPgnGames(input: string): string[] {
  const text = input.replace(/^\uFEFF/, '').replace(/^\s*```(?:pgn|text|txt)?\s*$/gim,'').replace(/\r\n?/g,'\n');
  const games: string[] = [];
  let start = 0, i = 0, depth = 0, body = false, ended = false;
  let tags = new Set<string>();
  const flush = (end: number) => {
    const chunk = text.slice(start,end).trim();
    if (chunk) games.push(chunk);
    start=end; tags=new Set(); body=false; ended=false; depth=0;
  };
  while (i < text.length) {
    const c = text[i];
    if (/\s/.test(c)) { i++; continue; }
    if (c === '{') { const close=text.indexOf('}',i+1); i=close<0?text.length:close+1; continue; }
    if (c === ';' || (c === '%' && (i===0 || text[i-1]==='\n'))) { const close=text.indexOf('\n',i+1); i=close<0?text.length:close+1; continue; }
    if (c === '(') { depth++; body=true; i++; continue; }
    if (c === ')') { depth=Math.max(0,depth-1); i++; continue; }
    if (depth===0 && c==='[') {
      const tag=TAG.exec(text.slice(i));
      if(tag) {
        const name=tag[1].toLowerCase();
        if (body || ended || tags.has(name)) flush(i);
        tags.add(name); i+=tag[0].length; continue;
      }
    }
    if(depth===0) {
      const result=RESULT.exec(text.slice(i));
      if(result) { if(ended)flush(i); ended=true;body=true;i+=result[0].length;continue; }
      if(ended)flush(i);
    }
    body=true;
    // Skip a whole ordinary token without skipping structural delimiters.
    i++;
    while(i<text.length&&!/[\s{}();\[\]]/.test(text[i]))i++;
  }
  flush(text.length);
  return games;
}

function readHeaders(pgn: string): {headers:Record<string,string>; body:string} {
  const headers:Record<string,string>={};
  let rest=pgn.trimStart();
  while(true) {
    if(rest.startsWith('{')){
      const close=rest.indexOf('}');if(close<0)break;
      rest=rest.slice(close+1).trimStart();continue;
    }
    if(rest.startsWith(';')||rest.startsWith('%')){
      const close=rest.indexOf('\n');if(close<0)break;
      rest=rest.slice(close+1).trimStart();continue;
    }
    const match=TAG.exec(rest); if(!match)break;
    headers[match[1]]=match[2].replace(/\\(["\\])/g,'$1');
    rest=rest.slice(match[0].length).trimStart();
  }
  return {headers,body:rest};
}

// Parse only mainline move tokens. Stripping annotation syntax before legal
// replay avoids chess.js rejecting adjacent [%eval] / [%clk] comment blocks.
function mainlineTokens(body:string):string[] {
  let depth=0;
  const tokens:string[]=[];
  for(let i=0;i<body.length;){
    const c=body[i];
    if(c==='{'){
      const j=body.indexOf('}',i+1);if(j<0)throw new Error('Unclosed PGN comment.');
      i=j+1;continue;
    }
    if(c===';'||(c==='%'&&(i===0||body[i-1]==='\n'))){const j=body.indexOf('\n',i+1);i=j<0?body.length:j+1;continue;}
    if(c==='('){depth++;i++;continue;}
    if(c===')'){if(depth===0)throw new Error('Unexpected variation closing parenthesis.');depth--;i++;continue;}
    if(c==='}')throw new Error('Unexpected comment closing brace.');
    if(/\s/.test(c)){i++;continue;}
    const m=/^[^\s{}();]+/.exec(body.slice(i));if(!m){i++;continue;}
    if(!depth){
      const clean=m[0].replace(/\$\d+/g,'').replace(/^\d+\.{1,3}/,'').replace(/^[.]+$/,'').replace(/[!?]+$/,'');
      if(clean&&clean!=='e.p.'&&clean!=='ep')tokens.push(clean);
    }
    i+=m[0].length;
  }
  if(depth)throw new Error('Unclosed PGN variation.');
  return tokens;
}

export function parsePgnGame(original:string,index:number):ImportedPgnGame {
  const {headers,body}=readHeaders(original);
  const row:ImportedPgnGame={id:`pgn-${index}`,index,headers,original,fens:[],sans:[],ucis:[],warnings:[]};
  try {
    const tokens=mainlineTokens(body);
    const marker=resultValues.has(tokens[tokens.length-1]??'')?tokens.pop():undefined;
    if(marker&&headers.Result&&headers.Result!==marker){row.error='Result tag and movetext result disagree.';return row;}
    if(!tokens.length){row.error='No recorded moves (headers only).';return row;}
    if(headers.SetUp==='1'&&!headers.FEN)throw new Error('SetUp tag requires a FEN.');
    if(headers.Result&&!resultValues.has(headers.Result))throw new Error('Invalid Result tag.');
    const replay=headers.FEN?new Chess(headers.FEN):new Chess();
    row.initialFen=replay.fen();row.fens=[replay.fen()];
    const repetitions=new Map<string,number>();
    for(let i=0;i<tokens.length;i++){
      const fen=replay.fen();
      const key=fen.split(' ').slice(0,4).join(' ');
      const seen=(repetitions.get(key)??0)+1;repetitions.set(key,seen);
      if(seen>=5 || Number(fen.split(' ')[4])>=150 || replay.isCheckmate() || replay.isStalemate() || replay.isInsufficientMaterial()){
        row.error=`Movetext continues after ${seen>=5?'fivefold repetition':Number(fen.split(' ')[4])>=150?'the 75-move rule':'a terminal position'} at ply ${i}. Correct this game before analysis.`;
        return row;
      }
      const token=tokens[i];
      let move;
      try{move=replay.move(token);}catch{throw new Error(`Illegal move ${token} at ply ${i+1}.`);}
      row.sans.push(move.san);row.ucis.push(`${move.from}${move.to}${move.promotion??''}`);row.fens.push(replay.fen());
    }
    const finalFen=replay.fen();
    const finalCount=(repetitions.get(finalFen.split(' ').slice(0,4).join(' '))??0)+1;
    const knownTerminal=replay.isCheckmate()?(replay.turn()==='w'?'0-1':'1-0'):
      replay.isStalemate()||replay.isInsufficientMaterial()||finalCount>=5||Number(finalFen.split(' ')[4])>=150?'1/2-1/2':null;
    const claimed=marker??headers.Result;
    if(knownTerminal&&claimed&&claimed!=='*'&&claimed!==knownTerminal){
      row.error='Recorded result contradicts the terminal board position.';return row;
    }
    if(!marker)row.warnings.push(headers.Result?'Missing movetext result marker; Result tag retained.':'No terminal result marker; analyze recorded moves only.');
    if(!headers.Result)row.headers.Result=marker??'*';
  }catch(e:unknown){
    row.error=`Invalid PGN: ${e instanceof Error?e.message:'could not read movetext'}`;
  }
  return row;
}

export async function parsePgnBatch(input:string,opts:{isCancelled?:()=>boolean;onProgress?:(done:number,total:number)=>void}={}):Promise<ImportedPgnGame[]> {
  const chunks=splitPgnGames(input),games:ImportedPgnGame[]=[];
  const seen=new Map<string,number>();
  for(let i=0;i<chunks.length;i++){
    if(opts.isCancelled?.())throw new Error('CANCELLED');
    const row=parsePgnGame(chunks[i],i+1);
    if(!row.error){
      // Identical moves can be legitimate separate rounds; retain explicit
      // source identity, but never enqueue the same game twice.
      const identity=['Event','Site','Date','Round','White','Black','Result'].map(k=>row.headers[k]??'');
      const key=JSON.stringify([identity,row.initialFen,row.ucis]);
      const duplicate=seen.get(key);
      if(duplicate!==undefined){row.duplicateOf=duplicate;row.error=`Duplicate of game ${duplicate}.`;}
      else seen.set(key,row.index);
    }
    games.push(row);opts.onProgress?.(i+1,chunks.length);
    if(i%4===3)await new Promise<void>(r=>setTimeout(r,0));
  }
  return games;
}
