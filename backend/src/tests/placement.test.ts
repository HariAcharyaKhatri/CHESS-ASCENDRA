import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { Chess } from 'chess.js';
import { createApp } from '../app.js';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { isPlacementMate, PLACEMENT_PUZZLES, placementRating } from '../modules/ratings/placement.js';

describe('registration placement', () => {
  it('checks every puzzle and requires two actual mates for advanced levels', () => {
    const answers = ['a1a8', 'h5f7', 'a7a8'];
    for (let i = 0; i < 3; i++) {
      expect(new Chess(PLACEMENT_PUZZLES[i]).isGameOver()).toBe(false);
      expect(isPlacementMate(PLACEMENT_PUZZLES[i], answers[i])).toBe(true);
    }
    expect(placementRating('advanced', [answers[0], answers[1], 'a1a2'])).toBe(1600);
    expect(placementRating('master', [answers[0], 'a1a2', 'a1a2'])).toBeNull();
    expect(placementRating('master', answers)).toBe(2000);
    expect(placementRating('beginner')).toBe(400);
  });
  it('sets only new account ratings and rejects failed placement before creating an account', async () => {
    const cfg = loadConfig(), store = new AscendraStore(cfg), app = createApp(store, cfg);
    const credentials = { username: 'PlacementQA', email: 'placement@example.test', password: 'FixturePassword123!' };
    await request(app).post('/api/v1/auth/register').send({ ...credentials,
      placement: { level: 'master', answers: ['a1a2', 'a1a2', 'a1a2'] } }).expect(400);
    expect(store.users.size).toBe(0);
    const res = await request(app).post('/api/v1/auth/register').send({ ...credentials,
      placement: { level: 'advanced', answers: ['a1a8', 'h5f7', 'a1a2'] } }).expect(201);
    for (const category of ['bullet', 'blitz', 'rapid', 'classical'] as const) {
      expect(store.getCategoryRating(res.body.user.id, category).rating).toBe(1600);
    }
  });
});
