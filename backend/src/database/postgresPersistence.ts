import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import type { AscendraStore } from '../store/inMemoryStore.js';
import type { MatchRecord, MatchMoveRecord, ReportRecord, TournamentRecord, UserRatingsMap } from '../store/types.js';
import type { AvatarStorageProvider, StoredAvatarRecord } from '../modules/avatars/avatarService.js';
import { buildPgPoolConfig } from './postgresConfig.js';
import { loadLegalCatalog } from '../modules/legal/legalService.js';
import { captureOnlineRewardTier } from '../modules/economy/onlineRewardPolicy.js';
import { CATEGORY_RATING_SYSTEM, RATING_CATEGORIES, classifyTimeControl, migrateCategoryRatings, type CategoryRatingMigrationBackup, type CategoryRatingPoint } from '../modules/ratings/categoryRatings.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

function resolveMigrationPaths(): string[] {
  const dirs = [
    path.join(__dirname, 'migrations'),
    path.resolve(__dirname, '../../src/database/migrations'),
    path.resolve(process.cwd(), 'src/database/migrations'),
  ];
  for (const dir of dirs) {
    if (fs.existsSync(dir)) {
      return fs
        .readdirSync(dir)
        .filter((f) => f.endsWith('.sql'))
        .sort()
        .map((f) => path.join(dir, f));
    }
  }
  throw new Error('Could not locate SQL migrations directory');
}

/**
 * Authoritative PostgreSQL runtime persistence layer (works directly with Neon Postgres).
 * - Applies `001_initial_schema.sql` idempotently on startup
 * - Hydrates all accounts, profiles, ratings, online/bot progression, ownership,
 *   titles, matches (with PGNs), XP/AP ledgers, claims, friendships, rooms, challenges,
 *   and Fair Play records
 * - Mirrors authoritative records into normalized relational tables inside the same
 *   atomic transaction as `runtime_state_sync`
 * - Zero idle writes (allows Neon Free compute to scale to zero cleanly)
 */
export class PostgresPersistence implements AvatarStorageProvider {
  private pool: pg.Pool;
  private flushTimer: NodeJS.Timeout | null = null;
  private isFlushing = false;
  private dirty = false;
  private connected = false;
  private lastFlushError: string | null = null;
  private flushDebounceMs = 2000;
  private needsFullSnapshot = true;
  private flushRetryMs = 1000;
  private closing = false;
  private readonly persistedReviewIds = new Set<string>();
  private readonly persistedCategorySettlementIds = new Set<string>();
  private migrationPointsFlushed = false;
  private readonly persistedCompletedMatchIds = new Set<string>();
  private readonly persistedMatchMoveCounts = new Map<string, number>();
  private readonly persistedBotMoveIdempKeys = new Set<string>();
  private readonly persistedRewardClaimIds = new Set<string>();
  private readonly persistedXpTxIds = new Set<string>();
  private readonly persistedApTxIds = new Set<string>();
  private readonly userFlushHashes = new Map<string, string>();

  constructor(private readonly databaseUrl: string) {
    this.pool = new pg.Pool(buildPgPoolConfig(databaseUrl));
    this.pool.on('error', (err) => {
      this.connected = false;
      console.error('[PostgresPersistence] idle pool error:', err.message);
    });
  }

  /** Shared restricted administration modules reuse the existing bounded pool. */
  public get adminPool(): pg.Pool { return this.pool; }

  public get isConnected(): boolean {
    return this.connected;
  }

  public get healthStatus(): 'postgresql_connected' | 'postgresql_disconnected' {
    return this.connected ? 'postgresql_connected' : 'postgresql_disconnected';
  }

  public get flushError(): string | null {
    return this.lastFlushError;
  }

  public async initializeAndHydrate(store: AscendraStore): Promise<void> {
    const migrationPaths = resolveMigrationPaths();
    for (const mp of migrationPaths) {
      const sql = fs.readFileSync(mp, 'utf-8');
      await this.pool.query(sql);
    }

    await this.pool.query(`
      CREATE TABLE IF NOT EXISTS runtime_state_sync (
        state_key TEXT PRIMARY KEY,
        payload JSONB NOT NULL,
        updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
      )
    `);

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
          ON CONFLICT (id) DO UPDATE SET
            required_online_games_gate = EXCLUDED.required_online_games_gate,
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
      for (const tok of store.passwordResetTokens.values()) {
        if (!store.users.has(tok.userId)) continue;
        await client.query(
          `INSERT INTO password_reset_tokens (id, user_id, token_hash, expires_at, used_at, created_at)
           VALUES ($1,$2,$3,$4,$5,$6)
           ON CONFLICT (id) DO UPDATE SET used_at = EXCLUDED.used_at`,
          [tok.id, tok.userId, tok.tokenHash, tok.expiresAt, tok.usedAt, tok.createdAt],
        );
      }

      for (const j of store.analysisJobs.values()) {
        if (!store.matches.has(j.matchId)) continue;
        await client.query(
          `INSERT INTO analysis_jobs (
            id, match_id, pgn_hash, analysis_level, priority, status, worker_identity,
            lease_expires_at, attempt_count, max_attempts, progress_pct, completed_positions,
            total_positions, last_checkpoint, failure_reason, retry_at, requested_by_user_id, created_at, updated_at
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19)
          ON CONFLICT (id) DO UPDATE SET
            priority = EXCLUDED.priority,
            status = EXCLUDED.status,
            worker_identity = EXCLUDED.worker_identity,
            lease_expires_at = EXCLUDED.lease_expires_at,
            attempt_count = EXCLUDED.attempt_count,
            progress_pct = EXCLUDED.progress_pct,
            completed_positions = EXCLUDED.completed_positions,
            last_checkpoint = EXCLUDED.last_checkpoint,
            failure_reason = EXCLUDED.failure_reason,
            updated_at = EXCLUDED.updated_at`,
          [
            j.id, j.matchId, j.pgnHash, j.analysisLevel, j.priority, j.status, j.workerIdentity,
            j.leaseExpiresAt, j.attemptCount, j.maxAttempts, j.progressPct, j.completedPositions,
            j.totalPositions, j.lastCheckpoint, j.failureReason, j.retryAt, j.requestedByUserId, j.createdAt, j.updatedAt,
          ],
        );
      }

      for (const r of store.gameReviews.values()) {
        if (!store.matches.has(r.matchId)) continue;
        await client.query(
          `INSERT INTO game_reviews (
            id, match_id, pgn_hash, analysis_level, engine_name, engine_version, nnue_network_id,
            requested_target_depth, actual_min_depth, actual_max_depth, actual_avg_depth, actual_median_depth,
            total_nodes, total_duration_ms, threads, hash_mb, multipv,
            accuracy_formula_version, classification_formula_version, wdl_model_version,
            execution_env, provenance, verification_status, completion_status,
            white_accuracy, black_accuracy, white_performance_estimate, black_performance_estimate,
            opening_name, eco_code, summary_counts, positions_compact, submitted_by_user_id, created_at, completed_at
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24,$25,$26,$27::jsonb,$28::jsonb,$29,$30,$31::jsonb,$32::jsonb,$33,$34,$35)
          ON CONFLICT (id) DO NOTHING`,
          [
            r.id, r.matchId, r.pgnHash, r.analysisLevel, r.engineName, r.engineVersion, r.nnueNetworkId,
            r.requestedTargetDepth, r.actualMinDepth, r.actualMaxDepth, r.actualAvgDepth, r.actualMedianDepth,
            r.totalNodes, r.totalDurationMs, r.threads, r.hashMb, r.multipv,
            r.accuracyFormulaVersion, r.classificationFormulaVersion, r.wdlModelVersion,
            r.executionEnv, r.provenance, r.verificationStatus, r.completionStatus,
            r.whiteAccuracy, r.blackAccuracy, JSON.stringify(r.whitePerformanceEstimate), JSON.stringify(r.blackPerformanceEstimate),
            r.openingName, r.ecoCode, JSON.stringify(r.summaryCounts), JSON.stringify(r.positions), r.submittedByUserId, r.createdAt, r.completedAt,
          ],
        );
      }

      // Mirror updated AI identities (ONLY those with recorded games!) & immutable rating history
      for (const ai of store.aiIdentities.values()) {
        if (ai.totalGames <= 0) continue;
        await client.query(
          `UPDATE ai_identities SET
             ratings = $2::jsonb,
             peak_ratings = $3::jsonb,
             stats_by_time_control = $4::jsonb,
             total_games = $5,
             wins = $6,
             losses = $7,
             draws = $8,
             last_match_at = $9
           WHERE id = $1`,
          [
            ai.id,
            JSON.stringify(ai.ratings),
            JSON.stringify(ai.peakRatings),
            JSON.stringify(ai.statsByTimeControl),
            ai.totalGames,
            ai.wins,
            ai.losses,
            ai.draws,
            ai.lastMatchAt,
          ],
        );
      }
      for (const h of store.aiRatingHistory) {
        await client.query(
          `INSERT INTO ai_rating_history (
            id, ai_identity_id, match_id, time_category, previous_rating, new_rating,
            rating_delta, rating_deviation, volatility, peak_rating, result, eligible_game_count, recorded_at
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
          ON CONFLICT (ai_identity_id, match_id) DO NOTHING`,
          [
            h.id, h.aiIdentityId, h.matchId, h.timeCategory, h.previousRating, h.newRating,
            h.ratingDelta, h.ratingDeviation, h.volatility, h.peakRating, h.result,
            h.eligibleGameCount, h.recordedAt,
          ],
        );
      }

      // Mirror versioned legal acceptances & deletion receipts idempotently
      for (const acc of store.legalAcceptances) {
        if (!store.users.has(acc.userId)) continue;
        await client.query(
          `INSERT INTO user_legal_acceptances (
            id, user_id, document_id, doc_type, version, content_hash, accepted_at, client_platform, app_version
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
          ON CONFLICT (user_id, doc_type, version, content_hash) DO NOTHING`,
          [
            acc.id, acc.userId, acc.documentId, acc.docType, acc.version,
            acc.contentHash, acc.acceptedAt, acc.clientPlatform, acc.appVersion,
          ],
        );
      }
      for (const del of store.accountDeletionRequests) {
        await client.query(
          `INSERT INTO account_deletion_requests (
            id, user_id, status, reason, anonymized_label, requested_at, completed_at
          ) VALUES ($1,$2,$3,$4,$5,$6,$7)
          ON CONFLICT (id) DO NOTHING`,
          [del.id, del.userId, del.status, del.reason, del.anonymizedLabel, del.requestedAt, del.completedAt],
        );
      }

      await client.query('COMMIT');
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }

