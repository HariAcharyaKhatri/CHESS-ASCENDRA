import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { createApp } from '../app.js';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';

function setup() {
  const cfg = loadConfig();
  const store = new AscendraStore(cfg);
  return { cfg, store, app: createApp(store, cfg) };
}
const credentials = (suffix: string) => ({
  username: 'CountryQA_' + suffix, email: suffix + '@example.test', password: 'PrivateFixture123!',
});

describe('country at registration', () => {
  it('saves the selected country on signup and both later profile and login reads; editable and hideable', async () => {
    const { app } = setup();
    const reg = await request(app).post('/api/v1/auth/register').send({ ...credentials('one'), countryCode: 'in' }).expect(201);
    expect(reg.body.user.profile).toMatchObject({ countryCode: 'IN', countryFlag: '🇮🇳' });
    const bearer = 'Bearer ' + reg.body.token;
    const before = await request(app).get('/api/v1/auth/me').set('Authorization', bearer).expect(200);
    expect(before.body.profile.countryCode).toBe('IN');
    await request(app).put('/api/v1/profiles/me').set('Authorization', bearer).send({ countryCode: 'NP' }).expect(200);
    const login = await request(app).post('/api/v1/auth/login').send({ email: credentials('one').email, password: credentials('one').password }).expect(200);
    expect(login.body.user.profile.countryCode).toBe('NP');
    await request(app).put('/api/v1/profiles/me').set('Authorization', bearer).send({ privacySettings: { showCountry: false, showRecentGames: true, allowChallenges: true } }).expect(200);
    const pub = await request(app).get('/api/v1/profiles/'+reg.body.user.id).expect(200);
    expect(pub.body.countryCode).toBe('UN');
    expect((await request(app).get('/api/v1/auth/me').set('Authorization', bearer)).body.profile.countryCode).toBe('NP');
  });
  it('does not guess from username, accept-language, or proxy IP; missing or explicitly declined is neutral', async () => {
    const { app } = setup();
    const reg = await request(app).post('/api/v1/auth/register').set('Accept-Language','hi-IN')
      .set('X-Forwarded-For','192.0.2.2').send(credentials('two')).expect(201);
    expect(reg.body.user.profile.countryCode).toBe('UN');
    const declined = await request(app).post('/api/v1/auth/register').send({ ...credentials('three'), countryCode: 'UN' }).expect(201);
    expect(declined.body.user.profile.countryCode).toBe('UN');
  });
  it('rejects invalid/unsupported codes before creating an account', async () => {
    const { app,store } = setup();
    const before = store.users.size;
    await request(app).post('/api/v1/auth/register').send({ ...credentials('bad'), countryCode: 'ZZ' }).expect(400);
    expect(store.users.size).toBe(before);
    expect(()=>store.createUser({username:'InvalidCountry',countryCode:'ZZ'})).toThrow();
    expect(store.users.size).toBe(before);
  });
  it('keeps saved guest choice when omitted and changes country only on explicit new choice', async () => {
    const { app, store, cfg }=setup();
    const guest=store.createUser({username:'CountryGuest',isGuest:true,countryCode:'NP'});
    const token=signAccessToken({sub:guest.id,username:guest.username,role:guest.role,isGuest:true,tv:guest.tokenVersion??1},cfg.jwtSecret);
    const upgrade=await request(app).post('/api/v1/auth/register').set('Authorization','Bearer '+token).send(credentials('four')).expect(201);
    expect(upgrade.body.user.id).toBe(guest.id);
    expect(upgrade.body.user.profile.countryCode).toBe('NP');
    const other=store.createUser({username:'CountryGuest2',isGuest:true,countryCode:'IN'});
    const otherToken=signAccessToken({sub:other.id,username:other.username,role:other.role,isGuest:true,tv:other.tokenVersion??1},cfg.jwtSecret);
    const changed=await request(app).post('/api/v1/auth/register').set('Authorization','Bearer '+otherToken).send({...credentials('five'),countryCode:'UN'}).expect(201);
    expect(changed.body.user.id).toBe(other.id);
    expect(changed.body.user.profile.countryCode).toBe('UN');
  });
});
