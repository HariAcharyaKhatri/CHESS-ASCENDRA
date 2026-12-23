# Chess Ascendra — Reward Economy

Source of truth: [`config/reward_economy.v1.json`](config/reward_economy.v1.json) and [`config/progression_gates.v1.json`](config/progression_gates.v1.json).

All currency calculations use **exact integer arithmetic** on the authoritative backend and are recorded in immutable append-only ledgers (`xp_transactions` and `ap_transactions`).

## Online Rewards (Initial Configurable Defaults)

| Time Category | Win XP | Draw XP | Loss XP Range | Win AP | Draw AP | Loss AP |
|---|---:|---:|---:|---:|---:|---:|
| Bullet (`1+0`, `1+1`, `2+1`) | 60 | 30 | 10–25 | 20 | 0 | 0 |
| Blitz (`3+0`, `3+2`, `5+0`, `5+3`) | 100 | 50 | 15–40 | 40 | 0 | 0 |
| Rapid (`10+0`, `10+5`, `15+10`) | 200 | 100 | 30–80 | 80 | 0 | 0 |
| Classical (`30+0`, `30+20`, `60+0`) | 350 | 175 | 50–140 | 150 | 0 | 0 |

## Player Level Curve

- `XP` is **non-spendable** and never imposes a maximum level.
- Cumulative XP required for Level `L`: `100 * (L - 1) * L / 2` (Level 1 = 0 XP, Level 2 = 100 XP, Level 3 = 300 XP, Level 10 = 4,500 XP, Level 50 = 122,500 XP).

## Bot Conquest Rewards & Anti-Farming Decay

- Base scaling: `eloFactor = max(1, targetElo / 400)`.
- First campaign defeat grants `2.0x` milestone multiplier.
- Repeat wins against an already-owned army apply anti-farming decay after 3 full-reward wins (`0.25x`, floored at `0.10x`), keeping progression rewarding without enabling weak-Bot AP farming.
- **Practice Mode, Pass & Play, Casual Friend games, and Gate-Locked Practice Bot games award ZERO XP, ZERO AP, and ZERO conquest/veteran progress.**

## Performance Bonus Factors (Capped at +35%)

- Opponent strength delta (for wins/draws against equal or stronger opposition)
- Meaningful game length & material/complexity engagement (never raw accuracy or engine correlation alone)
- Genuine comeback detection
- Legitimate completion (checkmate / stalemate / justified resignation)

A genuine early checkmate (e.g., Fool's Mate / Scholar's Mate) remains fully reward-eligible. Repeated suspicious instant resignations trigger anti-farming holds rather than global short-game bans.

## No Pay-to-Win Policy

- All 27 Fantasy Armies are obtainable solely through gameplay (Conquest, AP earned in play, or Online Veteran).
- Direct real-money purchases of armies, ELO, ranked wins, conquest victories, or Fair Play exemptions are prohibited.
