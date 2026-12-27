import {describe,expect,it} from 'vitest';
import {parsePgnBatch,parsePgnGame,splitPgnGames} from '../chess/pgnBatch';
const game=(n:number,moves='1. e4 e5 2. Nf3 Nc6 1/2-1/2')=>`[Event "Fixture"]\n[Round "${n}"]\n[White "White ${n}"]\n[Black "Black ${n}"]\n[Result "1/2-1/2"]\n\n${moves}`;
describe('PGN batch parsing',()=>{
  it('reads all thirteen distinct rounds in Markdown fences and keeps identity, source and movetext',async()=>{
    const input='\uFEFF```pgn\n'+Array.from({length:13},(_,i)=>game(i+1)).join('\n\n')+'\n```';
    const rows=await parsePgnBatch(input);
    expect(rows).toHaveLength(13);
    expect(rows.every(g=>g.ucis.join(' ')==='e2e4 e7e5 g1f3 b8c6'&&!g.error)).toBe(true);
    expect(rows.map(g=>g.headers.Round)).toEqual(Array.from({length:13},(_,i)=>String(i+1)));
  });
  it('does not fuse adjacent header-only records; allows omitted movetext result with clear warning',async()=>{
    const rows=await parsePgnBatch([game(1,''),game(2,''),game(3,'1. e4 e5'),game(4)].join('\n\n'));
    expect(rows).toHaveLength(4);
    expect(rows[0].error).toContain('No recorded moves');
    expect(rows[1].error).toContain('No recorded moves');
    expect(rows[2].error).toBeUndefined();
    expect(rows[2].warnings[0]).toContain('Missing movetext result marker');
    expect(rows[2].headers.Result).toBe('1/2-1/2');
  });
  it('splits non-Event tag boundaries, headerless games and ignores results in annotations',async()=>{
    const rows=await parsePgnBatch('[Round "A"]\n[White "A"]\n\n[Round "B"]\n[White "B"]\n\n1.e4 { [Event "not a game"] 1-0 } { [%clk 0:01:00] } (1.d4 1-0) e5 $1 1/2-1/2\n1.d4 d5 *');
    expect(rows).toHaveLength(3);
    expect(rows[0].error).toBeTruthy();
    expect(rows[1].ucis).toEqual(['e2e4','e7e5']);
    expect(rows[2].ucis).toEqual(['d2d4','d7d5']);
  });
  it('accepts custom starting FEN and black-to-move, preserves recorded legal SAN; rejects bad games independently',async()=>{
    const row=parsePgnGame('[SetUp "1"]\n[FEN "4k3/8/8/8/8/8/4P3/4K3 b - - 0 42"]\n\n42... Kf7 43.Kf2 *',1);
    expect(row.error).toBeUndefined();
    expect(row.initialFen).toContain(' b - - 0 42');
    expect(row.ucis).toEqual(['e8f7','e1f2']);
    const rows=await parsePgnBatch([game(1,'1. e4 Kf2 1/2-1/2'),game(2)].join('\n\n'));
    expect(rows[0].error).toContain('Illegal move Kf2 at ply 2');
    expect(rows[1].error).toBeUndefined();
    expect(parsePgnGame(game(1,'1. e4 0-1'),1).error).toContain('disagree');
    expect(parsePgnGame(game(1,'1. f3 e5 2. g4 Qh4# 1/2-1/2'),1).error).toContain('terminal board');
  });
  it('deduplicates same source game but not distinct rounds sharing identical moves',async()=>{
    const rows=await parsePgnBatch([game(1),game(1),game(2)].join('\n\n'));
    expect(rows[1].duplicateOf).toBe(1);
    expect(rows[2].error).toBeUndefined();
  });
  it('refuses continuation after fivefold repetition; never silently truncates and queues invalid game',()=>{
    const repeat=Array.from({length:5},(_,i)=>`${i*2+1}. Nf3 Nf6 ${i*2+2}. Ng1 Ng8`).join(' ');
    expect(parsePgnGame(game(1,repeat+' 1/2-1/2'),1).error).toContain('fivefold repetition');
  });
  it('does not impose old 512K cap, supports cancelling between parsing batches',async()=>{
    const input=Array.from({length:13},(_,i)=>game(i+1)+' {'+'x'.repeat(45000)+'}').join('\n\n');
    expect(input.length).toBeGreaterThan(512*1024);
    const rows=await parsePgnBatch(input);
    expect(rows).toHaveLength(13);
    let cancelled=false;
    await expect(parsePgnBatch(input,{isCancelled:()=>cancelled,onProgress:done=>{if(done===4)cancelled=true;}})).rejects.toThrow('CANCELLED');
  });
});
