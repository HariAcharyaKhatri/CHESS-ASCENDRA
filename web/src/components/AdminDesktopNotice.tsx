import { Link } from 'react-router-dom';
import { Monitor, ArrowLeft } from 'lucide-react';

/** Presentation only: never requests admin access on a narrow/mobile device. */
export function AdminDesktopNotice() {
  return <main style={{ minHeight: '100dvh', display: 'grid', placeItems: 'center', padding: 20 }}>
    <section className="card" aria-labelledby="admin-desktop-title" style={{
      width: '100%', maxWidth: 420, padding: 24, display: 'grid', gap: 16,
    }}>
      <img src="./brand/logo-mark.png" width={54} height={54} alt="Chess Ascendra" />
      <Monitor size={34} aria-hidden="true" style={{ color: 'var(--accent)' }} />
      <h1 id="admin-desktop-title" style={{ fontSize: '1.45rem', margin: 0 }}>Admin Mode requires a desktop</h1>
      <p className="secondary" style={{ margin: 0, lineHeight: 1.6 }}>Open this page on a desktop browser with a window at least 1024 pixels wide. Administration uses a private, verified session and is not available on phones or tablets.</p>
      <Link className="btn btn-primary" to="/"><ArrowLeft size={18} /> Back to Player Mode</Link>
    </section>
  </main>;
}
