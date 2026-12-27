import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { hydrateStoreFromPayload, serializeStorePayload } from '../database/postgresPersistence.js';
import type { MatchRecord } from '../store/types.js';

const foolMate=['f2f3','e7e5','g2g4','d8h4'];
const scholarMate=['e2e4','e7e5','d1h5','b8c6','f1c4','g8f6','h5f7'];

function setup() {
  const cfg=structuredClone(loadConfig());
  const s=new AscendraStore(cfg);
  const user=s.createUser({username:'RewardHuman'});
  const other=s.createUser({username:'RewardFriend'});
  const ai=[...s.aiIdentities.values()][0];
  const newAi=(color:'white'|'black',mode:'ranked_online'|'casual_online'='ranked_online') =>
    s.createOnlineAiMatch({color,mode,humanUserId:user.id,aiIdentityId:ai.id,timeCategory:'blitz',timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0});
  const newHuman=(mode:'ranked_online'|'casual_online'|'friend_online'='casual_online') =>
    s.createOnlineMatch({mode,timeCategory:'blitz',timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,whiteUserId:user.id,blackUserId:other.id});
  const play=(m:MatchRecord,sequence:string[]) => sequence.forEach((uci,i)=>{
    const human=i%2===0 ? m.whiteUserId : m.blackUserId;
    if(human)s.applyOnlineMove(m.id,human,uci);
    else s.applyOnlineAiMove(m.id,i,uci);
  });
  return {s,cfg,user,other,ai,newAi,newHuman,play};
}

describe('Phase 18 legitimate online participation XP',()=>{
  it('ranked AI awards only real human XP for wins and losses on either color, with no AP or human-only unlock progress',()=>{
    const {s,user,newAi,play}=setup();
    const win=newAi('black');
    play(win,foolMate);
    expect(win.outcome).toBe('black_win');
    expect(win.xpAwardedBlack).toBeGreaterThan(0);
    expect(win.xpAwardedWhite).toBe(0);
    expect(win.apAwardedWhite+win.apAwardedBlack).toBe(0);
    expect(win.ratingScope).toBe('human_competitive');
    const loss=newAi('white');
    play(loss,foolMate);
    expect(loss.outcome).toBe('black_win');
    expect(loss.xpAwardedWhite).toBeGreaterThan(0);
    expect(loss.xpAwardedBlack).toBe(0);
    const total=win.xpAwardedBlack+loss.xpAwardedWhite;
    expect(s.profiles.get(user.id)!.totalXp).toBe(total);
    expect(s.onlineProgression.get(user.id)!.verifiedRankedGames).toBe(0);
    expect(s.onlineProgression.get(user.id)!.verifiedRankedWins).toBe(0);
    expect(s.profiles.get(user.id)!.apBalance).toBe(0);
    s.finalizeOnlineMatch(win,'black_win','checkmate');
    expect(s.profiles.get(user.id)!.totalXp).toBe(total);
    const restored=new AscendraStore(structuredClone(s.config));
    hydrateStoreFromPayload(restored, JSON.parse(JSON.stringify(serializeStorePayload(s))));
    expect(restored.profiles.get(user.id)!.totalXp).toBe(total);
    expect(restored.xpTransactions.filter(tx=>tx.userId===user.id&&tx.amount>0)).toHaveLength(2);
  });
  it('legitimate casual friend and online AI games earn reduced XP, never Elo or AP',()=>{
    const {s,user,other,newAi,newHuman,play}=setup();
    const casual=newHuman('friend_online');
    play(casual,scholarMate);
    expect(casual.ratingScope).toBe('unrated');
    expect(casual.xpAwardedWhite).toBe(50);
    expect(casual.xpAwardedBlack).toBeGreaterThan(0);
    expect(casual.ratingDeltaWhite).toBeNull();
    expect(casual.apAwardedWhite+casual.apAwardedBlack).toBe(0);
    const ai=newAi('white','casual_online');
    play(ai,scholarMate);
    expect(ai.xpAwardedWhite).toBeGreaterThan(0);
    expect(ai.xpAwardedBlack).toBe(0);
    expect(ai.ratingScope).toBe('unrated');
    expect(ai.ratingDeltaWhite).toBeNull();
    expect(s.profiles.get(user.id)!.apBalance).toBe(0);
    expect(s.profiles.get(other.id)!.apBalance).toBe(0);
  });
  it('awards XP for a legally claimed online AI draw and no AP',()=>{
    const {s,user,newAi,play}=setup();
    const m=newAi('white');
    play(m,['g1f3','g8f6','f3g1','f6g8','g1f3','g8f6','f3g1','f6g8']);
    s.claimOnlineDraw(m.id,user.id);
    expect(m.outcome).toBe('draw');
    expect(m.xpAwardedWhite).toBeGreaterThan(0);
    expect(m.xpAwardedBlack+m.apAwardedWhite+m.apAwardedBlack).toBe(0);
    expect(s.profiles.get(user.id)!.totalXp).toBe(m.xpAwardedWhite);
  });
  it('no XP for aborted games, immediate resignation loops or unverified practice',()=>{
    const {s,user,newAi,newHuman,play}=setup();
    const aborted=newAi('white'); s.abortOnlineMatch(aborted.id,'aborted_timeout',user.id);
    expect(aborted.xpAwardedWhite).toBe(0);
    const quick=newAi('white'); play(quick,['e2e4','e7e5']); s.resignOnlineMatch(quick.id,user.id);
    expect(quick.xpAwardedWhite).toBe(0);
    const casual=newHuman('casual_online'); play(casual,['e2e4','e7e5']); s.resignOnlineMatch(casual.id,user.id);
    expect(casual.xpAwardedWhite+casual.xpAwardedBlack).toBe(0);
    expect(s.profiles.get(user.id)!.totalXp).toBe(0);
    expect(s.xpTransactions.filter(tx=>tx.userId===user.id)).toHaveLength(0);
  });
  it('same-opponent XP cap spans online AI casual and ranked without changing rated eligibility',()=>{
    const {s,cfg,newAi,play}=setup();
    cfg.economy.antiFarming.sameOpponentRankedGamesThreshold=2;
    const casual=newAi('black','casual_online'); play(casual,foolMate);
    const ranked=newAi('black'); play(ranked,foolMate);
    expect(casual.xpAwardedBlack).toBeGreaterThan(0);
    expect(ranked.xpAwardedBlack).toBeGreaterThan(0);
    const third=newAi('black'); play(third,foolMate);
    expect(third.ratingScope).toBe('human_competitive');
    expect(third.xpAwardedBlack).toBe(0);
    const fourth=newAi('black','casual_online'); play(fourth,foolMate);
    expect(fourth.xpAwardedBlack).toBe(0);
    expect(s.xpTransactions.filter(tx=>tx.amount>0)).toHaveLength(2);
  });
});
