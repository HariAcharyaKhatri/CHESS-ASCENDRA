import { describe,expect,it } from 'vitest';
import request from 'supertest';
import { Chess } from 'chess.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { signAccessToken } from '../auth/authService.js';
import { analyzeSharedReview, SHARED_ACCURACY } from '../modules/reviews/sharedReview.js';
import { aggregateAccuracyV4, moveAccuracyV4, accuracyEvidenceValid, type AccuracyScore } from '../modules/reviews/accuracyV4.js';
import { computeCanonicalPgnHash } from '../modules/reviews/reviewService.js';
import type { MatchRecord } from '../store/types.js';

describe('Ascendra accuracy v4',()=>{
  it('matches documented numerical fixtures, including mate and bad moves',()=>{
    const a=(type:AccuracyScore['type'],value:number):AccuracyScore=>({type,value});
    const evalAccuracy=(best:AccuracyScore,played:AccuracyScore)=>moveAccuracyV4({best,played,depth:12});
    expect(evalAccuracy(a('cp',100),a('cp',0))).toBe(66.2);
    expect(evalAccuracy(a('mate',1),a('cp',0))).toBe(8.5);
    expect(evalAccuracy(a('cp',0),a('mate',-1))).toBe(8.5);
    expect(evalAccuracy(a('cp',-500),a('cp',-1000))).toBe(60.1);
    expect(evalAccuracy(a('cp',25),a('cp',25))).toBe(100);
    expect(aggregateAccuracyV4([100,50,0])).toBe(26.5);
    expect(aggregateAccuracyV4([100,100,1])).toBe(35);
    expect(aggregateAccuracyV4([])).toBeNull();
  });
  it('true checkmate and legal threefold claim never fabricate an evaluation',async()=>{
    function fixture(ucis:string[],terminationReason:string,outcome:'draw'|'white_win'|'black_win'){
      const game=new Chess(),initialFen=game.fen();
      const moves=ucis.map((uci,i)=>{
        const m=game.move({from:uci.slice(0,2),to:uci.slice(2,4),promotion:uci[4]});
        return {uci,san:m.san,ply:i+1,fenAfter:game.fen()};
      });
      return {id:'test',status:'completed',initialFen,moves,terminationReason,outcome} as MatchRecord;
    }
    const mate=await analyzeSharedReview(fixture(['f2f3','e7e5','g2g4','d8h4'],'checkmate','black_win'),'normal');
    expect(mate.accuracyFormulaVersion).toBe(SHARED_ACCURACY);
    expect(mate.positions[3].accuracyInput?.played).toEqual({type:'mate',value:1});
    expect(mate.positions[3].wdl).toEqual({white:0,draw:0,black:100});
    expect(mate.positions[2].accuracy).toBeLessThan(25);
    expect(accuracyEvidenceValid(mate.positions,mate.whiteAccuracy,mate.blackAccuracy)).toBe(true);
    const repeat=await analyzeSharedReview(fixture(Array.from({length:2},()=>['g1f3','g8f6','f3g1','f6g8']).flat(),'threefold_repetition','draw'),'normal');
    expect(repeat.positions.at(-1)?.accuracyInput?.played).toEqual({type:'cp',value:0});
    expect(repeat.positions.at(-1)?.wdl).toEqual({white:0,draw:100,black:0});
    expect(accuracyEvidenceValid(repeat.positions,repeat.whiteAccuracy,repeat.blackAccuracy)).toBe(true);
  },20000);
  it('rejects mismatched v4 evidence and recalculates old cache only for new clients',async()=>{
    const config=loadConfig(),store=new AscendraStore(config), app=createApp(store,config);
    const a=store.createUser({username:'AccuracyFixtureA',email:'acc-a@example.test',password:'StrongPassword123!'});
    const b=store.createUser({username:'AccuracyFixtureB',email:'acc-b@example.test',password:'StrongPassword123!'});
    const token='Bearer '+signAccessToken({sub:a.id,username:a.username,role:'player',isGuest:false},config.jwtSecret);
    const match=store.createOnlineMatch({mode:'casual_online',timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    store.applyOnlineMove(match.id,a.id,'e2e4');store.applyOnlineMove(match.id,b.id,'e7e5');store.resignOnlineMatch(match.id,b.id);
    const path='/api/v1/matches/'+match.id+'/review';
    const input={best:{type:'cp',value:100},played:{type:'cp',value:0},depth:12} as const;
    const rows=match.moves.map((m,i)=>({ply:i+1,moveNumber:1,side:i===0?'w':'b',playedUci:m.uci,playedSan:m.san,
      depth:12,classification:'good',accuracy:66.2,accuracyInput:input,evalBeforeCp:i===0?100:-100,evalAfterCp:0}));
    const base={pgnHash:computeCanonicalPgnHash(match.initialFen,match.moves.map(m=>m.uci)),analysisLevel:'normal',
      engineName:'Fixture',engineVersion:'test',actualAvgDepth:80,accuracyFormulaVersion:SHARED_ACCURACY,
      classificationFormulaVersion:'test',wdlModelVersion:'test',executionEnv:'test',positions:rows,whiteAccuracy:66.2,blackAccuracy:66.2};
    expect((await request(app).post(path+'/submit').set('Authorization',token).send({...base,whiteAccuracy:100})).status).toBe(400);
    expect((await request(app).post(path+'/submit').set('Authorization',token).send({...base,positions:rows.map(p=>({...p,depth:13}))})).status).toBe(400);
    expect((await request(app).post(path+'/submit').set('Authorization',token).send({...base,positions:[{...rows[0],playedUci:'d2d4'},rows[1]]})).status).toBe(400);
    expect((await request(app).post(path+'/submit').set('Authorization',token).send({...base,accuracyFormulaVersion:'legacy',actualAvgDepth:80})).status).toBe(201);
    const pending='/api/v1/reviews/jobs/pending?limit=20';
    expect((await request(app).get(pending).set('Authorization',token)).body.jobs).toHaveLength(0);
    expect((await request(app).get(pending+'&formulaVersion='+SHARED_ACCURACY).set('Authorization',token)).body.jobs).toHaveLength(1);
    const recent='/api/v1/matches?status=completed&limit=4';
    const full='/api/v1/profiles/'+a.id+'/matches?historyOnly=true';
    expect((await request(app).get(recent).set('Authorization',token)).body.matches[0].historyAccuracyVersion).toBeUndefined();
    const approved=await request(app).post(path+'/submit').set('Authorization',token).send(base);
    expect(approved.status).toBe(201);expect(approved.body.review.verificationStatus).toBe('unverified');
    expect(approved.body.review.actualAvgDepth).toBe(12);
    for (const url of [recent,full]) {
      const list = await request(app).get(url).set('Authorization',token);
      expect(list.status).toBe(200);
      expect(list.body.matches[0]).toMatchObject({historyAccuracyVersion:SHARED_ACCURACY,whiteAccuracy:66.2,blackAccuracy:66.2});
    }
    const bToken='Bearer '+signAccessToken({sub:b.id,username:b.username,role:'player',isGuest:false},config.jwtSecret);
    const other=await request(app).get(recent).set('Authorization',bToken);
    expect(other.status).toBe(200);
    expect(other.body.matches[0].historyAccuracyVersion).toBeUndefined();
    expect(other.body.matches[0].whiteAccuracy).toBeUndefined();
    expect(store.getHistoryReviewMetadata([match],null).get(match.id)).not.toHaveProperty('whiteAccuracy');
    expect((await request(app).get(path).set('Authorization',token)).body.preferred.accuracyFormulaVersion).toBe(SHARED_ACCURACY);
    expect((await request(app).get(pending+'&formulaVersion='+SHARED_ACCURACY).set('Authorization',token)).body.jobs).toHaveLength(0);
    const inProgress=store.createOnlineMatch({mode:'casual_online',timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    const latest=await request(app).get(full+'&limit=4').set('Authorization',token);
    expect(latest.body.matches.map((m:{id:string})=>m.id)).toEqual([match.id]);
    expect(latest.body.matches.some((m:{id:string})=>m.id===inProgress.id)).toBe(false);
  });
});
