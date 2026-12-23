# Chess Ascendra — Player Relic System

Source of truth: [`config/relics.v1.json`](config/relics.v1.json) and [`app/lib/domain/relics/relic_system.dart`](app/lib/domain/relics/relic_system.dart).

Relics are **permanent achievement-based cosmetic badges** representing cumulative **verified Ranked Online Wins** — NOT ELO rating and NOT win-rate percentage.

| Verified Ranked Wins | Relic Tier |
|---:|---|
| 0 | Unranked |
| 10 | Bronze Relic |
| 50 | Silver Relic |
| 100 | Golden Relic |
| 250 | Platinum Relic |
| 500 | Diamond Relic |
| 1,000 | Royal Relic |
| 2,000 | Mythic Relic |
| 4,000 | Celestial Relic |
| 10,000 | Ascendant Relic |

## Rules & Guarantees
- Automatic tier eligibility as verified Ranked Online Wins increase; players may equip **any previously unlocked** Relic.
- Displayed cleanly at `16–24 dp` (`RelicBadgeWidget`) beside usernames in online matches, Home lobby, Profiles, and Relic Showcase, with accessible tooltip details.
- Temporary vector diamond crests are used until final Relic artwork is uploaded (`assetPath` field in `relics.v1.json`).
- **Zero gameplay advantage.**
- Fraudulent wins do not count; confirmed cheating revokes fraudulently earned Relics.
- Independent from Army unlock requirements (the final **Celestial Court** Army Veteran path remains **10,000 valid ranked games and 4,000 valid ranked wins**, with no win-rate percentage rule).
