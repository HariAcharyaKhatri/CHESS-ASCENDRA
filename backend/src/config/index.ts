import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

export interface BotEngineProfile {
  searchDepth: number;
  skillLevel: number;
  movetimeMs: number;
  blunderRate: number;
  inaccuracyRate: number;
  topMoveTemperature: number;
  thinkTimeMinMs: number;
  thinkTimeMaxMs: number;
  openingBookDepth: number;
  maiaTargetRating: number | null;
}

export interface BotRegistryEntry {
  order: number;
  id: string;
  kingName: string;
  armyId: string;
  armyName: string;
  targetElo: number;
  difficultyTier: string;
  personality: string;
  playingStyle: string;
  description: string;
  requiredConquestWins: number;
  requiredOnlineGamesGate: number;
  pointsPrice: number;
  veteranGamesRequired: number;
  veteranWinsRequired: number;
  isFinalBoss: boolean;
  titles: {
    conquest?: string;
    currency?: string;
    veteran?: string;
    allThree?: string;
  };
  engineProfile: BotEngineProfile;
  assets: {
    portraitPath: string | null;
    armyArtworkPath: string | null;
    soundPackPath: string | null;
    pieceDirectory: string;
  };
}

export interface BotArmyRegistryConfig {
  schemaVersion: string;
  registryVersion: string;
  standardSet: {
    id: string;
    name: string;
    isCollectible: boolean;
    assetPath: string;
    license: string;
    fileExtension: string;
  };
  bots: BotRegistryEntry[];
}

export type TimeCategory = 'bullet' | 'blitz' | 'rapid' | 'classical';

export interface OnlineRewardTier {
  winXp: number;
  drawXp: number;
  lossXpMin: number;
  lossXpMax: number;
  winAp: number;
  drawAp: number;
  lossAp: number;
}

export interface RewardEconomyConfig {
  schemaVersion: string;
  configVersion: string;
  onlineRewards: Record<TimeCategory, OnlineRewardTier>;
  botRewards: {
    baseWinXp: number;
    baseDrawXp: number;
    baseLossXp: number;
    baseWinAp: number;
    eloScaleDivisor: number;
    firstDefeatBonusMultiplier: number;
    conquestRepeatMultiplier: number;
    postConquestFarmingDecay: {
      fullRewardWinsAfterOwnership: number;
      reducedMultiplier: number;
      minimumMultiplier: number;
    };
    maxPerformanceBonusRatio: number;
  };
  timeControlCategories: Record<
    TimeCategory,
    Array<{ label: string; initialSeconds: number; incrementSeconds: number }>
  >;
  levelCurve: {
    formula: string;
    baseStepXp: number;
    hasMaxLevel: boolean;
  };
  antiFarming: {
    weightedGameCreditsEnabled: boolean;
    dailyGameLimitEnabled: boolean;
    allowGenuineEarlyCheckmate: boolean;
    allowGenuineResignation: boolean;
    suspiciousResignPliesThreshold: number;
    repeatedQuickLossWindowMinutes: number;
    repeatedQuickLossCountThreshold: number;
    sameOpponentCollusionWindowHours: number;
    sameOpponentRankedGamesThreshold: number;
  };
}

export interface ProgressionGatesConfig {
  schemaVersion: string;
  configVersion: string;
  enforceWinRatePercentage: boolean;
  onlineGamesConsumedOnUnlock: boolean;
  onlineGatesByElo: Record<string, number>;
  finalBoss: {
    botId: string;
    armyId: string;
    targetElo: number;
    conquestPath: {
      requiresSequentialReach: boolean;
      requiredOnlineGames: number;
      requiredVerifiedConquestWins: number;
      requiresFairPlayPass: boolean;
      titleAwarded: string;
    };
    currencyPath: {
      requiresSequentialReach: boolean;
      requiredOnlineGames: number;
      requiredPointsPrice: number;
      requiresFairPlayPass: boolean;
      titleAwarded: string;
    };
    veteranPath: {
      requiresSequentialReach: boolean;
      requiredVerifiedRankedGames: number;
      requiredVerifiedRankedWins: number;
      requiresMinWinRatePercent: number | null;
      requiresFairPlayPass: boolean;
      titleAwarded: string;
    };
    allThreePathsTitle: string;
  };
}

