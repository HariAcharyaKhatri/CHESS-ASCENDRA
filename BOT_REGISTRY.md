# Chess Ascendra — Official Bot and Army Registry

Source of truth: [`config/bot_army_registry.v1.json`](config/bot_army_registry.v1.json) (`registryVersion: 1.0.0`).  
**Standard Chess Set (`standard`)** is separate from the 27 collectible fantasy armies below.

| # | Bot ID | Target ELO | King | Army Set | Army ID | Tier | Personality | Conquest Wins | Online Gate | AP Price | Vet Games | Vet Wins |
|---:|---|---:|---|---|---|---|---|---:|---:|---:|---:|---:|
| 1 | `bot_mochi_100` | 100 | Mochi | Sprout Slimes | `sprout_slimes` | Novice | Balanced | 1 | 0 | 200 | 10 | 3 |
| 2 | `bot_gobbo_400` | 400 | Gobbo | Goblin Band | `goblin_band` | Novice | Aggressive | 2 | 0 | 500 | 25 | 8 |
| 3 | `bot_piko_500` | 500 | Piko | Mushroom Folk | `mushroom_folk` | Novice | Defensive | 2 | 0 | 1,000 | 50 | 15 |
| 4 | `bot_fang_800` | 800 | Fang | Wolf Pack | `wolf_pack` | Beginner | Tactical | 3 | 0 | 2,000 | 100 | 30 |
| 5 | `bot_ragnar_1000` | 1000 | Ragnar | Viking Bears | `viking_bears` | Beginner | Aggressive | 3 | 0 | 3,500 | 150 | 50 |
| 6 | `bot_nori_1100` | 1100 | Nori | Otter Pirates | `otter_pirates` | Beginner | Gambit-oriented | 3 | 0 | 5,000 | 200 | 70 |
| 7 | `bot_sylvan_1200` | 1200 | Sylvan | Wood Elves | `wood_elves` | Intermediate | Positional | 4 | 0 | 7,500 | 300 | 100 |
| 8 | `bot_sahir_1300` | 1300 | Sahir | Desert Jackals | `desert_jackals` | Intermediate | Tactical | 4 | 0 | 10,000 | 400 | 140 |
| 9 | `bot_brannik_1400` | 1400 | Brannik | Forge Dwarves | `forge_dwarves` | Intermediate | Endgame specialist | 4 | 0 | 12,500 | 500 | 180 |
| 10 | `bot_ignis_1500` | 1500 | Ignis | Fire Salamanders | `fire_salamanders` | Intermediate | Aggressive | 5 | 0 | 15,000 | 600 | 220 |
| 11 | `bot_zephyros_1600` | 1600 | Zephyros | Sky Eagles | `sky_eagles` | Club | Positional | 5 | 10 | 20,000 | 800 | 300 |
| 12 | `bot_kaien_1700` | 1700 | Kaien | Samurai Foxes | `samurai_foxes` | Club | Tactical | 5 | 25 | 25,000 | 1,000 | 400 |
| 13 | `bot_frostveil_1800` | 1800 | Frostveil | Frost Lynxes | `frost_lynxes` | Club | Defensive | 6 | 50 | 35,000 | 1,250 | 500 |
| 14 | `bot_thalor_1900` | 1900 | Thalor | Kraken Fleet | `kraken_fleet` | Advanced | Gambit-oriented | 6 | 75 | 45,000 | 1,500 | 600 |
| 15 | `bot_vesper_2000` | 2000 | Vesper | Vampire Bats | `vampire_bats` | Advanced | Aggressive | 7 | 100 | 60,000 | 2,000 | 800 |
| 16 | `bot_necros_2100` | 2100 | Necros | Undead Legion | `undead_legion` | Expert | Endgame specialist | 7 | 150 | 75,000 | 2,500 | 1,000 |
| 17 | `bot_orrix_2200` | 2200 | Orrix | Crystal Golems | `crystal_golems` | Expert | Positional | 8 | 200 | 90,000 | 3,000 | 1,200 |
| 18 | `bot_surya_2300` | 2300 | Surya | Solar Phoenixes | `solar_phoenixes` | Master | Aggressive | 8 | 300 | 110,000 | 3,500 | 1,400 |
| 19 | `bot_dravion_2400` | 2400 | Dravion | Ancient Dragons | `ancient_dragons` | Master | Balanced | 9 | 400 | 140,000 | 4,000 | 1,600 |
| 20 | `bot_vajrak_2500` | 2500 | Vajrak | Thunder Lions | `thunder_lions` | Grandmaster | Tactical | 9 | 500 | 175,000 | 4,500 | 1,800 |
| 21 | `bot_nyxar_2600` | 2600 | Nyxar | Lunar Hares | `lunar_hares` | Grandmaster | Defensive | 10 | 750 | 210,000 | 5,000 | 2,000 |
| 22 | `bot_azrael_2700` | 2700 | Azrael | Fallen Angels | `fallen_angels` | Grandmaster | Gambit-oriented | 10 | 1,000 | 250,000 | 6,000 | 2,400 |
| 23 | `bot_naagar_2800` | 2800 | Naagar | Serpent Court | `serpent_court` | Mythic | Positional | 12 | 1,250 | 300,000 | 7,000 | 2,800 |
| 24 | `bot_axion_2900` | 2900 | Axion | Automatons | `automatons` | Mythic | Endgame specialist | 12 | 1,500 | 350,000 | 8,000 | 3,200 |
| 25 | `bot_chronos_3000` | 3000 | Chronos | Time Owls | `time_owls` | Ascendant | Balanced | 5 | 2,000 | 400,000 | 9,000 | 3,600 |
| 26 | `bot_umbros_3100` | 3100 | Umbros | Eclipse Panthers | `eclipse_panthers` | Ascendant | Tactical | 4 | 2,500 | 450,000 | 9,500 | 3,800 |
| 27 | `bot_aetherion_3200` | 3200 | Aetherion | Celestial Court | `celestial_court` | Final Boss | Balanced | 3 | 3,000 | 500,000 | 10,000 | 4,000 |

## Final Boss — Aetherion (`bot_aetherion_3200`)

- **Conquest Path (`Godslayer`):** Reach sequentially + ≥ 3,000 valid ranked online games + 3 verified conquest wins + Fair Play pass.
- **Currency Path (`Ascendant`):** ≥ 3,000 valid ranked online games + spend 500,000 AP + Fair Play pass (no defeat required).
- **Veteran Path (`Eternal Veteran`):** ≥ 10,000 valid ranked online games + ≥ 4,000 valid ranked online wins + Fair Play pass (no win-rate percentage rule; 20,000 games / 4,000 wins is eligible).
- **All Three Paths Title:** `Absolute Sovereign`.

## Calibration Disclaimer

Target ELO values represent **difficulty labels**, not empirically certified human FIDE/Lichess ratings, until calibrated through the engine benchmarking harness against reference pools (Stockfish/Maia/baseline opponents).
