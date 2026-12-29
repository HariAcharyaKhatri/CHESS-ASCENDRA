import { describe, expect, it } from 'vitest';
import { disconnectDeadline, disconnectSeconds, snapshotDisconnectDeadline } from './disconnectCountdown';

describe('authoritative disconnect countdown', () => {
  it('does not depend on browser wall-clock skew and catches up after skipped ticks', () => {
    const serverNow = 1_800_000_000_000;
    const deadline = disconnectDeadline(serverNow + 120_000, serverNow, 120, 400);
    expect(disconnectSeconds(deadline, 400)).toBe(120);
    expect(disconnectSeconds(deadline, 60_400)).toBe(60);
    expect(disconnectSeconds(deadline, 130_400)).toBe(0);
  });
  it('restores the opponent countdown from resumed state and clears it on reconnect', () => {
    const active = { status:'active', disconnectedBlackAtMs:1_000, disconnectedWhiteAtMs:null,
      disconnectGraceSeconds:120, serverTimestampMs:31_000 };
    expect(disconnectSeconds(snapshotDisconnectDeadline(active,'white',20)!,20)).toBe(90);
    expect(snapshotDisconnectDeadline(active,'black',20)).toBeNull();
    expect(snapshotDisconnectDeadline({...active,disconnectedBlackAtMs:null},'white',20)).toBeNull();
    expect(snapshotDisconnectDeadline({...active,status:'completed'},'white',20)).toBeNull();
    expect(snapshotDisconnectDeadline({status:'active'},'white',20)).toBeUndefined();
  });
});
