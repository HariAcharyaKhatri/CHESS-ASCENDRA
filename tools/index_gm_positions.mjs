// Convert observed SAN prefixes to position keys, merging transpositions.
// Run after build_gm_repertoire.py has written the intermediate tables.
import { createRequire } from 'node:module';
import { readFileSync, writeFileSync } from 'node:fs';
const require = createRequire(new URL('../web/package.json', import.meta.url));
const { Chess } = require('chess.js');
const source = JSON.parse(readFileSync(new URL('../web/src/data/gmOpenings.json', import.meta.url)));
const keys = new Map();
function positionKey(prefix) {
  if (keys.has(prefix)) return keys.get(prefix);
  try {
    const chess = new Chess();
    if (prefix) for (const san of prefix.split(' ')) chess.move(san);
    // EP is intentionally omitted: candidates are legality-checked at runtime.
    const key = chess.fen().split(' ').slice(0, 3).join(' ');
    keys.set(prefix, key); return key;
  } catch { keys.set(prefix, null); return null; }
}
let skipped = 0;
for (const player of Object.values(source)) {
  const positions = new Map();
  for (const [prefix, moves] of Object.entries(player.lines)) {
    const key = positionKey(prefix);
    if (!key) { skipped++; continue; }
    const counts = positions.get(key) ?? new Map();
    for (const [san, n] of moves) counts.set(san, (counts.get(san) ?? 0) + n);
    positions.set(key, counts);
  }
  player.lines = Object.fromEntries([...positions].map(([key, counts]) => [
    key, [...counts].sort((a,b) => b[1]-a[1] || a[0].localeCompare(b[0])).slice(0,3)
  ]));
}
const json = JSON.stringify(source) + '\n';
for (const path of ['../web/src/data/gmOpenings.json','../app/assets/config/gm_openings.json'])
  writeFileSync(new URL(path, import.meta.url), json);
console.log('Indexed', keys.size, 'prefixes;', skipped, 'invalid prefixes skipped');
