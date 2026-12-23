# Chess Ascendra — Asset Integration Guide

**CRITICAL POLICY:** Do **not** generate or bundle placeholder fantasy artwork inside `app/assets/chess/armies/`. Until you place your custom artwork there, the app automatically renders the licensed standard `cburnett` SVG set (`app/assets/chess/standard/`) as a fallback for every army.

## Where to Place Your 12 Chess Piece Images per Army

For each of the 27 armies, place **12 files** (6 White, 6 Black) inside:

```text
app/assets/chess/armies/<army_id>/white/
  king.<ext>
  queen.<ext>
  rook.<ext>
  bishop.<ext>
  knight.<ext>
  pawn.<ext>

app/assets/chess/armies/<army_id>/black/
  king.<ext>
  queen.<ext>
  rook.<ext>
  bishop.<ext>
  knight.<ext>
  pawn.<ext>
```

### Supported Formats & Priority

1. `.webp` (highest priority — recommended for crisp transparency + small APK/AAB size)
2. `.png` (recommended 512×512 or 256×256 transparent RGBA)
3. `.svg` (vector; avoid heavy filters/masks for mobile performance)

### Official `<army_id>` Folder Names (All 27)

| ELO | King | Army Name | Directory |
|---:|---|---|---|
| 100 | Mochi | Sprout Slimes | `app/assets/chess/armies/sprout_slimes/` |
| 400 | Gobbo | Goblin Band | `app/assets/chess/armies/goblin_band/` |
| 500 | Piko | Mushroom Folk | `app/assets/chess/armies/mushroom_folk/` |
| 800 | Fang | Wolf Pack | `app/assets/chess/armies/wolf_pack/` |
| 1000 | Ragnar | Viking Bears | `app/assets/chess/armies/viking_bears/` |
| 1100 | Nori | Otter Pirates | `app/assets/chess/armies/otter_pirates/` |
| 1200 | Sylvan | Wood Elves | `app/assets/chess/armies/wood_elves/` |
| 1300 | Sahir | Desert Jackals | `app/assets/chess/armies/desert_jackals/` |
| 1400 | Brannik | Forge Dwarves | `app/assets/chess/armies/forge_dwarves/` |
| 1500 | Ignis | Fire Salamanders | `app/assets/chess/armies/fire_salamanders/` |
| 1600 | Zephyros | Sky Eagles | `app/assets/chess/armies/sky_eagles/` |
| 1700 | Kaien | Samurai Foxes | `app/assets/chess/armies/samurai_foxes/` |
| 1800 | Frostveil | Frost Lynxes | `app/assets/chess/armies/frost_lynxes/` |
| 1900 | Thalor | Kraken Fleet | `app/assets/chess/armies/kraken_fleet/` |
| 2000 | Vesper | Vampire Bats | `app/assets/chess/armies/vampire_bats/` |
| 2100 | Necros | Undead Legion | `app/assets/chess/armies/undead_legion/` |
| 2200 | Orrix | Crystal Golems | `app/assets/chess/armies/crystal_golems/` |
| 2300 | Surya | Solar Phoenixes | `app/assets/chess/armies/solar_phoenixes/` |
| 2400 | Dravion | Ancient Dragons | `app/assets/chess/armies/ancient_dragons/` |
| 2500 | Vajrak | Thunder Lions | `app/assets/chess/armies/thunder_lions/` |
| 2600 | Nyxar | Lunar Hares | `app/assets/chess/armies/lunar_hares/` |
| 2700 | Azrael | Fallen Angels | `app/assets/chess/armies/fallen_angels/` |
| 2800 | Naagar | Serpent Court | `app/assets/chess/armies/serpent_court/` |
| 2900 | Axion | Automatons | `app/assets/chess/armies/automatons/` |
| 3000 | Chronos | Time Owls | `app/assets/chess/armies/time_owls/` |
| 3100 | Umbros | Eclipse Panthers | `app/assets/chess/armies/eclipse_panthers/` |
| 3200 | Aetherion | Celestial Court | `app/assets/chess/armies/celestial_court/` |

## Artwork Specifications

- **Aspect ratio:** 1:1 square canvas (`viewBox` square for SVG, 512×512 px for PNG/WebP).
- **Padding:** ~6–10% safe margin on all sides so tall pieces (King/Queen) align cleanly across squares.
- **Background:** 100% transparent.
- **Visual distinction:** Ensure White and Black pieces stay clearly readable on both light and dark chessboard squares (subtle stroke/rim lighting recommended).
- **Consistency:** Baseline alignment along the bottom safe margin ensures pieces appear grounded on squares.

## Optional Non-Piece Assets (27-Army Theme Manifests Ready)

All 27 armies now have full theme manifests in [`config/army_themes.v1.json`](config/army_themes.v1.json) (mirrored in `app/assets/config/army_themes.v1.json`), mapping:

- **King portraits & thumbnails:** `app/assets/bots/<bot_id>.webp` and `<bot_id>_thumb.webp`
- **Challenge / Profile / Board backgrounds:** `app/assets/boards/<army_id>_challenge_bg.webp`, `<army_id>_profile_bg.webp`, `<army_id>_board_bg.webp`
- **Profile avatar assets:** Uses any of the 12 piece images from `app/assets/chess/armies/<army_id>/{white,black}/`
- **Sound effects:** `app/assets/audio/<army_id>/` (`move.wav`, `capture.wav`, `check.wav`, `promote.wav`, `victory.wav`, `defeat.wav`)
- **Branding icons & logo:** [`config/branding_manifest.v1.json`](config/branding_manifest.v1.json) (Android adaptive XML layers already configured under `app/android/app/src/main/res/`)
- **Relic badges:** [`config/relics.v1.json`](config/relics.v1.json) (`assetPath` field reserved per Relic tier; crisp vector diamond crests displayed until final art is provided)

## Activating Uploaded Assets

1. Drop your 12 files into the target army's `white/` and `black/` folders.
2. Confirm those directories are listed under `flutter.assets` in `app/pubspec.yaml` (all 27 army folders are pre-declared).
3. Update `installed: true` for that army in `app/assets/manifests/armies_manifest.json` (optional — `PieceAssetResolver` also auto-discovers files bundled inside Flutter's `AssetManifest`!).
4. Run `flutter test test/asset_resolver_test.dart` to confirm every piece resolves and missing pieces still fall back safely.
5. Once fantasy assets are installed for production, flip `developmentPlaceholderMode` to `false` in `app/assets/manifests/armies_manifest.json` so the final Classic/Fantasy piece selection rules apply (Classic option available exclusively in Online Mode).

## Fallback Guarantee

- Missing an entire army? All 12 pieces render using `assets/chess/standard/`.
- Missing just one piece (e.g., `black/knight`)? Only that piece falls back to `assets/chess/standard/black/knight.svg`, while the other 11 custom pieces render normally.
- Promotion pickers, captured-piece trays, collection previews, inventory previews, army selectors, and match history all use the exact same `PieceAssetWidget` / `PieceAssetResolver` pipeline.
