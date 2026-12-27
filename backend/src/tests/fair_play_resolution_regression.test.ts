import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import type { MatchRecord } from '../store/types.js';

function setup(forceHold = true) {
  const config = structuredClone(loadConfig());
  if (forceHold) config.economy.antiFarming.sameOpponentRankedGamesThreshold = 1;
  const store = new AscendraStore(config);
  const white = store.createUser({ username: 'WhitePlayer' });
  const black = store.createUser({ username: 'BlackPlayer' });
  const moderator = store.createUser({ username: 'ModeratorQA', role: 'moderator' });
  return { store, white, black, moderator };
}
type Fixture = ReturnType<typeof setup>;
function begin(f: Fixture, mode: 'ranked_online' | 'casual_online' = 'ranked_online') {
  return f.store.createOnlineMatch({ mode, timeCategory: 'blitz', timeControlLabel: '3+0', initialSeconds: 180, incrementSeconds: 0, whiteUserId: f.white.id, blackUserId: f.black.id });
}
function play(f: Fixture, m: MatchRecord, moves: string[]) {
  moves.forEach((u, i) => f.store.applyOnlineMove(m.id, i % 2 === 0 ? f.white.id : f.black.id, u));
}
function held(f: Fixture) {
  const m = begin(f);
  play(f, m, ['e2e4', 'e7e5', 'd1h5', 'b8c6', 'f1c4', 'g8f6', 'h5f7']);
  expect(m.fairPlayStatus).toBe('pending_verification');
  const inv = [...f.store.investigations.values()].find(i => i.matchId === m.id)!;
  return { m, inv };
}
function snapshot(f: Fixture) {
  return [f.white.id, f.black.id].map(id => ({
    rating: f.store.getCategoryRating(id,'blitz').rating,
    xp: f.store.profiles.get(id)!.totalXp,
    ap: f.store.profiles.get(id)!.apBalance,
    ...f.store.onlineProgression.get(id)!,
  }));
}

