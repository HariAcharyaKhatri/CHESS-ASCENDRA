import sharp, { type Metadata } from 'sharp';
import { DomainError } from '../../store/inMemoryStore.js';

export const AVATAR_MASTER_PX = 256;
export const AVATAR_THUMB_PX = 64;
export const AVATAR_MAX_INPUT_BYTES = 2 * 1024 * 1024; // 2 MB raw upload cap
export const AVATAR_MAX_MASTER_BYTES = 40 * 1024; // 40 KB hard stored cap
export const AVATAR_MAX_THUMB_BYTES = 12 * 1024; // 12 KB thumb cap
const MAX_INPUT_DIM = 4096; // Decompression-bomb guard
const MAX_INPUT_PIXELS = MAX_INPUT_DIM * MAX_INPUT_DIM;

const ALLOWED_FORMATS = new Set(['jpeg', 'png', 'webp']);

export interface StoredAvatarRecord {
  userId: string;
  mimeType: 'image/webp';
  width: number;
  height: number;
  masterBytes: Buffer;
  thumbBytes: Buffer;
  masterSizeBytes: number;
  thumbSizeBytes: number;
  version: number;
  storageBackend: 'postgres_bytea' | 'r2';
  updatedAt: string;
}

/**
 * Storage seam so swapping to Cloudflare R2 later requires changing ONLY this provider.
 */
export interface AvatarStorageProvider {
  put(record: StoredAvatarRecord): Promise<void>;
  get(userId: string): Promise<StoredAvatarRecord | null>;
  delete(userId: string): Promise<void>;
}

/**
 * Rejects SVG/XML/script polyglots by sniffing real binary headers BEFORE passing to sharp.
 */
export function sniffAllowedRasterHeader(buf: Buffer): boolean {
  if (buf.length < 12) return false;
  // JPEG: FF D8 FF
  if (buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) return true;
  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (
    buf[0] === 0x89 && buf[1] === 0x50 && buf[2] === 0x4e && buf[3] === 0x47 &&
    buf[4] === 0x0d && buf[5] === 0x0a && buf[6] === 0x1a && buf[7] === 0x0a
  ) return true;
  // WebP: "RIFF"...."WEBP"
  if (
    buf.subarray(0, 4).toString('ascii') === 'RIFF' &&
    buf.subarray(8, 12).toString('ascii') === 'WEBP'
  ) return true;
  return false;
}

/**
 * Securely validates, strips EXIF/GPS/camera metadata, square-crops, and adaptively
 * compresses user uploads into WebP (256x256 master <= 40 KB + 64x64 thumb <= 12 KB).
 */
export async function processAvatarUpload(
  rawBuffer: Buffer,
  userId: string,
  nextVersion: number,
): Promise<StoredAvatarRecord> {
  if (!rawBuffer || rawBuffer.length === 0) {
    throw new DomainError(400, 'Image payload is empty', 'AVATAR_EMPTY');
  }
  if (rawBuffer.length > AVATAR_MAX_INPUT_BYTES) {
    throw new DomainError(413, 'Image exceeds 2 MB upload limit', 'AVATAR_TOO_LARGE');
  }
  if (!sniffAllowedRasterHeader(rawBuffer)) {
    throw new DomainError(400, 'Only JPEG, PNG, or WebP images are allowed (SVG is blocked for security)', 'AVATAR_INVALID_FORMAT');
  }

  let meta: Metadata;
  try {
    meta = await sharp(rawBuffer, { limitInputPixels: MAX_INPUT_PIXELS, failOn: 'error' }).metadata();
  } catch {
    throw new DomainError(400, 'Corrupted or unsupported image data', 'AVATAR_CORRUPT');
  }

  if (!meta.format || !ALLOWED_FORMATS.has(meta.format)) {
    throw new DomainError(400, 'Unsupported image format', 'AVATAR_INVALID_FORMAT');
  }
  if (!meta.width || !meta.height || meta.width > MAX_INPUT_DIM || meta.height > MAX_INPUT_DIM) {
    throw new DomainError(400, 'Image dimensions exceed safe limit (4096x4096)', 'AVATAR_DIMENSIONS_INVALID');
  }

  // Note: .rotate() auto-orients from EXIF then sharp drops ALL EXIF/GPS/IPTC/XMP/ICC metadata by default!
  const qualityLadder = [80, 72, 64, 56, 48, 40, 32, 24];
  let masterBytes: Buffer | null = null;
  let width = AVATAR_MASTER_PX;
  let height = AVATAR_MASTER_PX;

  for (const dim of [AVATAR_MASTER_PX, 192, 160]) {
    for (const quality of qualityLadder) {
      const candidate = await sharp(rawBuffer, { limitInputPixels: MAX_INPUT_PIXELS })
        .rotate()
        .resize(dim, dim, { fit: 'cover', position: 'centre' })
        .webp({ quality, effort: 4 })
        .toBuffer();
      if (candidate.length <= AVATAR_MAX_MASTER_BYTES) {
        masterBytes = candidate;
        width = dim;
        height = dim;
        break;
      }
    }
    if (masterBytes) break;
  }

  if (!masterBytes) {
    throw new DomainError(413, 'Could not compress image under 40 KB storage limit', 'AVATAR_COMPRESSION_LIMIT');
  }

  let thumbBytes = await sharp(masterBytes)
    .resize(AVATAR_THUMB_PX, AVATAR_THUMB_PX, { fit: 'cover' })
    .webp({ quality: 70, effort: 4 })
    .toBuffer();
  if (thumbBytes.length > AVATAR_MAX_THUMB_BYTES) {
    thumbBytes = await sharp(masterBytes)
      .resize(AVATAR_THUMB_PX, AVATAR_THUMB_PX, { fit: 'cover' })
      .webp({ quality: 45, effort: 4 })
      .toBuffer();
  }

  return {
    userId,
    mimeType: 'image/webp',
    width,
    height,
    masterBytes,
    thumbBytes,
    masterSizeBytes: masterBytes.length,
    thumbSizeBytes: thumbBytes.length,
    version: nextVersion,
    storageBackend: 'postgres_bytea',
    updatedAt: new Date().toISOString(),
  };
}

/**
 * In-memory fallback strictly for local dev/unit tests when PostgreSQL is absent.
 */
export class MemoryAvatarStorage implements AvatarStorageProvider {
  private readonly items = new Map<string, StoredAvatarRecord>();
  async put(record: StoredAvatarRecord): Promise<void> { this.items.set(record.userId, record); }
  async get(userId: string): Promise<StoredAvatarRecord | null> { return this.items.get(userId) ?? null; }
  async delete(userId: string): Promise<void> { this.items.delete(userId); }
}
