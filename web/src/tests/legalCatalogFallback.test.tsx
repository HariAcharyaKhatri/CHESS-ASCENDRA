import React from 'react';
import { afterEach, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
const mocks = vi.hoisted(() => ({ apiRequest: vi.fn() }));
vi.mock('../services/api', () => mocks);
import { LegalPage } from '../pages/LegalPage';

afterEach(() => { cleanup(); vi.resetAllMocks(); });
function open(doc: string) {
  return render(<MemoryRouter initialEntries={['/legal/' + doc]}>
    <Routes><Route path="/legal/:docType" element={<LegalPage/>}/></Routes>
  </MemoryRouter>);
}
it('shows the bundled privacy policy when the API is down and retries the current version', async () => {
  mocks.apiRequest.mockRejectedValueOnce(new Error('Offline')).mockResolvedValueOnce({
    documents: [{ id: 'privacy-2', docType: 'privacy_policy', title: 'New privacy policy', version: '2.0',
      publicationStatus: 'published', effectiveDate: null, contentMarkdown: 'Current privacy content' }],
  });
  open('privacy_policy');
  expect(await screen.findByText(/policy snapshot shipped/)).toBeTruthy();
  fireEvent.click(screen.getByRole('button', {name:'Retry'}));
  expect(await screen.findByText('Current privacy content')).toBeTruthy();
  expect(screen.queryByText(/policy snapshot shipped/)).toBeNull();
});
it('never displays unrelated terms for an unknown policy route', async () => {
  mocks.apiRequest.mockResolvedValue({documents: []});
  open('unknown-policy');
  expect(await screen.findByText(/This document is not available/)).toBeTruthy();
  expect(screen.queryByText(/Welcome to CHESS ASCENDRA/)).toBeNull();
});
