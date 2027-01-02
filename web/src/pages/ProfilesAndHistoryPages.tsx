import { readLocalBotHistory } from '../utils/localBotGames';
import { changedProfileFields } from '../utils/profileChanges';
import '../styles/gameplay-phase12.css';
import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Award, Clock, Cpu, Crown, Edit3, Flame, Hourglass, Lock, Sparkles, Swords, UserPlus, Zap } from 'lucide-react';
import { CATEGORY_LABEL, RATED_CATEGORIES, type RatedCategory } from '../chess/timeCategory';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { CountryFlag } from '../components/CountryFlag';
import { COUNTRY_NAMES } from '../data/countries';
import { suggestCountryFromLocale } from '../utils/countrySuggest';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { AvatarUploadModal } from '../components/AvatarUploadModal';
import { RatingSparkline, type RatingPoint } from '../components/RatingSparkline';
import { GameHistoryTable, type HistoryMatchRow } from '../components/GameHistoryTable';
import { CampaignPlayPanel } from '../components/CampaignPlayPanel';
import { kingdomAvatar } from '../utils/kingdomArt';
import {
  listActiveCampaignMatches,
  startCampaignMatch,
  type CampaignMoveResponse,
} from '../services/campaignClient';

const RELIC_TIERS = [
  { id: 'unranked', name: 'Unranked', minWins: 0 },
  { id: 'bronze', name: 'Bronze Relic', minWins: 10 },
  { id: 'silver', name: 'Silver Relic', minWins: 50 },
  { id: 'gold', name: 'Gold Relic', minWins: 100 },
  { id: 'obsidian', name: 'Obsidian Relic', minWins: 250 },
  { id: 'ascendant', name: 'Ascendant Relic', minWins: 500 },
];

