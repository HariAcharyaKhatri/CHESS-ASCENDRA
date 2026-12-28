import React from 'react';
import {cleanup,fireEvent,render,screen} from '@testing-library/react';
import {afterEach,describe,expect,it,vi} from 'vitest';
import {Chess} from 'chess.js';
import {ChessBoard} from '../components/ChessBoard';
afterEach(cleanup);
describe('QA phase 20 board access',()=>{
 it('allows keyboard movement even in drag mode',()=>{
  const onMove=vi.fn();
  render(<ChessBoard fen={new Chess().fen()} interactionMode="drag" onMove={onMove}/>);
  const from=screen.getByRole('gridcell',{name:'e2 White p'});
  from.focus();
  fireEvent.keyDown(from,{key:'Enter'});
  fireEvent.keyDown(from,{key:'ArrowUp'});
  fireEvent.keyDown(document.activeElement!,{key:'ArrowUp'});
  expect(document.activeElement?.getAttribute('data-square')).toBe('e4');
  fireEvent.keyDown(document.activeElement!,{key:' '});
  expect(onMove).toHaveBeenCalledWith('e2','e4');
 });
 it('selects a projected piece for the next premove instead of cancelling the old queue',()=>{
  const game=new Chess();game.move('e4');
  const onCancelPremove=vi.fn(),onPremove=vi.fn();
  render(<ChessBoard fen={game.fen()} interactive={false} allowPremove projectQueuedMoves premoves={[{from:'g1',to:'f3'}]} onCancelPremove={onCancelPremove} onPremove={onPremove}/>);
  const from=screen.getByRole('gridcell',{name:'f3 White n'});
  const evt=new MouseEvent('click',{bubbles:true});
  Object.defineProperty(evt,'pointerType',{value:'touch'});
  fireEvent(from,evt);
  expect(onCancelPremove).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole('gridcell',{name:'g5 empty'}));
  expect(onPremove).toHaveBeenCalledWith('f3','g5',undefined);
 });
});
