import type pg from 'pg';

/**
 * Normalizes PostgreSQL connection strings for secure TLS verification without
 * triggering pg v8/v9 `sslmode=require` alias warnings.
 * - For remote/non-local URLs (e.g. Neon), upgrades `prefer`/`require`/`verify-ca`
 *   to explicit `sslmode=verify-full` and enforces `rejectUnauthorized: true`.
 * - Never disables certificate verification.
 */
export function normalizePostgresUrl(databaseUrl: string): {
  connectionString: string;
  ssl: { rejectUnauthorized: true } | undefined;
} {
  const isLocal =
    databaseUrl.includes('localhost') ||
    databaseUrl.includes('127.0.0.1') ||
    databaseUrl.includes('@postgres:');

  let normalized = databaseUrl;
  let wantsSsl = !isLocal;

  try {
    const parsed = new URL(databaseUrl);
    const mode = parsed.searchParams.get('sslmode')?.toLowerCase();
    const compat = parsed.searchParams.get('uselibpqcompat')?.toLowerCase();
    if (mode || !isLocal) {
      wantsSsl = true;
      if (compat !== 'true' && (!mode || mode === 'prefer' || mode === 'require' || mode === 'verify-ca')) {
        parsed.searchParams.set('sslmode', 'verify-full');
      }
      normalized = parsed.toString();
    }
  } catch {
    wantsSsl = databaseUrl.includes('sslmode=') || !isLocal;
  }

  return {
    connectionString: normalized,
    ssl: wantsSsl ? { rejectUnauthorized: true } : undefined,
  };
}

export function buildPgPoolConfig(databaseUrl: string): pg.PoolConfig {
  const { connectionString, ssl } = normalizePostgresUrl(databaseUrl);
  return {
    connectionString,
    max: 10,
    idleTimeoutMillis: 30_000,
    connectionTimeoutMillis: 15_000,
    statement_timeout: 15_000,
    ssl,
  };
}

export function buildPgClientConfig(databaseUrl: string): pg.ClientConfig {
  const { connectionString, ssl } = normalizePostgresUrl(databaseUrl);
  return {
    connectionString,
    connectionTimeoutMillis: 15_000,
    statement_timeout: 30_000,
    ssl,
  };
}
