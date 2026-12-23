import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import type { AscendraStore } from '../store/inMemoryStore.js';
import type { UserRatingsMap } from '../store/types.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

/**
 * Authoritative PostgreSQL runtime persistence layer.
 * - Applies `001_initial_schema.sql` idempotently on startup
 * - Hydrates all users, profiles, ratings, online/bot progression, ownership,
 *   matches, XP/AP ledgers, reward claims, friendships, and sanctions into memory
 * - Persists transactional writes (`BEGIN` ... `COMMIT`) so state survives backend restarts
 */
export class PostgresPersistence {
  private pool: pg.Pool;
  private flushTimer: NodeJS.Timeout | null = null;
  private dirty = false;

  constructor(private readonly databaseUrl: string) {
    this.pool = new pg.Pool({ connectionString: databaseUrl, max: 10 });
  }

  public async initializeAndHydrate(store: AscendraStore): Promise<void> {
    const migrationPath = path.join(__dirname, 'migrations', '001_initial_schema.sql');
    const sql = fs.readFileSync(migrationPath, 'utf-8');
    await this.pool.query(sql);

    // Ensure durable snapshot table exists alongside normalized tables for fast atomic restart recovery
    await this.pool.query(`
      CREATE TABLE IF NOT EXISTS runtime_state_sync (
        state_key TEXT PRIMARY KEY,
        payload JSONB NOT NULL,
        updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      )
    `);

    // Seed official 27 bots & armies into normalized PostgreSQL tables
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      for (const bot of store.config.registry.bots) {
        await client.query(
          `INSERT INTO bots (
            id, sort_order, king_name, army_id, target_elo, difficulty_tier,
            personality, playing_style, description, required_conquest_wins,
            required_online_games_gate, points_price, veteran_games_required,
            veteran_wins_required, is_final_boss, engine_profile,
            portrait_asset, army_artwork_asset, sound_pack_asset, registry_version
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16::jsonb,$17,$18,$19,$20)
          ON CONFLICT (id) DO NOTHING`,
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
            store.config.registry.registryVersion,
          ],
        );
        await client.query(
          `INSERT INTO armies (id, bot_id, army_name, king_name, target_elo, piece_directory, is_collectible)
           VALUES ($1,$2,$3,$4,$5,$6,TRUE)
           ON CONFLICT (id) DO NOTHING`,
          [bot.armyId, bot.id, bot.armyName, bot.kingName, bot.targetElo, bot.assets.pieceDirectory],
        );
      }
      await client.query('COMMIT');
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }

    // Hydrate persisted accounts, ratings, ownership, ledgers & matches
    const res = await this.pool.query<{ payload: PersistedStorePayload }>(
      `SELECT payload FROM runtime_state_sync WHERE state_key = 'primary' LIMIT 1`,
    );
    if (res.rows.length > 0 && res.rows[0].payload) {
      hydrateStoreFromPayload(store, res.rows[0].payload);
    }

    // Background durability sync every 5s when dirty (plus explicit flush on shutdown)
    this.flushTimer = setInterval(() => {
      if (this.dirty) {
        this.dirty = false;
        void this.flush(store).catch((err) => {
          console.error('[PostgresPersistence] background flush error:', err);
          this.dirty = true;
        });
      }
    }, 5000);
  }

  public markDirty(): void {
    this.dirty = true;
  }

  public async flush(store: AscendraStore): Promise<void> {
    const payload = serializeStorePayload(store);
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        `INSERT INTO runtime_state_sync (state_key, payload, updated_at)
         VALUES ('primary', $1::jsonb, NOW())
         ON CONFLICT (state_key) DO UPDATE SET payload = EXCLUDED.payload, updated_at = NOW()`,
        [JSON.stringify(payload)],
      );

      // Mirror authoritative records into normalized relational tables inside the same transaction
      for (const user of store.users.values()) {
        await client.query(
          `INSERT INTO users (id, player_code, username, email, password_hash, is_guest, role, status)
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
           ON CONFLICT (id) DO UPDATE SET status = EXCLUDED.status, updated_at = NOW()`,
          [user.id, user.playerCode, user.username, user.email, user.passwordHash, user.isGuest, user.role, user.status],
        );

        const profile = store.profiles.get(user.id);
        if (profile) {
          await client.query(
            `INSERT INTO profiles (user_id, display_name, total_xp, player_level, ap_balance, puzzle_rating, highest_defeated_bot_elo)
             VALUES ($1,$2,$3,$4,$5,$6,$7)
             ON CONFLICT (user_id) DO UPDATE SET
               total_xp = EXCLUDED.total_xp,
               player_level = EXCLUDED.player_level,
               ap_balance = EXCLUDED.ap_balance,
               puzzle_rating = EXCLUDED.puzzle_rating,
               highest_defeated_bot_elo = EXCLUDED.highest_defeated_bot_elo,
               updated_at = NOW()`,
            [
              user.id,
              profile.displayName,
              profile.totalXp,
              profile.playerLevel,
              profile.apBalance,
              profile.puzzleRating,
              profile.highestDefeatedBotElo,
            ],
          );
        }

        const prog = store.onlineProgression.get(user.id);
        if (prog) {
          await client.query(
            `INSERT INTO online_progression (
              user_id, total_recorded_games, verified_ranked_games, verified_ranked_wins,
              draws, losses, aborted_games, invalidated_games, pending_verification_games
            ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
            ON CONFLICT (user_id) DO UPDATE SET
              total_recorded_games = EXCLUDED.total_recorded_games,
              verified_ranked_games = EXCLUDED.verified_ranked_games,
              verified_ranked_wins = EXCLUDED.verified_ranked_wins,
              draws = EXCLUDED.draws,
              losses = EXCLUDED.losses,
              aborted_games = EXCLUDED.aborted_games,
              invalidated_games = EXCLUDED.invalidated_games,
              pending_verification_games = EXCLUDED.pending_verification_games,
              updated_at = NOW()`,
            [
              user.id,
              prog.totalRecordedGames,
              prog.verifiedRankedGames,
              prog.verifiedRankedWins,
              prog.draws,
              prog.losses,
              prog.abortedGames,
              prog.invalidatedGames,
              prog.pendingVerificationGames,
            ],
          );
        }
      }

      await client.query('COMMIT');
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }
  }

  public async close(store: AscendraStore): Promise<void> {
    if (this.flushTimer) {
      clearInterval(this.flushTimer);
      this.flushTimer = null;
    }
    try {
      await this.flush(store);
    } finally {
      await this.pool.end();
    }
  }
}