type GrantedRelic = { id: string; name: string; colorHex?: string; provenance: 'admin_granted' };
function adminGrantedRelics(value: unknown): GrantedRelic[] {
  if (!Array.isArray(value)) return [];
  const unique = new Map<string, GrantedRelic>();
  for (const item of value) {
    if (!item || item.provenance !== 'admin_granted' || typeof item.id !== 'string'
      || !item.id.trim() || typeof item.name !== 'string' || !item.name.trim()
      || unique.has(item.id)) continue;
    unique.set(item.id, { id: item.id, name: item.name, provenance: item.provenance,
      colorHex: typeof item.colorHex === 'string' && /^#[0-9a-f]{6}$/i.test(item.colorHex) ? item.colorHex : undefined });
  }
  return [...unique.values()];
}

type ProfileTab = 'overview' | 'games' | 'stats' | 'friends' | 'awards' | 'kingdoms';

export const HumanProfilePage: React.FC = () => {
  const { userId = '' } = useParams();
  const { user, token, refreshUser, confirmAvatarVersion } = useAuth();
  const [data, setData] = useState<any | null>(null);
  const [matches, setMatches] = useState<HistoryMatchRow[]>([]);
  const [matchPage,setMatchPage]=useState(1);
  const [matchTotal,setMatchTotal]=useState(0);
  const [moreBusy,setMoreBusy]=useState(false);
  const [matchesLoading, setMatchesLoading] = useState(false);
  const [matchesError, setMatchesError] = useState<string | null>(null);
  const [friends, setFriends] = useState<Array<{ id: string; username: string; displayName: string; countryCode: string; avatarVersion: number; online: boolean }>>([]);
  const [friendsLoading, setFriendsLoading] = useState(false);
  const [friendsError, setFriendsError] = useState<string | null>(null);
  const [friendsPrivate, setFriendsPrivate] = useState(false);
  const [ratingSeries, setRatingSeries] = useState<Record<string, RatingPoint[]>>({});
  const [challengeMode, setChallengeMode] = useState<'ranked' | 'casual'>('ranked');
  const [tab, setTab] = useState<ProfileTab>('overview');
  const [editOpen, setEditOpen] = useState(false);
  const [avatarOpen, setAvatarOpen] = useState(false);
  const [dispName, setDispName] = useState('');
  const [bio, setBio] = useState('');
  const [countryCode, setCountryCode] = useState('UN');
  const [showCountry, setShowCountry] = useState(true);
  const [showRecent, setShowRecent] = useState(true);
  const [allowChallenges, setAllowChallenges] = useState(true);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);

  const isMe = Boolean(user && user.id === userId);
  const profileGeneration = useRef(0);
  const loadedMatchPages = useRef(1);
  const editGeneration = useRef(0);
  const savingProfile = useRef(false);
  const profileBaseline = useRef({ displayName: '', bio: '', countryCode: 'UN' });
  const privacyBaseline = useRef({ showCountry: true, showRecentGames: true, allowChallenges: true });
  const scopeKey = userId + ':' + (user?.id ?? 'guest');
  const currentScope = useRef(scopeKey);
  currentScope.current = scopeKey;
  const [loadedScope, setLoadedScope] = useState('');
  const [ratingHistoryLoading, setRatingHistoryLoading] = useState(true);
  const [ratingHistoryError, setRatingHistoryError] = useState<string | null>(null);

  const load = async (preservePages = false) => {
    if (currentScope.current !== scopeKey) return;
    const pagesToLoad = preservePages ? loadedMatchPages.current : 1;
    if (!preservePages) loadedMatchPages.current = 1;
    const generation = ++profileGeneration.current;
    const current = () => profileGeneration.current === generation && currentScope.current === scopeKey;
    setLoadedScope(scopeKey);
    setErr(null);
    setMatchesLoading(true); setMatchesError(null); setMatches([]); setMatchPage(1); setMatchTotal(0); setMoreBusy(false);
    setFriendsLoading(true); setFriendsError(null); setFriends([]); setFriendsPrivate(false);
    setRatingHistoryLoading(true); setRatingHistoryError(null); setRatingSeries({});
    try {
      const p = await apiRequest<any>(`/api/v1/profiles/${userId}`);
      if (!current()) return;
      setData(p);
      apiRequest<{series?: Record<string, RatingPoint[]>}>(`/api/v1/profiles/${userId}/rating-history`, {auth: Boolean(user)})
        .then(rh => { if (current()) setRatingSeries(rh.series ?? {}); })
        .catch((e: any) => { if (current()) setRatingHistoryError(e?.message || 'Could not load rating history.'); })
        .finally(() => { if (current()) setRatingHistoryLoading(false); });
      apiRequest<{friends?: any[]; private?: boolean}>(`/api/v1/profiles/${userId}/friends`)
        .then(fl => { if (current()) { setFriends(fl.private ? [] : fl.friends ?? []); setFriendsPrivate(Boolean(fl.private)); } })
        .catch((e: any) => { if (current()) setFriendsError(e?.message || 'Could not load friends list.'); })
        .finally(() => { if (current()) setFriendsLoading(false); });
      if (p.canViewRecentGames) {
        // Refresh all pages already opened, not just the first page.
        void (async () => {
          const rows: HistoryMatchRow[] = [];
          let total = 0;
          let page = 1;
          for (; page <= pagesToLoad; page++) {
            const mh = await apiRequest<{ matches?: HistoryMatchRow[]; total?: number }>(`/api/v1/profiles/${userId}/matches?page=${page}&limit=25`);
            if (!current()) return;
            rows.push(...(mh.matches ?? []));
            total = mh.total ?? rows.length;
            if (rows.length >= total) break;
          }
          if (!current()) return;
          const lastPage = Math.min(page, pagesToLoad);
          loadedMatchPages.current = lastPage;
          setMatches(rows.filter((row, i) => rows.findIndex(other => other.id === row.id) === i));
          setMatchPage(lastPage); setMatchTotal(total);
        })().catch((e: any) => { if (current()) setMatchesError(e?.message || 'Could not load recent games.'); })
          .finally(() => { if (current()) setMatchesLoading(false); });
      } else { setMatches([]); setMatchesLoading(false); }
    } catch (e: any) {
      if (current()) {
        const message = e?.message || 'Could not load profile.';
        // Retain the owner's last view on transient refresh failure so a draft
        // stays visible; never retain another viewer's potentially private view.
        if (!isMe) setData(null);
        setErr(message);
        setMatchesLoading(false); setMatchesError(message);
        setFriendsLoading(false); setFriendsError(message);
        setRatingHistoryLoading(false); setRatingHistoryError(message);
      }
    }
  };

  const loadMoreMatches = async () => {
    if (moreBusy || matches.length >= matchTotal || currentScope.current !== scopeKey) return;
    const generation = profileGeneration.current;
    const current = () => currentScope.current === scopeKey && generation === profileGeneration.current;
    setMoreBusy(true); setMatchesError(null);
    try {
      const next = matchPage + 1;
      const res = await apiRequest<{matches?: HistoryMatchRow[]; total?: number}>(`/api/v1/profiles/${userId}/matches?page=${next}&limit=25`);
      if (!current()) return;
      setMatches(prev => [...prev,...(res.matches ?? []).filter(m=>!prev.some(p=>p.id===m.id))]);
      loadedMatchPages.current = next;
      setMatchPage(next); setMatchTotal(res.total ?? matchTotal);
    } catch(e) { if(current()) setMatchesError(e instanceof Error ? e.message : 'Could not load more games.'); }
    finally { if(current())setMoreBusy(false); }
  };
  useEffect(() => {
    editGeneration.current++; savingProfile.current = false;
    setEditOpen(false); setAvatarOpen(false); setSaving(false);
    setErr(null); setNotice(null); setTab('overview'); setChallengeMode('ranked');
    setData(null); setRatingSeries({}); setMatches([]); setFriends([]); setFriendsPrivate(false);
    void load();
    // Focus refresh retains selected tab and rejects stale responses.
    const refreshOnFocus = () => { if (document.visibilityState === 'visible') void load(true); };
    window.addEventListener('focus', refreshOnFocus);
    return () => { profileGeneration.current++; editGeneration.current++; window.removeEventListener('focus', refreshOnFocus); };
  }, [userId, user?.id]);

  if (loadedScope === scopeKey && err && !data) {
    return (
      <div className="notice notice-error" role="alert" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10 }}>
        <span>{err}</span>
        <button type="button" className="btn btn-sm" onClick={() => void load(true)}>Retry</button>
      </div>
    );
  }
  if (!data || loadedScope !== scopeKey) {
    return (
      <div className="card" role="status" aria-live="polite" style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
        <div className="skeleton" style={{ width: '42%', height: 24 }} />
        <div className="skeleton" style={{ width: '68%' }} />
        <span className="tiny muted">Loading profile…</span>
      </div>
    );
  }

  const prog = data.onlineProgression ?? {};
  const humanWins = Number(prog.verifiedRankedWins ?? 0);
  const onlineRecord = data.onlineStats;
  const totalGames = Number(onlineRecord?.games ?? 0);
  const wins = Number(onlineRecord?.wins ?? 0);
  const losses = Number(onlineRecord?.losses ?? 0);
  const draws = Number(onlineRecord?.draws ?? 0);
  const winPct = totalGames > 0 ? Math.round((wins / totalGames) * 1000) / 10 : 0;
  const grantedRelics = adminGrantedRelics(data.grantedRelics);
  const equippedRelicName = data.equippedRelic?.name ?? RELIC_TIERS.slice().reverse().find((r) => humanWins >= r.minWins)?.name ?? 'Unranked';
  const memberSince = data.createdAt ? new Date(data.createdAt).toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: 'numeric' }) : '';

  const openProfileEditor = () => {
    if (savingProfile.current) return;
    editGeneration.current++;
    const initial = {
      displayName: data.displayName ?? data.username ?? '',
      bio: data.bio ?? data.profile?.bio ?? '',
      countryCode: data.countryCode ?? data.profile?.countryCode ?? 'UN',
    };
    profileBaseline.current = initial;
    setDispName(initial.displayName);
    setBio(initial.bio);
    setCountryCode(initial.countryCode);
    privacyBaseline.current = {
      showCountry: user?.profile?.privacySettings?.showCountry ?? true,
      showRecentGames: user?.profile?.privacySettings?.showRecentGames ?? true,
      allowChallenges: user?.profile?.privacySettings?.allowChallenges ?? true,
    };
    setShowCountry(user?.profile?.privacySettings?.showCountry ?? true);
    setShowRecent(user?.profile?.privacySettings?.showRecentGames ?? true);
    setAllowChallenges(user?.profile?.privacySettings?.allowChallenges ?? true);
    setEditOpen(true);
  };
  const closeProfileEditor = () => {
    if (savingProfile.current) return;
    editGeneration.current++;
    setEditOpen(false);
  };
  const saveProfile = async () => {
    if (!isMe || savingProfile.current || currentScope.current !== scopeKey) return;
    const generation = editGeneration.current;
    const current = () => currentScope.current === scopeKey && editGeneration.current === generation;
    savingProfile.current = true;
    setSaving(true); setErr(null); setNotice(null);
    try {
      await apiRequest('/api/v1/profiles/me', {
        method: 'PUT',
        body: {
          ...changedProfileFields({ displayName: dispName.trim(), bio: bio.trim(), countryCode }, profileBaseline.current),
          privacySettings: Object.fromEntries(Object.entries({
            showCountry, showRecentGames: showRecent, allowChallenges,
          }).filter(([key, value]) => privacyBaseline.current[key as keyof typeof privacyBaseline.current] !== value)),
        },
      });
      if (!current()) return;
      await refreshUser();
      if (!current()) return;
      await load();
      if (!current()) return;
      setEditOpen(false);
      setNotice('Profile saved.');
    } catch (e: any) { if (current()) setErr(e.message); }
    finally { if (current()) { savingProfile.current = false; setSaving(false); } }
  };

  const categoryRatings = RATED_CATEGORIES.map(category => {
    const rating = data.ratings?.[category];
    const points = (ratingSeries[category] ?? []).filter(point => Number.isFinite(point.rating));
    const current = Number.isFinite(rating?.rating) ? Math.round(rating.rating) : null;
    const highest = Number.isFinite(data.highestRatings?.[category])
      ? Math.round(data.highestRatings[category])
      : current == null ? null : Math.round(Math.max(current, ...points.map(point => point.rating)));
    return { category, rating, points, current, highest, stats: data.competitiveStatsByCategory?.[category], onlineStats: data.onlineStatsByCategory?.[category] };
  });

  return (
    <div>
      {notice && <div className="notice notice-ok" role="status" style={{ marginBottom: 12 }}>{notice}</div>}
      {err && <div className="notice notice-error" role="alert" style={{ marginBottom: 12 }}>{err}</div>}

      {/* Professional Profile Header */}
      <div className="profile-hero">
        <div style={{ display: 'flex', alignItems: 'center', gap: 16, minWidth: 0 }}>
          <button
            type="button"
            onClick={() => isMe && setAvatarOpen(true)}
            style={{ background: 'none', border: 'none', padding: 0, cursor: isMe ? 'pointer' : 'default' }}
            title={isMe ? 'Change profile photo' : data.displayName}
          >
            <PlayerAvatar
              userId={data.userId ?? userId}
              avatarVersion={isMe ? (user?.profile?.avatarVersion ?? data.avatarVersion) : (data.avatarVersion ?? data.profile?.avatarVersion)}
              displayName={data.displayName}
              size={80}
              isMe={isMe}
            />
          </button>
          <div className="profile-identity-copy" style={{ minWidth: 0 }}>
            <h1 style={{ margin: 0, fontSize: '1.45rem', display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
              <span>{data.displayName}</span>
              <CountryFlag code={data.countryCode ?? data.profile?.countryCode} width={22} height={16} />
              <span className="badge badge-gold"><Award size={11} /> {equippedRelicName}</span>
              <span className={`badge ${data.online ? 'badge-ok' : ''}`}>{data.online ? 'Online' : 'Offline'}</span>
            </h1>
            {(data.bio || data.profile?.bio) ? (
              <div className="small secondary" style={{ marginTop: 4 }}>{data.bio || data.profile?.bio}</div>
            ) : isMe ? (
              <div className="tiny muted" style={{ marginTop: 4 }}>Add a short bio from Edit Profile.</div>
            ) : null}
            <div className="tiny muted" style={{ marginTop: 5 }}>
              @{data.username} · Lv {data.playerLevel ?? data.profile?.playerLevel ?? 1}
              {memberSince ? ` · Joined ${memberSince}` : ''}
              {data.friendsCount != null
                ? ` · ${data.friendsCount} Friends`
                : (!friendsLoading && !friendsError && !friendsPrivate ? ` · ${friends.length} Friends` : '')}
            </div>
          </div>
        </div>

        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          {isMe ? (
            <>
              <button className="btn btn-sm" onClick={() => setAvatarOpen(true)}>Photo</button>
              <button className="btn btn-primary btn-sm" onClick={openProfileEditor}>
                <Edit3 size={14} /> Edit Profile
              </button>
            </>
          ) : data.isFriend ? (
            <>
            <select className="select" aria-label="Profile challenge mode" style={{ width: 'auto' }} value={challengeMode} onChange={e => setChallengeMode(e.target.value === 'ranked' ? 'ranked' : 'casual')}>
              <option value="ranked">Rated (Blitz)</option><option value="casual">Casual</option>
            </select>
            <button className="btn btn-primary btn-sm" onClick={async () => {
              try {
                const challenge = await apiRequest(`/api/v1/friends/${userId}/challenge`, {
                  method: 'POST',
                  body: { timeControlLabel: '5+0', initialSeconds: 300, incrementSeconds: 0, mode: challengeMode },
                });
                setNotice(`${challenge.mode === 'ranked' ? 'Rated' : 'Casual'} challenge pending for ${data.displayName} (${challenge.timeControlLabel ?? '5+0'}).`);
              } catch (e: any) { setErr(e.message); }
            }}>
              <Swords size={14} /> Send Challenge
            </button></>
          ) : user && !data.hasPendingRequest && !data.isBlocked ? (
            <button className="btn btn-primary btn-sm" onClick={async () => {
              try {
                await apiRequest('/api/v1/friends/requests', { method: 'POST', body: { receiverId: userId } });
                setNotice('Friend request sent.');
                void load();
              } catch (e: any) { setErr(e.message); }
            }}>
              <UserPlus size={14} /> Add Friend
            </button>
          ) : null}
          {user && !isMe && (
            <button className="btn btn-sm" onClick={async () => {
              try {
                const blocked = Boolean(data.isBlocked);
                await apiRequest(`/api/v1/users/${userId}/block`, { method: blocked ? 'DELETE' : 'POST' });
                setNotice(blocked ? 'Player unblocked.' : 'Player blocked.');
                void load();
              } catch (e: any) { setErr(e.message); }
            }}>{data.isBlocked ? 'Unblock' : 'Block'}</button>
          )}
        </div>
      </div>

      {/* Exact 6 Profile Tabs — NO Posts, NO Clubs */}
      <div className="tabs profile-tabs-row">
        <button className={`tab ${tab === 'overview' ? 'active' : ''}`} onClick={() => setTab('overview')}>Overview</button>
        <button className={`tab ${tab === 'games' ? 'active' : ''}`} onClick={() => setTab('games')}>Games{!data.canViewRecentGames || matchesLoading || matchesError ? '' : ` (${matchTotal})`}</button>
        <button className={`tab ${tab === 'stats' ? 'active' : ''}`} onClick={() => setTab('stats')}>Statistics</button>
        <button className={`tab ${tab === 'friends' ? 'active' : ''}`} onClick={() => setTab('friends')}>Friends{friendsPrivate || friendsLoading || friendsError ? '' : ` (${friends.length})`}</button>
        <button className={`tab ${tab === 'awards' ? 'active' : ''}`} onClick={() => setTab('awards')}>Awards</button>
        <button className={`tab ${tab === 'kingdoms' ? 'active' : ''}`} onClick={() => setTab('kingdoms')}>Kingdoms ({data.ownedKingdomsCount ?? 0}/27)</button>
      </div>

      {tab === 'overview' && (
        <div className="grid" style={{ gap: 14 }}>
          <div className="section-title-row">
            <h2>Competitive Ratings</h2><span className="badge badge-ok">Ranked</span>
          </div>
          {ratingHistoryLoading && <div role="status" className="tiny muted">Loading rating history…</div>}
          {ratingHistoryError && <div className="notice notice-error" role="alert">{ratingHistoryError} <button className="btn btn-sm" onClick={() => void load()}>Retry rating history</button></div>}
          <div className="category-rating-grid">
            {categoryRatings.map(({ category, current, highest, rating, points, stats }) => (
              <section key={category} className="category-rating-card" aria-label={`${CATEGORY_LABEL[category]} rating`}>
                <div className="category-rating-heading"><h3>{CATEGORY_LABEL[category]}</h3>{rating?.provisional && <span className="tiny muted">Provisional</span>}</div>
                <strong className="category-rating-value">{current == null ? '—' : current.toLocaleString()}</strong>
                <div className="tiny secondary">Highest {highest == null ? '—' : highest.toLocaleString()}</div>
                {current != null && !ratingHistoryLoading && !ratingHistoryError && <RatingSparkline points={points} currentRating={current} height={62} />}
                {!ratingHistoryLoading && !ratingHistoryError && points.length < 2 && <div className="tiny muted">Insufficient rating history</div>}
                <div className="competitive-record compact-record" aria-label={`${CATEGORY_LABEL[category]} record`}>
                  <div><strong>{stats?.wins ?? '—'}</strong><span>Wins</span></div>
                  <div><strong>{stats?.losses ?? '—'}</strong><span>Losses</span></div>
                  <div><strong>{stats?.draws ?? '—'}</strong><span>Draws</span></div>
                </div>
                <Link to={`/ranks?category=${category}`} className="btn btn-sm btn-block">{CATEGORY_LABEL[category]} leaderboard</Link>
              </section>
            ))}
          </div>

          <div className="card card-tight">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
              <h3 style={{ margin: 0, fontSize: '0.98rem' }}>Recent Games</h3>
              <button type="button" className="tiny" style={{ background: 'none', border: 'none', color: 'var(--accent)', cursor: 'pointer' }} onClick={() => setTab('games')}>See All →</button>
            </div>
            {!data.canViewRecentGames ? (
              <div className="small muted">This player keeps recent games private.</div>
            ) : matchesLoading ? (
              <div role="status" aria-live="polite" style={{ padding: '10px 0' }}>
                <div className="skeleton" style={{ width: '85%', marginBottom: 6 }} />
                <span className="tiny muted">Loading recent games…</span>
              </div>
            ) : matchesError ? (
              <div className="notice notice-error" role="alert" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10 }}>
                <span>{matchesError}</span>
                <button type="button" className="btn btn-sm" onClick={() => void load(true)}>Retry</button>
              </div>
            ) : (
              <GameHistoryTable matches={matches.slice(0, 5)} viewerUserId={userId} compact />
            )}
          </div>
        </div>
      )}

      {tab === 'games' && (
        <div className="card card-tight">
          {!data.canViewRecentGames ? (
            <div className="small muted" style={{ padding: 14 }}>This player keeps recent games private.</div>
          ) : matchesLoading ? (
            <div className="small muted" role="status" style={{ padding: 14 }}>Loading games…</div>
          ) : matchesError ? (
            <div className="notice notice-error" role="alert" style={{ margin: 10, display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10 }}>
              <span>{matchesError}</span>
              <button type="button" className="btn btn-sm" onClick={() => void load(true)}>Retry</button>
            </div>
          ) : (
            <><GameHistoryTable matches={matches} viewerUserId={userId} />{matches.length < matchTotal && <button className="btn btn-sm" disabled={moreBusy} onClick={()=>void loadMoreMatches()}>{moreBusy ? 'Loading…' : 'Load more games'}</button>}</>
          )}
        </div>
      )}

      {tab === 'stats' && (
        <div className="grid grid-2">
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Online Game Statistics</h3>
            <p className="tiny muted">Human, friends and online AI; excludes offline and aborted games.</p>
            {Number(data.legacyUnverifiedGames ?? 0) > 0 && (
              <p className="tiny muted">{data.legacyUnverifiedGames} legacy online AI games (unverified; no retroactive Elo).</p>
            )}
            <div className="dash-stat-list">
              <div className="dash-stat-row"><span>Total Online Games</span><strong>{onlineRecord ? totalGames : '—'}</strong></div>
              <div className="dash-stat-row"><span>Wins</span><strong>{onlineRecord ? wins : '—'}</strong></div>
              <div className="dash-stat-row"><span>Draws</span><strong>{onlineRecord ? draws : '—'}</strong></div>
              <div className="dash-stat-row"><span>Losses</span><strong>{onlineRecord ? losses : '—'}</strong></div>
              <div className="dash-stat-row"><span>Win Rate</span><strong>{onlineRecord ? winPct + '%' : '—'}</strong></div>
            </div>
          </div>
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Record by category</h3>
            {categoryRatings.map(({ category, onlineStats: stats }) => <div key={category} className="dash-stat-row">
              <span>{CATEGORY_LABEL[category]}</span><strong>{stats ? `${stats.wins}W · ${stats.draws}D · ${stats.losses}L` : '—'}</strong>
            </div>)}
          </div>
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Color Breakdown</h3>
            <div className="dash-stat-list">
              <div className="dash-stat-row"><span>As White</span><strong>{data.sideStats?.white?.wins ?? '—'}W · {data.sideStats?.white?.draws ?? '—'}D · {data.sideStats?.white?.losses ?? '—'}L</strong></div>
              <div className="dash-stat-row"><span>As Black</span><strong>{data.sideStats?.black?.wins ?? '—'}W · {data.sideStats?.black?.draws ?? '—'}D · {data.sideStats?.black?.losses ?? '—'}L</strong></div>
            </div>
          </div>
        </div>
      )}

      {tab === 'friends' && (
        <div className="card">
          {friendsLoading ? (
            <div className="small muted" role="status">Loading friends…</div>
          ) : friendsError ? (
            <div className="notice notice-error" role="alert" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10 }}>
              <span>{friendsError}</span>
              <button type="button" className="btn btn-sm" onClick={() => void load(true)}>Retry</button>
            </div>
          ) : friends.length === 0 ? (
            <div className="small muted">{friendsPrivate ? 'This friends list is private.' : 'No friends listed yet.'}</div>
          ) : (
            <div className="grid grid-3">
              {friends.map((f) => (
                <Link key={f.id} to={`/profile/${f.id}`} className="action-tile profile-friend-tile">
                  <PlayerAvatar userId={f.id} avatarVersion={f.avatarVersion} displayName={f.displayName} size={36} />
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontWeight: 700, fontSize: '0.9rem', display: 'flex', alignItems: 'center', gap: 5 }}>
                      <CountryFlag code={f.countryCode} width={15} height={11} />
                      <span>{f.displayName}</span>
                    </div>
                    <div className="tiny muted">@{f.username} · {f.online ? 'Online' : 'Offline'}</div>
                  </div>
                </Link>
              ))}
            </div>
          )}
        </div>
      )}

      {tab === 'awards' && (
        <div className="grid" style={{ gap: 16 }}>
          <section aria-label="Earned relic tiers" className="grid grid-3">
          {RELIC_TIERS.map((tier) => {
            const unlocked = humanWins >= tier.minWins;
            return (
              <div key={tier.id} className={`card card-tight ${unlocked ? 'relic-unlocked' : ''}`}>
                <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                  <div className="dash-relic-icon" style={{ opacity: unlocked ? 1 : 0.4 }}>
                    <Award size={18} style={{ color: unlocked ? 'var(--gold)' : 'var(--muted)' }} />
                  </div>
                  <div>
                    <div style={{ fontWeight: 800, fontSize: '0.92rem' }}>{tier.name}</div>
                    <div className="tiny muted">{tier.minWins === 0 ? 'Starter tier' : `${tier.minWins}+ verified ranked wins`}</div>
                  </div>
                </div>
                <div className="tiny" style={{ marginTop: 8, color: unlocked ? 'var(--accent)' : 'var(--muted)', fontWeight: 700 }}>
                  {unlocked ? '✓ Earned' : `${Math.max(0, tier.minWins - humanWins)} wins remaining`}
                </div>
              </div>
            );
          })}
          </section>
          {grantedRelics.length > 0 && (
            <section aria-label="Admin-granted relics">
              <h3 style={{ margin: '0 0 8px' }}>Admin-granted relics</h3>
              <p className="small muted" style={{ margin: '0 0 10px' }}>Cosmetic grants, separate from verified ranked wins and earned relics.</p>
              <div className="grid grid-3">
                {grantedRelics.map((relic) => (
                  <div key={relic.id} className="card card-tight">
                    <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                      <div className="dash-relic-icon"><Award size={18} style={{ color: relic.colorHex ?? 'var(--gold)' }} /></div>
                      <div>
                        <div style={{ fontWeight: 800, fontSize: '0.92rem' }}>{relic.name}</div>
                        <span className="badge">Admin-granted</span>
                      </div>
                    </div>
                  </div>
                ))}
              </div>
            </section>
          )}
        </div>
      )}

      {tab === 'kingdoms' && (
        <div className="card">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 10 }}>
            <div>
              <strong>{data.ownedKingdomsCount ?? 0} / 27 Kingdoms Unlocked</strong>
              <div className="tiny muted">Titles: {(data.titles ?? []).map((t: any) => t.label ?? t).join(', ') || 'None yet'}</div>
            </div>
            <Link to="/campaign" className="btn btn-primary btn-sm">View Kingdoms</Link>
          </div>
        </div>
      )}

      {editOpen && isMe && (
        <div className="modal-backdrop" onClick={closeProfileEditor}>
          <div role="dialog" aria-label="Edit Profile" className="modal-card profile-edit-card" onClick={(e) => e.stopPropagation()} style={{ maxWidth: 440 }}>
            <h3 style={{ marginTop: 0 }}>Edit Profile</h3>
            <label className="label" htmlFor="edit-display-name">Display Name</label>
            <input id="edit-display-name" disabled={saving} className="input" value={dispName} onChange={(e) => setDispName(e.target.value)} maxLength={32} style={{ marginBottom: 10 }} />
            <label className="label" htmlFor="edit-biography">Biography (optional)</label>
            <textarea id="edit-biography" disabled={saving} className="textarea" rows={3} value={bio} onChange={(e) => setBio(e.target.value)} maxLength={240} placeholder="Favorite openings, goals, chess notes…" style={{ marginBottom: 10 }} />
            <label className="label" htmlFor="edit-profile-country">Country / Region</label>
            <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 8 }}>
              <CountryFlag code={countryCode} width={26} height={19} />
              <select id="edit-profile-country" disabled={saving} aria-label="Country / Region" className="select" value={countryCode} onChange={e => setCountryCode(e.target.value)}>
                {Object.entries(COUNTRY_NAMES).map(([code, name]) => <option key={code} value={code}>{name}</option>)}
              </select>
            </div>
            {countryCode === 'UN' && suggestCountryFromLocale() && (
              <button className="btn btn-sm" type="button" disabled={saving} style={{ marginBottom: 12 }} onClick={() => {const suggested = suggestCountryFromLocale(); if (suggested) setCountryCode(suggested.code);}}>
                Use suggested region: {suggestCountryFromLocale()?.name}
              </button>
            )}
            <label className="tiny secondary" style={{ display: 'flex', gap: 7, alignItems: 'center', marginBottom: 6 }}>
              <input type="checkbox" disabled={saving} checked={showCountry} onChange={(e) => setShowCountry(e.target.checked)} /> Show country flag publicly
            </label>
            <label className="tiny secondary" style={{ display: 'flex', gap: 7, alignItems: 'center', marginBottom: 6 }}>
              <input type="checkbox" disabled={saving} checked={showRecent} onChange={(e) => setShowRecent(e.target.checked)} /> Allow others to view recent games
            </label>
            <label className="tiny secondary" style={{ display: 'flex', gap: 7, alignItems: 'center', marginBottom: 14 }}>
              <input type="checkbox" disabled={saving} checked={allowChallenges} onChange={(e) => setAllowChallenges(e.target.checked)} /> Allow friend challenges
            </label>
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8 }}>
              <button className="btn" disabled={saving} onClick={closeProfileEditor}>Cancel</button>
              <button className="btn btn-primary" disabled={saving} onClick={saveProfile}>{saving ? 'Saving…' : 'Save'}</button>
            </div>
          </div>
        </div>
      )}

      <AvatarUploadModal
        open={avatarOpen}
        hasCustomAvatar={Number(isMe ? (user?.profile?.avatarVersion ?? data.avatarVersion ?? 0) : (data.avatarVersion ?? 0)) > 0}
        onClose={() => setAvatarOpen(false)}
        onUpdated={(info) => {
          if (!isMe || !user || currentScope.current !== scopeKey || !confirmAvatarVersion(user.id, token, info.avatarVersion)) return;
          setData((old: any) => old ? { ...old, avatarVersion: info.avatarVersion, profile: { ...old.profile, avatarVersion: info.avatarVersion } } : old);
          void refreshUser();
          void load();
        }}
      />
    </div>
  );
};

