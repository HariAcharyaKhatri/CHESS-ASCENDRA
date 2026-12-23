"""Validate the Chess Ascendra owner asset pack with Python 3.9+ and no dependencies."""
import argparse
import hashlib
import json
import sys
from collections import Counter
from pathlib import Path, PurePosixPath

ROOT = Path(__file__).resolve().parents[1]
BASE = 'assets/chess/armies/kingdoms_v1/'
ROLES = set('KQRBNP')
CODES = {color + role for color in 'wb' for role in ROLES}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def load_json(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def check_pack(registry):
    folder = ROOT / 'app' / BASE
    check(folder.is_dir(), f'Missing pack directory {folder}')
    checksums = {}
    checksum_path = ROOT / 'tools/kingdoms_v1.sha256'
    for line in checksum_path.read_text(encoding='utf-8').splitlines():
        digest, name = line.split('  ', 1)
        check(name.startswith('app/' + BASE) and '..' not in PurePosixPath(name).parts and '\\' not in name, f'Invalid path {name}')
        check(name not in checksums, f'Duplicate {name}')
        checksums[name] = digest
    paths = list(folder.rglob('*'))
    check(not any(p.is_symlink() for p in paths), 'The asset pack may not contain links')
    files = {p.relative_to(ROOT).as_posix() for p in paths if p.is_file()}
    check(files == set(checksums), 'Files missing or unexpected in pack: ' + str(sorted(files ^ set(checksums))[:10]))
    counts = Counter(PurePosixPath(name).suffix for name in files)
    check(counts == {'.mp3': 196, '.png': 40, '.webp': 27, '.json': 1}, f'Unexpected counts {counts}')
    for name in sorted(files):
        data = (ROOT / name).read_bytes()
        if name.endswith('.json'):
            data = data.replace(b'\r\n', b'\n')
        check(hashlib.sha256(data).hexdigest() == checksums[name], 'Content mismatch for ' + name)

    man = load_json(folder / 'manifest.json')
    check(man['version'] == 1, 'Expected pack version 1')
    used = {'app/' + BASE + 'manifest.json'}

    def use(key, prefix, ext):
        target = 'app/' + key
        check(key.startswith(BASE + prefix + '/') and key.endswith(ext) and target in files, 'Missing or invalid asset ' + key)
        check(target not in used, 'Duplicate asset reference ' + key)
        used.add(target)

    atlas = man['atlas']
    check((atlas['width'], atlas['height'], atlas['cellSize']) == (1086, 1448, 362), 'Unexpected cell geometry')
    check(set(atlas['frames']) == CODES, 'Missing frame IDs')
    order = 'wK wQ wR wB wN wP bK bQ bR bB bN bP'.split()
    check(atlas['order'] == order, 'Unexpected order')
    for i, code in enumerate(order):
        frame = atlas['frames'][code]
        check(frame == dict(x=i % 3 * 362, y=i // 3 * 362, w=362, h=362), 'Invalid frame ' + code)

    bots, player = man['bots'], man['player']
    check(len(bots) == 27 and player['armyId'] == 'starlight', 'Expected 27 campaign armies and the Starlight player set')
    check(len({a['armyId'] for a in bots + [player]}) == 28, 'Duplicate army ID')
    check(len({b['botId'] for b in bots}) == 27, 'Duplicate bot ID')
    if registry:
        reference = load_json(registry)['bots']
        wanted = [(b['id'], b['armyId'], b['kingName'], b['armyName'], b['targetElo']) for b in reference]
        actual = [(b['botId'], b['armyId'], b['name'], b['armyName'], b['targetElo']) for b in bots]
        check(actual == wanted, 'Pack does not match the game registry in identity, order, name or ELO')
    for entry in bots + [player]:
        aid = entry['armyId']
        check(set(entry['pieces']) == ROLES, 'Incomplete roles ' + aid)
        use(entry['avatar'], 'avatars', '/' + aid + '.png')
        clips = entry['sound']['clips']
        check(set(clips) == ROLES | {'select'}, 'Incomplete sound map ' + aid)
        for cue, item in clips.items():
            use(item['asset'], 'sfx', '/' + aid + '_' + cue + '.mp3')
        if aid == 'starlight':
            check(set(entry['images']) == CODES, 'Missing Starlight images')
            for code, key in entry['images'].items():
                use(key, 'starlight', '/' + code + '.png')
        else:
            use(entry['sheet'], 'sheets', '/' + aid + '.webp')
    check(files == used, 'Unreferenced files in the pack')
    print('PASS | 27 sheets, 324 bot frames, 12 Starlight PNGs, 28 avatars, 196 MP3s, 264 files verified')
    print('Registry matched: ' + str(registry) if registry else 'Pack only. Add --registry to verify the game registry.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--registry', type=Path, help='Path to config/bot_army_registry.v1.json')
    args = parser.parse_args()
    try:
        check_pack(args.registry)
    except (ValueError, KeyError, TypeError, OSError, AttributeError) as exc:
        print(f'FAIL | {exc}', file=sys.stderr)
        sys.exit(1)
