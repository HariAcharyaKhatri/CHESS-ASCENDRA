import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';

const read = (rel: string) => fs.readFileSync(path.resolve(process.cwd(), rel), 'utf-8');

describe('Phase 9 Multiplayer Color/Time Sync, MoveList Spacing, Clean Review & Profile', () => {
  it('fixes MoveList CSS so sparse rows stay top-aligned at fixed 30px height', () => {
    const css = read('src/styles/theme.css');
    expect(css).toContain('grid-auto-rows: 30px');
    expect(css).toContain('align-content: start');
    expect(css).toContain('height: 30px');

    const ml = read('src/components/MoveList.tsx');
    expect(ml).toContain('pinnedBottomRef');
    expect(ml).toContain('autoFollowLatest');
  });

  it('derives player color strictly from server whitePlayerId/blackPlayerId without white fallback', () => {
    const play = read('src/pages/PlayOnlinePage.tsx');
    expect(play).toContain('deriveColor');
    expect(play).toContain('whitePlayerId');
    expect(play).toContain('blackPlayerId');
    expect(play).toContain("'fetching_match'");
    expect(play).toContain('lastRevisionRef');
    expect(play).toContain('readySentKeyRef');
    expect(play).not.toContain("if (!match || !user) return 'white'");
  });

  it('removes all developer controls from GameReviewPage while keeping AnalysisPage intact', () => {
    const rev = read('src/pages/GameReviewPage.tsx');
    expect(rev).not.toContain('Process Now');
    expect(rev).not.toContain('Pending Automatic Analysis Jobs');
    expect(rev).not.toContain('Upload .pgn');
    expect(rev).not.toContain('Quick (Lite)');
    expect(rev).not.toContain('<textarea');
    expect(rev).toContain('Preparing your Game Review');
    expect(rev).toContain('Start Review');

    const analysis = read('src/pages/AnalysisPage.tsx');
    expect(analysis).toContain('Upload .pgn');
    expect(analysis).toContain('Load FEN');
  });

  it('adds professional Profile header, Edit Profile modal, bio, and avatar sync', () => {
    const prof = read('src/pages/ProfilesAndHistoryPages.tsx');
    expect(prof).toContain('Edit Profile');
    expect(prof).toContain('AvatarUploadModal');
    expect(prof).toContain('Online Game Statistics');
    expect(prof).toContain('Competitive Ratings');
    expect(prof).toContain('profile-hero');
  });
});
