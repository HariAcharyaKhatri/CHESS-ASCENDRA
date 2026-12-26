import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { generateAiPopulation } from '../modules/ai/aiPopulation.js';
import { getCountryByCode } from '../modules/ai/countryCatalog.js';
import { hydrateStoreFromPayload, serializeStorePayload } from '../database/postgresPersistence.js';

describe('fictional AI roster flag consistency', () => {
  it('assigns the Indian flag to explicitly Indian family pools instead of random countries', () => {
    const roster = generateAiPopulation();
    expect(roster).toHaveLength(220);
    expect(new Set(roster.map(ai => ai.id)).size).toBe(220);
    const indianFamilies = new Set(['Khanna', 'Bhatt', 'Tiwari', 'Choudhary', 'Pandey', 'Iyer', 'Menon', 'Reddy', 'Bose', 'Das']);
    const indian = roster.filter(ai => indianFamilies.has(ai.displayName.split(' ').at(-1)!));
    expect(indian.length).toBeGreaterThan(100);
    for (const ai of indian) {
      expect(ai.countryCode, ai.displayName).toBe('IN');
      expect(ai.countryFlag, ai.displayName).toBe(getCountryByCode('IN').flag);
    }
    expect(roster.find(ai => ai.displayName === 'Lin Tiwari')?.countryCode).toBe('IN');
    // Explicitly assigned international fictional identities remain unchanged.
    expect(roster.find(ai => ai.displayName === 'Kenji Mori')?.countryCode).toBe('JP');
    expect(roster.find(ai => ai.displayName === 'Suman Tamang')?.countryCode).toBe('NP');
    expect(roster.find(ai => ai.displayName === 'Alex Morgan')?.countryCode).toBe('US');
    expect(roster.every(ai => ai.countryFlag === getCountryByCode(ai.countryCode).flag)).toBe(true);
    expect(roster.filter(ai => ai.countryCode === 'IN')).toHaveLength(174);
  });

  it('repairs an existing old snapshot and AI-side match metadata while preserving identity, stats and human country', () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const human = store.createUser({ username: 'FlagsQa', email: 'flags-qa@example.test', password: 'Password123!' });
    const profile = store.profiles.get(human.id)!;
    profile.countryCode = 'NP';
    const ai = [...store.aiIdentities.values()].find(a => a.displayName === 'Lin Tiwari')!;
    // Simulate the old independent-country seed on an already persisted AI.
    ai.countryCode = 'JP';
    ai.countryFlag = getCountryByCode('JP').flag;
    const result = store.completeAiFallbackMatch(human.id, {
      aiIdentityId: ai.id, matchClassification: 'HUMAN_VS_AI_FALLBACK', timeCategory: 'blitz',
      timeControlLabel: '3+2', initialSeconds: 180, incrementSeconds: 2, playerColor: 'white',
      uciMoves: ['e2e4','e7e5','d1h5','b8c6','f1c4','g8f6','h5f7'],
      terminationReason: 'checkmate', declaredResult: 'win', idempotencyKey: 'legacy-ai-flag-001',
    });
    expect(result.match).not.toBeNull();
    const oldMatch = result.match!;
    expect(oldMatch.blackCountryCode).toBe('JP');
    expect(oldMatch.whiteCountryCode).toBe('NP');
    const before = JSON.parse(JSON.stringify(ai));
    const payload = JSON.parse(JSON.stringify(serializeStorePayload(store)));
    const restored = new AscendraStore(cfg);
    hydrateStoreFromPayload(restored, payload);
    const corrected = restored.aiIdentities.get(ai.id)!;
    expect(corrected).toEqual({...before, countryCode: 'IN', countryFlag: getCountryByCode('IN').flag});
    expect(restored.aiIdentities.size).toBe(store.aiIdentities.size);
    const match = restored.matches.get(oldMatch.id)!;
    expect(match.whiteCountryCode).toBe('NP');
    expect(match.blackCountryCode).toBe('IN');
    expect(restored.getMatchParticipantsMeta(match).black.countryFlag).toBe(getCountryByCode('IN').flag);
    expect(restored.getAiOpponentProfile(ai.id).countryCode).toBe('IN');
    expect(restored.profiles.get(human.id)?.countryCode).toBe('NP');
    expect(restored.aiRatingHistory.length).toBe(store.aiRatingHistory.length);
    restored.seedAiPopulation();
    expect(restored.aiIdentities.get(ai.id)).toEqual(corrected);
  });
});
