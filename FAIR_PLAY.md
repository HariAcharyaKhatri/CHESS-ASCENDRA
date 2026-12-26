# Chess Ascendra — Fair Play & Anti-Cheat Architecture

## Guiding Principles

1. **Statistical Evidence Across Multiple Games:** Never ban or revoke rewards solely for one high-accuracy game, high ELO, or a single engine correlation score.
2. **Privacy Respect:** Zero invasive device surveillance; never scan personal files or unrelated installed apps. Google Play Integrity is treated as an optional advisory signal, never as proof of honesty or cheating.
3. **Human Appealability:** Every sanction supports formal appeal review with auditable enforcement records.
4. **Universal Scope:** Applies to both Ranked Online games and reward-eligible Bot Conquest games.

## Multi-Signal Screening Pipeline

1. **Match Recording:** Complete SAN/UCI move list, per-move elapsed milliseconds, time control, client integrity header (optional), opponent pair metadata, IP/session fingerprint hash.
2. **Preliminary Automated Screening (`backend/src/modules/fairplay/`):**
   - Repeated quick resignations / loss farming
   - Same-opponent high-frequency ranked games (collusion/win-trading)
   - Rating manipulation / sudden sandbagging drops followed by win streaks
   - Mechanical uniform move timing (extremely low coefficient of variation across complex positions)
   - External engine correlation placeholder (MultiPV candidate comparison hook, excluding forced moves and opening theory)
   - Impossible client payloads, replayed match IDs, duplicate reward claim keys
   - Player reports
3. **Reward Hold Workflow:** Suspicious matches transition to `pending_verification`. Rewards remain held (not credited to spendable AP or veteran counters) until reviewed.
4. **Investigation States:** `open` → `screening` → `deep_review` → (`cleared` | `sanctioned`).
5. **Confirmed Engine Cheating Sanctions:**
   - Account status set to `banned`
   - Fraudulently acquired XP and AP reversed via compensating ledger entries
   - Fraudulently acquired army ownership revoked
   - Fraudulent rating gains rolled back and affected opponents compensated
   - Account excluded from competitive leaderboards
   - Full immutable audit log preserved
6. **Appeals:** Players submit appeals through `POST /api/v1/fair-play/appeals` and track status in the app (`Account Appeal` screen).

## Disclaimer

External chess engine assistance cannot be detected with 100% certainty. Chess Ascendra uses layered probabilistic evidence and human review rather than automated single-game bans.


## Phase 11: authoritative ranked AI
Only an accepted server matchmaking offer creates a ranked AI game. Client-supplied replay outcomes are unrated. A server worker controls the bot's expected-ply move, and the bot uses a fixed calibrated strength. Rank matching restricts eligible AI strength and excludes recently played opponents; repeated same-opponent settlement limits, fair-play holds, no parallel competitive games, and a unique durable settlement protect the single Overall Elo pool. Engine/time-out failures of the server bot abort without rating credit. Friend and casual challenges remain unrated.
