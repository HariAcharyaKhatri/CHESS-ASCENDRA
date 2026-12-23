# Chess Ascendra — Third-Party Licenses & Notices

This file documents all bundled assets, libraries, and architectural license obligations. Verify licenses prior to public release.

## Chess Piece Assets (Temporary Standard Placeholders)

- **Set:** `cburnett` SVG chess pieces (`app/assets/chess/standard/{white,black}/*.svg`)
- **Author:** Colin M. L. Burnett (User:Cburnett, Wikimedia Commons / Lichess `lila`)
- **Source:** `https://github.com/lichess-org/lila/tree/master/public/piece/cburnett`
- **License:** Multi-licensed by author; distributed via Lichess under **GNU General Public License v2.0 or later (GPLv2+)** (also available from Wikimedia Commons under CC BY-SA 3.0 / GFDL / BSD variants).
- **Notice:** Preserve attribution to Colin M. L. Burnett. Fantasy armies contain **zero** generated or downloaded third-party artwork.

## Key Android / Dart Dependencies

| Package | License | Purpose |
|---|---|---|
| Flutter / Dart SDK | BSD-3-Clause | UI framework & runtime |
| `flutter_riverpod` | MIT | State management |
| `go_router` | BSD-3-Clause | Declarative navigation |
| `drift` / `drift_flutter` | MIT | Local SQLite persistence |
| `flutter_svg` | MIT | SVG piece rendering |
| `flutter_secure_storage` | BSD-3-Clause | Secure credential storage |
| `dartchess` | **GPL-3.0** | Bitboard chess rules, FEN/PGN/SAN/UCI |
| `http` | BSD-3-Clause | REST HTTP client |
| `socket_io_client` | MIT | Real-time multiplayer WebSockets |
| `audioplayers` | MIT | Android AudioFocus sound playback |
| `shared_preferences` | BSD-3-Clause | Non-sensitive preferences |
| `uuid` | MIT | Local identifiers |

## Audio Assets
- `app/assets/audio/standard/*.wav` (13 files, ~166 KB total): **100% original synthesized sine/harmonic tones** generated programmatically by Chess Ascendra (zero copyrighted external audio). Replaceable per Army under `app/assets/audio/<army_id>/`.

## Bundled Typography (SIL Open Font License 1.1)
- **DM Sans** (`app/assets/fonts/DMSans-Variable.ttf`, `56,344` bytes) — Copyright 2014 The DM Sans Project Authors (`https://github.com/googlefonts/dm-fonts`). Licensed under SIL Open Font License 1.1.
- **Fraunces** (`app/assets/fonts/Fraunces-Variable.ttf`, `72,492` bytes) — Copyright 2018 The Fraunces Project Authors (`https://github.com/undercasetype/Fraunces`). Licensed under SIL Open Font License 1.1.
- Full license text bundled in `app/assets/fonts/OFL_LICENSES.txt` (`9,088` bytes). Devanagari script renders via Android system fallback (`Noto Sans Devanagari`).

> **IMPORTANT GPL-3.0 NOTICE:** `dartchess` is licensed under **GPL-3.0**. Stockfish (when integrated via the modular `StockfishUciAdapter` / native binary in a distributed Android build) is also **GPL-3.0**. Public distribution of an APK/AAB linking GPL-3.0 code carries GPL-3.0 copyleft obligations for the combined work unless replaced by a permissively licensed chess rules library (e.g., MIT/BSD) and/or keeping Stockfish strictly server-side behind a separate network process. Review with legal counsel before store publication.

## Key Backend Dependencies

| Package | License | Purpose |
|---|---|---|
| `express` | MIT | HTTP API framework |
| `socket.io` | MIT | Real-time multiplayer WebSockets |
| `pg` | MIT | PostgreSQL driver |
| `ioredis` | MIT | Redis driver (queues/locks/presence) |
| `chess.js` | BSD-2-Clause | Server-side chess rules validation |
| `zod` | MIT | Input validation |
| `helmet` / `cors` | MIT | Security headers / CORS |
| `jsonwebtoken` | MIT | Token verification/signing |
| `firebase-admin` (optional adapter) | Apache-2.0 | Firebase Auth / FCM |

## Chess Engine / Model Notices

- **Stockfish:** GPL-3.0 (not bundled binary yet; modular UCI adapter provided).
- **Maia Chess:** MIT/AGPL-check per specific weight release before bundling (modular ONNX adapter interface retained; no external weights downloaded automatically).
