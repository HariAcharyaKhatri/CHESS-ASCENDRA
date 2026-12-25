import { describe, expect, it } from 'vitest';
import fs from 'node:fs';
import path from 'node:path';
import { countryName } from '../../data/countries';

const src = (rel: string) => fs.readFileSync(path.resolve(__dirname, '../../', rel), 'utf8');

describe('Phase 6 — Navigation, External Imports Removal, Flags & Branding', () => {
  it('resolves ISO country codes to full country names and safe UN fallback', () => {
    expect(countryName('IN')).toBe('India');
    expect(countryName('NP')).toBe('Nepal');
    expect(countryName('US')).toBe('United States');
    expect(countryName('DE')).toBe('Germany');
    expect(countryName('UN')).toBe('International / Unspecified');
    expect(countryName(null)).toBe('International / Unspecified');
  });

  it('keeps legacy /computer route redirected cleanly and omits Play Computer (220 AI)', () => {
    expect(src('pages/HomePage.tsx')).not.toContain('Play Computer');
    expect(src('pages/HomePage.tsx')).not.toContain('220 AI');
    expect(src('pages/PlayOnlinePage.tsx')).not.toContain('Play Computer');
    expect(src('App.tsx')).not.toContain('>/computer<');
    expect(src('App.tsx')).toContain('Navigate to="/bots"');
  });

  it('removes external Chess.com / Lichess username imports from GameReviewPage and AnalysisPage', () => {
    const rev = src('pages/GameReviewPage.tsx');
    const ana = src('pages/AnalysisPage.tsx');
    expect(rev).not.toContain('api.chess.com');
    expect(rev).not.toContain('lichess.org/api/games');
    expect(ana).not.toContain('api.chess.com');
    expect(ana).not.toContain('lichess.org/api/games');
  });

  it('uses symbol-only logo assets across web entrypoints (no logo-full wordmark image)', () => {
    expect(src('App.tsx')).not.toContain('logo-full');
    expect(src('pages/AuthPages.tsx')).not.toContain('logo-full');
    expect(src('pages/DownloadPage.tsx')).not.toContain('logo-full');
    expect(src('pages/HomePage.tsx')).not.toContain('logo-full');
  });
});