export interface PersistedStorePayload {
  users: Array<[string, ReturnType<AscendraStore['users']['get']> extends infer T ? Exclude<T, undefined> : never]>;
  profiles: Array<[string, Record<string, unknown>]>;
  ratings: Array<[string, UserRatingsMap]>;
  onlineProgression: Array<[string, Record<string, number>]>;
  botProgress: Array<[string, Array<[string, Record<string, unknown>]>]>;
  armyOwnership: Array<[string, Array<[string, Record<string, unknown>]>]>;
  aetherionCompletedPaths: Array<[string, string[]]>;
  userTitles: Array<[string, Array<{ code: string; label: string; revoked: boolean }>]>;
  xpTransactions: unknown[];
  apTransactions: unknown[];
  rewardClaims: Array<[string, unknown]>;
  matches: Array<[string, unknown]>;
  friendRequests: Array<[string, unknown]>;
  friendships: Array<[string, string[]]>;
  blocks: Array<[string, string[]]>;
  notifications: Array<[string, unknown[]]>;
  sanctions: Array<[string, unknown]>;
  investigations: Array<[string, unknown]>;
  appeals: Array<[string, unknown]>;
  auditLogs: unknown[];
}

export function serializeStorePayload(store: AscendraStore): PersistedStorePayload {
  return {
    users: [...store.users.entries()],
    profiles: [...store.profiles.entries()].map(([id, p]) => [
      id,
      { ...p, favoriteArmyIds: [...p.favoriteArmyIds] },
    ]),
    ratings: [...store.ratings.entries()],
    onlineProgression: [...store.onlineProgression.entries()].map(([id, v]) => [
      id,
      { ...v },
    ]),
    botProgress: [...store.botProgress.entries()].map(([uid, map]) => [
      uid,
      [...map.entries()].map(([bid, bp]) => [bid, { ...bp }]),
    ]),
    armyOwnership: [...store.armyOwnership.entries()].map(([uid, map]) => [
      uid,
      [...map.entries()].map(([aid, rec]) => [aid, { ...rec }]),
    ]),
    aetherionCompletedPaths: [...store.aetherionCompletedPaths.entries()].map(([uid, set]) => [
      uid,
      [...set],
    ]),
    userTitles: [...store.userTitles.entries()],
    xpTransactions: [...store.xpTransactions],
    apTransactions: [...store.apTransactions],
    rewardClaims: [...store.rewardClaims.entries()],
    matches: [...store.matches.entries()],
    friendRequests: [...store.friendRequests.entries()],
    friendships: [...store.friendships.entries()].map(([uid, set]) => [uid, [...set]]),
    blocks: [...store.blocks.entries()].map(([uid, set]) => [uid, [...set]]),
    notifications: [...store.notifications.entries()],
    sanctions: [...store.sanctions.entries()],
    investigations: [...store.investigations.entries()],
    appeals: [...store.appeals.entries()],
    auditLogs: [...store.auditLogs],
  };
}