    const res = await this.pool.query<{ payload: PersistedStorePayload }>(
      `SELECT payload FROM runtime_state_sync WHERE state_key = 'primary' LIMIT 1`,
    );
    this.migrationPointsFlushed = res.rows[0]?.payload?.ratingArchitectureVersion === 2;
    const migrationNeeded = res.rows.length > 0 && res.rows[0].payload?.ratingArchitectureVersion !== 2;
    if (res.rows.length > 0 && res.rows[0].payload) {
      hydrateStoreFromPayload(store, res.rows[0].payload);
      // Hydration has already reconciled the fictional roster country flags without resetting ratings.
      // Mark already-completed matches and ledger records so subsequent flushes are incremental!
      for (const m of store.matches.values()) {
        if (m.status === 'completed') {
          this.persistedCompletedMatchIds.add(m.id);
          if (m.ratingSystem === CATEGORY_RATING_SYSTEM && m.ratingScope === 'human_competitive') this.persistedCategorySettlementIds.add(m.id);
        }
      }
      for (const cl of store.rewardClaims.values()) this.persistedRewardClaimIds.add(cl.id);
      for (const tx of store.xpTransactions) this.persistedXpTxIds.add(tx.id);
      for (const tx of store.apTransactions) this.persistedApTxIds.add(tx.id);
    }

    // Reviews are immutable; seed deduplication from the actual normalized table
    // rather than trusting that every historic runtime snapshot row was mirrored.
    const persistedReviews = await this.pool.query<{id: string}>('SELECT id FROM game_reviews');
    for (const row of persistedReviews.rows) this.persistedReviewIds.add(row.id);

    // The independently committed avatar blob is authoritative if a crash occurred
    // between its write/delete and the next runtime-state snapshot.
    const avatars = await this.pool.query<{ user_id: string; version: number }>(
      'SELECT user_id, version FROM user_avatars',
    );
    // Finish cleanup of any account that was durably deleted but whose avatar
    // deletion was interrupted by a DB outage. Never rehydrate its photo version.
    for (const avatar of avatars.rows) {
      if (store.users.get(avatar.user_id)?.status === 'deleted') await this.delete(avatar.user_id);
    }
    reconcileStoredAvatarVersions(store, avatars.rows);

    // Overlay newer normalized active-match moves before restarting clocks.
    await this.hydrateActiveMatchesAndIdempotency(store);

    // Seed AI identities into normalized table idempotently (never resets existing ratings)
    await this.syncAiIdentitiesTable(store);

    // Sync versioned legal documents catalog idempotently (preserves draft/published status cleanly)
    await this.syncLegalDocumentsTable();

