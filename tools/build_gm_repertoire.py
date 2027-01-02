#!/usr/bin/env python3
"""Aggregate *observed* Lichess broadcast opening moves by FIDE ID and side.

Usage: python3 tools/build_gm_repertoire.py /path/to/lichess_db_broadcast_*.pgn.zst
Requires the zstd CLI. Broadcast exports are CC BY-SA 4.0, see GM-REPERTOIRE-NOTICE.md.
Only frequency tables, not game scores or annotations, are shipped.
"""
import collections, json, pathlib, re, subprocess, sys, unicodedata

ROOT = pathlib.Path(__file__).resolve().parents[1]
roster = json.loads((ROOT/'web/src/data/localBotRoster.json').read_text())
ids = {str(p['fideId']) for p in roster if p.get('title') == 'GM' and p.get('fideId')}
def namekey(s):
    s = unicodedata.normalize('NFKD', s).encode('ascii','ignore').decode().lower()
    return tuple(sorted(re.findall(r'[a-z]+', s)))
names = collections.defaultdict(list)
for player in roster:
    if player.get('title') == 'GM' and player.get('fideId'):
        names[namekey(player['kingName'])].append(str(player['fideId']))
def identify(tags, side):
    fide = tags.get(side+'FideId')
    if fide: return fide if fide in ids else None
    matches = names.get(namekey(tags.get(side, '')), [])
    return matches[0] if len(matches) == 1 else None
counts = collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
games = collections.Counter()
seen = set()
tag_re = re.compile(r'^\[(\w+) "(.*)"\]$')
def consume(tags, body):
    if tags.get('Variant', 'Standard') not in ('Standard', 'Chess') or tags.get('Result') not in ('1-0','0-1','1/2-1/2'):
        return
    if tags.get('FEN'): return
    sides = [('w', identify(tags, 'White')), ('b', identify(tags, 'Black'))]
    if not any(i in ids for _, i in sides): return
    # Drop comments and recursive variations, retaining only the main line.
    s = re.sub(r'\{[^}]*\}|;[^\n]*', ' ', body, flags=re.S)
    while '(' in s and ')' in s:
        t = re.sub(r'\([^()]*\)', ' ', s)
        if t == s: break
        s = t
    s = re.sub(r'\$\d+|\d+\.(?:\.\.)?', ' ', s)
    moves = [v.rstrip('!?') for v in s.split()]
    moves = [v for v in moves if v not in ('', '1-0','0-1','1/2-1/2','*')]
    if len(moves) < 2: return
    moves = moves[:12]
    if any(not re.fullmatch(r'(?:O-O(?:-O)?|0-0(?:-0)?|[KQRBN]?[a-h]?[1-8]?x?[a-h][1-8](?:=[QRBN])?)[+#]?', m) for m in moves):
        return
    moves = [m.replace('0','O') for m in moves]
    key = (tags.get('Date'), namekey(tags.get('White','')), namekey(tags.get('Black','')),
           tags.get('Round'), tuple(moves))
    if key in seen: return
    seen.add(key)
    for side, fide in sides:
        if fide not in ids: continue
        games[fide+side] += 1
        for ply, move in enumerate(moves):
            if (ply % 2 == 0) != (side == 'w'): continue
            counts[fide+side][' '.join(moves[:ply])][move] += 1

for name in sorted(sys.argv[1:]):
    p = subprocess.Popen(['zstd','-dc',name], stdout=subprocess.PIPE, text=True, encoding='utf8')
    tags, body = {}, []
    for line in p.stdout:
        line = line.strip()
        m = tag_re.match(line)
        if m:
            if m[1] == 'Event' and tags:
                consume(tags, ' '.join(body)); tags, body = {}, []
            tags[m[1]] = m[2]
        elif line: body.append(line)
    consume(tags, ' '.join(body))
    if p.wait(): raise SystemExit('Failed to decompress '+name)
out = {k: {'games': games[k], 'lines': {h: c.most_common(3) for h,c in sorted(v.items())}}
       for k,v in sorted(counts.items())}
payload = json.dumps(out, ensure_ascii=True, separators=(',', ':'), sort_keys=True)
for target in ('app/assets/config/gm_openings.json','web/src/data/gmOpenings.json'):
    (ROOT/target).write_text(payload+'\n')
print('Players:',len({k[:-1] for k in out}), 'side samples:',sum(games.values()), 'bytes:',len(payload))

# Requires the repository's installed web dependencies (chess.js).
subprocess.run(['node', str(ROOT/'tools/index_gm_positions.mjs')], check=True)
