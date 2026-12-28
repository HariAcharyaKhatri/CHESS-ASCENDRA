import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';

function fixture() {
  const config = loadConfig(), store = new AscendraStore(config), app = createApp(store, config);
  const a = store.createUser({username:'Rematch_A', email:'rematch-a@example.invalid', password:'FixturePass123!'});
  const b = store.createUser({username:'Rematch_B', email:'rematch-b@example.invalid', password:'FixturePass123!'});
  const c = store.createUser({username:'Rematch_C', email:'rematch-c@example.invalid', password:'FixturePass123!'});
  const token = (u:typeof a) => 'Bearer '+signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:false},config.jwtSecret);
  const match = store.createOnlineMatch({mode:'casual_online',timeCategory:'blitz',timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
  store.applyOnlineMove(match.id,a.id,'e2e4');store.applyOnlineMove(match.id,b.id,'e7e5');
  store.finalizeOnlineMatch(match,'white_win','resignation');
  const rematch = (u:typeof a, id=match.id, mode='casual') => request(app).post('/api/v1/matches/'+id+'/rematch').set('Authorization',token(u)).send({mode});
  return {store,app,a,b,c,token,match,rematch};
}
describe('phase21 authorized rematch',()=>{
  it('allows only a recent opponent, waits for explicit consent, and reverses colors',async()=>{
    const {store,app,a,b,c,token,match,rematch}=fixture();
    await rematch(c).expect(404);
    // Ordinary nonfriend challenges remain prohibited.
    await request(app).post('/api/v1/friends/'+b.id+'/challenge').set('Authorization',token(a)).send({mode:'casual'}).expect(403);
    const response=(await rematch(a).expect(201)).body;
    expect(response.kind).toBe('requested');
    expect(response.challenge.rematchOfMatchId).toBe(match.id);
    expect(store.matches.size).toBe(1);
    const duplicate=(await rematch(a).expect(201)).body;
    expect(duplicate.challenge.id).toBe(response.challenge.id);
    const path='/api/v1/friends/challenges/'+response.challenge.id+'/respond';
    await request(app).post(path).set('Authorization',token(c)).send({accept:true,mode:'casual'}).expect(404);
    await request(app).post(path).set('Authorization',token(a)).send({accept:true,mode:'casual'}).expect(403);
    const accepted=(await request(app).post(path).set('Authorization',token(b)).send({accept:true,mode:'casual'}).expect(200)).body;
    expect(accepted.match.whiteUserId).toBe(b.id);
    expect(accepted.match.blackUserId).toBe(a.id);
    expect(accepted.color).toBe('white');
    expect(accepted.match.status).toBe('waiting_for_players');
    expect(store.matches.size).toBe(2);
  });
  it('respects blocks, privacy and expiration',async()=>{
    const {store,a,b,match,rematch}=fixture();
    store.blocks.get(b.id)!.add(a.id);
    await rematch(a).expect(403);
    store.blocks.get(b.id)!.delete(a.id);
    store.profiles.get(b.id)!.privacySettings!.allowChallenges=false;
    await rematch(a).expect(403);
    store.profiles.get(b.id)!.privacySettings!.allowChallenges=true;
    match.completedAt=new Date(Date.now()-11*60000).toISOString();
    await rematch(a).expect(409);
  });
  it('creates one server-authoritative AI rematch with the same opponent, swapped side and time control',async()=>{
    const {store,a,rematch}=fixture();
    const category='blitz';
    const rating=store.getCategoryRating(a.id,category).rating;
    const ai=[...store.aiIdentities.values()].find(x=>x.active&&Math.abs(x.calibratedStrengthElo-rating)<=350)!;
    const prior=store.createOnlineAiMatch({mode:'ranked_online',timeCategory:category,timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,humanUserId:a.id,aiIdentityId:ai.id,color:'white'});
    store.applyOnlineMove(prior.id,a.id,'e2e4');store.applyOnlineAiMove(prior.id,1,'e7e5');
    store.finalizeOnlineMatch(prior,'white_win','resignation');
    const reply=(await rematch(a,prior.id,'ranked').expect(201)).body;
    expect(reply.kind).toBe('matched');
    expect(reply.color).toBe('black');
    expect(reply.match.aiIdentityId).toBe(ai.id);
    expect(reply.match.blackUserId).toBe(a.id);
    expect(reply.match.initialSeconds).toBe(300);
    expect(reply.match.verificationLevel).toBe('server_authoritative');
    expect(reply.match.status).toBe('waiting_for_players');
    await rematch(a,prior.id,'ranked').expect(409);
  });
});
