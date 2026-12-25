import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';

const read = (rel: string) => fs.readFileSync(path.resolve(process.cwd(), rel), 'utf-8');

describe('Phase 8 Website Multiplayer, Popup, Recovery & Alignment Regressions', () => {
  it('mounts global RealtimeProvider and single non-stacking ChallengePopup across all routes', () => {
    const appSrc = read('src/App.tsx');
    expect(appSrc).toContain('RealtimeProvider');
    expect(appSrc).toContain('ChallengePopup');

    const rtSrc = read('src/services/realtimeContext.tsx');
    expect(rtSrc).toContain("s.on('friend:challenge'");
    expect(rtSrc).toContain("s.on('friend:challenge_accepted'");
    expect(rtSrc).toContain("s.on('friend:challenge_declined'");
    expect(rtSrc).toContain("s.on('friend:challenge_expired'");
    expect(rtSrc).toContain("s.on('match:aborted'");
    expect(rtSrc).toContain('/api/v1/friends/challenges');

    const popSrc = read('src/components/ChallengePopup.tsx');
    expect(popSrc).toContain('8000');
    expect(popSrc).toContain('isInActiveGame');
    expect(popSrc).toContain('challenge-mini-pill');
  });

  it('centers Quick Start Game Review button and restricts recovery card strictly to >= 600s', () => {
    const homeSrc = read('src/pages/HomePage.tsx');
    const reviewLink = homeSrc.slice(homeSrc.indexOf('to="/review"'), homeSrc.indexOf('</Link>', homeSrc.indexOf('to="/review"')));
    expect(reviewLink).not.toContain('space-between');
    expect(homeSrc).toContain('>= 600');
    expect(homeSrc).toContain('Enter Game');
    expect(homeSrc).toContain('waiting_for_players');
  });

  it('uses match:ready handshake, handles match:aborted and opponent disconnect, and avoids duplicate socketRef', () => {
    const playSrc = read('src/pages/PlayOnlinePage.tsx');
    expect(playSrc).toContain("match:ready");
    expect(playSrc).toContain("match:started");
    expect(playSrc).toContain("waiting_for_players");
    expect(playSrc).toContain("match:opponent_disconnected");
    expect(playSrc).toContain("match:opponent_reconnected");
    expect(playSrc).not.toContain('socketRef');

    const socialSrc = read('src/pages/SocialAndRoomsPages.tsx');
    expect(socialSrc).toContain('{ accept: true }');
    expect(socialSrc).toContain('{ accept: false }');
    expect(socialSrc).not.toContain("action: 'accept'");
  });
});
