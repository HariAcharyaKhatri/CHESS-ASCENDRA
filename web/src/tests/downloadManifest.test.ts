import {describe, expect, it} from 'vitest';
import {normalizeDownloadManifest} from '../pages/DownloadPage';

const root = 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases';
const asset = (filename: string) => ({url: root + '/latest/download/' + filename, sizeBytes: 123, sha256: 'a'.repeat(64)});
const manifest = {
  versionName: '1.0.105', tag: 'v1.0.105', universalVersionCode: 2105, arm64VersionCode: 4105,
  releaseDate: '2026-12-29T00:00:00Z', productionSigned: true, changelog: ['Fixes'],
  assets: {universal: asset('CHESS-ASCENDRA.apk'), arm64: asset('CHESS-ASCENDRA-arm64.apk'), aab: asset('CHESS-ASCENDRA.aab')},
};
describe('immutable release asset links', () => {
  it('pins old metadata even when latest points at a newer release', () => {
    const result = normalizeDownloadManifest(manifest);
    expect(result?.assets.arm64.url).toBe(root + '/download/v1.0.105/CHESS-ASCENDRA-arm64.apk');
    expect(result?.assets.universal.sha256).toBe('a'.repeat(64));
    expect(normalizeDownloadManifest(result)).toEqual(result);
  });
  it('rejects inconsistent versions, missing assets and mismatched release URLs', () => {
    expect(normalizeDownloadManifest({...manifest, tag:'v1.0.106'})).toBeNull();
    expect(normalizeDownloadManifest({...manifest, productionSigned:false})).toBeNull();
    expect(normalizeDownloadManifest({...manifest, productionSigned:undefined})).toBeNull();
    expect(normalizeDownloadManifest({...manifest, assets:{}})).toBeNull();
    expect(normalizeDownloadManifest({...manifest, assets:{...manifest.assets, arm64:{...manifest.assets.arm64,url:root+'/download/v1.0.106/CHESS-ASCENDRA-arm64.apk'}}})).toBeNull();
  });
});