export interface AppConfig {
  nodeEnv: string;
  port: number;
  databaseUrl: string | null;
  redisUrl: string | null;
  jwtSecret: string;
  corsOrigin: string;
  firebaseProjectId: string | null;
  registry: BotArmyRegistryConfig;
  economy: RewardEconomyConfig;
  gates: ProgressionGatesConfig;
}

export function resolveConfigDir(): string {
  const candidates = [
    process.env.CONFIG_DIR,
    path.resolve(process.cwd(), '../config'),
    path.resolve(process.cwd(), 'config'),
    path.resolve(__dirname, '../../../config'),
  ].filter(Boolean) as string[];
  for (const dir of candidates) {
    if (fs.existsSync(path.join(dir, 'bot_army_registry.v1.json'))) {
      return dir;
    }
  }
  throw new Error(`Unable to locate config directory containing bot_army_registry.v1.json`);
}

function readJson<T>(filePath: string): T {
  const raw = fs.readFileSync(filePath, 'utf-8');
  return JSON.parse(raw) as T;
}

let cachedConfig: AppConfig | null = null;

function parseEnvLine(line: string): [string, string] | null {
  const trimmed = line.trim();
  if (!trimmed || trimmed.startsWith('#')) return null;
  const eq = trimmed.indexOf('=');
  if (eq <= 0) return null;
  const key = trimmed.slice(0, eq).trim();
  if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(key)) return null;
  let value = trimmed.slice(eq + 1).trim();
  if (
    (value.startsWith('"') && value.endsWith('"')) ||
    (value.startsWith("'") && value.endsWith("'"))
  ) {
    value = value.slice(1, -1);
  }
  return [key, value];
}

/**
 * Loads local `.env` / `.env.local` files without overriding OS environment variables
 * (zero external dependency). Skipped automatically under Vitest/test mode so unit
 * tests never touch live developer databases unless env vars are passed explicitly.
 */
function loadLocalEnvFiles(): void {
  if (process.env.VITEST === 'true' || process.env.NODE_ENV === 'test') return;
  const candidates = [
    path.resolve(process.cwd(), '.env'),
    path.resolve(process.cwd(), '.env.local'),
    path.resolve(__dirname, '../../.env'),
    path.resolve(__dirname, '../../../.env'),
    path.resolve(__dirname, '../../../.env.local'),
  ];
  const seen = new Set<string>();
  for (const filePath of candidates) {
    if (seen.has(filePath) || !fs.existsSync(filePath)) continue;
    seen.add(filePath);
    const content = fs.readFileSync(filePath, 'utf-8');
    for (const line of content.split(/\r?\n/)) {
      const parsed = parseEnvLine(line);
      if (!parsed) continue;
      const [key, value] = parsed;
      if (process.env[key] === undefined || process.env[key] === '') {
        process.env[key] = value;
      }
    }
  }
}

export function loadConfig(): AppConfig {
  if (cachedConfig) return cachedConfig;

  loadLocalEnvFiles();

  const nodeEnv = process.env.NODE_ENV ?? 'development';
  const jwtSecret = process.env.JWT_SECRET ?? 'dev-only-change-before-production-secret-key';

  if (nodeEnv === 'production' && (jwtSecret.length < 32 || jwtSecret.includes('dev-only') || jwtSecret.includes('replace-with'))) {
    throw new Error('FATAL: JWT_SECRET must be a strong random secret (>= 32 chars) in production.');
  }

  const configDir = resolveConfigDir();
  const registry = readJson<BotArmyRegistryConfig>(path.join(configDir, 'bot_army_registry.v1.json'));
  const economy = readJson<RewardEconomyConfig>(path.join(configDir, 'reward_economy.v1.json'));
  const gates = readJson<ProgressionGatesConfig>(path.join(configDir, 'progression_gates.v1.json'));

  if (registry.bots.length !== 27) {
    throw new Error(`Expected exactly 27 official bots in registry, got ${registry.bots.length}`);
  }

  cachedConfig = {
    nodeEnv,
    port: Number(process.env.PORT ?? 3000),
    databaseUrl: process.env.DATABASE_URL?.trim() || null,
    redisUrl: process.env.REDIS_URL?.trim() || null,
    jwtSecret,
    corsOrigin: process.env.CORS_ORIGIN ?? '*',
    firebaseProjectId: process.env.FIREBASE_PROJECT_ID?.trim() || null,
    registry,
    economy,
    gates,
  };
  return cachedConfig;
}