export const AiProfilePage: React.FC = () => {
  const { aiId = '' } = useParams();
  const [ai, setAi] = useState<any | null>(null);
  const [loadedKey, setLoadedKey] = useState('');
  const [retry, setRetry] = useState(0);
  const key = aiId + ':' + retry;
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    setAi(null); setErr(null);
    apiRequest(`/api/v1/ai/opponents/${encodeURIComponent(aiId)}`, { auth: false })
      .then(data => { if (!cancelled) { setAi(data); setLoadedKey(key); } })
      .catch((e: any) => { if (!cancelled) { setErr(e.message); setLoadedKey(key); } });
    return () => { cancelled = true; };
  }, [key]);

  if (loadedKey === key && err) return <div className="notice notice-error" role="alert">{err} <button className="btn btn-sm" onClick={() => setRetry(n=>n+1)}>Retry</button></div>;
  if (!ai || loadedKey !== key) return <div className="card"><div className="skeleton" style={{ width: '55%' }} /></div>;

  const stats = ai.onlineStats;
  const value = (field: string) => typeof stats?.[field] === 'number' ? stats[field] : '—';
  return (
    <div>
      <div className="page-header">
        <div style={{ display: 'flex', alignItems: 'center', gap: 14 }}>
          <PlayerAvatar displayName={ai.displayName} isAi size={60} />
          <div>
            <h1 style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <CountryFlag code={ai.countryCode} width={22} height={16} />
              <span>{ai.displayName}</span>
              <span className="badge badge-ai">AI</span>
            </h1>
            <div className="page-sub">{ai.handle} · {ai.personality}</div>
          </div>
        </div>
        <Link to="/bots" className="btn btn-primary btn-sm">Play Bots</Link>
      </div>
      <div className="notice" style={{ marginBottom: 14 }}>
        AI opponent. Its character and biography are fictional.
      </div>
      <div className="card" style={{ marginBottom: 14 }}>
        <p style={{ margin: 0 }}>{ai.bio}</p>
        <div className="tiny muted" style={{ marginTop: 8 }}>Preferred Openings: {(ai.openingPreferences ?? []).join(', ')}</div>
      </div>
      <div className="overall-rating" style={{ marginBottom: 14 }}>
        <span className="rating-eyebrow">PLAYING STRENGTH</span>
        <strong>{Math.round(ai.calibratedStrengthElo)}</strong>
        <span className="tiny muted">Fixed AI difficulty</span>
      </div>
      <div className="card small">
        Online Games: <strong>{value('games')}</strong> · Wins: <strong>{value('wins')}</strong> · Losses: <strong>{value('losses')}</strong> · Draws: <strong>{value('draws')}</strong>
        <div>Rated Games: {typeof ai.totalGames === 'number' ? ai.totalGames : '—'}</div>
      </div>
    </div>
  );
};