    rebaseRecoveredOnlineClocks(store, Date.now());
    // Persist the migrated rating snapshot, backups and reconstructed settlement ledger
    // atomically before clients can enter matchmaking. Re-running from the same old
    // snapshot after a failed transaction produces the same result.
    if (migrationNeeded) await this.flush(store);
    this.connected = true;
  }

  private async syncLegalDocumentsTable(): Promise<void> {
    const catalog = loadLegalCatalog();
    for (const d of catalog.documents) {
      await this.pool.query(
        `INSERT INTO legal_documents (
          id, doc_type, version, title, content_hash, language, publication_status,
          material_change, requires_mandatory_acceptance, summary, content_markdown,
          published_at, effective_at, updated_at
        ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,NOW())
        ON CONFLICT (id) DO UPDATE SET
          title = EXCLUDED.title,
          content_hash = EXCLUDED.content_hash,
          publication_status = EXCLUDED.publication_status,
          material_change = EXCLUDED.material_change,
          requires_mandatory_acceptance = EXCLUDED.requires_mandatory_acceptance,
          summary = EXCLUDED.summary,
          content_markdown = EXCLUDED.content_markdown,
          effective_at = EXCLUDED.effective_at,
          updated_at = NOW()`,
        [
          d.id, d.docType, d.version, d.title, d.contentHash, d.language,
          d.publicationStatus, d.materialChange, d.requiresMandatoryAcceptanceWhenPublished,
          d.summary, d.contentMarkdown,
          d.publicationStatus === 'published' ? new Date().toISOString() : null,
          d.effectiveDate ? new Date(d.effectiveDate).toISOString() : null,
        ],
      );
    }
  }

  private async syncAiIdentitiesTable(store: AscendraStore): Promise<void> {
    const rows = [...store.aiIdentities.values()].map((ai) => ({
      id: ai.id,
      handle: ai.handle,
      display_name: ai.displayName,
      country_code: ai.countryCode,
      avatar_id: ai.avatarId,
      bio: ai.bio,
      personality: ai.personality,
      opening_preferences: ai.openingPreferences,
      engine_config: ai.engineConfig,
      calibrated_strength_elo: ai.calibratedStrengthElo,
      ratings: ai.ratings,
      peak_ratings: ai.peakRatings,
      stats_by_time_control: ai.statsByTimeControl,
      total_games: ai.totalGames,
      wins: ai.wins,
      losses: ai.losses,
      draws: ai.draws,
      active: ai.active,
      created_at: ai.createdAt,
      last_match_at: ai.lastMatchAt,
    }));
    if (rows.length === 0) return;

    await this.pool.query(
      `INSERT INTO ai_identities (
        id, handle, display_name, country_code, avatar_id, bio, personality,
        opening_preferences, engine_config, calibrated_strength_elo,
        ratings, peak_ratings, stats_by_time_control, total_games, wins, losses, draws,
        active, created_at, last_match_at
      )
      SELECT
        r.id, r.handle, r.display_name, r.country_code, r.avatar_id, r.bio, r.personality,
        r.opening_preferences, r.engine_config, r.calibrated_strength_elo,
        r.ratings, r.peak_ratings, r.stats_by_time_control, r.total_games, r.wins, r.losses, r.draws,
        r.active, r.created_at, r.last_match_at
      FROM jsonb_to_recordset($1::jsonb) AS r(
        id uuid,
        handle text,
        display_name text,
        country_code text,
        avatar_id text,
        bio text,
        personality text,
        opening_preferences jsonb,
        engine_config jsonb,
        calibrated_strength_elo integer,
        ratings jsonb,
        peak_ratings jsonb,
        stats_by_time_control jsonb,
        total_games integer,
        wins integer,
        losses integer,
        draws integer,
        active boolean,
        created_at timestamptz,
        last_match_at timestamptz
      )
      ON CONFLICT (id) DO UPDATE SET country_code = EXCLUDED.country_code
      WHERE ai_identities.handle = EXCLUDED.handle
        AND ai_identities.display_name = EXCLUDED.display_name
        AND ai_identities.country_code IS DISTINCT FROM EXCLUDED.country_code`,
      [JSON.stringify(rows)],
    );
  }

  public async getStorageStats(): Promise<{ totalBytes: number; tables: Array<{ tableName: string; totalBytes: number; rowEstimate: number }> }> {
    const res = await this.pool.query<{ table_name: string; total_bytes: string; row_estimate: string }>(`
      SELECT
        c.relname AS table_name,
        pg_total_relation_size(c.oid)::text AS total_bytes,
        GREATEST(c.reltuples, 0)::bigint::text AS row_estimate
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname = 'public' AND c.relkind = 'r'
      ORDER BY pg_total_relation_size(c.oid) DESC
    `);
    const tables = res.rows.map((r) => ({
      tableName: r.table_name,
      totalBytes: Number(r.total_bytes),
      rowEstimate: Number(r.row_estimate),
    }));
    return {
      totalBytes: tables.reduce((s, t) => s + t.totalBytes, 0),
      tables,
    };
  }

  public async put(record: StoredAvatarRecord): Promise<void> {
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(
        `INSERT INTO user_avatars (
           user_id, mime_type, width, height, master_bytes, thumb_bytes,
           master_size_bytes, thumb_size_bytes, version, storage_backend, updated_at
         ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,NOW())
         ON CONFLICT (user_id) DO UPDATE SET
           mime_type = EXCLUDED.mime_type,
           width = EXCLUDED.width,
           height = EXCLUDED.height,
           master_bytes = EXCLUDED.master_bytes,
           thumb_bytes = EXCLUDED.thumb_bytes,
           master_size_bytes = EXCLUDED.master_size_bytes,
           thumb_size_bytes = EXCLUDED.thumb_size_bytes,
           version = EXCLUDED.version,
           storage_backend = EXCLUDED.storage_backend,
           updated_at = NOW()`,
        [
          record.userId, record.mimeType, record.width, record.height,
          record.masterBytes, record.thumbBytes, record.masterSizeBytes,
          record.thumbSizeBytes, record.version, record.storageBackend,
        ],
      );
      await client.query(`UPDATE profiles SET avatar_version = $2, updated_at = NOW() WHERE user_id = $1`, [
        record.userId,
        record.version,
      ]);
      await client.query('COMMIT');
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }
  }

  public async get(userId: string): Promise<StoredAvatarRecord | null> {
    const res = await this.pool.query(
      `SELECT user_id, mime_type, width, height, master_bytes, thumb_bytes,
              master_size_bytes, thumb_size_bytes, version, storage_backend, updated_at
       FROM user_avatars WHERE user_id = $1`,
      [userId],
    );
    const r = res.rows[0];
    if (!r) return null;
    return {
      userId: r.user_id,
      mimeType: r.mime_type,
      width: r.width,
      height: r.height,
      masterBytes: r.master_bytes,
      thumbBytes: r.thumb_bytes,
      masterSizeBytes: r.master_size_bytes,
      thumbSizeBytes: r.thumb_size_bytes,
      version: r.version,
      storageBackend: r.storage_backend,
      updatedAt: r.updated_at instanceof Date ? r.updated_at.toISOString() : String(r.updated_at),
    };
  }

  public async delete(userId: string): Promise<void> {
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(`DELETE FROM user_avatars WHERE user_id = $1`, [userId]);
      await client.query(`UPDATE profiles SET avatar_version = 0, updated_at = NOW() WHERE user_id = $1`, [userId]);
      await client.query('COMMIT');
    } catch (err) {
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }
  }

  /**
   * Schedules a durable flush.
   * - `immediate = true` (completed matches, resignations, draws, account registration, purchases)
   *   flushes quickly without waiting for a slow interval.
   * - Idle servers do zero background writes so Neon Free compute scales to zero cleanly.
   */
  public markDirty(store: AscendraStore, immediate = false, moveOnly = false): void {
    this.dirty = true;
    if (this.closing) return;
    if (!moveOnly) this.needsFullSnapshot = true;
    const delay = immediate ? 150 : this.flushDebounceMs;
    if (this.flushTimer && !immediate) return;
    if (this.flushTimer) {
      clearTimeout(this.flushTimer);
      this.flushTimer = null;
    }
    this.flushTimer = setTimeout(() => {
      this.flushTimer = null;
      void this.drainDirty(store);
    }, delay);
    this.flushTimer.unref?.();
  }

  public async flushNow(store: AscendraStore): Promise<void> {
    if (this.flushTimer) {
      clearTimeout(this.flushTimer);
      this.flushTimer = null;
    }
    this.dirty = true;
    this.needsFullSnapshot = true;
    while (this.isFlushing) {
      await new Promise((r) => setTimeout(r, 25));
    }
    if (this.dirty) {
      await this.drainDirty(store);
    }
    if (this.lastFlushError) {
      throw new Error(this.lastFlushError);
    }
  }

  private async drainDirty(store: AscendraStore): Promise<void> {
    if (this.isFlushing) return;
    this.isFlushing = true;
    try {
      while (this.dirty) {
        this.dirty = false;
        await this.flush(store);
      }
      this.connected = true;
      this.lastFlushError = null;
      this.flushRetryMs = 1000;
    } catch (err) {
      this.connected = false;
      this.dirty = true;
      this.lastFlushError = err instanceof Error ? err.message : String(err);
      console.error('[PostgresPersistence] flush error:', this.lastFlushError);
    } finally {
      this.isFlushing = false;
      if (this.dirty && !this.closing && !this.flushTimer) {
        const delay = this.flushRetryMs;
        this.flushRetryMs = Math.min(60_000, delay * 2);
        this.flushTimer = setTimeout(() => {
          this.flushTimer = null;
          void this.drainDirty(store);
        }, delay);
        this.flushTimer.unref?.();
      }
    }
  }

  private async hydrateActiveMatchesAndIdempotency(store: AscendraStore): Promise<void> {
    try {
      const idempRows = await this.pool.query<{
        user_id: string;
        match_id: string;
        idempotency_key: string;
        request_fingerprint: string;
        expected_ply: number | null;
        player_uci: string;
        response_json: Record<string, unknown>;
        created_at: Date | string;
      }>(`SELECT user_id, match_id, idempotency_key, request_fingerprint, expected_ply, player_uci, response_json, created_at FROM bot_move_idempotency`);
      for (const r of idempRows.rows) {
        const key = `${r.user_id}:${r.match_id}:${r.idempotency_key}`;
        if (!store.botMoveIdempotency.has(key)) {
          store.botMoveIdempotency.set(key, {
            userId: r.user_id,
            matchId: r.match_id,
            idempotencyKey: r.idempotency_key,
            requestFingerprint: r.request_fingerprint,
            expectedPly: r.expected_ply,
            playerUci: r.player_uci,
            responseJson: r.response_json,
            createdAt: r.created_at instanceof Date ? r.created_at.toISOString() : String(r.created_at),
          });
        }
        this.persistedBotMoveIdempKeys.add(key);
      }

      const activeRows = await this.pool.query<{
        id: string;
        current_fen: string;
        pgn: string;
        white_time_ms: number | string;
        black_time_ms: number | string;
        last_move_at: Date | string | null;
        status: string;
        outcome: string | null;
        termination_reason: string | null;
        completed_at: Date | string | null;
        ai_identity_id: string | null;
        player_color: string | null;
        verification_level: string | null;
        match_classification: string | null;
      }>(`SELECT id, current_fen, pgn, white_time_ms, black_time_ms, last_move_at, status, outcome, termination_reason, completed_at,
                ai_identity_id,player_color,verification_level,match_classification FROM matches WHERE status = 'active'`);
      for (const row of activeRows.rows) {
        const match = store.matches.get(row.id);
        if (!match || match.status !== 'active') continue;
        if (store.isOnlineAiMatch(match) && (row.ai_identity_id !== match.aiIdentityId ||
            row.player_color !== match.playerColor || row.verification_level !== match.verificationLevel ||
            row.match_classification !== match.matchClassification)) {
          throw new Error('Invalid persisted online AI match metadata');
        }
        const moveRows = await this.pool.query<{
          ply: number;
          san: string;
          uci: string;
          fen_after: string;
          elapsed_ms: number;
          server_timestamp: Date | string;
        }>(`SELECT ply, san, uci, fen_after, elapsed_ms, server_timestamp FROM match_moves WHERE match_id = $1 ORDER BY ply ASC`, [row.id]);
        overlayRecoveredActiveMoves(match, row, moveRows.rows.map((mv) => ({
          ply: mv.ply, san: mv.san, uci: mv.uci, fenAfter: mv.fen_after,
          elapsedMs: mv.elapsed_ms,
          serverTimestamp: mv.server_timestamp instanceof Date ? mv.server_timestamp.toISOString() : String(mv.server_timestamp),
        })));
        // Only count rows actually present in the normalized table.
        this.persistedMatchMoveCounts.set(match.id, moveRows.rows.length);
      }
    } catch (err) {
      // Serving stale matches after a failed recovery can silently lose accepted moves.
      throw new Error('Active match recovery failed', { cause: err });
    }
  }

  public async flush(store: AscendraStore): Promise<void> {
    const writeFullSnapshot = this.needsFullSnapshot;
    // Consume this flag before the first await. Mutations arriving during the
    // transaction can schedule their own full snapshot and must not be erased.
    this.needsFullSnapshot = false;
    // Freeze canonical state before ANY await. A move may finish while SQL is
    // running; that later result is persisted by the next dirty flush, not
    // leaked into this snapshot's rating/ledger rows.
    const snapshotJson = writeFullSnapshot ? JSON.stringify(serializeStorePayload(store)) : null;
    const frozen = snapshotJson ? JSON.parse(snapshotJson) as PersistedStorePayload : null;
    const frozenRatings = frozen ? new Map(frozen.ratings) : null;
    const frozenMatchRows = frozen ? frozen.matches.map(([,m]) => m as MatchRecord) : null;
    const frozenUserIds = frozen ? new Set(frozen.users.map(([id]) => id)) : null;
    const frozenMatchIds = frozen ? new Set(frozen.matches.map(([id]) => id)) : null;
    // Capture every normalized record that will be mirrored before first await.
    // JSON snapshot and normalized ledgers must describe the same logical instant.
    const view = writeFullSnapshot ? structuredClone({
      users:store.users, profiles:store.profiles, onlineProgression:store.onlineProgression,
      botProgress:store.botProgress, armyOwnership:store.armyOwnership, userTitles:store.userTitles,
      passwordResetTokens:store.passwordResetTokens, analysisJobs:store.analysisJobs,
      gameReviews:store.gameReviews, aiIdentities:store.aiIdentities, aiRatingHistory:store.aiRatingHistory,
      legalAcceptances:store.legalAcceptances, accountDeletionRequests:store.accountDeletionRequests,
      rewardClaims:store.rewardClaims, xpTransactions:store.xpTransactions, apTransactions:store.apTransactions,
    }) : null;
    const moveMatches = frozenMatchRows ?? structuredClone([...store.matches.values()].filter(m =>
      m.status === 'active' && m.moves.length !== (this.persistedMatchMoveCounts.get(m.id) ?? 0)));
    const matchIds = frozenMatchIds ?? new Set(store.matches.keys());
    const userIds = frozenUserIds ?? new Set(store.users.keys());
    const botIdempotency = structuredClone([...store.botMoveIdempotency.entries()].filter(([k])=>!this.persistedBotMoveIdempKeys.has(k)));
    const abortedIds = [...store.abortedMatchIdsToDelete];
    let client: pg.PoolClient;
    try {
      client = await this.pool.connect();
    } catch (err) {
      this.needsFullSnapshot ||= writeFullSnapshot;
      throw err;
    }
    try {
      await client.query('BEGIN');
      if (writeFullSnapshot) {

        await client.query(
          `INSERT INTO runtime_state_sync (state_key, payload, updated_at)
           VALUES ('primary', $1::jsonb, NOW())
           ON CONFLICT (state_key) DO UPDATE SET payload = EXCLUDED.payload, updated_at = NOW()`,
          [snapshotJson],
        );
      }

      const updatedUserHashes = new Map<string, string>();
      for (const user of view?.users.values() ?? []) {
        if (!writeFullSnapshot) break;
        if (!frozenUserIds?.has(user.id)) continue;
        const profile = view?.profiles.get(user.id);
        const prog = view?.onlineProgression.get(user.id);
        const userRatings = frozenRatings?.get(user.id);
        const bpMap = view?.botProgress.get(user.id);
        const owned = view?.armyOwnership.get(user.id);
        const titles = view?.userTitles.get(user.id);
        const userHash = crypto
          .createHash('sha1')
          .update(
            JSON.stringify({
              u: [user.username, user.email, user.passwordHash, user.isGuest, user.status, user.tokenVersion, user.emailVerified, user.passwordChangedAt],
              p: profile ? { ...profile, favoriteArmyIds: [...profile.favoriteArmyIds] } : null,
              o: prog ?? null,
              r: userRatings ?? null,
              b: bpMap ? [...bpMap.entries()].filter(([, bp]) => bp.unlocked || bp.defeatedOnce || bp.conquestWins > 0 || bp.practiceGames > 0 || bp.drawCount > 0 || bp.lossCount > 0) : null,
              a: owned ? [...owned.entries()] : null,
              t: titles ?? null,
            }),
          )
          .digest('hex');
        if (this.userFlushHashes.get(user.id) === userHash) {
          continue;
        }
        updatedUserHashes.set(user.id, userHash);
        await client.query(
          `INSERT INTO users (id, player_code, username, email, password_hash, is_guest, role, status, token_version, email_verified, password_changed_at)
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
           ON CONFLICT (id) DO UPDATE SET
             username = EXCLUDED.username,
             is_guest = EXCLUDED.is_guest,
             email = EXCLUDED.email,
             password_hash = EXCLUDED.password_hash,
             token_version = EXCLUDED.token_version,
             email_verified = EXCLUDED.email_verified,
             password_changed_at = EXCLUDED.password_changed_at,
             status = EXCLUDED.status,
             updated_at = NOW()`,
          [
            user.id,
            user.playerCode,
            user.username,
            user.email,
            user.passwordHash,
            user.isGuest,
            user.role,
            user.status,
            user.tokenVersion ?? 1,
            user.emailVerified ?? false,
            user.passwordChangedAt ?? null,
          ],
        );

        if (profile) {
          await client.query(
            `INSERT INTO profiles (
              user_id, display_name, total_xp, player_level, ap_balance, puzzle_rating, highest_defeated_bot_elo,
              country_code, favorite_opening, preferred_theme, bio, avatar_version, privacy_settings, preferences_json, ai_practice_ratings
            )
             VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13::jsonb,$14::jsonb,$15::jsonb)
             ON CONFLICT (user_id) DO UPDATE SET
               display_name = EXCLUDED.display_name,
               total_xp = EXCLUDED.total_xp,
               player_level = EXCLUDED.player_level,
               ap_balance = EXCLUDED.ap_balance,
               puzzle_rating = EXCLUDED.puzzle_rating,
               highest_defeated_bot_elo = EXCLUDED.highest_defeated_bot_elo,
               country_code = EXCLUDED.country_code,
               favorite_opening = EXCLUDED.favorite_opening,
               preferred_theme = EXCLUDED.preferred_theme,
               bio = EXCLUDED.bio,
               avatar_version = EXCLUDED.avatar_version,
               privacy_settings = EXCLUDED.privacy_settings,
               preferences_json = EXCLUDED.preferences_json,
               ai_practice_ratings = EXCLUDED.ai_practice_ratings,
               updated_at = NOW()`,
            [
              user.id,
              profile.displayName,
              profile.totalXp,
              profile.playerLevel,
              profile.apBalance,
              profile.puzzleRating,
              profile.highestDefeatedBotElo,
              profile.countryCode ?? 'UN',
              profile.favoriteOpening ?? '',
              profile.preferredTheme ?? 'standard',
              profile.bio ?? '',
              profile.avatarVersion ?? 0,
              JSON.stringify(profile.privacySettings ?? { showCountry: true, showRecentGames: true, allowChallenges: true }),
              JSON.stringify(profile.preferences ?? {}),
              JSON.stringify(profile.aiPracticeRatings ?? {}),
            ],
          );
          await client.query(
            `INSERT INTO equipped_armies (user_id, army_id, online_visual_mode, updated_at)
             VALUES ($1,$2,$3,NOW())
             ON CONFLICT (user_id) DO UPDATE SET
               army_id = EXCLUDED.army_id,
               online_visual_mode = EXCLUDED.online_visual_mode,
               updated_at = NOW()`,
            [user.id, profile.equippedArmyId, profile.onlineVisualMode],
          );
        }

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

        if (userRatings) {
          for (const cat of RATING_CATEGORIES) {
            const r = userRatings[cat];
            await client.query(
              `INSERT INTO category_ratings (user_id,time_category,rating,rating_deviation,volatility,games_played,provisional,peak_rating)
               VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
               ON CONFLICT (user_id,time_category) DO UPDATE SET
                rating=EXCLUDED.rating,rating_deviation=EXCLUDED.rating_deviation,volatility=EXCLUDED.volatility,
                games_played=EXCLUDED.games_played,provisional=EXCLUDED.provisional,
                peak_rating=GREATEST(category_ratings.peak_rating,EXCLUDED.peak_rating),updated_at=NOW()`,
              [user.id,cat,r.rating,r.rd,r.volatility,r.gamesPlayed,r.provisional,r.peakRating ?? r.rating]);
          }
          // Never update old normalized rating tables. They retain pre-Phase12 state.
          const backup = frozen?.categoryRatingMigrationBackups?.find(b => b.userId === user.id);
          if (backup) {
            await client.query(
              `INSERT INTO category_rating_migration_backups(user_id,archived_ratings,replayed_games,fallback_category)
               VALUES($1,$2::jsonb,$3,$4) ON CONFLICT(user_id) DO NOTHING`,
              [user.id,JSON.stringify(backup.original),backup.reconstructed,backup.fallbackCategory ?? null]);
          }
        }

        if (bpMap) {
          for (const bp of bpMap.values()) {
            if (!bp.unlocked && !bp.defeatedOnce && bp.conquestWins === 0 && bp.practiceGames === 0 && bp.drawCount === 0 && bp.lossCount === 0) {
              continue;
            }
            await client.query(
              `INSERT INTO bot_progression (
                user_id, bot_id, unlocked, defeated_once, conquest_wins,
                reward_eligible_wins_post_ownership, draw_count, loss_count, practice_games, best_performance, updated_at
              ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,NOW())
              ON CONFLICT (user_id, bot_id) DO UPDATE SET
                unlocked = EXCLUDED.unlocked,
                defeated_once = EXCLUDED.defeated_once,
                conquest_wins = EXCLUDED.conquest_wins,
                reward_eligible_wins_post_ownership = EXCLUDED.reward_eligible_wins_post_ownership,
                draw_count = EXCLUDED.draw_count,
                loss_count = EXCLUDED.loss_count,
                practice_games = EXCLUDED.practice_games,
                best_performance = EXCLUDED.best_performance,
                updated_at = NOW()`,
              [
                user.id,
                bp.botId,
                bp.unlocked,
                bp.defeatedOnce,
                bp.conquestWins,
                bp.rewardEligibleWinsPostOwnership,
                bp.drawCount,
                bp.lossCount,
                bp.practiceGames,
                bp.bestPerformance,
              ],
            );
          }
        }

        if (owned) {
          for (const rec of owned.values()) {
            await client.query(
              `INSERT INTO user_army_ownership (user_id, army_id, unlock_path, acquired_at, revoked, revoked_reason)
               VALUES ($1,$2,$3,$4,$5,$6)
               ON CONFLICT (user_id, army_id) DO UPDATE SET
                 revoked = EXCLUDED.revoked,
                 revoked_reason = EXCLUDED.revoked_reason`,
              [user.id, rec.armyId, rec.unlockPath, rec.acquiredAt, rec.revoked, rec.revokedReason],
            );
          }
        }

        if (titles) {
          for (const t of titles) {
            await client.query(
              `INSERT INTO user_titles (user_id, title_code, title_label, source, revoked)
               VALUES ($1,$2,$3,'progression',$4)
               ON CONFLICT (user_id, title_code) DO UPDATE SET
                 revoked = EXCLUDED.revoked`,
              [user.id, t.code, t.label, t.revoked],
            );
          }
        }
      }

      // Clean up any match row that was previously persisted while active and later aborted
      const idsToDelete = abortedIds.filter(id => !frozenMatchIds?.has(id));
      if (idsToDelete.length > 0) {
        await client.query(`DELETE FROM analysis_jobs WHERE match_id = ANY($1::uuid[])`, [idsToDelete]);
        await client.query(`DELETE FROM matches WHERE id = ANY($1::uuid[])`, [idsToDelete]);
        for (const id of idsToDelete) {
          this.persistedCompletedMatchIds.delete(id);
        }

      }

      // Mirror active or newly-completed matches (skip aborted, waiting_for_players, and already-persisted completed history!)
      const newlyCompletedIds: string[] = [];
      const newCategorySettlementIds: string[] = [];
      const updatedMoveCounts = new Map<string, number>();
      for (const source of moveMatches) {
        if (source.status === 'aborted' || source.status === 'waiting_for_players') continue;
        if (source.status === 'completed' && this.persistedCompletedMatchIds.has(source.id) &&
            !(source.ratingSystem === CATEGORY_RATING_SYSTEM && !this.persistedCategorySettlementIds.has(source.id))) continue;
        // Completed games and reward changes must be written with the full
        // snapshot. A newly completed game will be picked up by the next flush.
        if (!writeFullSnapshot && source.status !== 'active') continue;
        const prevCount = this.persistedMatchMoveCounts.get(source.id) ?? 0;
        if (!writeFullSnapshot && source.moves.length === prevCount) continue;
        // Freeze state and move count together before an asynchronous SQL write.
        const m = { ...source, moves: [...source.moves] };
        await client.query(
          `INSERT INTO matches (
            id, mode, time_category, time_control_label, initial_seconds, increment_seconds,
            white_user_id, black_user_id, bot_id, player_color, initial_fen, current_fen,
            pgn, white_time_ms, black_time_ms, last_move_at, status, outcome,
            termination_reason, is_reward_eligible, is_custom_position, verification_level, fair_play_status, created_at, completed_at,
            ai_identity_id, match_classification, rating_scope, rating_system, pgn_hash, duration_seconds, total_plies, origin, online_reward_tier_snapshot
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24,$25,$26,$27,$28,$29,$30,$31,$32,$33,$34)
          ON CONFLICT (id) DO UPDATE SET
            current_fen = EXCLUDED.current_fen,
            time_category = EXCLUDED.time_category, origin = EXCLUDED.origin,
            online_reward_tier_snapshot = COALESCE(matches.online_reward_tier_snapshot, EXCLUDED.online_reward_tier_snapshot),
            pgn = EXCLUDED.pgn,
            white_time_ms = EXCLUDED.white_time_ms,
            black_time_ms = EXCLUDED.black_time_ms,
            last_move_at = EXCLUDED.last_move_at,
            status = EXCLUDED.status,
            outcome = EXCLUDED.outcome,
            termination_reason = EXCLUDED.termination_reason,
            verification_level = EXCLUDED.verification_level,
            fair_play_status = EXCLUDED.fair_play_status,
            is_reward_eligible = EXCLUDED.is_reward_eligible,
            ai_identity_id = EXCLUDED.ai_identity_id,
            match_classification = EXCLUDED.match_classification,
            rating_scope = EXCLUDED.rating_scope, rating_system = EXCLUDED.rating_system,
            pgn_hash = EXCLUDED.pgn_hash, duration_seconds = EXCLUDED.duration_seconds, total_plies = EXCLUDED.total_plies,
            completed_at = EXCLUDED.completed_at`,
          [
            m.id,
            m.mode,
            m.timeCategory,
            m.timeControlLabel,
            m.initialSeconds,
            m.incrementSeconds,
            m.whiteUserId,
            m.blackUserId,
            m.botId,
            m.playerColor,
            m.initialFen,
            m.currentFen,
            m.pgn,
            Math.max(0, Math.round(m.whiteTimeMs)),
            Math.max(0, Math.round(m.blackTimeMs)),
            m.lastMoveAtMs ? new Date(m.lastMoveAtMs).toISOString() : null,
            m.status,
            m.outcome,
            m.terminationReason,
            m.isRewardEligible,
            Boolean(m.isCustomPosition),
            m.verificationLevel ?? 'standard',
            m.fairPlayStatus,
            m.createdAt,
            m.completedAt,
            m.aiIdentityId ?? null, m.matchClassification ?? null, m.ratingScope ?? null,
            m.ratingSystem ?? null, m.pgnHash ?? null, m.durationSeconds ?? null, m.moves.length, m.origin ?? null,
            m.onlineRewardTierSnapshot ? JSON.stringify(m.onlineRewardTierSnapshot) : null,
          ],
        );

        if (m.status === 'completed') {
          await client.query(
            `INSERT INTO match_results (
              match_id, white_rating_delta, black_rating_delta,
              white_xp_awarded, black_xp_awarded, white_ap_awarded, black_ap_awarded,
              white_rating_before,white_rating_after,black_rating_before,black_rating_after
            ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
            ON CONFLICT (match_id) DO UPDATE SET
              white_rating_delta = EXCLUDED.white_rating_delta,
              black_rating_delta = EXCLUDED.black_rating_delta,
              white_rating_before = EXCLUDED.white_rating_before, white_rating_after = EXCLUDED.white_rating_after,
              black_rating_before = EXCLUDED.black_rating_before, black_rating_after = EXCLUDED.black_rating_after,
              white_xp_awarded = EXCLUDED.white_xp_awarded,
              black_xp_awarded = EXCLUDED.black_xp_awarded,
              white_ap_awarded = EXCLUDED.white_ap_awarded,
              black_ap_awarded = EXCLUDED.black_ap_awarded`,
            [
              m.id,
              m.ratingDeltaWhite,
              m.ratingDeltaBlack,
              m.xpAwardedWhite,
              m.xpAwardedBlack,
              m.apAwardedWhite,
              m.apAwardedBlack,
              m.whiteRatingBefore ?? null,m.whiteRatingAfter ?? null,m.blackRatingBefore ?? null,m.blackRatingAfter ?? null,
            ],
          );
          if (m.ratingSystem === CATEGORY_RATING_SYSTEM && m.ratingScope === 'human_competitive' && m.timeCategory !== 'untimed') {
            newCategorySettlementIds.push(m.id);
            for (const [uid,before,after,delta] of [
              [m.whiteUserId,m.whiteRatingBefore,m.whiteRatingAfter,m.ratingDeltaWhite],
              [m.blackUserId,m.blackRatingBefore,m.blackRatingAfter,m.ratingDeltaBlack],
            ] as const) {
              if (!uid || before == null || after == null || delta == null) continue;
              await client.query(
                `INSERT INTO category_rating_settlements(match_id,user_id,time_category,rating_before,rating_after,rating_delta,source,settled_at)
                 VALUES($1,$2,$3,$4,$5,$6,'category_v2',COALESCE($7::timestamptz,NOW())) ON CONFLICT(match_id,user_id) DO NOTHING`,
                [m.id,uid,m.timeCategory,before,after,delta,m.ratingSettledAt ?? null],
              );
            }
          }
          for (const mv of m.moves) {
            await client.query(
              `INSERT INTO match_moves (match_id, ply, san, uci, fen_after, elapsed_ms, server_timestamp)
               VALUES ($1,$2,$3,$4,$5,$6,$7)
               ON CONFLICT (match_id, ply) DO NOTHING`,
              [m.id, mv.ply, mv.san, mv.uci, mv.fenAfter, Math.max(0, Math.round(mv.elapsedMs)), mv.serverTimestamp],
            );
          }
          updatedMoveCounts.set(m.id, m.moves.length);
          newlyCompletedIds.push(m.id);
        } else if (m.status === 'active' && m.moves.length > prevCount) {
          for (let i = prevCount; i < m.moves.length; i++) {
            const mv = m.moves[i];
            await client.query(
              `INSERT INTO match_moves (match_id, ply, san, uci, fen_after, elapsed_ms, server_timestamp)
               VALUES ($1,$2,$3,$4,$5,$6,$7)
               ON CONFLICT (match_id, ply) DO NOTHING`,
              [m.id, mv.ply, mv.san, mv.uci, mv.fenAfter, Math.max(0, Math.round(mv.elapsedMs)), mv.serverTimestamp],
            );
          }
          updatedMoveCounts.set(m.id, m.moves.length);
        }
      }

      // Mirror bot_move_idempotency rows (small delta, guarantees restart-safe idempotent replay!)
      const newIdempKeys: string[] = [];
      for (const [k, rec] of botIdempotency) {
        if (this.persistedBotMoveIdempKeys.has(k)) continue;
        if (!userIds.has(rec.userId) || !matchIds.has(rec.matchId)) continue;
        await client.query(
          `INSERT INTO bot_move_idempotency (
            user_id, match_id, idempotency_key, request_fingerprint, expected_ply, player_uci, response_json, created_at
          ) VALUES ($1,$2,$3,$4,$5,$6,$7::jsonb,$8)
          ON CONFLICT (user_id, match_id, idempotency_key) DO NOTHING`,
          [rec.userId, rec.matchId, rec.idempotencyKey, rec.requestFingerprint, rec.expectedPly, rec.playerUci, JSON.stringify(rec.responseJson), rec.createdAt],
        );
        newIdempKeys.push(k);
      }

      const newReviewIds: string[] = [];
      if (writeFullSnapshot) {
        for (const tok of view?.passwordResetTokens.values() ?? []) {
        if (!userIds.has(tok.userId)) continue;
        await client.query(
          `INSERT INTO password_reset_tokens (id, user_id, token_hash, expires_at, used_at, created_at)
           VALUES ($1,$2,$3,$4,$5,$6)
           ON CONFLICT (id) DO UPDATE SET used_at = EXCLUDED.used_at`,
          [tok.id, tok.userId, tok.tokenHash, tok.expiresAt, tok.usedAt, tok.createdAt],
        );
      }

      for (const j of view?.analysisJobs.values() ?? []) {
        if (!matchIds.has(j.matchId)) continue;
        await client.query(
          `INSERT INTO analysis_jobs (
            id, match_id, pgn_hash, analysis_level, priority, status, worker_identity,
            lease_expires_at, attempt_count, max_attempts, progress_pct, completed_positions,
            total_positions, last_checkpoint, failure_reason, retry_at, requested_by_user_id, created_at, updated_at
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19)
          ON CONFLICT (id) DO UPDATE SET
            priority = EXCLUDED.priority,
            status = EXCLUDED.status,
            worker_identity = EXCLUDED.worker_identity,
            lease_expires_at = EXCLUDED.lease_expires_at,
            attempt_count = EXCLUDED.attempt_count,
            progress_pct = EXCLUDED.progress_pct,
            completed_positions = EXCLUDED.completed_positions,
            last_checkpoint = EXCLUDED.last_checkpoint,
            failure_reason = EXCLUDED.failure_reason,
            updated_at = EXCLUDED.updated_at`,
          [
            j.id, j.matchId, j.pgnHash, j.analysisLevel, j.priority, j.status, j.workerIdentity,
            j.leaseExpiresAt, j.attemptCount, j.maxAttempts, j.progressPct, j.completedPositions,
            j.totalPositions, j.lastCheckpoint, j.failureReason, j.retryAt, j.requestedByUserId, j.createdAt, j.updatedAt,
          ],
        );
      }

      for (const r of view?.gameReviews.values() ?? []) {
        if (this.persistedReviewIds.has(r.id) || !matchIds.has(r.matchId)) continue;
        await client.query(
          `INSERT INTO game_reviews (
            id, match_id, pgn_hash, analysis_level, engine_name, engine_version, nnue_network_id,
            requested_target_depth, actual_min_depth, actual_max_depth, actual_avg_depth, actual_median_depth,
            total_nodes, total_duration_ms, threads, hash_mb, multipv,
            accuracy_formula_version, classification_formula_version, wdl_model_version,
            execution_env, provenance, verification_status, completion_status,
            white_accuracy, black_accuracy, white_performance_estimate, black_performance_estimate,
            opening_name, eco_code, summary_counts, positions_compact, submitted_by_user_id, created_at, completed_at
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24,$25,$26,$27::jsonb,$28::jsonb,$29,$30,$31::jsonb,$32::jsonb,$33,$34,$35)
          ON CONFLICT (id) DO NOTHING`,
          [
            r.id, r.matchId, r.pgnHash, r.analysisLevel, r.engineName, r.engineVersion, r.nnueNetworkId,
            r.requestedTargetDepth, r.actualMinDepth, r.actualMaxDepth, r.actualAvgDepth, r.actualMedianDepth,
            r.totalNodes, r.totalDurationMs, r.threads, r.hashMb, r.multipv,
            r.accuracyFormulaVersion, r.classificationFormulaVersion, r.wdlModelVersion,
            r.executionEnv, r.provenance, r.verificationStatus, r.completionStatus,
            r.whiteAccuracy, r.blackAccuracy, JSON.stringify(r.whitePerformanceEstimate), JSON.stringify(r.blackPerformanceEstimate),
            r.openingName, r.ecoCode, JSON.stringify(r.summaryCounts), JSON.stringify(r.positions), r.submittedByUserId, r.createdAt, r.completedAt,
          ],
        );
        newReviewIds.push(r.id);
      }

      // Mirror updated AI identities (ONLY those with recorded games!) & immutable rating history
      for (const ai of view?.aiIdentities.values() ?? []) {
        if (ai.totalGames <= 0) continue;
        await client.query(
          `UPDATE ai_identities SET
             ratings = $2::jsonb,
             peak_ratings = $3::jsonb,
             stats_by_time_control = $4::jsonb,
             total_games = $5,
             wins = $6,
             losses = $7,
             draws = $8,
             last_match_at = $9
           WHERE id = $1`,
          [
            ai.id,
            JSON.stringify(ai.ratings),
            JSON.stringify(ai.peakRatings),
            JSON.stringify(ai.statsByTimeControl),
            ai.totalGames,
            ai.wins,
            ai.losses,
            ai.draws,
            ai.lastMatchAt,
          ],
        );
      }
      for (const h of view?.aiRatingHistory ?? []) {
        await client.query(
          `INSERT INTO ai_rating_history (
            id, ai_identity_id, match_id, time_category, previous_rating, new_rating,
            rating_delta, rating_deviation, volatility, peak_rating, result, eligible_game_count, recorded_at
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13)
          ON CONFLICT (ai_identity_id, match_id) DO NOTHING`,
          [
            h.id, h.aiIdentityId, h.matchId, h.timeCategory, h.previousRating, h.newRating,
            h.ratingDelta, h.ratingDeviation, h.volatility, h.peakRating, h.result,
            h.eligibleGameCount, h.recordedAt,
          ],
        );
      }

      // Mirror versioned legal acceptances & deletion receipts idempotently
      for (const acc of view?.legalAcceptances ?? []) {
        if (!userIds.has(acc.userId)) continue;
        await client.query(
          `INSERT INTO user_legal_acceptances (
            id, user_id, document_id, doc_type, version, content_hash, accepted_at, client_platform, app_version
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
          ON CONFLICT (user_id, doc_type, version, content_hash) DO NOTHING`,
          [
            acc.id, acc.userId, acc.documentId, acc.docType, acc.version,
            acc.contentHash, acc.acceptedAt, acc.clientPlatform, acc.appVersion,
          ],
        );
      }
      for (const del of view?.accountDeletionRequests ?? []) {
        await client.query(
          `INSERT INTO account_deletion_requests (
            id, user_id, status, reason, anonymized_label, requested_at, completed_at
          ) VALUES ($1,$2,$3,$4,$5,$6,$7)
          ON CONFLICT (id) DO NOTHING`,
          [del.id, del.userId, del.status, del.reason, del.anonymizedLabel, del.requestedAt, del.completedAt],
        );
      }
      }

      // Mirror reward_claims, xp_transactions, and ap_transactions idempotently (append-only!)
      const newClaimIds: string[] = [];
      for (const cl of view?.rewardClaims.values() ?? []) {
        if (!writeFullSnapshot) break;
        if (this.persistedRewardClaimIds.has(cl.id) || !userIds.has(cl.userId)) continue;
        const linkedMatchId = cl.matchId && matchIds.has(cl.matchId) ? cl.matchId : null;
        await client.query(
          `INSERT INTO reward_claims (
            id, idempotency_key, user_id, match_id, claim_type, xp_amount, ap_amount, army_id, status, created_at
          ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)
          ON CONFLICT DO NOTHING`,
          [cl.id, cl.idempotencyKey, cl.userId, linkedMatchId, cl.claimType, cl.xpAmount, cl.apAmount, cl.armyId, cl.status, cl.createdAt],
        );
        newClaimIds.push(cl.id);
      }

      const newXpIds: string[] = [];
      for (const tx of view?.xpTransactions ?? []) {
        if (!writeFullSnapshot) break;
        if (this.persistedXpTxIds.has(tx.id) || !userIds.has(tx.userId)) continue;
        const linkedMatchId = tx.matchId && matchIds.has(tx.matchId) ? tx.matchId : null;
        await client.query(
          `INSERT INTO xp_transactions (id, user_id, amount, reason, match_id, created_at)
           VALUES ($1,$2,$3,$4,$5,$6)
           ON CONFLICT (id) DO NOTHING`,
          [tx.id, tx.userId, tx.amount, tx.reason, linkedMatchId, tx.createdAt],
        );
        newXpIds.push(tx.id);
      }

      const newApIds: string[] = [];
      for (const tx of view?.apTransactions ?? []) {
        if (!writeFullSnapshot) break;
        if (this.persistedApTxIds.has(tx.id) || !userIds.has(tx.userId)) continue;
        const linkedMatchId = tx.matchId && matchIds.has(tx.matchId) ? tx.matchId : null;
        await client.query(
          `INSERT INTO ap_transactions (id, user_id, amount, balance_after, reason, match_id, created_at)
           VALUES ($1,$2,$3,$4,$5,$6,$7)
           ON CONFLICT (id) DO NOTHING`,
          [tx.id, tx.userId, tx.amount, tx.balanceAfter, tx.reason, linkedMatchId, tx.createdAt],
        );
        newApIds.push(tx.id);
      }

      const flushMigrationPoints = writeFullSnapshot && !this.migrationPointsFlushed;
      if (flushMigrationPoints) for (const point of frozen?.migratedCategoryRatingPoints ?? []) {
        await client.query(
          `INSERT INTO category_rating_settlements(match_id,user_id,time_category,rating_before,rating_after,rating_delta,source,settled_at)
           VALUES($1,$2,$3,$4,$5,$6,'phase11_replay',$7) ON CONFLICT(match_id,user_id) DO NOTHING`,
          [point.matchId,point.userId,point.timeCategory,point.before,point.rating,point.delta,point.timestamp]);
      }
      await client.query('COMMIT');
      if (flushMigrationPoints) this.migrationPointsFlushed = true;
      for (const [uid, h] of updatedUserHashes.entries()) this.userFlushHashes.set(uid, h);
      for (const [mid, cnt] of updatedMoveCounts.entries()) this.persistedMatchMoveCounts.set(mid, cnt);
      for (const k of newIdempKeys) this.persistedBotMoveIdempKeys.add(k);
      for (const id of newlyCompletedIds) this.persistedCompletedMatchIds.add(id);
      for (const id of newCategorySettlementIds) this.persistedCategorySettlementIds.add(id);
      for (const id of idsToDelete) store.abortedMatchIdsToDelete.delete(id);
      for (const id of newReviewIds) this.persistedReviewIds.add(id);
      for (const id of newClaimIds) this.persistedRewardClaimIds.add(id);
      for (const id of newXpIds) this.persistedXpTxIds.add(id);
      for (const id of newApIds) this.persistedApTxIds.add(id);
      this.connected = true;
    } catch (err) {
      this.needsFullSnapshot ||= writeFullSnapshot;
      await client.query('ROLLBACK');
      throw err;
    } finally {
      client.release();
    }
  }

  public async close(store: AscendraStore): Promise<void> {
    this.closing = true;
    if (this.flushTimer) {
      clearTimeout(this.flushTimer);
      this.flushTimer = null;
    }
    try {
      if (this.dirty || store.users.size > 0) {
        await this.flushNow(store);
      }
    } finally {
      this.connected = false;
      await this.pool.end();
    }
  }
}

