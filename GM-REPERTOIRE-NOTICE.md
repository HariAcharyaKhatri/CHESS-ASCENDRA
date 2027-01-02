# Grandmaster opening frequency tables

The bundled frequency tables are derived from the Lichess broadcast database:
https://database.lichess.org/broadcast/ (2020–2021, plus selected 2022–2026 monthly exports in this sample).
Lichess publishes broadcast games under CC BY-SA 4.0:
https://creativecommons.org/licenses/by-sa/4.0/

The tables are an adaptation, distributed under CC BY-SA 4.0. Changes: filtered
to roster players, deduplicated, removed annotations, counted the first 12 plies
by player and colour, merged transpositions by position, and retained up to three continuations per position.
These are sample frequencies, not lifetime statistics or a claim of endorsement.
Player identification uses FIDE IDs where present, otherwise unique normalized
roster names. Positions without a matching observed line fall back to engine
play. No complete games or commentary are bundled. Source monthly archives:
https://database.lichess.org/broadcast/
Rebuild with tools/build_gm_repertoire.py and the corresponding zstd exports. The build also requires the repository web dependencies (chess.js) and runs tools/index_gm_positions.mjs.

Input files used: all 2020 months; 2021-01 through 2021-05 and 2021-10; 2022-06, 2023-06, 2024-06, 2025-06, 2026-06 and 2026-11.
