import React from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { DownloadPage } from '../pages/DownloadPage';

const root = 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases';
const asset = (filename: string) => ({ url: root + '/download/v1.0.112/' + filename, sizeBytes: 123, sha256: 'a'.repeat(64) });
const manifest = {
  versionName: '1.0.112', tag: 'v1.0.112', universalVersionCode: 2112, arm64VersionCode: 4112,
  releaseDate: '2026-12-29T00:00:00Z', productionSigned: true, changelog: ['Fixes'],
  assets: { universal: asset('CHESS-ASCENDRA.apk'), arm64: asset('CHESS-ASCENDRA-arm64.apk'), aab: asset('CHESS-ASCENDRA.aab') },
};
const ok = (data: unknown) => ({ ok: true, json: async () => data });

afterEach(() => { cleanup(); vi.unstubAllGlobals(); vi.useRealTimers(); });

describe('Download page manifest states', () => {
  it('does not expose unpinned download links while loading or after failure; retry enables pinned APKs', async () => {
    let finish!: (value: unknown) => void;
    vi.stubGlobal('fetch', vi.fn().mockReturnValueOnce(new Promise(resolve => { finish = resolve; })).mockResolvedValueOnce(ok(manifest)));
    render(<DownloadPage />);
    expect(screen.getByRole('status').textContent).toContain('Loading signed release');
    expect(screen.queryByRole('link', { name: /ARM64 APK/ })).toBeNull();
    await act(async () => finish({ ok: false }));
    expect(screen.getByRole('alert').textContent).toContain('Could not verify');
    expect(within(screen.getByRole('alert')).getByRole('link', { name: 'GitHub Releases' }).getAttribute('href')).toBe(root);
    expect(screen.queryByRole('link', { name: /ARM64 APK/ })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Retry' }));
    await waitFor(() => expect(screen.getByRole('link', { name: /ARM64 APK/ }).getAttribute('href')).toBe(manifest.assets.arm64.url));
    expect(screen.getByRole('link', { name: 'SHA256SUMS.txt' }).getAttribute('href')).toBe(root + '/download/v1.0.112/SHA256SUMS.txt');
  });

  it('does not present unsigned metadata as a signed production release', async () => {
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue(ok({ ...manifest, productionSigned: false })));
    render(<DownloadPage />);
    await screen.findByRole('alert');
    expect(screen.queryByText('v1.0.112')).toBeNull();
    expect(screen.queryByRole('link', { name: /ARM64 APK/ })).toBeNull();
  });

  it('offers retry after a stalled request is aborted', async () => {
    vi.useFakeTimers();
    vi.stubGlobal('fetch', vi.fn((_url: string, init: RequestInit) => new Promise((_resolve, reject) => {
      init.signal?.addEventListener('abort', () => reject(new Error('aborted')), { once: true });
    })));
    render(<DownloadPage />);
    await act(async () => vi.advanceTimersByTimeAsync(12000));
    expect(screen.getByRole('alert')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Retry' })).toBeTruthy();
  });
});
