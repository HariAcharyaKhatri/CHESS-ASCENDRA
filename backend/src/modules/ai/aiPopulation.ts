import crypto from 'node:crypto';
import type { TimeCategory } from '../../config/index.js';
import type { Glicko2Rating } from '../ratings/glicko2.js';
import { getCountryByCode } from './countryCatalog.js';

export type AiPersonality =
  | 'Balanced'
  | 'Aggressive Attacker'
  | 'Positional Strategist'
  | 'Tactical Specialist'
  | 'Defensive Specialist'
  | 'Opening Specialist'
  | 'Endgame Specialist'
  | 'Risk-Taking Player'
  | 'Beginner'
  | 'Time-Pressure Specialist';

export interface AiIdentityRecord {
  id: string;
  handle: string;
  displayName: string;
  countryCode: string;
  countryFlag: string;
  avatarId: string;
  bio: string;
  personality: AiPersonality;
  openingPreferences: string[];
  engineConfig: {
    searchDepth: number;
    movetimeMs: number;
    blunderRate: number;
    inaccuracyRate: number;
    topMoveTemperature: number;
    aggression: number;
  };
  calibratedStrengthElo: number;
  ratings: Record<TimeCategory, Glicko2Rating>;
  peakRatings: Record<TimeCategory, number>;
  statsByTimeControl: Record<TimeCategory, { games: number; wins: number; losses: number; draws: number }>;
  totalGames: number;
  wins: number;
  losses: number;
  draws: number;
  active: boolean;
  createdAt: string;
  lastMatchAt: string | null;
}

export interface AiRatingHistoryRecord {
  id: string;
  aiIdentityId: string;
  matchId: string;
  timeCategory: TimeCategory;
  previousRating: number;
  newRating: number;
  ratingDelta: number;
  ratingDeviation: number;
  volatility: number;
  peakRating: number;
  result: 'win' | 'loss' | 'draw';
  eligibleGameCount: number;
  recordedAt: string;
}

const AI_NAMESPACE_UUID = '9a7c2e10-5b8d-4f6a-a1c3-7e4b2d9f8011';

