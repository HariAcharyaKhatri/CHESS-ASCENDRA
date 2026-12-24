import { describe, expect, it } from 'vitest';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { computeCanonicalPgnHash } from '../../services/reviewSync';

describe('Phase 5 review hash parity & legal XSS safety', () => {
  it('matches backend SHA-256 canonical PGN hash byte-for-byte', async () => {
    const startFen = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';
    const uciMoves = ['e2e4', 'e7e5', 'g1f3', 'b8c6'];
    const expected = createHash('sha256')
      .update(`${startFen.trim()}|${uciMoves.map((m) => m.toLowerCase()).join(' ')}`)
      .digest('hex');
    const actual = await computeCanonicalPgnHash(startFen, uciMoves);
    expect(actual).toBe(expected);
  });

  it('has zero executable dangerouslySetInnerHTML usage in LegalPage', () => {
    const src = fs.readFileSync(path.resolve(__dirname, '../../pages/LegalPage.tsx'), 'utf8');
    const codeOnly = src.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*$/gm, '');
    expect(codeOnly).not.toContain('dangerouslySetInnerHTML');
    expect(codeOnly).not.toContain('innerHTML');
  });
});
