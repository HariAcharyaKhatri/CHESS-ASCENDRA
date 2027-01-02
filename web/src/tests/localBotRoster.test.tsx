import { describe, expect, it } from 'vitest';
import roster from '../data/localBotRoster.json';

describe('bundled local bot roster', () => {
  it('contains 50 unique opponents and keeps the owner target separate', () => {
    expect(roster).toHaveLength(50);
    expect(new Set(roster.map(b => b.id)).size).toBe(50);
    expect(roster[0]).toMatchObject({ kingName: 'Hari Khatri', targetElo: 1600, countryCode: 'IN' });
    expect(roster.filter(b => b.countryCode === 'IN' && b.kingName !== 'Hari Khatri' && b.id !== 'local-narendra-modi').every(b => b.targetElo === 400)).toBe(true);
    expect(new Set(roster.filter(b => b.countryCode !== 'IN').map(b => b.targetElo)).size).toBeGreaterThan(5);
    expect(roster.at(-1)).toMatchObject({ id: 'local-narendra-modi', targetElo: 3200 });
    expect(roster.filter(b => b.countryCode === 'IN').map(b => b.kingName)).toEqual([
      'Hari Khatri', 'Krishna Kunal V', 'Kajal Khatri', 'Manish Rana', 'Devprakash',
      'Aftab', 'Alfez', 'Ayesha', 'Kuldeep', 'Narendra Modi',
    ]);
    expect(roster.every(b => /^[A-Z]{2}$/.test(b.countryCode))).toBe(true);
  });
});