/** A normalized move stream can be newer than the last full snapshot. */
export function overlayRecoveredActiveMoves(
  match: MatchRecord,
  row: { current_fen: string; pgn: string; white_time_ms: number | string; black_time_ms: number | string; last_move_at: Date | string | null },
  moves: MatchMoveRecord[],
): void {
  if (match.status !== 'active' || moves.length <= match.moves.length) return;
  if (moves.some((m, i) => m.ply !== i + 1) || moves.at(-1)?.fenAfter !== row.current_fen ||
      match.moves.some((m, i) => m.uci !== moves[i]?.uci)) {
    throw new Error('Invalid persisted active move history');
  }
  const added = moves.length - match.moves.length;
  match.moves = moves;
  match.fenHistory = [match.initialFen, ...moves.map(m => m.fenAfter)];
  match.currentFen = row.current_fen;
  match.pgn = row.pgn;
  match.whiteTimeMs = Number(row.white_time_ms);
  match.blackTimeMs = Number(row.black_time_ms);
  match.lastMoveAtMs = row.last_move_at ? new Date(row.last_move_at).getTime() : match.lastMoveAtMs;
  if (!match.botId) {
    match.drawOfferedBy = null;
    match.revision = (match.revision ?? 1) + added;
  }
}

/** Downtime is not either player's thinking time. Resume from the last
 * durable clock checkpoint, with a fresh reconnect grace interval. */
