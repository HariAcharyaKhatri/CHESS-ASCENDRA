import React, { Suspense, lazy, useEffect, useState } from 'react';
import { Link, NavLink, Navigate, Route, Routes, useLocation } from 'react-router-dom';
import {
  Bell,
  BookOpen,
  ChevronLeft,
  ChevronRight,
  Crown,
  Download,
  HelpCircle,
  Home,
  LogIn,
  Menu,
  Scale,
  Settings,
  Shield,
  Swords,
  Trophy,
  User,
  Users,
  Volume2,
  VolumeX,
  X,
} from 'lucide-react';
import { useAuth } from './services/authContext';
import { RealtimeProvider, useRealtime } from './services/realtimeContext';
import { ChallengePopup } from './components/ChallengePopup';
import { soundService, SOUND_PREFS_EVENT } from './services/soundService';
import { PlayerAvatar } from './components/PlayerAvatar';
import { HomePage } from './pages/HomePage';
import { LoginPage, RegisterPage } from './pages/AuthPages';
import { PlayOnlinePage } from './pages/PlayOnlinePage';
import { LocalPlayPage } from './pages/LocalPlayPage';
import { AnalysisPage } from './pages/AnalysisPage';
import { RecordedGamePage } from './pages/RecordedGamePage';
import { GameReviewPage } from './pages/GameReviewPage';
import { LeaderboardsPage } from './pages/LeaderboardsPage';
import { FriendsPage, PrivateRoomsPage } from './pages/SocialAndRoomsPages';
import { AiProfilePage, CampaignPage, GameHistoryPage, HumanProfilePage } from './pages/ProfilesAndHistoryPages';
import { SettingsPage } from './pages/SettingsPage';
import { DownloadPage } from './pages/DownloadPage';
import { HelpPage, LegalPage } from './pages/LegalPage';
import { HelpSupportPage } from './pages/HelpSupportPage';
import { Phase12Notice } from './components/Phase12Notice';
import { useAdminAccess } from './services/adminAccess';
import { AdminDesktopNotice } from './components/AdminDesktopNotice';

const AdminConsole = lazy(() => import('./admin/AdminConsole'));

const SIDEBAR_KEY = 'ascendra_sidebar_collapsed';

const PrimaryNav: React.FC<{ onNavigate?: () => void; userId?: string }> = ({ onNavigate, userId }) => {
  const cls = ({ isActive }: { isActive: boolean }) => `nav-link ${isActive ? 'active' : ''}`;
  return (
    <>
      <NavLink to="/" end className={cls} onClick={onNavigate}><Home size={18} /><span className="nav-label">Home</span></NavLink>
      <NavLink to="/play" className={cls} onClick={onNavigate}><Swords size={18} /><span className="nav-label">Play</span></NavLink>
      <NavLink to="/campaign" className={cls} onClick={onNavigate}><Crown size={18} /><span className="nav-label">Kingdoms</span></NavLink>
      <NavLink to="/analysis" className={cls} onClick={onNavigate}><BookOpen size={18} /><span className="nav-label">Analysis</span></NavLink>
      <NavLink to="/ranks" className={cls} onClick={onNavigate}><Trophy size={18} /><span className="nav-label">Ranks</span></NavLink>
      <NavLink to="/friends" className={cls} onClick={onNavigate}><Users size={18} /><span className="nav-label">Social</span></NavLink>
      <NavLink to={userId ? `/profile/${userId}` : '/login'} className={cls} onClick={onNavigate}><User size={18} /><span className="nav-label">Profile</span></NavLink>
      <NavLink to="/settings" className={cls} onClick={onNavigate}><Settings size={18} /><span className="nav-label">Settings</span></NavLink>
    </>
  );
};

