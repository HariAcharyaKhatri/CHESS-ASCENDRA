import { beforeEach, describe, expect, it } from 'vitest';
import { loadRecentTimeControls, rememberRecentTimeControl } from '../utils/playPrefs';
const rapid = { label: '10+0', category: 'rapid' as const, initialSeconds: 600, incrementSeconds: 0 };
const blitz = { label: '3+2', category: 'blitz' as const, initialSeconds: 180, incrementSeconds: 2 };
describe('recent online time controls', () => {
  beforeEach(() => localStorage.clear());
  it('keeps three unique controls in most recently played order', () => {
    rememberRecentTimeControl('a', rapid);
    rememberRecentTimeControl('a', blitz);
    rememberRecentTimeControl('a', rapid);
    expect(loadRecentTimeControls('a').map(x => x.label)).toEqual(['10+0', '3+2', '2+1']);
    expect(loadRecentTimeControls('b').map(x => x.label)).toEqual(['2+1', '10+0', '5+0']);
  });
  it('ignores malformed stored values', () => {
    localStorage.setItem('ascendra_recent_time_controls_v1:a', '[null,{"initialSeconds":-1,"incrementSeconds":0}]');
    expect(loadRecentTimeControls('a')).toHaveLength(3);
  });
});