export function rebaseRecoveredOnlineClocks(store: AscendraStore, now: number): void {
  for (const match of store.matches.values()) {
    if (match.botId || match.status !== 'active') continue;
    if (match.initialSeconds > 0) match.lastMoveAtMs = now;
    if (match.disconnectedWhiteAtMs != null) match.disconnectedWhiteAtMs = now;
    if (match.disconnectedBlackAtMs != null) match.disconnectedBlackAtMs = now;
  }
}

export interface PersistedStorePayload {
  ratingArchitectureVersion?: 2;
  categoryRatingMigrationBackups?: CategoryRatingMigrationBackup[];
  migratedCategoryRatingPoints?: CategoryRatingPoint[];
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
  friendChallenges?: Array<[string, unknown]>;
  friendships: Array<[string, string[]]>;
  blocks: Array<[string, string[]]>;
  privateRooms?: Array<[string, unknown]>;
  notifications: Array<[string, unknown[]]>;
  // Optional for snapshots written before reports/tournaments were persisted.
  reports?: Array<[string, ReportRecord]>;
  tournaments?: Array<[string, TournamentRecord]>;
  sanctions: Array<[string, unknown]>;
  investigations: Array<[string, unknown]>;
  appeals: Array<[string, unknown]>;
  auditLogs: unknown[];
  aiIdentities?: Array<[string, unknown]>;
  aiRatingHistory?: unknown[];
  gameReviews?: Array<[string, unknown]>;
  analysisJobs?: Array<[string, unknown]>;
  reviewEntitlements?: Array<[string, unknown]>;
  botMoveIdempotency?: Array<[string, unknown]>;
  passwordResetTokens?: Array<[string, unknown]>;
  legalAcceptances?: unknown[];
  accountDeletionRequests?: unknown[];
}