const DrawerSecondaryNav: React.FC<{ onNavigate?: () => void }> = ({ onNavigate }) => {
  const cls = ({ isActive }: { isActive: boolean }) => `nav-link ${isActive ? 'active' : ''}`;
  return (
    <>
      <div className="nav-section">Tools &amp; Info</div>
      <NavLink to="/history" className={cls} onClick={onNavigate}><Trophy size={16} /><span className="nav-label">Game History</span></NavLink>
      <NavLink to="/review" className={cls} onClick={onNavigate}><BookOpen size={16} /><span className="nav-label">Game Review</span></NavLink>
      <NavLink to="/download" className={cls} onClick={onNavigate}><Download size={16} /><span className="nav-label">Android App</span></NavLink>
      <NavLink to="/help" className={cls} onClick={onNavigate}><HelpCircle size={16} /><span className="nav-label">Help</span></NavLink>
      <NavLink to="/support" className={cls} onClick={onNavigate}><HelpCircle size={16} /><span className="nav-label">Help &amp; Support</span></NavLink>
      <NavLink to="/legal/terms_of_service" className={cls} onClick={onNavigate}><Scale size={16} /><span className="nav-label">Legal</span></NavLink>
    </>
  );
};

const AppShellInner: React.FC = () => {
  const { user, token, loading, sessionError, refreshUser, logout } = useAuth();
  const { incomingChallenges } = useRealtime();
  const loc = useLocation();
  const adminAccess = useAdminAccess();
  const [drawerOpen, setDrawerOpen] = useState(false);
  const [collapsed, setCollapsed] = useState<boolean>(() => {
    try { return localStorage.getItem(SIDEBAR_KEY) === '1'; } catch { return false; }
  });
  const effectiveMute=()=>soundService.isMuted()||soundService.getPack()==='silent';
  const [muted, setMuted] = useState<boolean>(effectiveMute);
  useEffect(()=>{
    const synchronize=()=>setMuted(effectiveMute());
    window.addEventListener(SOUND_PREFS_EVENT,synchronize);
    window.addEventListener('storage',synchronize);
    return ()=>{window.removeEventListener(SOUND_PREFS_EVENT,synchronize);window.removeEventListener('storage',synchronize);};
  },[]);

  useEffect(() => {
    setDrawerOpen(false);
  }, [loc.pathname]);

  const toggleCollapse = () => {
    const next = !collapsed;
    setCollapsed(next);
    try { localStorage.setItem(SIDEBAR_KEY, next ? '1' : '0'); } catch {}
  };

  const toggleMute = () => {
    const next = !muted;
    if (!next && soundService.getPack()==='silent') soundService.setPack('classic');
    soundService.setMuted(next);
    setMuted(next);
  };

  const mCls = ({ isActive }: { isActive: boolean }) => `mobile-nav-item ${isActive ? 'active' : ''}`;

  // Presentation is desktop-only. Actual authorization is independently
  // enforced by the server's immutable owner identity and privileged session.
  if (loc.pathname === '/admin' || loc.pathname.startsWith('/admin/')) {
    if (!adminAccess.desktop) return <AdminDesktopNotice />;
    if (user?.isGuest) return <Navigate to="/" replace />;
    if (adminAccess.eligible && user && token) {
      return <Suspense fallback={<div className="card" role="status">Opening owner console…</div>}><AdminConsole key={user.id + token} bearer={token} ownerId={user.id} ownerName={user.profile.displayName || user.username} configured={adminAccess.configured} /></Suspense>;
    }
    if (loading || adminAccess.checking || (token && !user)) return <div className="card" role="status">Verifying access…</div>;
    if (adminAccess.failed) return <div className="card" role="alert"><p>Could not verify owner access.</p><button className="btn" onClick={adminAccess.retry}>Retry</button> <Link to="/">Return Home</Link></div>;
    return <Navigate to="/" replace />;
  }

  return (
    <div>
      <ChallengePopup />
      {/* Mobile Compact Header */}
      <header className="mobile-bar">
        <Link to="/" className="brand-row" aria-label="Chess Ascendra" style={{ padding: 0 }}>
          <img className="brand-symbol" src="./brand/logo-mark.png" alt="" style={{ width: 28, height: 28 }} />
          <span>ASCENDRA</span>
        </Link>
        <div style={{ display: 'flex', gap: 4, alignItems: 'center' }}>
          <Link to="/friends" className="btn btn-ghost btn-icon" aria-label="Challenges & alerts" style={{ position: 'relative' }}>
            <Bell size={17} />
            {incomingChallenges.length > 0 && <span className="notif-dot">{incomingChallenges.length}</span>}
          </Link>
          <button className="btn btn-ghost btn-icon" onClick={toggleMute} aria-label={muted ? 'Unmute sounds' : 'Mute sounds'}>
            {muted ? <VolumeX size={17} /> : <Volume2 size={17} />}
          </button>
          <button className="btn btn-ghost btn-icon" onClick={() => setDrawerOpen(true)} aria-label="Open menu">
            <Menu size={19} />
          </button>
        </div>
      </header>

      {/* Mobile Slide Drawer */}
      <div className={`mobile-drawer ${drawerOpen ? 'open' : ''}`} onClick={() => setDrawerOpen(false)}>
        <div className="mobile-drawer-inner" onClick={(e) => e.stopPropagation()}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
            <Link to="/" className="brand-row" aria-label="Chess Ascendra" style={{ padding: 0 }}>
              <img className="brand-crest" src="./brand/crest.webp" alt="" />
              <span>ASCENDRA</span>
            </Link>
            <button className="btn btn-ghost btn-icon" onClick={() => setDrawerOpen(false)} aria-label="Close menu"><X size={18} /></button>
          </div>
          <PrimaryNav userId={user?.id} onNavigate={() => setDrawerOpen(false)} />
          <DrawerSecondaryNav onNavigate={() => setDrawerOpen(false)} />
          <div className="sidebar-footer">
            {user ? (
              <button className="btn btn-sm btn-block" onClick={() => { logout(); setDrawerOpen(false); }}>Sign Out (@{user.username})</button>
            ) : (
              <>
                <Link to="/login" className="btn btn-sm btn-block" onClick={() => setDrawerOpen(false)}>Sign In</Link>
                <Link to="/register" className="btn btn-primary btn-sm btn-block" onClick={() => setDrawerOpen(false)}>Create Account</Link>
              </>
            )}
          </div>
        </div>
      </div>

      {/* Desktop Shell */}
      <div className="app-shell">
        <aside className={`sidebar ${collapsed ? 'collapsed' : ''}`} aria-label="Main navigation">
          <Link to="/" className="brand-row" aria-label="Chess Ascendra" title="CHESS ASCENDRA">
            <img className="brand-crest" src={collapsed ? './brand/logo-mark.png' : './brand/crest.webp'} alt="" />
            <span className="brand-text">ASCENDRA</span>
          </Link>

          <nav className="sidebar-nav" aria-label="Primary">
            <PrimaryNav userId={user?.id} />
            <NavLink to="/support" className="nav-link" title="Help & Support"><HelpCircle size={18}/><span className="nav-label">Help &amp; Support</span></NavLink>
            {adminAccess.eligible && <NavLink to="/admin" className="nav-link" title="Admin Console"><Shield size={18} /><span className="nav-label">Admin Console</span></NavLink>}
          </nav>

          <div className="sidebar-footer">
            {user ? (
              <Link to={`/profile/${user.id}`} className="sidebar-user-row" title={user.profile.displayName}>
                <PlayerAvatar userId={user.id} avatarVersion={user.profile.avatarVersion} displayName={user.profile.displayName} size={24} isMe />
                <span className="nav-label sidebar-user-meta">{user.username}</span>
              </Link>
            ) : (
              <Link to="/login" className="nav-link" title="Sign In">
                <LogIn size={17} />
                <span className="nav-label">Sign In</span>
              </Link>
            )}
            <div className="sidebar-util-bar">
              <Link to="/friends" className="sidebar-util-btn" title="Friends & Challenges" aria-label="Friends & Challenges">
                <Bell size={15} />
                {incomingChallenges.length > 0 && <span className="notif-dot-sm" />}
              </Link>
              <button className="sidebar-util-btn" onClick={toggleMute} title={muted ? 'Unmute sounds' : 'Mute sounds'} aria-label="Toggle sound">
                {muted ? <VolumeX size={15} /> : <Volume2 size={15} />}
              </button>
              <Link to="/download" className="sidebar-util-btn" title="Android APK" aria-label="Android APK">
                <Download size={15} />
              </Link>
              <button className="sidebar-util-btn" onClick={toggleCollapse} title={collapsed ? 'Expand sidebar' : 'Collapse sidebar'} aria-label="Toggle sidebar">
                {collapsed ? <ChevronRight size={15} /> : <ChevronLeft size={15} />}
              </button>
            </div>
          </div>
        </aside>

        <main className="main-content">
          <Phase12Notice />
          {sessionError && (
            <div className="notice" role="alert" style={{ marginBottom: 12, display: 'flex', gap: 10, alignItems: 'center', flexWrap: 'wrap' }}>
              <span style={{ flex: 1 }}>{sessionError}</span>
              <button className="btn btn-primary btn-sm" disabled={loading} onClick={() => void refreshUser()}>{loading ? 'Retrying…' : 'Retry connection'}</button>
              {!user && <button className="btn btn-sm" onClick={logout}>Sign out</button>}
            </div>
          )}
          {token && !user ? (
            <div className="card" role="status" style={{ maxWidth: 460, margin: '24px auto', padding: 24, textAlign: 'center' }}>
              <h2 style={{ marginTop: 0 }}>{loading ? 'Restoring your session…' : 'Session awaiting connection'}</h2>
              <p className="muted small">Your session has not been signed out. Account pages will be available after verification.</p>
              {loading && <button className="btn btn-sm" onClick={logout}>Sign out</button>}
            </div>
          ) : <Routes>
            <Route path="/" element={<HomePage />} />
            <Route path="/play" element={<PlayOnlinePage />} />
            <Route path="/local" element={<LocalPlayPage initialMode="local" />} />
            <Route path="/bots" element={<LocalPlayPage initialMode="bots" />} />
            <Route path="/computer" element={<Navigate to="/bots" replace />} />
            <Route path="/analysis" element={<AnalysisPage />} />
            <Route path="/replay/:matchId" element={<RecordedGamePage />} />
            <Route path="/review" element={<GameReviewPage />} />
            <Route path="/history" element={<GameHistoryPage />} />
            <Route path="/ranks" element={<LeaderboardsPage />} />
            <Route path="/friends" element={<FriendsPage />} />
            <Route path="/rooms" element={<PrivateRoomsPage />} />
            <Route path="/campaign" element={<CampaignPage />} />
            <Route path="/profile/:userId" element={<HumanProfilePage />} />
            <Route path="/ai/:aiId" element={<AiProfilePage />} />
            <Route path="/settings" element={<SettingsPage />} />
            <Route path="/download" element={<DownloadPage />} />
            <Route path="/legal/:docType" element={<LegalPage />} />
            <Route path="/help" element={<HelpPage />} />
            <Route path="/support" element={<HelpSupportPage />} />
            <Route path="/login" element={<LoginPage />} />
            <Route path="/register" element={<RegisterPage />} />
            <Route path="*" element={
              <div className="card" style={{ maxWidth: 460, margin: '36px auto', textAlign: 'center' }}>
                <h2 style={{ marginTop: 0 }}>Page Not Found</h2>
                <p className="secondary small">The requested page does not exist.</p>
                <Link to="/" className="btn btn-primary">Return Home</Link>
              </div>
            } />
          </Routes>}
        </main>
      </div>

      {/* Mobile Bottom Navigation — exact 5 primary items */}
      <nav className="mobile-bottom-nav" aria-label="Mobile navigation">
        <NavLink to="/" end className={mCls}><Home size={19} /><span>Home</span></NavLink>
        <NavLink to="/play" className={mCls}><Swords size={19} /><span>Play</span></NavLink>
        <NavLink to="/campaign" className={mCls}><Crown size={19} /><span>Kingdoms</span></NavLink>
        <NavLink to="/friends" className={mCls}><Users size={19} /><span>Social</span></NavLink>
        <NavLink to={user ? `/profile/${user.id}` : '/login'} className={mCls}><User size={19} /><span>{user ? 'Profile' : 'Sign In'}</span></NavLink>
      </nav>
    </div>
  );
};

export const App: React.FC = () => (
  <RealtimeProvider>
    <AppShellInner />
  </RealtimeProvider>
);
