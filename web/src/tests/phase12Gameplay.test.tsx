import React from 'react';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { Chess } from 'chess.js';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { classifyTimeControl } from '../chess/timeCategory';
import { MAX_PREMOVES, enqueuePremove, projectPremoves, resolvePremove, type Premove } from '../chess/premove';
import { resolveVoiceMove } from '../chess/voiceMoves';
import { ChessBoard } from '../components/ChessBoard';

afterEach(cleanup);
const key=(m:{from:string;to:string;promotion?:string})=>m.from+m.to+(m.promotion??'');
describe('Phase 12 time category, premove and voice legal commands',()=>{
  it('uses the full duration including 40 increments at boundaries',()=>{
    expect(classifyTimeControl(60,2)).toBe('bullet');
    expect(classifyTimeControl(120,2)).toBe('blitz');
    expect(classifyTimeControl(300,7)).toBe('blitz');
    expect(classifyTimeControl(300,8)).toBe('rapid');
    expect(classifyTimeControl(1800,0)).toBe('rapid');
    expect(classifyTimeControl(1800,45)).toBe('classical');
    expect(classifyTimeControl(3600,0)).toBe('classical');
  });
  it('projects dependent premoves but still resolves only the legal current move',()=>{
    const g=new Chess();g.move('e4');
    let queue:Premove[]=enqueuePremove(g.fen(),[],{from:'g1',to:'f3'},'w',5);
    queue=enqueuePremove(g.fen(),queue,{from:'f3',to:'g1'},'w',5);
    expect(queue).toHaveLength(2);
    expect(projectPremoves(g.fen(),queue).get('g1')?.type).toBe('n');
    expect(resolvePremove(g.fen(),queue[0],'w')).toBeNull();
    g.move('e5');
    expect(key(resolvePremove(g.fen(),queue[0],'w')!)).toBe('g1f3');
    expect(resolvePremove(g.fen(),queue[1],'w')).toBeNull();
    expect(enqueuePremove(g.fen(),queue,{from:'a2',to:'a3'},'w',1)).toHaveLength(1);
    expect(enqueuePremove(g.fen(),[...queue,{from:'a2',to:'a3'},{from:'b2',to:'b3'},{from:'c2',to:'c3'}],{from:'d2',to:'d3'},'w',5)).toHaveLength(6);
  });
  it('bounds repeated queued cycles only at the internal guard, not at five',()=>{
    const g=new Chess();
    let queue:Premove[]=[];
    for(let i=0;i<MAX_PREMOVES;i++) {
      queue=enqueuePremove(g.fen(),queue,i%2===0?{from:'g1',to:'f3'}:{from:'f3',to:'g1'},'w',5);
      expect(queue).toHaveLength(i+1);
    }
    expect(enqueuePremove(g.fen(),queue,{from:'g1',to:'f3'},'w',5)).toHaveLength(MAX_PREMOVES);
  });
  it('requires explicit promotion and confirms castling/capture legal after the opponent move',()=>{
    const promo='4k3/P7/8/8/8/8/8/4K3 w - - 0 1';
    expect(resolvePremove(promo,{from:'a7',to:'a8'},'w')).toBeNull();
    expect(key(resolvePremove(promo,{from:'a7',to:'a8',promotion:'n'},'w')!)).toBe('a7a8n');
    const castles='r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1';
    expect(key(resolvePremove(castles,{from:'e1',to:'g1'},'w')!)).toBe('e1g1');
    const capture='4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 1';
    expect(key(resolvePremove(capture,{from:'e4',to:'d5'},'w')!)).toBe('e4d5');
    expect(resolvePremove(capture,{from:'e4',to:'f5'},'w')).toBeNull();
  });
  it('recognizes exact SAN and spoken legal moves, preserves ambiguity, supports captures, promotion and castle',()=>{
    const g=new Chess();
    expect(resolveVoiceMove(g.fen(),'Knight f3').map(key)).toEqual(['g1f3']);
    expect(resolveVoiceMove(g.fen(),'Nf3').map(key)).toEqual(['g1f3']);
    expect(resolveVoiceMove(g.fen(),'knight golf one')).toHaveLength(0);
    expect(resolveVoiceMove('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1','short castle').map(key)).toEqual(['e1g1']);
    expect(resolveVoiceMove('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1','long castle').map(key)).toEqual(['e1c1']);
    const ambiguity='4k3/8/8/8/8/8/8/1N2KN2 w - - 0 1';
    expect(resolveVoiceMove(ambiguity,'knight d2').map(key).sort()).toEqual(['b1d2','f1d2']);
    expect(resolveVoiceMove(ambiguity,'f1 d2').map(key)).toEqual(['f1d2']);
    expect(resolveVoiceMove('4k3/P7/8/8/8/8/8/4K3 w - - 0 1','pawn alpha eight promote to rook').map(key)).toEqual(['a7a8r']);
    expect(resolveVoiceMove('4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 1','pawn takes delta five').map(key)).toEqual(['e4d5']);
  });
  it('taps queue a premove, cancels on Escape/right click, previews dependent intents without numbered badges',()=>{
    const game=new Chess();game.move('e4');
    const onPremove=vi.fn(),cancel=vi.fn();
    const view=render(<ChessBoard fen={game.fen()} interactive={false} allowPremove onPremove={onPremove} onCancelPremove={cancel}/>);
    const sq=(s:string)=>view.container.querySelector(`[data-square="${s}"]`)!;
    fireEvent.click(sq('g1'));fireEvent.click(sq('f3'));
    expect(onPremove).toHaveBeenCalledWith('g1','f3',undefined);
    view.rerender(<ChessBoard fen={game.fen()} interactive={false} allowPremove premoves={[{from:'g1',to:'f3'},{from:'f3',to:'g1'}]} projectQueuedMoves onCancelPremove={cancel}/>);
    expect(view.container.querySelectorAll('.premove-number')).toHaveLength(0);
    expect(sq('f3').classList.contains('premove-destination')).toBe(true);
    expect(sq('g1').classList.contains('premove-destination')).toBe(true);
    fireEvent.keyDown(window,{key:'Escape'});
    fireEvent.contextMenu(screen.getByRole('grid',{name:'Chessboard'}));
    expect(cancel).toHaveBeenCalledTimes(2);
  });
});
