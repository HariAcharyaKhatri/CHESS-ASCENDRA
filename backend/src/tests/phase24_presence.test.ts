import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';

describe('social presence', () => {
  it('ignores a resumable practice record while preserving actual competitive presence', () => {
    const store = new AscendraStore(structuredClone(loadConfig()));
    const a = store.createUser({username:'QaPresentAlice',email:'qapresenta@example.test',password:'StrongPassword123!'});
    const b = store.createUser({username:'QaPresentBob',email:'qapresentb@example.test',password:'StrongPassword123!'});
    store.onlinePresence.add(a.id);
    const m = store.createOnlineMatch({mode:'casual_online',timeCategory:'rapid',timeControlLabel:'10+0',
      initialSeconds:600,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    expect(store.getPresence(a.id,b.id).status).toBe('in_game');
    store.matches.set(m.id,{...m,mode:'bot_practice',blackUserId:null});
    expect(store.getPresence(a.id,b.id).status).toBe('online');
    expect(store.getPresence(a.id,b.id).online).toBe(true);
  });
});
