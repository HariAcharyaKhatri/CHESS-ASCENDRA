import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(__dirname, '..');
const outDir = path.join(root, 'public', 'engines');
fs.mkdirSync(outDir, { recursive: true });

// Locate single-thread Stockfish WASM / JS inside node_modules/stockfish (works universally without COOP/COEP!).
const sfDir = path.join(root, 'node_modules', 'stockfish');
const candidates = [
  path.join(sfDir, 'src'),
  path.join(sfDir, 'bin'),
  sfDir,
];

let copied = [];
for (const dir of candidates) {
  if (!fs.existsSync(dir)) continue;
  const files = fs.readdirSync(dir);
  // Prefer compact single-thread lite WASM builds first (best for GitHub Pages & mobile browsers)
  const liteJs = files.find((f) => /stockfish.*lite.*single.*\.js$/i.test(f) && !/\.map$/.test(f))
    || files.find((f) => /stockfish.*single.*\.js$/i.test(f) && !/\.map$/.test(f))
    || files.find((f) => /stockfish.*\.js$/i.test(f) && !/worker/i.test(f) && !/\.map$/.test(f));
  if (liteJs) {
    const base = liteJs.replace(/\.js$/i, '');
    const wasmFile = files.find((f) => f === `${base}.wasm`) || files.find((f) => /lite.*single.*\.wasm$/i.test(f)) || files.find((f) => /\.wasm$/i.test(f));
    fs.copyFileSync(path.join(dir, liteJs), path.join(outDir, 'stockfish.js'));
    copied.push(`stockfish.js <- ${liteJs}`);
    if (wasmFile) {
      // stockfish.js resolves `<basename>.wasm` (i.e. stockfish.wasm) relative to itself.
      fs.copyFileSync(path.join(dir, wasmFile), path.join(outDir, 'stockfish.wasm'));
      copied.push(`stockfish.wasm <- ${wasmFile}`);
    }
    break;
  }
}

// Preserve GPLv3 license notice beside the engine assets.
const licSrc = path.join(sfDir, 'Copying.txt');
if (fs.existsSync(licSrc)) {
  fs.copyFileSync(licSrc, path.join(outDir, 'STOCKFISH_LICENSE.txt'));
}

// Sync shared versioned legal docs from repo config/ into public/config/ if needed.
const cfgOut = path.join(root, 'public', 'config');
fs.mkdirSync(cfgOut, { recursive: true });
const legalSrc = path.resolve(root, '..', 'config', 'legal_documents.v1.json');
if (fs.existsSync(legalSrc)) {
  fs.copyFileSync(legalSrc, path.join(cfgOut, 'legal_documents.v1.json'));
}

console.log('[sync-engines]', copied.length > 0 ? copied.join(', ') : 'No local stockfish bundle matched; check node_modules/stockfish');