describe('Fair Play held ranked games', () => {
  it('releases Glicko, XP/AP and verified counts exactly once for both players on clear', () => {
    const f = setup();
    const { m, inv } = held(f);
    expect(snapshot(f).map(s => [s.rating, s.xp, s.ap, s.pendingVerificationGames, s.verifiedRankedGames, s.totalRecordedGames])).toEqual([[1200, 0, 0, 1, 0, 1], [1200, 0, 0, 1, 0, 1]]);
    expect(m.ratingDeltaWhite).toBeNull();
    f.store.resolveInvestigation(f.moderator.id, inv.id, 'cleared', 'Fair match after review');
    const after = snapshot(f);
    expect(m.fairPlayStatus).toBe('clear');
    expect(m.ratingScope).toBe('human_competitive');
    expect(after[0].rating).toBeGreaterThan(1200);
    expect(after[1].rating).toBeLessThan(1200);
    expect(after[0].xp).toBeGreaterThan(0);
    expect(after[1].xp).toBeGreaterThan(0);
    expect(after[0].ap).toBeGreaterThan(0);
    for (const [i, s] of after.entries()) {
      expect(s.pendingVerificationGames).toBe(0);
      expect(s.verifiedRankedGames).toBe(1);
      expect(s.totalRecordedGames).toBe(1);
      expect(s.xp).toBe(i === 0 ? m.xpAwardedWhite : m.xpAwardedBlack);
      expect(s.ap).toBe(i === 0 ? m.apAwardedWhite : m.apAwardedBlack);
    }
    expect(after[0].verifiedRankedWins).toBe(1);
    expect(after[1].losses).toBe(1);
    f.store.resolveInvestigation(f.moderator.id, inv.id, 'cleared', 'Retry');
    expect(snapshot(f)).toEqual(after);
    expect(() => f.store.resolveInvestigation(f.moderator.id, inv.id, 'sanctioned', 'Conflicting retry')).toThrow('already resolved');
  });

  it('keeps a hold until all linked investigations are cleared; repairs an explicit legacy clear retry once', () => {
    const f = setup();
    const { m, inv } = held(f);
    const other = { ...inv, id: 'additional-case', userId: f.black.id };
    f.store.investigations.set(other.id, other);
    f.store.resolveInvestigation(f.moderator.id, inv.id, 'cleared', 'First case cleared');
    expect(m.fairPlayStatus).toBe('pending_verification');
    expect(m.ratingDeltaWhite).toBeNull();
    f.store.resolveInvestigation(f.moderator.id, other.id, 'cleared', 'Second case cleared');
    expect(m.ratingDeltaWhite).not.toBeNull();
    const after = snapshot(f);
    f.store.resolveInvestigation(f.moderator.id, other.id, 'cleared', 'Duplicate clear');
    expect(snapshot(f)).toEqual(after);

    const legacy = setup();
    const old = held(legacy);
    old.inv.status = 'cleared';
    old.m.fairPlayStatus = 'clear'; // old implementation did not apply progression or rating
    legacy.store.resolveInvestigation(legacy.moderator.id, old.inv.id, 'cleared', 'Repair old clear');
    expect(old.m.ratingDeltaWhite).not.toBeNull();
    expect(snapshot(legacy).map(s => s.pendingVerificationGames)).toEqual([0, 0]);
  });

  it('never grants held rewards after sanction; clears pending counts for both only once', () => {
    const f = setup();
    const { m, inv } = held(f);
    const other = { ...inv, id: 'other-case', userId: f.black.id };
    f.store.investigations.set(other.id, other);
    f.store.resolveInvestigation(f.moderator.id, inv.id, 'sanctioned', 'Confirmed manipulation');
    expect(m.status).toBe('invalidated');
    expect(m.fairPlayStatus).toBe('invalidated');
    expect(m.ratingDeltaWhite).toBeNull();
    expect(snapshot(f).map(s => s.pendingVerificationGames)).toEqual([0, 0]);
    const after = snapshot(f);
    f.store.resolveInvestigation(f.moderator.id, inv.id, 'sanctioned', 'Duplicate');
    f.store.resolveInvestigation(f.moderator.id, other.id, 'cleared', 'Other not responsible');
    expect(snapshot(f)).toEqual(after);
    expect(m.fairPlayStatus).toBe('invalidated');
    expect(f.store.sanctions.size).toBe(1);
  });

  it('does not apply competitive rewards for casual or aborted records', () => {
    const f = setup();
    for (const mode of ['casual_online', 'ranked_online'] as const) {
      const m = begin(f, mode);
      if (mode === 'casual_online') {
        play(f, m, ['e2e4', 'e7e5']);
      }
      f.store.resignOnlineMatch(m.id, f.black.id);
      const inv = {
        id: m.id, userId: f.white.id, matchId: m.id, triggerReason: 'Manual review',
        signals: [], riskScore: 35, status: 'open' as const, resolutionNotes: null,
        createdAt: new Date().toISOString(), resolvedAt: null,
      };
      f.store.investigations.set(inv.id, inv);
      f.store.resolveInvestigation(f.moderator.id, inv.id, 'cleared', 'No violation');
      expect(m.ratingDeltaWhite).toBeNull();
      expect(m.xpAwardedWhite).toBe(0);
    }
    expect(snapshot(f).map(s => s.verifiedRankedGames)).toEqual([0, 0]);
  });

  it('counts unique reporters rather than report spam for screening', () => {
    const opening = ['e2e4','e7e5','g1f3','b8c6','f1b5','a7a6','b5a4','g8f6','e1g1','f8e7','f1e1','b7b5','a4b3','d7d6','c2c3','e8g8','h2h3','c6b8','d2d4','b8d7','c3c4','c7c6','b1c3','d8c7'];
    for (const count of [1, 3]) {
      const f = setup(false);
      const m = begin(f);
      play(f, m, opening);
      // Controlled uniform timing gives 25 risk points, so only three independent
      // reports (another 20 points) can produce a fair-play hold.
      for (const move of m.moves) move.elapsedMs = 1000;
      for (let i = 0; i < 12; i++) {
        f.store.reports.set('report-'+i, {
          id: 'report-'+i, reporterId: 'reporter-' + (i % count), reportedUserId: f.white.id,
          matchId: m.id, category: 'engine_assistance', details: '', status: 'open', createdAt: new Date().toISOString(),
        });
      }
      f.store.resignOnlineMatch(m.id, f.black.id);
      expect(m.fairPlayStatus).toBe(count === 1 ? 'clear' : 'pending_verification');
    }
  });
});
