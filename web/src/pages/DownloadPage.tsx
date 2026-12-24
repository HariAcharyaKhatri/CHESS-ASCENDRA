import React, { useEffect, useState } from 'react';

interface VersionManifest {
  versionName: string;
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

function fmtMb(bytes?: number) {
  if (!bytes) return '—';
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

export const DownloadPage: React.FC = () => {
  const [meta, setMeta] = useState<VersionManifest | null>(null);

  useEffect(() => {
    fetch('./version.json')
      .then((r) => (r.ok ? r.json() : null))
      .then((d) => d && d.versionName && setMeta(d))
      .catch(() => {});
  }, []);

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Download Chess Ascendra for Android</h1>
          <div className="muted small">Production-signed builds · All 27 fantasy armies · Custom sound packs · Hands-Free Voice Chess</div>
        </div>
        {meta && <span className="badge badge-gold">v{meta.versionName}</span>}
      </div>

      <div className="card" style={{ marginBottom: 14 }}>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 10, marginBottom: 12 }}>
          <a href={meta?.assets.arm64.url ?? ARM64_URL} className="btn btn-primary">
            Download ARM64 APK ({fmtMb(meta?.assets.arm64.sizeBytes)}) — Recommended
          </a>
          <a href={meta?.assets.universal.url ?? UNIV_URL} className="btn">
            Download Universal APK ({fmtMb(meta?.assets.universal.sizeBytes)})
          </a>
          <a href={meta?.assets.aab.url ?? AAB_URL} className="btn btn-sm">
            AAB ({fmtMb(meta?.assets.aab.sizeBytes)})
          </a>
          <a href={SUMS_URL} className="btn btn-sm">SHA256SUMS.txt</a>
        </div>
        <div className="small muted">
          {meta ? (
            <>
              Released <strong>{meta.releaseDate.slice(0, 10)}</strong> · Universal versionCode <code>{meta.universalVersionCode}</code> · ARM64 versionCode <code>{meta.arm64VersionCode}</code> · Minimum Android 7.0 (SDK 24).
              <br />
              ARM64 SHA-256: <code>{meta.assets.arm64.sha256}</code>
            </>
          ) : (
            'Permanent GitHub Releases download links are always up to date.'
          )}
        </div>
      </div>

      <div className="grid grid-2">
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Installation Steps</h3>
          <ol className="small muted" style={{ paddingLeft: 18 }}>
            <li>Download the ARM64 APK for modern Android phones (or Universal for all devices).</li>
            <li>Tap the downloaded APK and approve <strong>Install unknown apps</strong> for your browser if prompted.</li>
            <li>Updates signed with the permanent release certificate install cleanly in place and preserve all data.</li>
          </ol>
        </div>
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Latest Changes</h3>
          {meta?.changelog?.length ? (
            <ul className="small muted" style={{ paddingLeft: 18, margin: 0 }}>
              {meta.changelog.map((line, i) => <li key={i}>{line}</li>)}
            </ul>
          ) : (
            <p className="small muted">See GitHub Releases for complete release notes.</p>
          )}
        </div>
      </div>
    </div>
  );
};
