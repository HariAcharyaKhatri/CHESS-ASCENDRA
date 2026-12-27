import React from 'react';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { afterEach,beforeEach,describe,expect,it,vi } from 'vitest';
const mocks=vi.hoisted(()=>({apiRequest:vi.fn()}));
vi.mock('../services/authContext',()=>({useAuth:()=>({user:{id:'guest'}})}));
vi.mock('../services/api',()=>({apiRequest:mocks.apiRequest}));
vi.mock('../services/realtimeContext',()=>({useRealtime:()=>({})}));
import { PrivateRoomsPage } from '../pages/SocialAndRoomsPages';
describe('Explicit ranked private-room consent',()=>{
 beforeEach(()=>vi.clearAllMocks());afterEach(cleanup);
 it('inspects mode before joining and includes explicit ranked opt-in',async()=>{
  mocks.apiRequest.mockResolvedValueOnce({room:{roomCode:'ABC123',timeControlLabel:'3+2',mode:'ranked',status:'open'}})
   .mockResolvedValueOnce({matchId:'ranked-match'});
  render(<MemoryRouter><PrivateRoomsPage/></MemoryRouter>);
  fireEvent.change(screen.getByPlaceholderText('e.g. A1B2C3'),{target:{value:'abc123'}});
  fireEvent.click(screen.getByRole('button',{name:'Inspect Room'}));
  await waitFor(()=>expect(screen.getByRole('button',{name:'Join Ranked Match'})).toBeTruthy());
  expect(mocks.apiRequest).toHaveBeenCalledTimes(1);
  expect(mocks.apiRequest).toHaveBeenCalledWith('/api/v1/rooms/ABC123');
  fireEvent.click(screen.getByRole('button',{name:'Join Ranked Match'}));
  await waitFor(()=>expect(mocks.apiRequest).toHaveBeenCalledWith('/api/v1/rooms/ABC123/join',{method:'POST',body:{mode:'ranked'}}));
 });
});
