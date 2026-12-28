import { describe, expect, it } from 'vitest';
import { Chess } from 'chess.js';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { replayAndValidateMoves, STANDARD_START_FEN } from '../modules/chess/chessRules.js';

function setup() {
  const config = loadConfig();
  const store = new AscendraStore(config);
  const a = store.createUser({username:'QaWhite', email:'qa-white@example.test', password:'FixturePassword123!'});
  const b = store.createUser({username:'QaBlack', email:'qa-black@example.test', password:'FixturePassword123!'});
  const match = (ready = false) => store.createOnlineMatch({mode:'ranked_online',timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id,requireReadiness:ready});
  return {config,store,a,b,match};
}

describe('Phase 20 backend QA regressions', () => {
  it('rejects additional moves after fivefold repetition or seventy-five move rule', () => {
    const cycle = ['g1f3','g8f6','f3g1','f6g8'];
    const moves = [...cycle,...cycle,...cycle,...cycle];
    expect(replayAndValidateMoves(STANDARD_START_FEN,moves)).toMatchObject({valid:true,isFivefoldRepetition:true});
    expect(replayAndValidateMoves(STANDARD_START_FEN,[...moves,'e2e4']).valid).toBe(false);
    const fen = '4k3/8/8/8/8/8/8/R3K3 w - - 149 75';
    expect(replayAndValidateMoves(fen,['a1a2'])).toMatchObject({valid:true,isSeventyFiveMoveRule:true});
    expect(replayAndValidateMoves(fen,['a1a2','e8e7']).valid).toBe(false);
  });
  it('blocks terminal starting boards and settles opening bot mate', () => {
    const {config,store,a}=setup(); const bot=config.registry.bots[0];
    expect(()=>store.startBotMatch(a.id,bot.id,'practice','white','4k3/8/8/8/8/8/8/4K3 w - - 0 1')).toThrow('already terminal');
    const fen='7k/5Q2/6K1/8/8/8/8/8 w - - 0 42';
    const m=store.startBotMatch(a.id,bot.id,'practice','black',fen,{skipOpeningMove:true}).match;
    const mate=new Chess(fen).moves({verbose:true}).find(m=>m.san.endsWith('#'))!;
    store.applyOpeningBotMove(m.id,{uci:mate.from+mate.to,san:mate.san});
    expect(m).toMatchObject({status:'completed',outcome:'white_win',terminationReason:'checkmate',isRewardEligible:false});
  });
  it('hides private presence in friend requests and participant metadata, and private games in AI profile',()=>{
    const {store,a,b,match}=setup();
    store.onlinePresence.add(a.id);
    store.profiles.get(a.id)!.privacySettings!.showOnlineStatus=false;
    store.profiles.get(a.id)!.privacySettings!.showRecentGames=false;
    store.friendRequests.set('request',{id:'request',senderId:a.id,receiverId:b.id,status:'pending',createdAt:new Date().toISOString()});
    expect(store.listFriendRequests(b.id).incoming[0].online).toBe(false);
    expect(store.getMatchParticipantsMeta(match()).white.online).toBe(false);
    const ai=[...store.aiIdentities.values()][0];
    const m=[...store.matches.values()][0];
    m.aiIdentityId=ai.id; m.status='completed';
    expect(store.getAiOpponentProfile(ai.id).recentMatches).toHaveLength(0);
  });
  it('rebuilds truncated PGN and keeps leaderboard stats consistent',()=>{
    const {store,a,b,match}=setup();const m=match();
    store.applyOnlineMove(m.id,a.id,'e2e4');
    store.applyOnlineMove(m.id,b.id,'e7e5');
    store.resignOnlineMatch(m.id,b.id);
    m.pgn='[Result "*"]\n\n*';
    expect(store.getDisplayPgn(m)).toMatch(/e4 e5 1-0$/);
    for (const item of store.queryLeaderboard({timeCategory:'rapid'}).entries) {
      const {wins,losses,draws}=store.getCompetitiveStats(item.id,'rapid');
      expect(item).toMatchObject({wins,losses,draws});
    }
  });
  it('rejects readiness beyond deadline and honors earlier flag after both disconnect',()=>{
    const {store,a,b,match}=setup();
    const waiting=match(true);waiting.readinessDeadlineMs=Date.now()-1;
    expect(()=>store.markMatchPlayerReady(waiting.id,a.id)).toThrow('deadline has expired');
    store.abortOnlineMatch(waiting.id,'readiness_timeout',null);
    const m=match();store.applyOnlineMove(m.id,a.id,'e2e4');store.applyOnlineMove(m.id,b.id,'e7e5');
    m.lastMoveAtMs=0;m.whiteTimeMs=1000;m.disconnectedWhiteAtMs=1100;m.disconnectedBlackAtMs=1200;
    expect(store.settleOnlineDeadline(m,1300)?.match).toMatchObject({status:'completed',outcome:'black_win',terminationReason:'timeout'});
  });
  it('allows independent Aetherion currency and veteran titles only once',()=>{
    const {store,a,config}=setup();const bot=config.registry.bots.at(-1)!;
    const prog=store.onlineProgression.get(a.id)!;prog.verifiedRankedGames=10000;prog.verifiedRankedWins=4000;
    store.profiles.get(a.id)!.apBalance=bot.pointsPrice*2;
    store.unlockArmyByVeteran(a.id,bot.armyId);
    store.unlockArmyByCurrency(a.id,bot.armyId,'qa20-currency');
    expect(store.aetherionCompletedPaths.get(a.id)).toEqual(new Set(['veteran','currency']));
    expect(()=>store.unlockArmyByCurrency(a.id,bot.armyId,'qa20-currency-2')).toThrow('already owned');
    expect(()=>store.unlockArmyByVeteran(a.id,bot.armyId)).toThrow('already owned');
    expect(store.profiles.get(a.id)!.apBalance).toBe(bot.pointsPrice);
    expect(store.unlockArmyByCurrency(a.id,bot.armyId,'qa20-currency')).toMatchObject({duplicate:true,balanceAfter:bot.pointsPrice});
    store.botProgress.get(a.id)!.get(bot.id)!.unlocked=true;
    const script: Array<[string,{uci:string;san:string}|null]> = [
      ['e2e4',{uci:'e7e5',san:'e5'}],
      ['f1c4',{uci:'b8c6',san:'Nc6'}],
      ['d1h5',{uci:'g8f6',san:'Nf6'}],
      ['h5f7',null],
    ];
    for (let i=0;i<bot.requiredConquestWins;i++) {
      const m=store.startBotMatch(a.id,bot.id,'campaign').match;
      for(const [uci,reply] of script) {
        const prep=store.prepareBotCampaignMove(a.id,bot.id,m.id,uci,{expectedPly:m.moves.length});
        if(prep.duplicate) throw Error('Unexpected duplicate');
        store.commitBotCampaignMove(a.id,prep,reply);
      }
    }
    expect(store.getUserSummary(a.id).titles.some(t=>t.code==='aetherion_all_three')).toBe(true);
    expect(store.listArmiesForUser(a.id).find(row=>row.armyId===bot.armyId)).toMatchObject({
      completedPaths:['veteran','currency','conquest'],unlockEvaluation:{canUnlockAnyPath:false}
    });
  });
});
