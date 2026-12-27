import React from 'react';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { Chess } from 'chess.js';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { CampaignPlayPanel } from '../components/CampaignPlayPanel';
import { formatGamePgn } from '../chess/gamePgn';
import type { CampaignMoveResponse } from '../services/campaignClient';

afterEach(cleanup);
const game = new Chess();
const initialFen = game.fen();
const moves = ['f3','e5','g4','Qh4#'].map((san,i) => {
  const move = game.move(san);
  return { ply:i+1, uci:move.from+move.to, san:move.san, fenAfter:game.fen() };
});
const match: CampaignMoveResponse['match'] = {
  id:'test',botId:'mochi',mode:'campaign',playerColor:'black',initialFen,currentFen:game.fen(),
  pgn:game.pgn(),status:'completed',outcome:'black_win',terminationReason:'checkmate',isRewardEligible:true,moves,
};

describe('Campaign post-game presentation and PGN', () => {
  it('replaces unknown export metadata and result without changing legal moves',()=>{
    const out = formatGamePgn(match.pgn,{white:'Mochi',black:'Hari',outcome:'black_win',event:'Kingdom Campaign',startedAt:'2026-12-27T11:05:00Z',timeControl:'-' });
    expect(out).toContain('[Result "0-1"]');
    expect(out.trim().endsWith('0-1')).toBe(true);
    expect(out).toContain('[White "Mochi"]');
    expect(out).toContain('[Black "Hari"]');
    expect(out).toContain('[Event "Kingdom Campaign"]');
    expect(out).toContain('[Date "2026.12.27"]');
    expect(out).toContain('[TimeControl "-"]');
    const replay = new Chess(); replay.loadPgn(out);
    expect(replay.fen()).toBe(match.currentFen);
  });
  it('preserves setup and authoritative abort independently of board position',()=>{
    const custom = new Chess('4k3/8/8/8/8/8/4P3/4K3 b - - 0 42');
    custom.move('Kd7');
    const out = formatGamePgn(custom.pgn(),{white:'Player',black:'Bot',outcome:'aborted',scoreLabel:'0 - 1'});
    expect(out).toContain('[Result "*"]');
    expect(out).toContain('[SetUp "1"]');
    expect(out).toContain('42. ... Kd7');
    const replay = new Chess(); replay.loadPgn(out);
    expect(replay.fen()).toBe(custom.fen());
  });
  it('renders uploaded avatar and replayable SAN, without raw PGN or disabled game actions',async()=>{
    const {container}=render(<MemoryRouter><CampaignPlayPanel match={match} botName="Mochi" botElo={100}
      playerName="Hari" playerId="human" playerAvatarVersion={7} onClose={vi.fn()}
      onMatchUpdated={vi.fn()} onFinalized={vi.fn()}/></MemoryRouter>);
    const avatar=screen.getByAltText('Hari') as HTMLImageElement;
    expect(avatar.getAttribute('src')).toContain('/profiles/human/avatar?size=thumb&v=7');
    expect(screen.queryByRole('button',{name:'Resign'})).toBeNull();
    expect(screen.queryByRole('button',{name:'Offer Draw'})).toBeNull();
    expect(screen.getByText('You won by checkmate')).toBeTruthy();
    expect(screen.queryByText(/\[Event/)).toBeNull();
    expect(screen.getByRole('button',{name:'Qh4#'})).toBeTruthy();
    const pieceAt=(sq:string)=>container.querySelector(`[data-square="${sq}"] img`);
    expect(pieceAt('h4')).toBeTruthy();
    fireEvent.click(screen.getByRole('button',{name:'Starting position'}));
    expect(pieceAt('h4')).toBeFalsy();
    fireEvent.click(screen.getByRole('button',{name:'Qh4#'}));
    await waitFor(()=>expect(pieceAt('h4')).toBeTruthy());
    fireEvent.click(screen.getByRole('button',{name:'View Result'}));
    expect(screen.getAllByAltText('Hari')).toHaveLength(2);
  });
});