export const GameHistoryPage: React.FC = () => {
  const { user } = useAuth();
  const [matches, setMatches] = useState<HistoryMatchRow[]>([]);
  const [page, setPage] = useState(1);
  const [total, setTotal] = useState(0);
  const [pending, setLoading] = useState(true);
  const [loadedKey, setLoadedKey] = useState('');
  const [retry, setRetry] = useState(0);
  const [err, setErr] = useState<string | null>(null);
  const [opponentType, setOpponentType] = useState<'all' | 'human' | 'ai'>('all');
  const [timeCategory, setTimeCategory] = useState<'all' | 'bullet' | 'blitz' | 'rapid' | 'classical'>('all');
  const [rated, setRated] = useState<'all' | 'true' | 'false'>('all');
  const [result, setResult] = useState<'all' | 'win' | 'loss' | 'draw'>('all');

  const listKey = [user?.id, opponentType, timeCategory, rated, result, page, retry].join(':');
  const loading = pending || loadedKey !== listKey;
  const visibleError = loadedKey === listKey ? err : null;
  useEffect(() => {
    if (!user) return;
    setLoadedKey(listKey);
    let disposed = false;
    setLoading(true); setErr(null);
    const qs = new URLSearchParams({ page: String(page), limit: '50' });
    if (opponentType !== 'all') qs.set('opponentType', opponentType);
    if (timeCategory !== 'all') qs.set('timeCategory', timeCategory);
    if (rated !== 'all') qs.set('rated', rated);
    if (result !== 'all') qs.set('result', result);
    apiRequest<{ matches: HistoryMatchRow[]; total: number }>(`/api/v1/profiles/${user.id}/matches?${qs.toString()}`)
      .then((d) => { if (!disposed) { setMatches(d.matches ?? []); setTotal(d.total ?? 0); } })
      .catch((e: any) => { if (!disposed) { setErr(e.message); setMatches([]); setTotal(0); } })
      .finally(() => { if (!disposed) setLoading(false); });
    return () => { disposed = true; };
  }, [user?.id, opponentType, timeCategory, rated, result, page, retry]);

  const localRows = readLocalBotHistory(user?.id ?? 'guest').filter(row => {
    if (opponentType === 'human' || rated === 'true') return false;
    if (timeCategory !== 'all' && row.timeCategory !== timeCategory) return false;
    if (result !== 'all') {
      const playerWhite = !row.participants?.white?.isAi;
      const relative = row.outcome === 'draw' ? 'draw'
        : (row.outcome === 'white_win') === playerWhite ? 'win' : 'loss';
      if (relative !== result) return false;
    }
    return true;
  });
  if (!user) {
    return (
      <div className="card" style={{ maxWidth: 460, margin: '24px auto', textAlign: 'center' }}>
        <h2 style={{ marginTop: 0 }}>Game History</h2>
        <p className="secondary small">Sign in to inspect your synchronized game history.</p>
        {localRows.length > 0 && <GameHistoryTable matches={localRows} />}
        <Link to="/login" className="btn btn-primary">Sign In</Link>
      </div>
    );
  }

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Game History</h1>
          <div className="page-sub">{loading ? 'Loading games…' : visibleError ? 'Could not load games' : `${total} matching games · Page ${page} of ${Math.max(1, Math.ceil(total / 50))}`}</div>
        </div>
        <div className="chip-row">
          <select className="select" style={{ width: 'auto', padding: '6px 10px' }} value={opponentType} onChange={(e) => { setPage(1); setOpponentType(e.target.value as any); }}>
            <option value="all">All Opponents</option>
            <option value="human">Human Only</option>
            <option value="ai">AI Only</option>
          </select>
          <select className="select" style={{ width: 'auto', padding: '6px 10px' }} value={timeCategory} onChange={(e) => { setPage(1); setTimeCategory(e.target.value as any); }}>
            <option value="all">All Time Controls</option>
            <option value="bullet">Bullet</option>
            <option value="blitz">Blitz</option>
            <option value="rapid">Rapid</option>
            <option value="classical">Classical</option>
          </select>
          <select className="select" style={{ width: 'auto', padding: '6px 10px' }} value={rated} onChange={(e) => { setPage(1); setRated(e.target.value as any); }}>
            <option value="all">Rated &amp; Casual</option>
            <option value="true">Rated Only</option>
            <option value="false">Casual Only</option>
          </select>
          <select className="select" style={{ width: 'auto', padding: '6px 10px' }} value={result} onChange={(e) => { setPage(1); setResult(e.target.value as any); }}>
            <option value="all">All Results</option>
            <option value="win">Wins</option>
            <option value="loss">Losses</option>
            <option value="draw">Draws</option>
          </select>
        </div>
      </div>
      {visibleError && <div className="notice notice-error" role="alert" style={{ marginBottom: 10 }}>{visibleError} <button className="btn btn-sm" onClick={() => setRetry(n=>n+1)}>Retry</button></div>}
      <div className="card card-tight">
        {localRows.length > 0 && <section><h3>Offline bot games · this device</h3>
          <GameHistoryTable matches={localRows} viewerUserId={user.id} /></section>}
        {loading ? <div className="small muted" role="status" style={{ padding: 20 }}>Loading games…</div> : visibleError ? null : <GameHistoryTable matches={matches} viewerUserId={user.id} emptyText="No games match those filters." />}
        <div className="chip-row" style={{ justifyContent: 'space-between', padding: 12 }}>
          <button className="btn btn-sm" disabled={loading || Boolean(visibleError) || page <= 1} onClick={() => setPage(p => p - 1)}>Previous</button>
          <span className="small muted" aria-live="polite">{loading ? "Loading…" : visibleError ? "Unavailable" : `${total ? ((page - 1) * 50 + 1) : 0}–${Math.min(page * 50,total)} of ${total}`}</span>
          <button className="btn btn-primary btn-sm" disabled={loading || Boolean(visibleError) || page * 50 >= total} onClick={() => setPage(p => p + 1)}>Next</button>
        </div>
      </div>
    </div>
  );
};

