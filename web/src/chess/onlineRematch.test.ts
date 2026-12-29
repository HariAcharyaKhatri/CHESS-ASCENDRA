import { describe, expect, it } from 'vitest';
import { rematchMode, validateRematchResponse } from './onlineRematch';

const prior = {id:'old', status:'completed', outcome:'white_win', mode:'ranked_online', moves:[{},{}],
  whiteUserId:'me', blackUserId:'friend', initialSeconds:180, incrementSeconds:2};
const challenge = { id:'ch', rematchOfMatchId:'old', challengerId:'me', opponentId:'friend', mode:'ranked',
  status:'pending', initialSeconds:180, incrementSeconds:2, serverTimestampMs:1000, expiresAt:new Date(31_000).toISOString() };

describe('online rematch', () => {
  it('shows only eligible results and preserves match mode', () => {
    expect(rematchMode(prior,'me')).toBe('ranked');
    expect(rematchMode({...prior,mode:'friend_online'},'me')).toBe('casual');
    for(const patch of [{status:'aborted'}, {status:'settling'}, {fairPlayStatus:'pending_verification'}, {fairPlayStatus:'invalidated'}, {moves:[{}]}, {outcome:'aborted'}])
      expect(rematchMode({...prior,...patch},'me')).toBeNull();
    expect(rematchMode(prior,'other')).toBeNull();
  });
  it('requires a verified pending challenge for human rematch', () => {
    expect(validateRematchResponse({kind:'requested',challenge},prior,'me','ranked')).toEqual({kind:'requested',waitMs:30_000});
    expect(()=>validateRematchResponse({kind:'requested',challenge:{...challenge,opponentId:'other'}},prior,'me','ranked')).toThrow();
    expect(()=>validateRematchResponse({kind:'matched',matchId:'new',match:{...prior,id:'new'}},prior,'me','ranked')).toThrow();
  });
  it('accepts only same AI, clock and swapped color on direct match', () => {
    const previous={...prior,blackUserId:null,aiIdentityId:'ai'};
    const match={...previous,id:'new',whiteUserId:null,blackUserId:'me',status:'waiting_for_players'};
    expect(validateRematchResponse({kind:'matched',matchId:'new',match},previous,'me','ranked')).toEqual({kind:'matched',match});
    for (const patch of [{aiIdentityId:'other'},{initialSeconds:600},{blackUserId:'stranger'},{status:'completed'},{mode:'casual_online'}])
      expect(()=>validateRematchResponse({kind:'matched',matchId:'new',match:{...match,...patch}},previous,'me','ranked')).toThrow();
  });
});
