import React, { useEffect, useState } from 'react';
import { Download } from 'lucide-react';

interface VersionManifest {
  versionName: string;
  tag: string;
  universalVersionCode: number;
  arm64VersionCode: number;
  releaseDate: string;
  changelog: string[];
  assets: {
    universal: { url: string; sizeBytes: number; sha256: string };
    arm64: { url: string; sizeBytes: number; sha256: string };
    aab: { url: string; sizeBytes: number; sha256: string };
  };
}

const UNIV_URL = 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/CHESS-ASCENDRA.apk';
const ARM64_URL = 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/CHESS-ASCENDRA-arm64.apk';
const AAB_URL = 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/CHESS-ASCENDRA.aab';
const SUMS_URL = 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/SHA256SUMS.txt';
const RELEASE_ROOT = 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases';

export function normalizeDownloadManifest(raw: unknown): VersionManifest | null {
  if (!raw || typeof raw !== 'object') return null;
  const m = raw as VersionManifest;
  if (typeof m.versionName !== 'string' || !/^\d+\.\d+\.\d+$/.test(m.versionName) ||
      (m.tag !== undefined && m.tag !== 'v' + m.versionName) ||
      typeof m.releaseDate !== 'string' || !Number.isSafeInteger(m.universalVersionCode) ||
      !Number.isSafeInteger(m.arm64VersionCode) || !Array.isArray(m.changelog) ||
      !m.changelog.every(line => typeof line === 'string') || !m.assets) return null;
  const tag = 'v' + m.versionName;
  const assets = { ...m.assets };
  for (const [key, filename] of [['universal', 'CHESS-ASCENDRA.apk'], ['arm64', 'CHESS-ASCENDRA-arm64.apk'], ['aab', 'CHESS-ASCENDRA.aab']] as const) {
    const a = assets[key];
    const pinned = RELEASE_ROOT + '/download/' + tag + '/' + filename;
    if (!a || typeof a.sha256 !== 'string' || !/^[a-f0-9]{64}$/i.test(a.sha256) ||
        !Number.isSafeInteger(a.sizeBytes) || a.sizeBytes <= 0 ||
        (a.url !== pinned && a.url !== RELEASE_ROOT + '/latest/download/' + filename)) return null;
    assets[key] = {...a, url: pinned};
  }
  return {...m, tag, assets};
}

const fmtMb = (b?: number) => (b ? ` (${(b / (1024 * 1024)).toFixed(1)} MB)` : '');

export const DownloadPage: React.FC = () => {
  const [meta, setMeta] = useState<VersionManifest | null>(null);

  useEffect(() => {
    fetch('./version.json', { cache: 'no-store' }).then((r) => (r.ok ? r.json() : null)).then((d) => setMeta(normalizeDownloadManifest(d))).catch(() => {});
  }, []);

  return (
    <div style={{ maxWidth: 880 }}>
      <div className="page-header" style={{ alignItems: 'center' }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: 14 }}>
          <img src="./brand/favicon-192.png" alt="" style={{ width: 60, height: 60, borderRadius: 14, padding: 6, background: '#02151B', border: '1px solid rgba(134, 237, 186, 0.3)', boxShadow: '0 6px 16px rgba(0,0,0,0.3)', objectFit: 'contain', flexShrink: 0 }} />
          <div>
            <h1>Download Android App</h1>
            <div className="page-sub">Production-signed APK · 27 fantasy armies · Custom sound packs · Hands-Free Voice Chess</div>
          </div>
        </div>
        {meta && <span className="badge badge-gold">v{meta.versionName}</span>}
      </div>

      <div className="card" style={{ marginBottom: 14 }}>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 10, marginBottom: 12 }}>
          <a href={meta?.assets.arm64.url ?? ARM64_URL} className="btn btn-primary btn-lg">
            <Download size={18} /> ARM64 APK{fmtMb(meta?.assets.arm64.sizeBytes)}
          </a>
          <a href={meta?.assets.universal.url ?? UNIV_URL} className="btn">Universal APK{fmtMb(meta?.assets.universal.sizeBytes)}</a>
          <a href={meta?.assets.aab.url ?? AAB_URL} className="btn btn-sm">AAB{fmtMb(meta?.assets.aab.sizeBytes)}</a>
          <a href={meta ? RELEASE_ROOT + '/download/' + meta.tag + '/SHA256SUMS.txt' : SUMS_URL} className="btn btn-sm">SHA256SUMS.txt</a>
        </div>
        {meta && (
          <div className="tiny muted">
            Released <strong>{meta.releaseDate.slice(0, 10)}</strong> · Universal <code>{meta.universalVersionCode}</code> · ARM64 <code>{meta.arm64VersionCode}</code> · Min Android 7.0 (SDK 24)<br />
            ARM64 SHA-256: <code>{meta.assets.arm64.sha256}</code>
          </div>
        )}
      </div>

      <div className="grid grid-2">
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Installation</h3>
          <ol className="small secondary" style={{ paddingLeft: 18 }}>
            <li>Choose <strong>ARM64 APK</strong> for modern Android phones (or Universal for all devices).</li>
            <li>Approve <strong>Install unknown apps</strong> for your browser when prompted.</li>
            <li>Signed releases update cleanly in place and preserve all accounts and local data.</li>
          </ol>
        </div>
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Latest Changes</h3>
          {meta?.changelog?.length ? (
            <ul className="small secondary" style={{ paddingLeft: 18, margin: 0 }}>
              {meta.changelog.map((line, i) => <li key={i}>{line}</li>)}
            </ul>
          ) : (
            <p className="small muted">Check GitHub Releases for changelog history.</p>
          )}
        </div>
      </div>
    </div>
  );
};
