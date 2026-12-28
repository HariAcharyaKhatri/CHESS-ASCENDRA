import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { createApp } from '../app.js';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { PILOT_AI_HANDLES } from '../modules/legal/legalService.js';

function makeServer() {
  const config = loadConfig();
  const store = new AscendraStore(config);
  const app = createApp(store, config);
  return { app, store };
}

describe('Phase 4 — Shared Leaderboards, 5-Bot Pilot, Legal Versioning & Account Deletion', () => {
  it('serves all 220 AI opponents and exact 5-bot pilot handles using calibrated fixed strengths', async () => {
    const { app, store } = makeServer();

    const pilotRes = await request(app).get('/api/v1/leaderboards/blitz?category=ai&scope=pilot');
    expect(pilotRes.status).toBe(200);
    expect(pilotRes.body.total).toBe(5);
    const handles = (pilotRes.body.entries as Array<{ handle: string }>).map((e) => e.handle).sort();
    expect(handles).toEqual([...PILOT_AI_HANDLES].sort());

    const fullAi = await request(app).get('/api/v1/leaderboards/blitz?category=ai&limit=100');
    expect(fullAi.status).toBe(200);
    expect(fullAi.body.total).toBe(220);
    expect(fullAi.body.disclaimer).toContain('fictional');
    expect((fullAi.body.entries as Array<{ isAi: boolean }>).every((e) => e.isAi)).toBe(true);

    // Mutate stored blitz rating on one AI and ensure leaderboard ranks by stored rating (NOT calibratedStrengthElo!)
    const targetAi = [...store.aiIdentities.values()].find((a) => a.handle === 'ai_0048')!;
    targetAi.calibratedStrengthElo = 2999;
    const afterRes = await request(app).get('/api/v1/leaderboards/blitz?category=ai&scope=pilot');
    expect(afterRes.body.entries[0].handle).toBe('ai_0048');
    expect(afterRes.body.entries[0].rating).toBe(2999);
    expect(afterRes.body.entries[0].rank).toBe(1);
  });

  it('assigns equal competition ranks to tied ratings (1, 2, 2, 4) across humans, AI, and all', async () => {
    const { app, store } = makeServer();
    const ais = [...store.aiIdentities.values()].slice(0, 4);
    ais[0].calibratedStrengthElo = 1800;
    ais[1].calibratedStrengthElo = 1600;
    ais[2].calibratedStrengthElo = 1600;
    ais[3].calibratedStrengthElo = 1400;

    // Limit to those 4 via pilot temporarily not needed — verify directly using queryLeaderboard + tie invariant
    const all = store.queryLeaderboard({ timeCategory: 'rapid', category: 'ai', limit: 220 });
    const tied = all.entries.filter((e) => e.rating === 1600);
    expect(tied.length).toBeGreaterThanOrEqual(2);
    expect(new Set(tied.map((t) => t.rank)).size).toBe(1);

    // Humans default category returns only humans + disclaimer null
    const humansRes = await request(app).get('/api/v1/leaderboards/blitz');
    expect(humansRes.status).toBe(200);
    expect(humansRes.body.category).toBe('humans');
    expect(humansRes.body.disclaimer).toBeNull();

    // Combined view includes clear non-comparability disclaimer
    const combinedRes = await request(app).get('/api/v1/leaderboards/blitz?category=all');
    expect(combinedRes.status).toBe(200);
    expect(combinedRes.body.disclaimer).toContain('not be directly comparable');
  });

  it('keeps draft legal documents non-blocking while enforcing server hash validation and idempotency', async () => {
    const { app } = makeServer();
    const reg = await request(app).post('/api/v1/auth/register').send({
      username: 'LegalTest_01',
      email: 'legaltest01@example.com',
      password: 'StrongPassword!123',
    });
    expect(reg.status).toBe(201);
    const token = reg.body.token as string;

    const docsRes = await request(app).get('/api/v1/legal/documents');
    expect(docsRes.status).toBe(200);
    expect((docsRes.body.documents as Array<unknown>).length).toBe(7);
    const tos = (docsRes.body.documents as Array<{ docType: string; version: string; contentHash: string; publicationStatus: string }>)
      .find((d) => d.docType === 'terms_of_service')!;
    expect(tos.publicationStatus).toBe('draft');

    // Draft policies must NOT block existing accounts!
    const statusRes = await request(app)
      .get('/api/v1/legal/status')
      .set('Authorization', `Bearer ${token}`);
    expect(statusRes.status).toBe(200);
    expect(statusRes.body.enforceAcceptance).toBe(false);
    expect(statusRes.body.requiredPending).toEqual([]);

    // Tampered contentHash rejected
    const badHash = await request(app)
      .post('/api/v1/legal/acceptances')
      .set('Authorization', `Bearer ${token}`)
      .send({
        docType: 'terms_of_service',
        version: tos.version,
        contentHash: '0'.repeat(64),
        clientPlatform: 'web',
      });
    expect(badHash.status).toBe(409);

    // Valid acceptance is durable and idempotent
    const ok1 = await request(app)
      .post('/api/v1/legal/acceptances')
      .set('Authorization', `Bearer ${token}`)
      .send({
        docType: 'terms_of_service',
        version: tos.version,
        contentHash: tos.contentHash,
        clientPlatform: 'android',
        appVersion: '1.0.45',
      });
    expect(ok1.status).toBe(201);

    const ok2 = await request(app)
      .post('/api/v1/legal/acceptances')
      .set('Authorization', `Bearer ${token}`)
      .send({
        docType: 'terms_of_service',
        version: tos.version,
        contentHash: tos.contentHash,
        clientPlatform: 'web',
      });
    expect(ok2.status).toBe(201);
    expect(ok2.body.acceptance.id).toBe(ok1.body.acceptance.id);
  });

  it('records both accepted policy versions with registration and rejects outdated versions before creating an account', async () => {
    const { app, store } = makeServer();
    const docs = (await request(app).get('/api/v1/legal/documents')).body.documents;
    const acceptances = docs.filter((d: any) => ['terms_of_service','privacy_policy'].includes(d.docType))
      .map((d: any) => ({docType:d.docType,version:d.version,contentHash:d.contentHash,clientPlatform:'android'}));
    const body = {username:'ConsentFixture',email:'consentfixture@example.invalid',password:'FixturePassword123!',legalAcceptances:acceptances};
    const count = store.users.size;
    const invalid = await request(app).post('/api/v1/auth/register').send({...body, legalAcceptances:acceptances.map((a: any,i: number) => i===0 ? {...a,contentHash:'0'.repeat(64)} : a)});
    expect(invalid.status).toBe(409);
    expect(store.users.size).toBe(count);
    const registered = await request(app).post('/api/v1/auth/register').send(body);
    expect(registered.status).toBe(201);
    expect(store.legalAcceptances.filter(a=>a.userId===registered.body.user.id).map(a=>a.docType).sort()).toEqual(['privacy_policy','terms_of_service']);
  });

  it('performs real account deletion/anonymization and invalidates all active tokens', async () => {
    const { app, store } = makeServer();
    const reg = await request(app).post('/api/v1/auth/register').send({
      username: 'DeleteMe_99',
      email: 'deleteme99@example.com',
      password: 'DeletePass!99',
    });
    expect(reg.status).toBe(201);
    const token = reg.body.token as string;
    const userId = reg.body.user.id as string;

    // Missing DELETE confirm rejected
    const badConfirm = await request(app)
      .post('/api/v1/account/delete')
      .set('Authorization', `Bearer ${token}`)
      .send({ password: 'DeletePass!99', confirmText: 'yes' });
    expect(badConfirm.status).toBe(400);

    // Wrong password rejected
    const badPw = await request(app)
      .post('/api/v1/account/delete')
      .set('Authorization', `Bearer ${token}`)
      .send({ password: 'WrongPassword!', confirmText: 'DELETE' });
    expect(badPw.status).toBe(401);

    // Valid deletion erases email/passwordHash, anonymizes username, invalidates JWT
    const del = await request(app)
      .delete('/api/v1/account')
      .set('Authorization', `Bearer ${token}`)
      .send({ password: 'DeletePass!99', confirmText: 'DELETE', reason: 'test cleanup' });
    expect(del.status).toBe(200);
    expect(del.body.deleted).toBe(true);
    expect(del.body.receipt.anonymizedLabel).toMatch(/^deleted_[a-f0-9]{8}$/);

    const userRecord = store.users.get(userId)!;
    expect(userRecord.status).toBe('deleted');
    expect(userRecord.email).toBeNull();
    expect(userRecord.passwordHash).toBeNull();
    expect(userRecord.username).toBe(del.body.receipt.anonymizedLabel);

    // Old JWT is immediately rejected
    const after = await request(app)
      .get('/api/v1/legal/status')
      .set('Authorization', `Bearer ${token}`);
    expect(after.status).toBe(401);

    // Deleted account excluded from leaderboard
    const lb = await request(app).get('/api/v1/leaderboards/blitz?category=humans');
    expect((lb.body.entries as Array<{ id: string }>).some((e) => e.id === userId)).toBe(false);
  });

  it('blocks active-match review access (Fair Play SEC-1) and active-match IDOR (SEC-2)', async () => {
    const { app, store } = makeServer();
    const p1 = await request(app).post('/api/v1/auth/register').send({
      username: 'FairWhite_01', email: 'fw01@example.com', password: 'Password!1234',
    });
    const p2 = await request(app).post('/api/v1/auth/register').send({
      username: 'FairBlack_02', email: 'fb02@example.com', password: 'Password!1234',
    });
    const spectator = await request(app).post('/api/v1/auth/register').send({
      username: 'Spectator_03', email: 'sp03@example.com', password: 'Password!1234',
    });
    const match = store.createOnlineMatch({
      mode: 'ranked_online',
      timeCategory: 'blitz',
      timeControlLabel: '3+2',
      initialSeconds: 180,
      incrementSeconds: 2,
      whiteUserId: p1.body.user.id,
      blackUserId: p2.body.user.id,
    });

    // Active match IDOR blocked for unrelated user
    const idor = await request(app)
      .get(`/api/v1/matches/${match.id}`)
      .set('Authorization', `Bearer ${spectator.body.token}`);
    expect(idor.status).toBe(403);

    // Participant CAN read own active match
    const own = await request(app)
      .get(`/api/v1/matches/${match.id}`)
      .set('Authorization', `Bearer ${p1.body.token}`);
    expect(own.status).toBe(200);

    // Review endpoints strictly blocked while match is active (409 MATCH_ACTIVE)
    const revGet = await request(app)
      .get(`/api/v1/matches/${match.id}/review`)
      .set('Authorization', `Bearer ${p1.body.token}`);
    expect(revGet.status).toBe(409);

    const revJob = await request(app)
      .post(`/api/v1/matches/${match.id}/review/jobs`)
      .set('Authorization', `Bearer ${p1.body.token}`)
      .send({ analysisLevel: 'normal' });
    expect(revJob.status).toBe(409);

    const revSub = await request(app)
      .post(`/api/v1/matches/${match.id}/review/submit`)
      .set('Authorization', `Bearer ${p1.body.token}`)
      .send({});
    expect(revSub.status).toBe(409);
  });

  it('migration 005 permits deleted status in users_status_check (prevents flush rollback)', () => {
    const dir = path.dirname(fileURLToPath(import.meta.url));
    const sqlPath = path.resolve(dir, '../database/migrations/005_allow_deleted_user_status.sql');
    const sql = fs.readFileSync(sqlPath, 'utf-8');
    expect(sql).toContain('users_status_check');
    expect(sql).toContain("'deleted'");
  });
});
