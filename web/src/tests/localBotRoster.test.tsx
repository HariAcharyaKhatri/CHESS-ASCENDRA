import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import roster from '../data/localBotRoster.json';

describe('bundled offline Ascendra-250 bot roster', () => {
  it('contains 250 unique opponents, 100 Indian GMs, and every WebP avatar file on disk', () => {
    expect(roster).toHaveLength(250);
    expect(new Set(roster.map(b => b.id)).size).toBe(250);
    expect(roster.every(b => b.id.startsWith('local-'))).toBe(true);
    expect(roster[0]).toMatchObject({ id: 'local-hari-khatri', kingName: 'Hari Khatri', targetElo: 1600, countryCode: 'IN', hasCrown: true });

    expect(roster.filter(b => b.category === 'Beginner')).toHaveLength(38);
    expect(roster.filter(b => b.category === 'Intermediate')).toHaveLength(39);
    expect(roster.filter(b => b.category === 'Advanced')).toHaveLength(37);
    expect(roster.filter(b => b.category === 'Master')).toHaveLength(35);
    expect(roster.filter(b => b.category === 'Indian GMs')).toHaveLength(100);
    expect(roster.filter(b => b.category === 'Final Boss')).toHaveLength(1);

    const boss = roster.find(b => b.id === 'local-narendra-modi');
    expect(boss).toMatchObject({ targetElo: 3200, displayElo: '∞', isFinalBoss: true });

    const gms = roster.filter(b => 'title' in b && b.title === 'GM');
    expect(gms).toHaveLength(100);
    expect(roster.every(b => /^[A-Z]{2}$/.test(b.countryCode))).toBe(true);

    const publicDir = path.resolve(__dirname, '../../public');
    for (const bot of roster) {
      expect(bot.avatar.startsWith('./bots/') && bot.avatar.endsWith('.webp')).toBe(true);
      const diskPath = path.join(publicDir, bot.avatar.replace(/^\.\//, ''));
      expect(fs.existsSync(diskPath), `Missing ${diskPath}`).toBe(true);
    }
  });
});
