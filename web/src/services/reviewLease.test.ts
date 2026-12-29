import { describe, expect, it } from 'vitest';
import { reviewLeaseDeadline } from './reviewLease';

describe('monotonic background review leases', () => {
  it('uses server-relative time and deducts claim round-trip latency', () => {
    const server = 1_000_000;
    const expires = new Date(server + 180_000).toISOString();
    const deadline = reviewLeaseDeadline(500, 180_000, server, expires);
    expect(deadline).toBe(180_500);
    expect(deadline - 2_500).toBe(178_000);
  });

  it('expires promptly if the server has already exhausted the lease', () => {
    expect(reviewLeaseDeadline(500, 180_000, 1_000_000,
      new Date(999_999).toISOString())).toBe(500);
    expect(reviewLeaseDeadline(500, 180_000, 1_000_000,
      'invalid')).toBe(500);
  });

  it('caps long durations and supports old servers without wall-clock arithmetic', () => {
    const expires = new Date(1_000_000 + 600_000).toISOString();
    expect(reviewLeaseDeadline(500, 180_000, 1_000_000, expires)).toBe(180_500);
    expect(reviewLeaseDeadline(500, 180_000, undefined, expires)).toBe(180_500);
  });
});