export function reconcileStoredAvatarVersions(store: AscendraStore, rows: ReadonlyArray<{ user_id: string; version: number }>): void {
  const versions = new Map(rows.map(row => [row.user_id, row.version]));
  for (const [userId, profile] of store.profiles) {
    profile.avatarVersion = store.users.get(userId)?.status === 'deleted' ? 0 : versions.get(userId) ?? 0;
  }
}

export function serializeStorePayload(store: AscendraStore): PersistedStorePayload {
  return {
    ratingArchitectureVersion: 2,
    categoryRatingMigrationBackups: [...store.categoryRatingMigrationBackups.values()],
    migratedCategoryRatingPoints: [...store.migratedCategoryRatingPoints],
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
    friendChallenges: [...store.friendChallenges.entries()],
    friendships: [...store.friendships.entries()].map(([uid, set]) => [uid, [...set]]),
    blocks: [...store.blocks.entries()].map(([uid, set]) => [uid, [...set]]),
    privateRooms: [...store.privateRooms.entries()],
    notifications: [...store.notifications.entries()],
    reports: [...store.reports.entries()].map(([id, report]) => [id, { ...report }]),
    tournaments: [...store.tournaments.entries()].map(([id, tournament]) => [
      id, { ...tournament, participants: tournament.participants.map((p) => ({ ...p })) },
    ]),
    sanctions: [...store.sanctions.entries()],
    investigations: [...store.investigations.entries()],
    appeals: [...store.appeals.entries()],
    auditLogs: [...store.auditLogs],
    aiIdentities: [...store.aiIdentities.entries()],
    aiRatingHistory: [...store.aiRatingHistory],
    gameReviews: [...store.gameReviews.entries()],
    analysisJobs: [...store.analysisJobs.entries()],
    reviewEntitlements: [...store.reviewEntitlements.entries()],
    botMoveIdempotency: [...store.botMoveIdempotency.entries()],
    passwordResetTokens: [...store.passwordResetTokens.entries()],
    legalAcceptances: [...store.legalAcceptances],
    accountDeletionRequests: [...store.accountDeletionRequests],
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
  for (const [k, v] of data.ratings) {
    store.ratings.set(k, structuredClone(v));
  }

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
  store.categoryRatingMigrationBackups.clear();
  store.migratedCategoryRatingPoints.length = 0;
  if (data.ratingArchitectureVersion === 2) {
    for (const backup of data.categoryRatingMigrationBackups ?? []) store.categoryRatingMigrationBackups.set(backup.userId, backup);
    store.migratedCategoryRatingPoints.push(...(data.migratedCategoryRatingPoints ?? []));
  } else {
    const migration = migrateCategoryRatings(store.ratings, store.matches.values());
    for (const backup of migration.backups) store.categoryRatingMigrationBackups.set(backup.userId, backup);
    store.migratedCategoryRatingPoints.push(...migration.points);
  }
  // Existing games without a settlement enter the new category once when resumed/cleared.
  for (const m of store.matches.values()) {
    if (m.timeCategory !== 'untimed' && (m.status === 'active' || m.status === 'waiting_for_players' ||
        (m.status === 'completed' && m.fairPlayStatus === 'pending_verification' && m.ratingScope !== 'human_competitive'))) {
      // Preserve the original packaged reward tier for legacy in-flight/held
      // human matches before any Phase12 time-category reclassification.
      if (m.mode === 'ranked_online' && m.whiteUserId && m.blackUserId && !m.aiIdentityId && !m.onlineRewardTierSnapshot) {
        m.onlineRewardTierSnapshot = captureOnlineRewardTier(store.config.economy, m.timeCategory);
      }
      m.timeCategory = classifyTimeControl(m.initialSeconds, m.incrementSeconds);
      m.disconnectGraceSeconds = store.getDisconnectGraceSeconds(m.timeCategory, m.initialSeconds);
    }
  }

  store.friendRequests.clear();
  for (const [k, v] of data.friendRequests) store.friendRequests.set(k, v as never);

  store.friendChallenges.clear();
  for (const [k, v] of data.friendChallenges ?? []) store.friendChallenges.set(k, v as never);
  // Phase 10: Expire overdue pending challenges & deduplicate legacy duplicate pending pairs on hydration
  store.expirePendingChallenges();

  store.friendships.clear();
  for (const [uid, list] of data.friendships) store.friendships.set(uid, new Set(list));

  store.blocks.clear();
  for (const [uid, list] of data.blocks) store.blocks.set(uid, new Set(list));

  store.privateRooms.clear();
  for (const [k, v] of data.privateRooms ?? []) store.privateRooms.set(k, v as never);

  store.notifications.clear();
  for (const [uid, list] of data.notifications) store.notifications.set(uid, list.slice(0, 100) as never[]);

  store.reports.clear();
  for (const [k, v] of data.reports ?? []) store.reports.set(k, v);

  // Legacy payloads omitted tournaments; retain the freshly seeded catalog
  // on startup. New snapshots are authoritative including an explicit empty list.
  if (data.tournaments !== undefined) {
    store.tournaments.clear();
    for (const [k, v] of data.tournaments) store.tournaments.set(k, v);
  }

  store.sanctions.clear();
  for (const [k, v] of data.sanctions) store.sanctions.set(k, v as never);

  store.investigations.clear();
  for (const [k, v] of data.investigations) store.investigations.set(k, v as never);

  store.appeals.clear();
  for (const [k, v] of data.appeals) store.appeals.set(k, v as never);

  store.auditLogs.splice(0, store.auditLogs.length, ...(data.auditLogs as never[]));

  if (data.aiIdentities && data.aiIdentities.length > 0) {
    for (const [k, v] of data.aiIdentities) store.aiIdentities.set(k, v as never);
  }
  // Apply deterministic roster flag corrections to old snapshots after matches
  // and identities are loaded. No rating, history, or human flag is changed.
  store.seedAiPopulation();
  store.aiRatingHistory.splice(0, store.aiRatingHistory.length, ...((data.aiRatingHistory ?? []) as never[]));
  store.gameReviews.clear();
  for (const [k, v] of data.gameReviews ?? []) store.gameReviews.set(k, v as never);
  store.analysisJobs.clear();
  for (const [k, v] of data.analysisJobs ?? []) store.analysisJobs.set(k, v as never);
  store.reviewEntitlements.clear();
  for (const [k, v] of data.reviewEntitlements ?? []) store.reviewEntitlements.set(k, v as never);
  store.botMoveIdempotency.clear();
  for (const [k, v] of data.botMoveIdempotency ?? []) store.botMoveIdempotency.set(k, v as never);
  store.passwordResetTokens.clear();
  for (const [k, v] of data.passwordResetTokens ?? []) store.passwordResetTokens.set(k, v as never);
  store.legalAcceptances.splice(0, store.legalAcceptances.length, ...((data.legalAcceptances ?? []) as never[]));
  store.accountDeletionRequests.splice(0, store.accountDeletionRequests.length, ...((data.accountDeletionRequests ?? []) as never[]));
}
