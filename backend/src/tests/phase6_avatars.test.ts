import { describe, expect, it } from 'vitest';
import request from 'supertest';
import sharp from 'sharp';
import { createApp } from '../app.js';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { AVATAR_MAX_MASTER_BYTES, AVATAR_MAX_THUMB_BYTES } from '../modules/avatars/avatarService.js';

function makeServer() {
  const config = loadConfig();
  const store = new AscendraStore(config);
  const app = createApp(store, config);
  return { app, store };
}

describe('Phase 6 — Secure Compressed Profile Photos (WebP, EXIF-strip, SVG-block)', () => {
  it('accepts valid PNG/JPEG, crops 256x256 + 64x64 WebP, strips EXIF, enforces caps, serves cross-origin, and deletes on account removal', async () => {
    const { app } = makeServer();
    const reg = await request(app).post('/api/v1/auth/register').send({
      username: 'AvatarUser_01', email: 'avatar01@example.com', password: 'Password!1234',
    });
    const token = reg.body.token as string;
    const userId = reg.body.user.id as string;

    // Create a synthetic 600x400 noisy JPEG with fake EXIF orientation tag
    const sampleJpg = await sharp({
      create: { width: 600, height: 400, channels: 3, background: { r: 57, g: 124, b: 89 } },
    })
      .withMetadata({ exif: { IFD0: { Make: 'SecretCamera', Model: 'GPS-Leak-Test' } } })
      .jpeg({ quality: 90 })
      .toBuffer();

    // Unauthenticated upload rejected
    const unauth = await request(app)
      .put('/api/v1/profiles/me/avatar')
      .set('Content-Type', 'image/jpeg')
      .send(sampleJpg);
    expect(unauth.status).toBe(401);

    // SVG upload strictly rejected even if sent as image/png!
    const fakeSvg = Buffer.from('<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>');
    const svgRes = await request(app)
      .put('/api/v1/profiles/me/avatar')
      .set('Authorization', `Bearer ${token}`)
      .set('Content-Type', 'image/png')
      .send(fakeSvg);
    expect(svgRes.status).toBe(400);

    // Valid JPEG upload succeeds & compresses under 40 KB
    const up = await request(app)
      .put('/api/v1/profiles/me/avatar')
      .set('Authorization', `Bearer ${token}`)
      .set('Content-Type', 'image/jpeg')
      .send(sampleJpg);
    expect(up.status).toBe(200);
    expect(up.body.mimeType).toBe('image/webp');
    expect(up.body.width).toBe(256);
    expect(up.body.height).toBe(256);
    expect(up.body.masterSizeBytes).toBeGreaterThan(0);
    expect(up.body.masterSizeBytes).toBeLessThanOrEqual(AVATAR_MAX_MASTER_BYTES);
    expect(up.body.thumbSizeBytes).toBeLessThanOrEqual(AVATAR_MAX_THUMB_BYTES);
    expect(up.body.avatarVersion).toBeGreaterThan(0);
    const version = up.body.avatarVersion;

    // Serves WebP master with cross-origin policy header and NO EXIF leak
    const getRes = await request(app).get(`/api/v1/profiles/${userId}/avatar?v=${version}`).buffer(true).parse((res, cb) => {
      const chunks: Buffer[] = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => cb(null, Buffer.concat(chunks)));
    });
    expect(getRes.status).toBe(200);
    expect(getRes.headers['content-type']).toContain('image/webp');
    expect(getRes.headers['cross-origin-resource-policy']).toBe('cross-origin');
    const outMeta = await sharp(getRes.body as Buffer).metadata();
    expect(outMeta.format).toBe('webp');
    expect(outMeta.exif).toBeUndefined();

    // Thumb endpoint serves 64x64 WebP
    const thumbRes = await request(app).get(`/api/v1/profiles/${userId}/avatar?size=thumb&v=${version}`).buffer(true).parse((res, cb) => {
      const chunks: Buffer[] = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => cb(null, Buffer.concat(chunks)));
    });
    expect(thumbRes.status).toBe(200);
    const tMeta = await sharp(thumbRes.body as Buffer).metadata();
    expect(tMeta.width).toBe(64);
    expect(tMeta.height).toBe(64);

    // Delete account removes avatar cleanly (404)
    const del = await request(app)
      .delete('/api/v1/account')
      .set('Authorization', `Bearer ${token}`)
      .send({ password: 'Password!1234', confirmText: 'DELETE' });
    expect(del.status).toBe(200);
    const afterDel = await request(app).get(`/api/v1/profiles/${userId}/avatar`);
    expect(afterDel.status).toBe(404);
  });
});
