# Chess Ascendra — Cosmetics System

Source of truth: [`app/lib/domain/cosmetics/cosmetics_models.dart`](app/lib/domain/cosmetics/cosmetics_models.dart) and [`config/army_themes.v1.json`](config/army_themes.v1.json).

## Ownership vs. Equipped State
- **Army Ownership (`ownedArmies`)** is separate from **Equipped Cosmetics (`EquippedCosmetics`)**.
- Unlocking an Army **never** forces auto-equipping of its pieces, board, avatar, or background.
- Every cosmetic can be **previewed** in **Army Detail** (8 tabs) and **Profile Customization Studio** before equipping.
- Locked cosmetics cannot be equipped (enforced inside `updateCosmetics(...)` and server-side).

## Supported Customizable Slots
1. **Profile Avatar (`avatarArmyId`, `avatarPieceColor`, `avatarPieceRole`):** Any of the **12 piece variants** (White/Black × King/Queen/Rook/Bishop/Knight/Pawn) from Standard or any unlocked Army — independent of the active chessboard set!
2. **Profile Background:** Standard or any unlocked Army theme backdrop.
3. **Avatar Frame:** Procedural border frame themed to the equipped Army.
4. **Equipped Relic:** Any unlocked achievement Relic tier.
5. **Equipped Title:** Unlocked achievement titles (e.g. `Godslayer`, `Ascendant`, `Eternal Veteran`, `Absolute Sovereign`).
6. **Chess Piece Set:** Classic or any unlocked Army (standard SVG fallback active until custom assets are uploaded).
7. **Chessboard Theme:** Classic or any of the 27 Army-themed boards (Campaign defaults to the challenged King's battlefield; High-Contrast accessibility overrides automatically).
8. **Sound Pack / Victory Animation / Promotion Animation:** Bound through `army_themes.v1.json` manifests for seamless future asset drop-in.

## Zero Pay-to-Win
No cosmetic grants movement advantages, extra turns, evaluation hints, or competitive modifiers.
