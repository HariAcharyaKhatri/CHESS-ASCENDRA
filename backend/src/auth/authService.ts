import crypto from 'node:crypto';
import jwt from 'jsonwebtoken';

export interface AuthTokenPayload {
  sub: string;
  username: string;
  role: 'player' | 'moderator' | 'admin';
  isGuest: boolean;
  tv?: number; // tokenVersion for immediate session invalidation on password change/reset
}

export const USERNAME_RULES = {
  minLength: 3,
  maxLength: 24,
  pattern: /^[a-zA-Z0-9_]+$/,
  caseSensitive: false,
  reserved: new Set([
    'admin',
    'administrator',
    'moderator',
    'support',
    'system',
    'ascendra',
    'chessascendra',
    'official',
    'staff',
  ]),
} as const;

export function validateUsername(raw: string): { valid: boolean; normalized: string; error: string | null } {
  const normalized = raw.trim();
  if (normalized.length < USERNAME_RULES.minLength) {
    return { valid: false, normalized, error: `Username must be at least ${USERNAME_RULES.minLength} characters.` };
  }
  if (normalized.length > USERNAME_RULES.maxLength) {
    return { valid: false, normalized, error: `Username must be at most ${USERNAME_RULES.maxLength} characters.` };
  }
  if (/\s/.test(normalized)) {
    return { valid: false, normalized, error: 'Spaces are not allowed in usernames.' };
  }
  if (!USERNAME_RULES.pattern.test(normalized)) {
    return { valid: false, normalized, error: 'Use only letters (A-Z, a-z), numbers (0-9), and underscores (_).' };
  }
  if (USERNAME_RULES.reserved.has(normalized.toLowerCase())) {
    return { valid: false, normalized, error: 'That username is reserved.' };
  }
  return { valid: true, normalized, error: null };
}

export function hashPassword(password: string): string {
  const salt = crypto.randomBytes(16).toString('hex');
  const derived = crypto.scryptSync(password, salt, 64).toString('hex');
  return `${salt}:${derived}`;
}

export function verifyPassword(password: string, storedHash: string): boolean {
  const parts = storedHash.split(':');
  if (parts.length !== 2) return false;
  const [salt, keyHex] = parts;
  const derived = crypto.scryptSync(password, salt, 64);
  const storedBuf = Buffer.from(keyHex, 'hex');
  if (derived.length !== storedBuf.length) return false;
  return crypto.timingSafeEqual(derived, storedBuf);
}

export function signAccessToken(payload: AuthTokenPayload, secret: string): string {
  return jwt.sign({ ...payload, tv: payload.tv ?? 1 }, secret, { algorithm: 'HS256', expiresIn: '7d' });
}

export function verifyAccessToken(token: string, secret: string): AuthTokenPayload {
  return jwt.verify(token, secret, { algorithms: ['HS256'] }) as AuthTokenPayload;
}

export function generatePasswordResetToken(): { rawToken: string; tokenHash: string; expiresAt: string } {
  const rawToken = crypto.randomBytes(32).toString('base64url');
  const tokenHash = hashResetToken(rawToken);
  const expiresAt = new Date(Date.now() + 30 * 60 * 1000).toISOString();
  return { rawToken, tokenHash, expiresAt };
}

export function hashResetToken(rawToken: string): string {
  return crypto.createHash('sha256').update(rawToken.trim()).digest('hex');
}

export function generatePlayerCode(): string {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  let out = 'ASC-';
  for (let i = 0; i < 6; i++) {
    out += chars[crypto.randomInt(0, chars.length)];
  }
  return out;
}

export function generateRoomCode(): string {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  let out = '';
  for (let i = 0; i < 6; i++) {
    out += chars[crypto.randomInt(0, chars.length)];
  }
  return out;
}