function deterministicUuid(handle: string): string {
  const hash = crypto.createHash('sha256').update(`${AI_NAMESPACE_UUID}:${handle}`).digest();
  hash[6] = (hash[6] & 0x0f) | 0x50;
  hash[8] = (hash[8] & 0x3f) | 0x80;
  const hex = hash.subarray(0, 16).toString('hex');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20, 32)}`;
}

// Permanent fictional Indian + international names (ZERO nationality stereotypes; separate from user usernames!)
const BASE_NAMES: ReadonlyArray<readonly [string, string]> = [
  ['Aarav Mehta', 'IN'], ['Vivaan Sharma', 'IN'], ['Aditya Verma', 'IN'], ['Arjun Rathore', 'IN'],
  ['Rohan Joshi', 'IN'], ['Kunal Desai', 'IN'], ['Siddharth Rao', 'IN'], ['Dev Malhotra', 'IN'],
  ['Ishaan Patel', 'IN'], ['Rahul Saini', 'IN'], ['Yash Agarwal', 'IN'], ['Sagar Acharya', 'IN'],
  ['Nikhil Rawat', 'IN'], ['Manish Yadav', 'IN'], ['Akash Chauhan', 'IN'], ['Abhinav Saxena', 'IN'],
  ['Ananya Singh', 'IN'], ['Kavya Mishra', 'IN'], ['Meera Kapoor', 'IN'], ['Riya Chauhan', 'IN'],
  ['Nandini Shah', 'IN'], ['Aditi Thakur', 'IN'], ['Sneha Gupta', 'IN'], ['Priya Joshi', 'IN'],
  ['Neha Sharma', 'IN'], ['Isha Patel', 'IN'], ['Pranav Kulkarni', 'IN'], ['Tanvi Nair', 'IN'],
  ['Harsh Vardhan', 'IN'], ['Diya Bansal', 'IN'], ['Suman Tamang', 'NP'], ['Bishal Gurung', 'NP'],
  ['Sita Shrestha', 'NP'], ['Prakash Poudel', 'NP'], ['Kiran Magar', 'NP'], ['Asmita Rai', 'NP'],
  ['Alex Morgan', 'US'], ['Daniel Brooks', 'US'], ['Ethan Miller', 'US'], ['Oliver Scott', 'GB'],
  ['Lucas Martin', 'FR'], ['Noah Wilson', 'CA'], ['James Carter', 'AU'], ['Kenji Mori', 'JP'],
  ['Emma Clark', 'GB'], ['Sofia Rossi', 'IT'], ['Yuki Tanaka', 'JP'], ['Anna Weber', 'DE'],
  ['Maya Laurent', 'FR'], ['Elena Silva', 'BR'], ['Liam Walker', 'US'], ['Oscar Lindberg', 'NO'],
  ['Amir Hassan', 'EG'], ['Rafael Costa', 'BR'], ['Min-jun Park', 'KR'], ['Wei Chen', 'CN'],
  ['Ivan Petrov', 'RU'], ['Niran Chai', 'TH'], ['Rafiq Ahmed', 'BD'], ['Budi Santoso', 'ID'],
  ['Minh Nguyen', 'VN'], ['Mateo Santos', 'PH'], ['Diego Morales', 'ES'], ['Lukas Novak', 'PL'],
  ['Daria Koval', 'UA'], ['Sven Berg', 'SE'], ['Bram de Vries', 'NL'], ['Camila Gomez', 'AR'],
  ['Carlos Ruiz', 'MX'], ['Mei Lin', 'SG'], ['Zainab Khan', 'PK'], ['Nuwan Perera', 'LK'],
  ['Emre Kaya', 'TR'], ['Hannah Reid', 'NZ'], ['Lukas Meyer', 'CH'], ['Clara Mendes', 'PT'],
];

const EXTRA_FIRST = [
  'Kabir', 'Reyansh', 'Aryan', 'Ritik', 'Varun', 'Shreya', 'Pooja', 'Swati', 'Komal', 'Gaurav',
  'Sam', 'Chloe', 'Max', 'Mila', 'Leo', 'Aria', 'Owen', 'Nora', 'Hugo', 'Zoe',
  'Riku', 'Hana', 'Jin', 'Lin', 'Sora', 'Theo', 'Ines', 'Gabe', 'Tessa', 'Omar',
  'Asha', 'Deepak', 'Vikas', 'Anil', 'Ramesh', 'Kriti', 'Pallavi', 'Sonia', 'Aarohi', 'Nitin',
];

// These are explicitly designed fictional roster attributes, not a nationality
// inference about real people. Keep handles/names stable; assign each family
// pool one consistent flag instead of mixing independently chosen countries.
const EXTRA_LAST: ReadonlyArray<readonly [string, string]> = [
  ['Khanna', 'IN'], ['Bhatt', 'IN'], ['Tiwari', 'IN'], ['Choudhary', 'IN'], ['Pandey', 'IN'],
  ['Iyer', 'IN'], ['Menon', 'IN'], ['Reddy', 'IN'], ['Bose', 'IN'], ['Das', 'IN'],
  ['Bennett', 'US'], ['Hayes', 'GB'], ['Foster', 'CA'], ['Reed', 'US'], ['Cole', 'AU'],
  ['Schmidt', 'DE'], ['Moreau', 'FR'], ['Bianchi', 'IT'], ['Gomez', 'ES'], ['Alvarez', 'MX'],
  ['Sato', 'JP'], ['Kato', 'JP'], ['Kim', 'KR'], ['Lee', 'KR'], ['Wang', 'CN'],
  ['Zhang', 'CN'], ['Volkov', 'RU'], ['Kowalski', 'PL'], ['Hansen', 'NO'], ['Silva', 'BR'],
];

const PERSONALITIES: readonly AiPersonality[] = [
  'Balanced',
  'Aggressive Attacker',
  'Positional Strategist',
  'Tactical Specialist',
  'Defensive Specialist',
  'Opening Specialist',
  'Endgame Specialist',
  'Risk-Taking Player',
  'Beginner',
  'Time-Pressure Specialist',
];

const OPENINGS_BY_PERSONALITY: Record<AiPersonality, string[]> = {
  'Balanced': ['Italian Game', "Queen's Gambit", 'Ruy Lopez'],
  'Aggressive Attacker': ['Sicilian Defense', "King's Gambit", 'Fried Liver Attack'],
  'Positional Strategist': ['Catalan Opening', "Queen's Gambit Declined", 'English Opening'],
  'Tactical Specialist': ['Sicilian Najdorf', 'Scotch Game', 'Caro-Kann Defense'],
  'Defensive Specialist': ['French Defense', 'Caro-Kann Defense', 'Slav Defense'],
  'Opening Specialist': ['Ruy Lopez', 'Sicilian Defense', 'Nimzo-Indian Defense'],
  'Endgame Specialist': ['Berlin Defense', 'Exchange Variation', 'Reti Opening'],
  'Risk-Taking Player': ['Stafford Gambit', 'Smith-Morra Gambit', 'Benko Gambit'],
  'Beginner': ['Open Game (1.e4 e5)', 'Italian Game', "Queen's Pawn Game"],
  'Time-Pressure Specialist': ['London System', 'Pirc Defense', 'English Opening'],
};

const AVATAR_STYLES = [
  'ai_pawn_teal', 'ai_knight_gold', 'ai_bishop_indigo', 'ai_rook_slate',
  'ai_queen_crimson', 'ai_king_ivory', 'ai_knight_emerald', 'ai_bishop_amber',
];

function makeInitialRating(elo: number): Glicko2Rating {
  return {
    rating: elo,
    rd: 140,
    volatility: 0.06,
    gamesPlayed: 0,
    provisional: true,
  };
}

function calibratedConfig(elo: number, personality: AiPersonality) {
  const normalized = Math.max(0, Math.min(1, (elo - 400) / 2400));
  const searchDepth = elo < 700 ? 1 : elo < 1100 ? 2 : elo < 1600 ? 3 : elo < 2100 ? 4 : 5;
  const movetimeMs = Math.round(250 + normalized * 950);
  const blunderRate = Math.max(0.01, Number((0.28 * Math.pow(1 - normalized, 2.2)).toFixed(3)));
  const inaccuracyRate = Math.max(0.03, Number((0.35 * (1 - normalized)).toFixed(3)));
  const temp = Math.max(0.08, Number((1.15 - normalized * 0.95).toFixed(2)));
  const aggression =
    personality === 'Aggressive Attacker' || personality === 'Risk-Taking Player'
      ? 0.85
      : personality === 'Defensive Specialist'
        ? 0.25
        : personality === 'Tactical Specialist'
          ? 0.72
          : 0.5;
  return { searchDepth, movetimeMs, blunderRate, inaccuracyRate, topMoveTemperature: temp, aggression };
}

/**
 * Generates a deterministic, idempotent population of permanent fictional AI opponents.
 * Default size: 220 identities (expandable to 1,000+ simply by increasing `count`).
 * Zero fabricated games, zero fake online human presence, zero username reservation!
 */
export function generateAiPopulation(count = 220): AiIdentityRecord[] {
  const safeCount = Math.max(200, Math.min(2000, count));
  const nowIso = '2026-12-24T00:00:00.000Z';
  const out: AiIdentityRecord[] = [];

  for (let i = 0; i < safeCount; i++) {
    let displayName: string;
    let countryCode: string;
    if (i < BASE_NAMES.length) {
      [displayName, countryCode] = BASE_NAMES[i];
    } else {
      const idx = i - BASE_NAMES.length;
      const fn = EXTRA_FIRST[idx % EXTRA_FIRST.length];
      const [ln, rosterCountry] = EXTRA_LAST[Math.floor(idx / EXTRA_FIRST.length) % EXTRA_LAST.length];
      displayName = `${fn} ${ln}`;
      countryCode = rosterCountry;
    }

    const handle = `ai_${String(i + 1).padStart(4, '0')}`;
    const country = getCountryByCode(countryCode);
    // Spread calibrated strengths smoothly from 450 to 2550 (independent of nationality!)
    const eloBucket = 450 + ((i * 97) % 2100);
    const roundedElo = Math.round(eloBucket / 10) * 10;
    const personality = roundedElo < 650 ? 'Beginner' : PERSONALITIES[(i * 3 + 1) % PERSONALITIES.length];
    const openings = OPENINGS_BY_PERSONALITY[personality];
    const avatarId = AVATAR_STYLES[i % AVATAR_STYLES.length];

    out.push({
      id: deterministicUuid(handle),
      handle,
      displayName,
      countryCode: country.code,
      countryFlag: country.flag,
      avatarId,
      bio: `${personality} AI opponent practicing ${openings[0]} and ${openings[1]}.`,
      personality,
      openingPreferences: openings,
      engineConfig: calibratedConfig(roundedElo, personality),
      calibratedStrengthElo: roundedElo,
      ratings: {
        bullet: makeInitialRating(roundedElo),
        blitz: makeInitialRating(roundedElo),
        rapid: makeInitialRating(roundedElo),
        classical: makeInitialRating(roundedElo),
      },
      peakRatings: {
        bullet: roundedElo,
        blitz: roundedElo,
        rapid: roundedElo,
        classical: roundedElo,
      },
      statsByTimeControl: {
        bullet: { games: 0, wins: 0, losses: 0, draws: 0 },
        blitz: { games: 0, wins: 0, losses: 0, draws: 0 },
        rapid: { games: 0, wins: 0, losses: 0, draws: 0 },
        classical: { games: 0, wins: 0, losses: 0, draws: 0 },
      },
      totalGames: 0,
      wins: 0,
      losses: 0,
      draws: 0,
      active: true,
      createdAt: nowIso,
      lastMatchAt: null,
    });
  }

  return out;
}

/**
 * Picks an AI opponent closest to the waiting human's rating (with light randomization among top 5).
 */
export function selectClosestAiOpponent(
  population: AiIdentityRecord[],
  targetRating: number,
  timeCategory: TimeCategory,
): AiIdentityRecord {
  const active = population.filter((a) => a.active);
  const scored = active
    .map((ai) => ({
      ai,
      diff: Math.abs((ai.ratings[timeCategory]?.rating ?? ai.calibratedStrengthElo) - targetRating),
    }))
    .sort((a, b) => a.diff - b.diff);
  const pool = scored.slice(0, Math.min(5, scored.length));
  const pick = pool[Math.floor(Math.random() * pool.length)];
  return pick.ai;
}
