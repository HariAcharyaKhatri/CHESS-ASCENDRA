import React, { useState } from 'react';
import { Link, NavLink, Route, Routes } from 'react-router-dom';
import { useAuth } from './services/authContext';
import { HomePage } from './pages/HomePage';
import { LoginPage, RegisterPage } from './pages/AuthPages';
import { PlayOnlinePage } from './pages/PlayOnlinePage';
import { PlayComputerPage } from './pages/PlayComputerPage';
import { AnalysisPage } from './pages/AnalysisPage';
import { GameReviewPage } from './pages/GameReviewPage';
import { LeaderboardsPage } from './pages/LeaderboardsPage';
import { FriendsPage, PrivateRoomsPage } from './pages/SocialAndRoomsPages';
import { AiProfilePage, CampaignPage, GameHistoryPage, HumanProfilePage } from './pages/ProfilesAndHistoryPages';
import { SettingsPage } from './pages/SettingsPage';
import { DownloadPage } from './pages/DownloadPage';
import { HelpPage, LegalPage } from './pages/LegalPage';

const NavContent: React.FC<{ onNavigate?: () => void }> = ({ onNavigate }) => {
  const { user, logout } = useAuth();
  const cls = ({ isActive }: { isActive: boolean }) => `nav-link ${isActive ? 'active' : ''}`;
  return (
    <>
      <Link to="/" className="brand-row" onClick={onNavigate}>
        <span className="brand-mark">♔</span>
        <span>CHESS ASCENDRA</span>
      </Link>

      <div className="nav-section">Play</div>
      <NavLink to="/" end className={cls} onClick={onNavigate}>Home</NavLink>
      <NavLink to="/play" className={cls} onClick={onNavigate}>Play Online</NavLink>
      <NavLink to="/computer" className={cls} onClick={onNavigate}>Play Computer</NavLink>
      <NavLink to="/rooms" className={cls} onClick={onNavigate}>Private Rooms</NavLink>
      <NavLink to="/campaign" className={cls} onClick={onNavigate}>Campaign & Kingdoms</NavLink>

      <div className="nav-section">Learn & Review</div>
      <NavLink to="/analysis" className={cls} onClick={onNavigate}>Analysis Board</NavLink>
      <NavLink to="/review" className={cls} onClick={onNavigate}>Game Review</NavLink>
      <NavLink to="/history" className={cls} onClick={onNavigate}>Game History</NavLink>

      <div className="nav-section">Community</div>
      <NavLink to="/ranks" className={cls} onClick={onNavigate}>Ranks</NavLink>
      <NavLink to="/friends" className={cls} onClick={onNavigate}>Friends & Alerts</NavLink>

      <div className="nav-section">Platform</div>
      <NavLink to="/download" className={cls} onClick={onNavigate}>Android APK</NavLink>
      <NavLink to="/settings" className={cls} onClick={onNavigate}>Settings</NavLink>
      <NavLink to="/legal/terms_of_service" className={cls} onClick={onNavigate}>Legal & Privacy</NavLink>
      <NavLink to="/help" className={cls} onClick={onNavigate}>Help</NavLink>

      <div style={{ marginTop: 'auto', paddingTop: 12, borderTop: '1px solid var(--border)' }}>
        {user ? (
          <div style={{ padding: '4px 8px' }}>
            <div className="small"><strong>{user.profile.countryFlag} {user.username}</strong></div>
            <div className="small muted" style={{ marginBottom: 6 }}>Blitz {Math.round(user.ratings.blitz.rating)}</div>
            <button className="btn btn-sm" style={{ width: '100%' }} onClick={() => { logout(); onNavigate?.(); }}>Sign Out</button>
          </div>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
            <Link to="/login" className="btn btn-sm" onClick={onNavigate}>Sign In</Link>
            <Link to="/register" className="btn btn-primary btn-sm" onClick={onNavigate}>Register</Link>
          </div>
        )}
      </div>
    </>
  );
};

export const App: React.FC = () => {
  const [drawerOpen, setDrawerOpen] = useState(false);

  return (
    <div>
      <div className="mobile-bar">
        <Link to="/" className="brand-row" style={{ padding: 0 }}>
          <span className="brand-mark" style={{ width: 28, height: 28, fontSize: 15 }}>♔</span>
          <span>CHESS ASCENDRA</span>
        </Link>
        <button className="btn btn-sm" onClick={() => setDrawerOpen(true)}>Menu</button>
      </div>

      <div className={`mobile-drawer ${drawerOpen ? 'open' : ''}`} onClick={() => setDrawerOpen(false)}>
        <div className="mobile-drawer-inner" onClick={(e) => e.stopPropagation()}>
          <NavContent onNavigate={() => setDrawerOpen(false)} />
        </div>
      </div>

      <div className="app-shell">
        <aside className="sidebar">
          <NavContent />
        </aside>
        <main className="main-content">
          <Routes>
            <Route path="/" element={<HomePage />} />
            <Route path="/login" element={<LoginPage />} />
            <Route path="/register" element={<RegisterPage />} />
            <Route path="/play" element={<PlayOnlinePage />} />
            <Route path="/computer" element={<PlayComputerPage />} />
            <Route path="/friends" element={<FriendsPage />} />
            <Route path="/rooms" element={<PrivateRoomsPage />} />
            <Route path="/analysis" element={<AnalysisPage />} />
            <Route path="/review" element={<GameReviewPage />} />
            <Route path="/history" element={<GameHistoryPage />} />
            <Route path="/ranks" element={<LeaderboardsPage />} />
            <Route path="/profile/:userId" element={<HumanProfilePage />} />
            <Route path="/ai/:aiId" element={<AiProfilePage />} />
            <Route path="/campaign" element={<CampaignPage />} />
            <Route path="/settings" element={<SettingsPage />} />
            <Route path="/download" element={<DownloadPage />} />
            <Route path="/legal/:docType" element={<LegalPage />} />
            <Route path="/help" element={<HelpPage />} />
            <Route path="*" element={<HomePage />} />
          </Routes>
        </main>
      </div>
    </div>
  );
};
