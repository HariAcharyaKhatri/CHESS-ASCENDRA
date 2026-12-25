import http from 'node:http';
import { describe, expect, it, afterAll, beforeAll } from 'vitest';
import { io as ioClient, type Socket } from 'socket.io-client';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { attachSocketServer } from '../realtime/socketServer.js';

describe('Phase 12 — Multi-session online presence & extended Edit Profile sync', () => {
  const config = loadConfig();
  const store = new AscendraStore(config);
  const app = createApp(store, config);
  const server = http.createServer(app);
  attachSocketServer(server, store, config);

  let baseUrl = '';
  let userAId = '';
  let userAToken = '';
  let userBId = '';
  let userBToken = '';

  const sockets: Socket[] = [];

  const connectSock = (token: string) =>
    new Promise<Socket>((resolve, reject) => {
      const s = ioClient(baseUrl, {
        auth: { token },
        transports: ['websocket', 'polling'],
        reconnection: false,
      });
      sockets.push(s);
      s.once('connect', () => resolve(s));
      s.once('connect_error', reject);
    });

  beforeAll(async () => {
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', resolve));
    const addr = server.address() as { port: number };
    baseUrl = `http://127.0.0.1:${addr.port}`;

    const regA = await fetch(`${baseUrl}/api/v1/auth/register`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ username: 'presence_alpha', email: 'pa@test.local', password: 'StrongPassword123!' }),
    });
    const dA = (await regA.json()) as { token: string; user: { id: string } };
    userAToken = dA.token;
    userAId = dA.user.id;

    const regB = await fetch(`${baseUrl}/api/v1/auth/register`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ username: 'presence_beta', email: 'pb@test.local', password: 'StrongPassword123!' }),
    });
    const dB = (await regB.json()) as { token: string; user: { id: string } };
    userBToken = dB.token;
    userBId = dB.user.id;

    // Make A & B mutual friends
    const fr = await fetch(`${baseUrl}/api/v1/friends/requests`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${userAToken}` },
      body: JSON.stringify({ receiverId: userBId }),
    });
    const frJson = (await fr.json()) as { id: string };
    await fetch(`${baseUrl}/api/v1/friends/requests/${frJson.id}/respond`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${userBToken}` },
      body: JSON.stringify({ accept: true }),
    });
  });

  afterAll(async () => {
    for (const s of sockets) s.disconnect();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  });

  it('keeps user online across multi-session disconnect until last socket closes', async () => {
    const s1 = await connectSock(userAToken);
    const s2 = await connectSock(userAToken);

    // Check REST presence & enriched /friends
    const p1 = (await (await fetch(`${baseUrl}/api/v1/presence?ids=${userAId}`)).json()) as {
      states: Record<string, { online: boolean; status: string }>;
    };
    expect(p1.states[userAId].online).toBe(true);
    expect(p1.states[userAId].status).toBe('online');

    const friendsRes = (await (
      await fetch(`${baseUrl}/api/v1/friends`, { headers: { Authorization: `Bearer ${userBToken}` } })
    ).json()) as { friends: Array<{ id: string; displayName: string; countryCode: string; rating: number; online: boolean; presenceStatus: string }> };
    expect(friendsRes.friends).toHaveLength(1);
    expect(friendsRes.friends[0].online).toBe(true);
    expect(friendsRes.friends[0].presenceStatus).toBe('online');
    expect(friendsRes.friends[0].rating).toBeGreaterThan(0);

    // Disconnect only ONE device -> MUST stay Online!
    s1.disconnect();
    await new Promise((r) => setTimeout(r, 80));
    const pAfterOne = (await (await fetch(`${baseUrl}/api/v1/presence?ids=${userAId}`)).json()) as {
      states: Record<string, { online: boolean; status: string }>;
    };
    expect(pAfterOne.states[userAId].online).toBe(true);

    // Disconnect last device -> Offline!
    s2.disconnect();
    await new Promise((r) => setTimeout(r, 80));
    const pAfterAll = (await (await fetch(`${baseUrl}/api/v1/presence?ids=${userAId}`)).json()) as {
      states: Record<string, { online: boolean; status: string }>;
    };
    expect(pAfterAll.states[userAId].online).toBe(false);
    expect(pAfterAll.states[userAId].status).toBe('offline');
  });

  it('supports extended Edit Profile fields, username change, and privacy toggles', async () => {
    const upd = await fetch(`${baseUrl}/api/v1/profiles/me`, {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${userAToken}` },
      body: JSON.stringify({
        username: 'presence_alpha_2',
        displayName: 'Alpha King',
        firstName: 'Hari',
        lastName: 'Khatri',
        location: 'Jaipur, India',
        bio: 'Tactical chess player',
        countryCode: 'IN',
        privacySettings: {
          showCountry: true,
          showRecentGames: true,
          allowChallenges: true,
          showOnlineStatus: false,
          allowFriendRequests: false,
          friendsListVisibility: 'nobody',
        },
      }),
    });
    expect(upd.status).toBe(200);
    const updJson = (await upd.json()) as {
      user: { username: string; profile: { firstName: string; lastName: string; location: string; bio: string; countryCode: string } };
    };
    expect(updJson.user.username).toBe('presence_alpha_2');
    expect(updJson.user.profile.firstName).toBe('Hari');
    expect(updJson.user.profile.lastName).toBe('Khatri');
    expect(updJson.user.profile.location).toBe('Jaipur, India');

    // Friends list hidden for viewer B when friendsListVisibility === 'nobody'
    const frHidden = (await (
      await fetch(`${baseUrl}/api/v1/profiles/${userAId}/friends`, {
        headers: { Authorization: `Bearer ${userBToken}` },
      })
    ).json()) as { friends: unknown[]; private?: boolean };
    expect(frHidden.friends).toHaveLength(0);
    expect(frHidden.private).toBe(true);

    // Online status hidden from others when showOnlineStatus === false
    const s3 = await connectSock(userAToken);
    const pHidden = (await (
      await fetch(`${baseUrl}/api/v1/presence?ids=${userAId}`, {
        headers: { Authorization: `Bearer ${userBToken}` },
      })
    ).json()) as { states: Record<string, { online: boolean }> };
    expect(pHidden.states[userAId].online).toBe(false);

    // Still visible to self!
    const pSelf = (await (
      await fetch(`${baseUrl}/api/v1/presence?ids=${userAId}`, {
        headers: { Authorization: `Bearer ${userAToken}` },
      })
    ).json()) as { states: Record<string, { online: boolean }> };
    expect(pSelf.states[userAId].online).toBe(true);
    s3.disconnect();
  });
});
