import { describe, expect, it, vi } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { hydrateStoreFromPayload, serializeStorePayload } from '../database/postgresPersistence.js';

const initial = new Date('2026-12-27T10:00:00.000Z');
const subsequent = new Date('2026-12-27T11:00:00.000Z');
const cleared = new Date('2026-12-28T10:00:00.000Z');
function setup() {
  const store = new AscendraStore(structuredClone(loadConfig()));
  const a = store.createUser({username:'RatingTimeA'});
  const b = store.createUser({username:'RatingTimeB'});
  const c = store.createUser({username:'RatingTimeC'});
  const mod = store.createUser({username:'RatingTimeMod',role:'moderator'});
  return {store,a,b,c,mod};
}
function playHuman(store: AscendraStore, a: string, b: string) {
  const m = store.createOnlineMatch({mode:'ranked_online',timeCategory:'blitz',timeControlLabel:'3+0',initialSeconds:180,incrementSeconds:0,whiteUserId:a,blackUserId:b});
  store.applyOnlineMove(m.id,a,'e2e4');
  store.applyOnlineMove(m.id,b,'e7e5');
  store.resignOnlineMatch(m.id,b);
  return m;
}

describe('rating settlement chronology', () => {
  it('orders a late-cleared ranked game by actual settlement, preserves game date and survives hydration', () => {
    vi.useFakeTimers({toFake:['Date']});
    try {
      vi.setSystemTime(initial);
      const {store,a,b,c,mod} = setup();
      store.config.economy.antiFarming.sameOpponentRankedGamesThreshold = 1;
      const held = playHuman(store,a.id,b.id);
      expect(held.fairPlayStatus).toBe('pending_verification');
      expect(held.ratingSettledAt).toBeUndefined();
      store.config.economy.antiFarming.sameOpponentRankedGamesThreshold = 6;
      vi.setSystemTime(subsequent);
      const ordinary = playHuman(store,a.id,c.id);
      expect(ordinary.ratingSettledAt).toBe(subsequent.toISOString());
      vi.setSystemTime(cleared);
      const inv = [...store.investigations.values()].find(i=>i.matchId===held.id)!;
      store.resolveInvestigation(mod.id,inv.id,'cleared','Legitimate game');
      expect(held.completedAt).toBe(initial.toISOString());
      expect(held.ratingSettledAt).toBe(cleared.toISOString());
      const history = store.getRatingHistoryForUser(a.id);
      expect(history.series.blitz.map(p=>[p.matchId,p.timestamp,p.rating])).toEqual([
        [ordinary.id,subsequent.toISOString(),Math.round(ordinary.whiteRatingAfter!)],
        [held.id,cleared.toISOString(),Math.round(held.whiteRatingAfter!)],
      ]);
      expect(history.currentRatings.blitz).toBe(history.series.blitz.at(-1)?.rating);
      const restored = new AscendraStore(store.config);
      hydrateStoreFromPayload(restored,structuredClone(serializeStorePayload(store)));
      expect(restored.getRatingHistoryForUser(a.id)).toEqual(history);
      // The public aggregate is still privacy-preserving on the settlement day.
      restored.profiles.get(b.id)!.privacySettings!.showRecentGames = false;
      expect(restored.getRatingHistoryForUser(a.id,null).series.blitz.at(-1)).toEqual({
        timestamp:cleared.toISOString().slice(0,10),rating:Math.round(held.whiteRatingAfter!),source:'daily_aggregate',
      });
      // Legacy snapshots without the explicit timestamp use matching reward evidence.
      delete restored.matches.get(held.id)!.ratingSettledAt;
      delete restored.matches.get(ordinary.id)!.ratingSettledAt;
      expect(restored.getRatingHistoryForUser(a.id)).toEqual(history);
      // If no matching reward transaction exists, the fully-cleared linked case
      // still supplies a reliable time for a previously held game.
      restored.xpTransactions.splice(0,restored.xpTransactions.length);
      expect(restored.getRatingHistoryForUser(a.id)).toEqual(history);
    } finally {
      vi.useRealTimers();
    }
  });

  it('records the actual time of a fixed-strength AI rating when a held game is cleared', () => {
    vi.useFakeTimers({toFake:['Date']});
    try {
      vi.setSystemTime(initial);
      const {store,a,b,mod} = setup();
      store.config.economy.antiFarming.repeatedQuickLossCountThreshold=1;
      const ai = [...store.aiIdentities.values()].find(i=>Math.abs(i.calibratedStrengthElo-1200)<30)!;
      const m = store.createOnlineAiMatch({mode:'ranked_online',timeCategory:'blitz',timeControlLabel:'3+0',initialSeconds:180,incrementSeconds:0,humanUserId:a.id,aiIdentityId:ai.id,color:'white',requireReadiness:false});
      store.applyOnlineMove(m.id,a.id,'e2e4');
      store.applyOnlineAiMove(m.id,1,'e7e5');
      store.resignOnlineMatch(m.id,a.id);
      expect(m.fairPlayStatus).toBe('pending_verification');
      vi.setSystemTime(subsequent);
      store.config.economy.antiFarming.repeatedQuickLossCountThreshold=3;
      const ordinary = playHuman(store,a.id,b.id);
      vi.setSystemTime(cleared);
      const inv = [...store.investigations.values()].find(i=>i.matchId===m.id)!;
      store.resolveInvestigation(mod.id,inv.id,'cleared','Legitimate game');
      expect(m.ratingSettledAt).toBe(cleared.toISOString());
      expect(m.completedAt).toBe(initial.toISOString());
      expect(store.getRatingHistoryForUser(a.id).series.blitz.map(p=>p.matchId)).toEqual([ordinary.id,m.id]);
      expect(store.getRatingHistoryForUser(a.id).series.blitz.at(-1)?.rating).toBe(Math.round(store.getCategoryRating(a.id,'blitz').rating));
    } finally {
      vi.useRealTimers();
    }
  });
});
