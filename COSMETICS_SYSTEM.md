# Chess Ascendra — Cosmetics & Standard Defaults System

## Default Classic Appearance
Every new player starts with **Standard Classic** across **all game modes** (Computer Campaign, Practice, Ranked Online, Casual Online, Play with Friends, Pass & Play, and Puzzles):
- **My Chess Pieces:** `standard`
- **Opponent Chess Pieces:** `standard`
- **Chessboard Theme:** `standard`
- **Profile Avatar:** `standard` (White King)
- **Profile Background:** `standard`
- **Avatar Frame:** `frame_standard`
- **Gameplay Sound Pack:** `standard` (`assets/audio/standard/*.wav`)
- **Move Animation:** `anim_move_smooth` (240 ms base)
- **Victory Animation:** `anim_victory_standard`

Challenging a campaign Bot displays its King portrait, Kingdom lore, personality, story, and challenge preview, **without** automatically overriding the chessboard or piece sets with that Bot's fantasy theme.

## 9 Independent Customization Settings
Accessible from **Cosmetics Studio** (`Profile -> Customize`, `Settings -> Cosmetics Studio`, and `Online -> Appearance & Voice`):
1. **My Chess Pieces** (`equippedPieceSetId`)
2. **Opponent Chess Pieces** (`opponentPieceSetId`)
3. **Chessboard Theme** (`equippedBoardThemeId`)
4. **Profile Avatar** (`avatarArmyId`, `avatarPieceColor`, `avatarPieceRole` — all 12 piece variants per eligible army)
5. **Profile Background** (`profileBackgroundId`)
6. **Avatar Frame** (`avatarFrameId`)
7. **Gameplay Sound Pack** (`soundPackId` — independently drives player move sounds so e.g. `My: Sprout Slimes`, `Opponent: Standard`, `Board: Desert Jackals`, `Sound: Sahir` plays Sahir clips!)
8. **Move Animation** (`anim_move_smooth`, `anim_move_fast`, `anim_move_instant`)
9. **Victory Animation** (`anim_victory_standard`, `anim_victory_subtle`, `anim_victory_royal`)

A **Reset to Classic** action restores every cosmetic slot to Standard Classic while preserving unlocked armies, Relic tier, and title.

## Starlight Starter & Collection Integrity
- `starlight` (Jelly Slimes) remains a **free optional appearance**, separate from the 27 collectible armies.
- New player collection progress remains **`0/27`**.
- Unlocking any of the 27 campaign armies grants access to its cosmetics without automatically equipping them.
- Locked armies can be **previewed** in Cosmetics Studio, but equipping them is rejected until unlocked.
- All 336 fantasy piece variants (27 armies + Starlight), 28 avatars, 196 MP3 clips, and 13 standard WAV files remain preserved on disk.

## Careful Legacy Migration
`AppStateNotifier._hydrateFromLocalDb` performs a one-time migration (`cosmeticsSchemaVersion: 2`):
- If an older save had `cosmeticsSchemaVersion < 2`, `cosmeticsUserCustomized == false`, and matched the exact untouched automatic Starlight starter default (`avatarArmyId == 'starlight'`, `equippedPieceSetId == 'starlight'`, `soundPackId == 'starlight'`, `opponentPieceSetId == 'standard'`, `equippedBoardThemeId == 'standard'`), it migrates cleanly to `EquippedCosmetics.classic` while keeping the player's Relic, title, and unlocked armies.
- Any save with `cosmeticsUserCustomized == true` or custom mix-and-match choices is preserved verbatim.
