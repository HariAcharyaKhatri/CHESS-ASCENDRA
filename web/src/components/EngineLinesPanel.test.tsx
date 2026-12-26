import React from 'react';
import { render, screen, fireEvent } from '@testing-library/react';
import { expect, it, vi } from 'vitest';
import { EngineLinesPanel } from './EngineLinesPanel';
import { Chess } from 'chess.js';
it('renders ranked SAN continuations and opens selected ply',()=>{
 const onExplore=vi.fn();
 render(<EngineLinesPanel fen={new Chess().fen()} lines={[{multipv:2,depth:9,score:{type:'cp',value:20},pv:['d2d4']},{multipv:1,depth:10,score:{type:'cp',value:30},pv:['e2e4','e7e5']}]} onExplore={onExplore}/>);
 fireEvent.click(screen.getByRole('button',{name:'Explore line 1: e5'}));
 expect(onExplore.mock.calls[0][0]).toMatchObject({rank:1,index:1,plies:[{san:'e4'},{san:'e5'}]});
});
