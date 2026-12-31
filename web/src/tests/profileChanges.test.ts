import { describe, expect, it } from 'vitest';
import { changedProfileFields } from '../utils/profileChanges';

describe('profile patch isolation', () => {
  it('sends only edited fields, preserving another device’s newer bio', () => {
    const baseline = { displayName: 'Hari', bio: 'old', countryCode: 'IN' };
    const patch = changedProfileFields({ ...baseline, displayName: 'New name' }, baseline);
    expect(patch).toEqual({ displayName: 'New name' });
    expect({ ...baseline, bio: 'new from phone', ...patch }.bio).toBe('new from phone');
  });
  it('supports clearing a field and omits unchanged fields', () => {
    expect(changedProfileFields({ bio: '', countryCode: 'IN' }, { bio: 'old', countryCode: 'IN' })).toEqual({ bio: '' });
    expect(changedProfileFields({ bio: '' }, { bio: '' })).toEqual({});
  });
});
