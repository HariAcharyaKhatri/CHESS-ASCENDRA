import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { MemoryRouter } from 'react-router-dom';
import { Reports } from '../admin/Operations';
import { AdminDesktopNotice } from '../components/AdminDesktopNotice';
import type { AdminRequest } from '../admin/types';

afterEach(cleanup);
const fixture = { items: [], total: 0, investigations: [], appeals: [] };
const begin = (request: ReturnType<typeof vi.fn>) => render(
  <Reports request={request as unknown as AdminRequest} refresh={0}
    openAction={vi.fn()} openPlayer={vi.fn()} ownerId="synthetic-owner" />
);
describe('Admin page loading and responsive notice', () => {
  it('does not show empty records while reports load; real empty states after success', async () => {
    let resolve!: (value: unknown) => void;
    begin(vi.fn((path:string) => path.startsWith('/investigations?') ? Promise.resolve(fixture) : new Promise(r => { resolve = r; })));
    expect(screen.getByText('Loading records...')).toBeTruthy();
    expect(screen.queryByText('0 records')).toBeNull();
    expect(screen.queryByText('No records found')).toBeNull();
    expect(screen.queryByText('No investigations found')).toBeNull();
    expect(screen.queryByText('No appeals found')).toBeNull();
    resolve(fixture);
    await waitFor(() => expect(screen.getByText('0 records')).toBeTruthy());
    expect(screen.getByText('No records found')).toBeTruthy();
    expect(screen.getByText('No investigations found')).toBeTruthy();
    expect(screen.getByText('No appeals found')).toBeTruthy();
  });
  it('shows error rather than empty results, retries and suppresses stale counts immediately on filter changes', async () => {
    let resolve!: (value: unknown) => void;
    let calls=0;
    const request = vi.fn((path:string)=>path.startsWith('/investigations?') ? Promise.resolve(fixture) : ++calls===1 ? Promise.reject(new Error('Fixture offline')) : calls===2 ? Promise.resolve(fixture) : new Promise(r=>{resolve=r;}));
    begin(request);
    await waitFor(() => expect(screen.getByRole('alert').textContent).toContain('Fixture offline'));
    expect(screen.queryByText('No records found')).toBeNull();
    expect(screen.queryByText('No appeals found')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: /retry/i }));
    await waitFor(() => expect(screen.getByText('0 records')).toBeTruthy());
    fireEvent.change(screen.getByLabelText('Report status'), { target: { value: 'open' } });
    expect(screen.queryByText('0 records')).toBeNull();
    expect(screen.queryByText('No investigations found')).toBeNull();
    resolve({ ...fixture, items: [{ id: 'fixture-report', reason: 'test', status: 'open' }], total: 1 });
    await waitFor(() => expect(screen.getByText('1 record')).toBeTruthy());
    expect(screen.getByText('fixture-report')).toBeTruthy();
  });
  it('provides a usable desktop-only notice and return link', () => {
    render(<MemoryRouter><AdminDesktopNotice /></MemoryRouter>);
    expect(screen.getByRole('heading', { name: 'Admin Mode requires a desktop' })).toBeTruthy();
    expect(screen.getByText(/1024 pixels/)).toBeTruthy();
    expect(screen.getByRole('link', { name: 'Back to Player Mode' }).getAttribute('href')).toBe('/');
  });
});
