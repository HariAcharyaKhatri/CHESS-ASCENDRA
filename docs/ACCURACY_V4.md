# Ascendra Accuracy v4

Formula identifier: `ascendra_accuracy_v4`. This is a transparent **Ascendra**
metric, not an exact copy of Chess.com's proprietary CAPS/CAPS2 or the full
Lichess game-accuracy algorithm. It uses Lichess's published win-probability
and per-move curve, with Ascendra's explicitly stated aggregation. The score
is an estimate produced by the selected chess engine, not Elo.

Public methodology:
- https://lichess.org/page/accuracy
- https://support.chess.com/en/articles/8708970-how-is-accuracy-in-analysis-determined

## Independent analysis

For every played ply, replay the entire legal move history, including initial
FEN and side to move. Search best legal root with MultiPV 2. Retain exact
unbounded PVs at each completed depth. If played move is not one of the two
scored legal roots at the highest completed depth, run an independent root
search constrained to the played move (MultiPV 1). Use the deepest common
completed exact depth (minimum 5), rather than comparing unrelated
neighboring-position estimates from different depths. Reset engine with
`ucinewgame` and wait for `readyok` before each search. Never turn a missing
or upper/lower-bound score into a perfect move or substitute a fabricated 0.
The local engine variant and actual comparable depth can differ across
platforms; same evidence yields the same score. Both participants in an online
match can reuse the same independently verified canonical server result.

The shared server uses Stockfish 18 Lite single-thread, Hash 16 MB. Normal
target depth 12 with node cap 40,000 (up to 40 plies), 30,000 (up to 100 plies),
24,000 thereafter. Deeper analysis targets depth 16, node cap 200,000. The
bounded engine may complete fewer depths; the report exposes the actual
comparable min/mean/max depths. On local platforms, engine/model differences
can produce different evaluations even with identical budgets. The
server's one-worker memory/gameplay-priority guard remains in effect.

## Formula (all evaluation inputs are from the mover's perspective)

For a centipawn score `cp`, clamp to [-2000, 2000] for computing win
probability, not for displaying or storing the underlying score:

```
wp = 50 + 50 * (2 / (1 + exp(-0.00368208 * cp)) - 1)
```

A positive exact mate score is 100% and a negative mate score is 0%.
A legally established terminal checkmate is an exact winning move, and
stalemate, insufficient material, fivefold repetition, automatic 75-move
draw, or a valid final threefold/50-move claim has an exact draw score.
Resignation or draw agreement does not manufacture an evaluation. Threefold
repetition and 50 moves are claimable, not automatically terminal.

For each compared best/played move:

```
loss = max(0, wp(best) - wp(played))
moveAccuracy = roundTo1Decimal(clamp(103.1668 * exp(-0.04354 * loss) - 3.1669, 0, 100))
```

A genuinely identical score yields 100; book, brilliant, great or other
teaching classifications do not override accuracy. Forced legal moves have
no alternate choice and score identically when evaluated. For each side,
use every complete rounded move score independently:

```
arithmetic = sum(scores) / count
harmonic = count / sum(1 / max(1, score))
gameAccuracy = roundTo1Decimal((arithmetic + harmonic) / 2)
```

The 1% harmonic floor avoids division by zero. If no scored moves exist,
show unavailable, not zero/100. Samples: +100cp vs 0cp = 66.2; mate+1 vs
0cp = 8.5; 0cp vs mate-1 = 8.5; -500cp vs -1000cp = 60.1; equal +25cp
= 100.0. Scores [100,50,0] aggregate to 26.5.

## Evidence and cache compatibility

Each compact v4 row includes `accuracyInput: {best:{type,value},
played:{type,value}, depth}`, where type is `cp` or signed nonzero `mate`,
both mover perspective. Separate displayed evals remain white perspective.
The backend validates exact canonical UCI sequence, ply numbering, side,
and recomputes every persisted v4 score/aggregate and average/min/max depth.
Client records always remain **unverified**; only the independent server
engine can create a verified shared cached review. Shared cache identity
includes canonical match hash, normal/deeper level, engine/model, formula,
classification version, and evidence validity. Existing legacy records
remain in storage, but cannot satisfy current shared analysis; current
clients request current-formula pending jobs without causing older clients
to automatically loop. The game history, Elo, ratings, XP, fair-play and
other statistics are never altered by accuracy calculation.
