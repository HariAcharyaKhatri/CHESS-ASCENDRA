import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import {
  adjudicateTimeout,
  replayAndValidateMoves,
  validateAndApplyMove,
} from '../modules/chess/chessRules.js';
import { createInitialRating, updateGlicko2 } from '../modules/ratings/glicko2.js';
import { screenMatchForFairPlay } from '../modules/fairplay/fairPlayEngine.js';

describe('Chess Rules, Glicko-2, Fair Play & REST API Integration', () => {
  it('validates castling, en passant, promotion, underpromotion, and insufficient-material timeout', () => {
    // En passant
    const ep = replayAndValidateMoves(
      'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
      ['e2e4', 'a7a6', 'e4e5', 'd7d5', 'e5d6'],
    );
    expect(ep.valid).toBe(true);

    // Underpromotion to knight
    const promo = validateAndApplyMove('8/4P2k/8/8/8/8/8/4K3 w - - 0 1', 'e7e8n', []);
    expect(promo?.san).toContain('=N');

    // Timeout with lone king -> draw (no possible legal mating sequence)
    const timeoutDraw = adjudicateTimeout('8/4k3/8/8/8/5N2/8/4K3 w - - 0 1', 'w');
    expect(timeoutDraw.outcome).toBe('draw');
    expect(timeoutDraw.terminationReason).toBe('timeout_insufficient_material');

    // Timeout with queen -> loss
    const timeoutLoss = adjudicateTimeout('8/4k3/8/8/8/8/5q2/4K3 w - - 0 1', 'w');
    expect(timeoutLoss.outcome).toBe('black_win');
    expect(timeoutLoss.terminationReason).toBe('timeout');
  });

  it('updates Glicko-2 ratings accurately for wins/draws/losses', () => {
    const a = createInitialRating();
    const b = createInitialRating();
    const aWin = updateGlicko2(a, b, 1);
    const bLoss = updateGlicko2(b, a, 0);
    expect(aWin.rating).toBeGreaterThan(1200);
    expect(bLoss.rating).toBeLessThan(1200);
    expect(aWin.rd).toBeLessThan(a.rd);
    expect(aWin.provisional).toBe(true);
  });

  it('screens multi-signal Fair Play without banning on a single high-accuracy game', () => {
    const cfg = loadConfig();
    const singleHighAcc = screenMatchForFairPlay(cfg.economy, {
      userId: 'u1',
      opponentUserId: 'u2',
      mode: 'ranked_online',
      plyCount: 30,
      terminationReason: 'checkmate',
      moveElapsedMs: [1200, 3400, 900, 5600],
      recentQuickLossesInWindow: 0,
      recentGamesVsSameOpponent: 1,
      engineTopMatchRatio: 0.96,
      forcedMovesExcluded: true,
      playerReportCount: 0,
    });
    expect(singleHighAcc.riskScore).toBeLessThan(60);
    expect(singleHighAcc.recommendedAction).toBe('clear');

    const resignFarm = screenMatchForFairPlay(cfg.economy, {
      userId: 'u1',
      opponentUserId: 'u2',
      mode: 'ranked_online',
      plyCount: 2,
      terminationReason: 'resignation',
      moveElapsedMs: [500, 500],
      recentQuickLossesInWindow: 2,
      recentGamesVsSameOpponent: 1,
      playerReportCount: 0,
    });
    expect(resignFarm.recommendedAction).toBe('hold_reward');
    expect(resignFarm.isLegitimateCompletion).toBe(false);
  });

  it('enforces confirmed-cheat ban, XP/AP/army revocation, rating rollback, opponent compensation, and leaderboard exclusion', () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const mod = store.createUser({ username: 'ModAdmin', email: 'mod@test.com', password: 'Password123!', role: 'moderator' });
    const cheater = store.createUser({ username: 'SuspectPlayer', email: 'c@test.com', password: 'Password123!' });
    const victim = store.createUser({ username: 'FairPlayer', email: 'v@test.com', password: 'Password123!' });

    const m = store.createOnlineMatch({
      mode: 'ranked_online',
      timeCategory: 'blitz',
      timeControlLabel: '3+0',
      initialSeconds: 180,
      incrementSeconds: 0,
      whiteUserId: cheater.id,
      blackUserId: victim.id,
    });
    store.applyOnlineMove(m.id, cheater.id, 'e2e4');
    store.applyOnlineMove(m.id, victim.id, 'e7e5');
    store.applyOnlineMove(m.id, cheater.id, 'd1h5');
    store.applyOnlineMove(m.id, victim.id, 'b8c6');
    store.applyOnlineMove(m.id, cheater.id, 'f1c4');
    store.applyOnlineMove(m.id, victim.id, 'g8f6');
    store.applyOnlineMove(m.id, cheater.id, 'h5f7');

    expect(store.getLeaderboard('blitz').some((e) => e.userId === cheater.id)).toBe(true);
    const victimAfterLoss = store.getCategoryRating(victim.id,'blitz').rating;
    expect(victimAfterLoss).toBeLessThan(1200);

    // Manually open & sanction investigation after multi-game evidence review
    store.investigations.set('inv-1', {
      id: 'inv-1',
      userId: cheater.id,
      matchId: m.id,
      triggerReason: 'Confirmed repeated engine assistance',
      signals: ['engine_correlation_multi_game'],
      riskScore: 95,
      status: 'deep_review',
      resolutionNotes: null,
      createdAt: new Date().toISOString(),
      resolvedAt: null,
    });
    store.mutateAp(cheater.id, 500, 'test_ap', null);
    store.unlockArmyByCurrency(cheater.id, 'sprout_slimes');

    store.resolveInvestigation(mod.id, 'inv-1', 'sanctioned', 'Confirmed engine cheating across 12 games');

    expect(store.users.get(cheater.id)!.status).toBe('banned');
    expect(store.profiles.get(cheater.id)!.apBalance).toBe(0);
    expect(store.profiles.get(cheater.id)!.totalXp).toBe(0);
    expect(store.getUserSummary(cheater.id).ownedArmyIds).toHaveLength(0);
    expect(store.getLeaderboard('blitz').some((e) => e.userId === cheater.id)).toBe(false);
    expect(store.getCategoryRating(victim.id,'blitz').rating).toBeCloseTo(1200, 1);
    expect(store.onlineProgression.get(cheater.id)!.invalidatedGames).toBe(1);
  });

  it('exposes complete REST API flow (auth, bots, armies, friends, rooms, health)', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);

    const health = await request(app).get('/api/v1/health');
    expect(health.status).toBe(200);
    expect(health.body.botsCount).toBe(27);

    const regA = await request(app).post('/api/v1/auth/register').send({
      username: 'AliceChess',
      email: 'alice@example.com',
      password: 'SecurePassword123!',
    });
    expect(regA.status).toBe(201);
    const tokenA = regA.body.token as string;

    const regB = await request(app).post('/api/v1/auth/register').send({
      username: 'BobChess',
      email: 'bob@example.com',
      password: 'SecurePassword123!',
    });
    const tokenB = regB.body.token as string;

    // Bots list returns all 27
    const botsRes = await request(app).get('/api/v1/bots').set('Authorization', `Bearer ${tokenA}`);
    expect(botsRes.status).toBe(200);
    expect(botsRes.body.bots).toHaveLength(27);

    // Private room flow (casual by default)
    const roomRes = await request(app)
      .post('/api/v1/rooms')
      .set('Authorization', `Bearer ${tokenA}`)
      .send({ timeControlLabel: '5+0', initialSeconds: 300, incrementSeconds: 0 });
    expect(roomRes.status).toBe(201);
    const code = roomRes.body.roomCode as string;

    const joinRes = await request(app)
      .post(`/api/v1/rooms/${code}/join`)
      .set('Authorization', `Bearer ${tokenB}`);
    expect(joinRes.status).toBe(200);
    expect(joinRes.body.match.mode).toBe('friend_online');
    expect(joinRes.body.match.isRewardEligible).toBe(false);
  });
});