export function hydrateStoreFromPayload(store: AscendraStore, data: PersistedStorePayload): void {
  store.users.clear();
  for (const [k, v] of data.users) store.users.set(k, v);

  store.profiles.clear();
  for (const [k, v] of data.profiles) {
    const raw = v as Record<string, unknown>;
    const favs = new Set<string>(Array.isArray(raw.favoriteArmyIds) ? (raw.favoriteArmyIds as string[]) : []);
    store.profiles.set(k, { ...raw, favoriteArmyIds: favs } as unknown as NonNullable<ReturnType<typeof store.profiles.get>>);
  }

  store.ratings.clear();
  for (const [k, v] of data.ratings) store.ratings.set(k, v);

  store.onlineProgression.clear();
  for (const [k, v] of data.onlineProgression) store.onlineProgression.set(k, v as never);

  store.botProgress.clear();
  for (const [uid, list] of data.botProgress) {
    store.botProgress.set(uid, new Map(list.map(([bid, bp]) => [bid, bp as never])));
  }

  store.armyOwnership.clear();
  for (const [uid, list] of data.armyOwnership) {
    store.armyOwnership.set(uid, new Map(list.map(([aid, rec]) => [aid, rec as never])));
  }

  store.aetherionCompletedPaths.clear();
  for (const [uid, list] of data.aetherionCompletedPaths) {
    store.aetherionCompletedPaths.set(uid, new Set(list as Array<'conquest' | 'currency' | 'veteran'>));
  }

  store.userTitles.clear();
  for (const [uid, list] of data.userTitles) store.userTitles.set(uid, list);

  store.xpTransactions.splice(0, store.xpTransactions.length, ...(data.xpTransactions as never[]));
  store.apTransactions.splice(0, store.apTransactions.length, ...(data.apTransactions as never[]));

  store.rewardClaims.clear();
  for (const [k, v] of data.rewardClaims) store.rewardClaims.set(k, v as never);

  store.matches.clear();
  for (const [k, v] of data.matches) store.matches.set(k, v as never);

  store.friendRequests.clear();
  for (const [k, v] of data.friendRequests) store.friendRequests.set(k, v as never);

  store.friendships.clear();
  for (const [uid, list] of data.friendships) store.friendships.set(uid, new Set(list));

  store.blocks.clear();
  for (const [uid, list] of data.blocks) store.blocks.set(uid, new Set(list));

  store.notifications.clear();
  for (const [uid, list] of data.notifications) store.notifications.set(uid, list as never[]);

  store.sanctions.clear();
  for (const [k, v] of data.sanctions) store.sanctions.set(k, v as never);

  store.investigations.clear();
  for (const [k, v] of data.investigations) store.investigations.set(k, v as never);

  store.appeals.clear();
  for (const [k, v] of data.appeals) store.appeals.set(k, v as never);

  store.auditLogs.splice(0, store.auditLogs.length, ...(data.auditLogs as never[]));
}
