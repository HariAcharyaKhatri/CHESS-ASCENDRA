# Chess Ascendra — API Documentation

Base URL (local dev): `http://localhost:3000/api/v1`  
Realtime WebSocket: `ws://localhost:3000` (Socket.IO)

## REST Endpoints

### Health & Config
- `GET /health` — Server, version, and dependency status
- `GET /config/registry` — Official 27-bot & army registry (`v1.0.0`)
- `GET /config/economy` — Reward economy & time control config
- `GET /config/progression-gates` — Online gates & Aetherion final boss rules

### Auth
- `POST /auth/register` — Create account (`username`, `email`, `password`)
- `POST /auth/login` — Email/password sign-in returning JWT + profile
- `POST /auth/guest` — Create guest session account
- `POST /auth/firebase` — Verify Firebase ID token (when Firebase Admin credentials are configured)
- `GET /auth/me` — Authenticated user profile, canonical `ratings.overall`, counters, balance. Legacy category fields are read-only compatibility aliases of Overall Elo, not separate competitive pools.

### Users & Profile
- `GET /users/:id` — Public profile & stats
- `GET /users/search?q=<query>` — Username / player ID search

### Bots & Campaign
- `GET /bots` — All 27 bots merged with authenticated player's sequential unlock state, gate status, and practice-only flags
- `GET /bots/:botId` — Detailed bot profile & player record
- `POST /bots/:botId/matches` — Start a server-issued bot match (campaign conquest or practice)
- `POST /bots/:botId/matches/:matchId/complete` — Submit verified bot match completion for server validation, anti-farming check, XP/AP ledger, and sequential unlock

### Armies & Inventory
- `GET /armies` — All 27 collectible armies with 3-path eligibility status
- `POST /armies/:armyId/unlock/currency` — Atomic AP purchase transaction (checks gate & Fair Play; does NOT skip campaign!)
- `POST /armies/:armyId/unlock/veteran` — Verify cumulative ranked games & wins (NO percentage win-rate rule)
- `PUT /armies/:armyId/equip` — Equip an owned army
- `PUT /armies/:armyId/favorite` — Toggle favorite flag

### Matches & Online Play
- `GET /matches` — Match history
- `GET /matches/:matchId` — Full match details, moves, PGN, clocks
- `POST /matches/:matchId/move` — Server-validated move submission (REST fallback alongside Socket.IO)
- `POST /matches/:matchId/resign` — Resign match
- `POST /matches/:matchId/draw` — Offer / accept / decline / claim draw
- `POST /rewards/claim` — Idempotent reward claim using `idempotencyKey`

### Social & Private Rooms
- `GET /friends` / `DELETE /friends/:userId`
- `POST /friends/requests` / `GET /friends/requests` / `POST /friends/requests/:requestId/respond`
- `POST /users/:userId/block`
- `POST /rooms` — Create private room with unique code
- `POST /rooms/:code/join` — Join private room

### Challenges, Achievements, Leaderboards & Tournaments
- `GET /challenges`
- `GET /achievements`
- `GET /leaderboards/overall?category=humans` — Unified competitive leaderboard; excludes banned accounts. Legacy time-category URLs are compatible aliases.
- `GET /tournaments` / `POST /tournaments` / `POST /tournaments/:id/join`

### Fair Play, Reports & Appeals
- `POST /fair-play/reports` — Submit Fair Play report
- `GET /fair-play/investigations` — (Moderator/Admin role) list investigations
- `POST /fair-play/investigations/:id/resolve` — (Moderator/Admin role) clear or sanction (ban, revoke XP/AP/armies, rollback ratings, compensate opponents)
- `POST /fair-play/appeals` — Submit appeal for an account sanction
- `GET /fair-play/appeals/me` — View own appeals

## Socket.IO Events

### Client → Server
- `matchmaking:join` — mode, timeCategory, timeControlLabel, initialSeconds, incrementSeconds, humanOnly, and `serverAi: true` for authoritative AI support.
- `matchmaking:accept_ai` — exact server-issued offerId and aiIdentityId; no client-chosen AI, custom FEN, or outcome.
- `matchmaking:leave`
- `match:join` `{ matchId }`
- `match:move` `{ matchId, uci, clientSentAt }`
- `match:resign` `{ matchId }`
- `match:draw:offer` / `match:draw:respond` `{ matchId, accept }`
- `match:rematch` `{ matchId }`
- `presence:ping`

### Server → Client
- `matchmaking:fallback_ready` — server-issued optional AI offer; AI identity and calibrated fixed strength.
- `matchmaking:matched` — regular server match for both human and authoritative AI; AI matches include `isAi: true`, `aiOpponent`, match ID and participant metadata.
- `match:state` (authoritative FEN, clocks, move list, legal status, turn, connection status)
- `match:moved` (validated move, SAN, UCI, updated clocks)
- `match:ended` (result, reason, rating delta, reward hold status)
- `match:draw:offered`
- `presence:update`
- `error`


## Overall Elo — Phase 11
- Ranked human and server-authorized ranked AI games across all timed formats update the same official `ratings.overall`. AI displayed strength remains fixed. Time controls remain game formats, not separate competitive rating pools.
- Casual, friend, private-room, offline/campaign, practice and aborted matches are unrated. The pre-Phase-11 `POST /ai/matches/complete` legacy replay endpoint can retain unrated history but cannot award competitive rating. Older clients that do not advertise `serverAi` get unrated legacy AI instead.
- Server AI moves use the authoritative clock/game protocol and legal-move engine; clients submit only their own moves. Final rating events wait for durable persistence; fair-play holds defer rating until cleared.
- Match results include authoritative rating before/after/delta for rated games. Save and display only the server values; no local speculative rating.