export const CampaignPage: React.FC = () => {
  const { user, refreshUser } = useAuth();
  // Identity-keyed state prevents a single render of the previous account's
  // private progress or open board after sign-out/account switch.
  return <CampaignContent key={user ? `user:${user.id}` : 'guest'} user={user} refreshUser={refreshUser} />;
};

const CampaignContent: React.FC<Pick<ReturnType<typeof useAuth>, 'user' | 'refreshUser'>> = ({ user, refreshUser }) => {
  const [bots, setBots] = useState<any[]>([]);
  const [activeMatches, setActiveMatches] = useState<CampaignMoveResponse['match'][]>([]);
  const [openMatch, setOpenMatch] = useState<CampaignMoveResponse['match'] | null>(null);
  const [customFen, setCustomFen] = useState('');
  const [startingBotId, setStartingBotId] = useState<string | null>(null);
  const [campErr, setCampErr] = useState<string | null>(null);

  const alive = useRef(false);
  const loadGeneration = useRef(0);
  const startGeneration = useRef(0);
  const startInFlight = useRef(false);
  const openMatchId = useRef<string | null>(null);
  const showMatch = (m: CampaignMoveResponse['match'] | null) => {
    if (!alive.current) return;
    openMatchId.current = m?.id ?? null;
    setOpenMatch(m);
  };

  const loadCampaign = () => {
    if (!alive.current) return;
    const generation = ++loadGeneration.current;
    const current = () => alive.current && generation === loadGeneration.current;
    const loadRegistry = () => apiRequest('/api/v1/config/registry', { auth: false })
      .then((d) => { if (current()) setBots(d.bots ?? []); }).catch(() => {});
    if (user) {
      apiRequest<{ bots: any[] }>('/api/v1/bots')
        .then((d) => { if (current()) setBots(d.bots ?? []); })
        .catch(() => { if (current()) void loadRegistry(); });
      listActiveCampaignMatches()
        .then((d) => { if (current()) setActiveMatches(d.matches ?? []); })
        .catch(() => {});
    } else {
      void loadRegistry();
      setActiveMatches([]);
    }
  };

  // Only the keyed owner lifetime controls reset; profile refreshes within that
  // identity must not unmount the active board or clear the user's draft FEN.
  useLayoutEffect(() => {
    alive.current = true;
    loadCampaign();
    return () => {
      alive.current = false;
      ++loadGeneration.current;
      ++startGeneration.current;
      startInFlight.current = false;
      openMatchId.current = null;
    };
  }, []);

  const handleStartBot = async (botId: string, mode: 'campaign' | 'practice', initialFen?: string) => {
    if (!user || !alive.current || startInFlight.current) return;
    startInFlight.current = true;
    const generation = ++startGeneration.current;
    const current = () => alive.current && generation === startGeneration.current;
    setCampErr(null);
    setStartingBotId(botId);
    try {
      const existing = !initialFen?.trim()
        ? activeMatches.find((m) => m.botId === botId && m.status === 'active' && m.mode === `bot_${mode}` && !m.isCustomPosition)
        : undefined;
      if (existing) {
        showMatch(existing);
        return;
      }
      const res = await startCampaignMatch({
        botId,
        mode,
        playerColor: 'white',
        initialFen,
      });
      if (!current()) return;
      ++loadGeneration.current; // Do not overwrite a freshly started match with an earlier list.
      showMatch(res.match);
      setActiveMatches((prev) => [res.match, ...prev.filter((m) => m.id !== res.match.id)]);
    } catch (e: any) {
      if (current()) setCampErr(e?.message || 'Could not start server-authoritative match.');
    } finally {
      if (current()) {
        startInFlight.current = false;
        setStartingBotId(null);
      }
    }
  };

  const highestDefeated = user?.profile.highestDefeatedBotElo ?? 0;
  const currentIdx = bots.findIndex((b) => b.progress
    ? b.progress.unlocked && (b.isFinalBoss
      ? Number(b.progress.conquestWins ?? 0) < Number(b.requiredConquestWins ?? 3)
      : !b.progress.defeatedOnce)
    : b.targetElo > highestDefeated);
  const openBot = openMatch ? bots.find((b) => b.id === openMatch.botId) : null;
  const currentJourneyCard = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!openMatch && bots.length) {
      currentJourneyCard.current?.scrollIntoView?.({ block: 'center', behavior: 'auto' });
    }
  }, [currentIdx, bots.length, Boolean(openMatch)]);

  return (
    <div className="kingdom-stage">
      <div className="kingdom-hero">
        <svg
          viewBox="0 0 600 120"
          preserveAspectRatio="none"
          style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', opacity: 0.24, pointerEvents: 'none' }}
        >
          <path d="M 0 90 C 120 20, 220 110, 320 55 S 480 20, 600 45" fill="none" stroke="var(--gold)" strokeWidth="2.5" className="campaign-path-dash" />
        </svg>
        <div style={{ position: 'relative', display: 'flex', flexWrap: 'wrap', justifyContent: 'space-between', alignItems: 'center', gap: 14 }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: 14 }}>
            <div className="kingdom-crest-float relic-shine">
              <Crown size={20} style={{ color: 'var(--gold)' }} />
            </div>
            <div>
              <h1 style={{ margin: 0, fontSize: '1.45rem' }}>Kingdoms</h1>
              <div className="page-sub">27 Kingdoms · Conquer kings and unlock their armies.</div>
            </div>
          </div>
          <div style={{ display: 'flex', gap: 8 }}>
            <Link to="/bots" className="btn btn-sm">Play Bots (Web)</Link>
            <Link to="/download" className="btn btn-primary btn-sm">Play on Android</Link>
          </div>
        </div>
        {user && (
          <div className="chip-row" style={{ marginTop: 12, position: 'relative' }}>
            <span className="badge badge-ok relic-shine"><Sparkles size={11} /> {user.ownedArmyIds.length}/27 Armies</span>
            <span className="badge badge-gold">Highest King: {highestDefeated} ELO</span>
            <span className="badge">Human Ranked: {user.onlineProgression.verifiedRankedGames} games</span>
          </div>
        )}
      </div>

      {campErr && <div className="notice notice-error" style={{ marginBottom: 12 }}>{campErr}</div>}

      {user && activeMatches.length > 0 && !openMatch && (
        <div className="notice" style={{ marginBottom: 12, display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 10, flexWrap: 'wrap' }}>
          <span className="small">Active server campaign match ready to resume (ply {activeMatches[0].moves.length}).</span>
          <button className="btn btn-primary btn-sm" onClick={() => showMatch(activeMatches[0])}>Resume Match</button>
        </div>
      )}

      {openMatch && user && (
        <CampaignPlayPanel
          key={openMatch.id}
          match={openMatch}
          botName={openBot?.kingName ?? openMatch.botId}
          botElo={openBot?.targetElo ?? 100}
          armyId={openBot?.armyId}
          armyName={openBot?.armyName}
          bots={bots}
          onNextOpponent={(botId) => { if (alive.current && openMatchId.current === openMatch.id) { showMatch(null); void handleStartBot(botId, 'campaign'); } }}
          playerName={user.profile.displayName || user.username}
          playerId={user.id}
          playerAvatarVersion={user.profile.avatarVersion}
          playerCountryCode={user.profile.countryCode}
          onClose={() => { if (alive.current && openMatchId.current === openMatch.id) { showMatch(null); loadCampaign(); } }}
          onMatchUpdated={(m) => {
            if (!alive.current || openMatchId.current !== openMatch.id || m.id !== openMatch.id) return;
            ++loadGeneration.current;
            showMatch(m);
            setActiveMatches((prev) =>
              m.status === 'active'
                ? [m, ...prev.filter((x) => x.id !== m.id)]
                : prev.filter((x) => x.id !== m.id),
            );
          }}
          onFinalized={() => { if (alive.current && openMatchId.current === openMatch.id) { void refreshUser(); loadCampaign(); } }}
        />
      )}

      {user && !openMatch && (
        <div style={{ display: 'flex', gap: 8, marginBottom: 12, alignItems: 'center', flexWrap: 'wrap' }}>
          <input
            className="input"
            style={{ maxWidth: 360, padding: '6px 10px', fontSize: '0.82rem' }}
            placeholder="Optional custom FEN (practice only, zero rewards)"
            value={customFen}
            onChange={(e) => setCustomFen(e.target.value)}
          />
        </div>
      )}

      <div className="kingdom-web-journey" aria-label="Kingdom journey">
        {bots.map((b, idx) => {
          const owned = Boolean(b.progress?.armyOwned ?? user?.ownedArmyIds.includes(b.armyId));
          const unlocked = Boolean(b.progress?.unlocked ?? idx === 0);
          const isCurrent = idx === currentIdx;
          const gateLocked = b.requiredOnlineGamesGate > 0 && (user?.onlineProgression.verifiedRankedGames ?? 0) < b.requiredOnlineGamesGate;
          const hasActive = activeMatches.some((m) => m.botId === b.id && m.status === 'active');
          return (
            <div
              key={b.id}
              ref={isCurrent || (currentIdx < 0 && idx === bots.length - 1) ? currentJourneyCard : undefined}
              className={`kingdom-card ${owned ? 'unlocked relic-shine' : ''} ${isCurrent ? 'current' : ''}`}
              style={{ animationDelay: `${Math.min(idx * 25, 420)}ms` }}
            >
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 6 }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <span style={{
                    width: 24, height: 24, borderRadius: 7, fontSize: '0.72rem', fontWeight: 800,
                    display: 'grid', placeItems: 'center',
                    background: owned ? 'var(--primary-soft)' : isCurrent ? 'rgba(200,171,114,0.2)' : 'var(--sidebar)',
                    color: owned ? 'var(--accent)' : isCurrent ? 'var(--gold)' : 'var(--muted)',
                  }}>{idx + 1}</span>
                  <strong style={{ fontSize: '0.98rem' }}>{b.kingName}</strong>
                </div>
                <span className={`badge ${owned ? 'badge-ok' : isCurrent ? 'badge-gold' : ''}`}>{b.targetElo}</span>
              </div>
              <div className="kingdom-card-army">{kingdomAvatar(b.armyId) && <img className="campaign-bot-avatar" src={kingdomAvatar(b.armyId)} loading="lazy" alt="" />}<span className="small secondary">{b.armyName}</span></div>
              <div className="tiny muted" style={{ marginTop: 2 }}>{b.personality}</div>
              <div className="tiny muted" style={{ marginTop: 8, display: 'flex', alignItems: 'center', gap: 5 }}>
                {owned ? (
                  <span style={{ color: 'var(--accent)', fontWeight: 700 }}>✓ Unlocked</span>
                ) : gateLocked ? (
                  <><Lock size={11} /> Online gate: {b.requiredOnlineGamesGate} {b.requiredOnlineGamesGate === 1 ? 'game' : 'games'} (practice anytime)</>
                ) : b.isFinalBoss ? (
                  <span style={{ color: 'var(--gold)' }}>{Math.min(Number(b.progress?.conquestWins ?? 0), Number(b.requiredConquestWins ?? 3))}/{b.requiredConquestWins ?? 3} Conquest wins · AP / Veteran also available</span>
                ) : isCurrent ? (
                  <span style={{ color: 'var(--gold)', fontWeight: 700 }}>★ Current Challenge</span>
                ) : (
                  'Sequential Conquest'
                )}
              </div>
              {b.isFinalBoss && <progress aria-label="Conquest wins" style={{ width: '100%', accentColor: 'var(--gold)' }} max={b.requiredConquestWins ?? 3} value={b.progress?.conquestWins ?? 0} />}
              {user && unlocked && (
                <div style={{ display: 'flex', gap: 6, marginTop: 10 }}>
                  <button
                    className={`btn btn-sm ${isCurrent || hasActive ? 'btn-primary' : ''}`}
                    disabled={startingBotId !== null}
                    onClick={() => void handleStartBot(b.id, gateLocked || customFen.trim() ? 'practice' : 'campaign', customFen.trim() || undefined)}
                  >
                    {hasActive
                      ? 'Resume'
                      : customFen.trim()
                        ? 'Practice FEN'
                        : gateLocked
                          ? 'Practice'
                          : 'Challenge'}
                  </button>
                </div>
              )}
            </div>
          );
        })}
      </div>
    </div>
  );
};
