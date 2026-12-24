import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { loadConfig } from '../config/index.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

function resolveMigrationPath(): string {
  const candidates = [
    path.join(__dirname, 'migrations', '001_initial_schema.sql'),
    path.resolve(__dirname, '../../src/database/migrations/001_initial_schema.sql'),
    path.resolve(process.cwd(), 'src/database/migrations/001_initial_schema.sql'),
  ];
  for (const p of candidates) {
    if (fs.existsSync(p)) return p;
  }
  throw new Error('Could not locate 001_initial_schema.sql migration file');
}

async function main() {
  const cfg = loadConfig();
  if (!cfg.databaseUrl) {
    if (cfg.nodeEnv === 'production') {
      throw new Error('FATAL: DATABASE_URL is required in production to run migrations.');
    }
    console.log('DATABASE_URL not set; skipping PostgreSQL migration (in-memory mode enabled).');
    return;
  }

  const isLocal =
    cfg.databaseUrl.includes('localhost') ||
    cfg.databaseUrl.includes('127.0.0.1') ||
    cfg.databaseUrl.includes('@postgres:');
  const wantsSsl = cfg.databaseUrl.includes('sslmode=') || !isLocal;

  const client = new pg.Client({
    connectionString: cfg.databaseUrl,
    ssl: wantsSsl ? { rejectUnauthorized: true } : undefined,
    connectionTimeoutMillis: 15_000,
  });
  await client.connect();
  try {
    const migrationPath = resolveMigrationPath();
    const sql = fs.readFileSync(migrationPath, 'utf-8');
    await client.query('BEGIN');
    await client.query(sql);

    // Seed versioned configs
    await client.query(
      `INSERT INTO config_versions (config_name, version, payload)
       VALUES ($1, $2, $3::jsonb)
       ON CONFLICT (config_name, version) DO NOTHING`,
      ['bot_army_registry', cfg.registry.registryVersion, JSON.stringify(cfg.registry)],
    );
    await client.query(
      `INSERT INTO config_versions (config_name, version, payload)
       VALUES ($1, $2, $3::jsonb)
       ON CONFLICT (config_name, version) DO NOTHING`,
      ['reward_economy', cfg.economy.configVersion, JSON.stringify(cfg.economy)],
    );
    await client.query(
      `INSERT INTO config_versions (config_name, version, payload)
       VALUES ($1, $2, $3::jsonb)
       ON CONFLICT (config_name, version) DO NOTHING`,
      ['progression_gates', cfg.gates.configVersion, JSON.stringify(cfg.gates)],
    );

    // Seed all 27 official bots & armies
    for (const bot of cfg.registry.bots) {
      await client.query(
        `INSERT INTO bots (
          id, sort_order, king_name, army_id, target_elo, difficulty_tier,
          personality, playing_style, description, required_conquest_wins,
          required_online_games_gate, points_price, veteran_games_required,
          veteran_wins_required, is_final_boss, engine_profile,
          portrait_asset, army_artwork_asset, sound_pack_asset, registry_version
        ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16::jsonb,$17,$18,$19,$20)
        ON CONFLICT (id) DO UPDATE SET
          sort_order = EXCLUDED.sort_order,
          king_name = EXCLUDED.king_name,
          target_elo = EXCLUDED.target_elo,
          required_conquest_wins = EXCLUDED.required_conquest_wins,
          required_online_games_gate = EXCLUDED.required_online_games_gate,
          points_price = EXCLUDED.points_price,
          veteran_games_required = EXCLUDED.veteran_games_required,
          veteran_wins_required = EXCLUDED.veteran_wins_required,
          engine_profile = EXCLUDED.engine_profile,
          registry_version = EXCLUDED.registry_version`,
        [
          bot.id,
          bot.order,
          bot.kingName,
          bot.armyId,
          bot.targetElo,
          bot.difficultyTier,
          bot.personality,
          bot.playingStyle,
          bot.description,
          bot.requiredConquestWins,
          bot.requiredOnlineGamesGate,
          bot.pointsPrice,
          bot.veteranGamesRequired,
          bot.veteranWinsRequired,
          bot.isFinalBoss,
          JSON.stringify(bot.engineProfile),
          bot.assets.portraitPath,
          bot.assets.armyArtworkPath,
          bot.assets.soundPackPath,
          cfg.registry.registryVersion,
        ],
      );

      await client.query(
        `INSERT INTO armies (id, bot_id, army_name, king_name, target_elo, piece_directory, is_collectible)
         VALUES ($1,$2,$3,$4,$5,$6,TRUE)
         ON CONFLICT (id) DO UPDATE SET
           army_name = EXCLUDED.army_name,
           king_name = EXCLUDED.king_name,
           target_elo = EXCLUDED.target_elo,
           piece_directory = EXCLUDED.piece_directory`,
        [
          bot.armyId,
          bot.id,
          bot.armyName,
          bot.kingName,
          bot.targetElo,
          bot.assets.pieceDirectory,
        ],
      );
    }

    await client.query('COMMIT');
    console.log(`Migration complete: schema applied and ${cfg.registry.bots.length} bots/armies seeded.`);
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    await client.end();
  }
}

main().catch((err) => {
  console.error('Migration failed:', err);
  process.exit(1);
});
