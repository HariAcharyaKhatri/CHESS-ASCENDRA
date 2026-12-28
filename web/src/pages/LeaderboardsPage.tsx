import '../styles/gameplay-phase12.css';
import React, { useEffect, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Search } from 'lucide-react';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { CATEGORY_LABEL, RATED_CATEGORIES, validCategory, type RatedCategory } from '../chess/timeCategory';
import { CountryFlag } from '../components/CountryFlag';

interface LeaderboardRow {
  rank: number;
  id: string;
  handle: string;
  displayName: string;
  countryCode: string;
  rating: number;
  gamesPlayed: number;
  wins: number;
  losses: number;
  draws: number;
  isAi: boolean;
  fixedRating?: boolean;
  ratingScope?: string;
  provisional: boolean;
}

export const LeaderboardsPage: React.FC = () => {
  const { user } = useAuth();
  const [params, setParams] = useSearchParams();
  const initialCategory = params.get('category');
  const category: RatedCategory = validCategory(initialCategory) ? initialCategory : 'rapid';
  const setCategory = (next: RatedCategory) => { const updated = new URLSearchParams(params); updated.set('category', next); setParams(updated); };
  const [search, setSearch] = useState('');
  const [country, setCountry] = useState('');
  const [page, setPage] = useState(1);
  const [data, setData] = useState<{
    total: number;
    disclaimer: string | null;
    currentUserRank: LeaderboardRow | null;
    entries: LeaderboardRow[];
  } | null>(null);
  const [loading, setLoading] = useState(true);
  const [retry,setRetry]=useState(0);
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => {
    setLoading(true);
    setErr(null);
    const qs = new URLSearchParams({
      category: 'humans',
      scope: 'all',
      page: String(page),
      limit: '50',
    });
    if (search.trim()) qs.set('q', search.trim());
    if (country.trim()) qs.set('country', country.trim().toUpperCase());

    let cancelled = false;
    setData(null);
    const timer = setTimeout(() => { apiRequest(`/api/v1/leaderboards/${category}?${qs.toString()}`)
      .then((d) => { if (!cancelled) { const max = Math.max(1, Math.ceil((d.total ?? 0)/50)); if (page > max) setPage(max); else setData(d); } })
      .catch((e: any) => { if (!cancelled) { setData(null); setErr(e?.message || 'Failed to load leaderboard.'); } })
      .finally(() => { if (!cancelled) setLoading(false); }); }, 250);
    return () => { cancelled = true; clearTimeout(timer); };
  }, [category, search, country, page, retry, user?.id]);

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Leaderboard</h1>
          <div className="page-sub">Separate rankings for each of the four timed formats</div>
        </div>
        {data?.currentUserRank && (
          <span className="badge badge-gold">Your Rank #{data.currentUserRank.rank} · {data.currentUserRank.rating}</span>
        )}
      </div>

      <div className="card" style={{ marginBottom: 14 }}>
        <div className="leader-summary"><span className="rating-eyebrow">GLOBAL RANKING</span>
          <strong>{CATEGORY_LABEL[category]} Elo</strong><span className="tiny muted">Human and online AI ranked games share this rating</span>
        </div>

        <div className="tabs category-tabs" role="group" aria-label="Leaderboard time category" style={{ marginBottom: 12 }}>
          {RATED_CATEGORIES.map(cat => <button key={cat} type="button" className={`tab ${category === cat ? 'active' : ''}`} aria-pressed={category === cat} onClick={() => { setCategory(cat); setPage(1); }}>{CATEGORY_LABEL[cat]}</button>)}
        </div>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, alignItems: 'center' }}>
          <div style={{ position: 'relative', flex: '1 1 200px', maxWidth: 280 }}>
            <Search size={14} style={{ position: 'absolute', left: 10, top: 11, color: 'var(--muted)' }} />
            <input className="input" style={{ paddingLeft: 30 }} placeholder="Search player or handle…" value={search} onChange={(e) => { setSearch(e.target.value); setPage(1); }} />
          </div>
          <input className="input" style={{ width: 120 }} placeholder="Country (IN)" maxLength={2} value={country} onChange={(e) => { setCountry(e.target.value); setPage(1); }} />
          <span className="tiny muted">{data ? `${data.total} entries` : ''}</span>
        </div>
      </div>

      {err && <div className="notice notice-error" style={{ marginBottom: 12 }}>{err} <button className="btn btn-sm" onClick={()=>setRetry(n=>n+1)}>Retry</button></div>}
      {data?.disclaimer && <div className="notice" style={{ marginBottom: 12 }}>{data.disclaimer}</div>}

      <div className="card table-wrap overall-leaderboard" style={{ padding: 0 }}>
        <table className="data-table">
          <thead>
            <tr>
              <th>Rank</th>
              <th>Player</th>
              <th>{CATEGORY_LABEL[category]} Elo</th>
              <th className="leader-extra">Games</th>
              <th className="leader-extra">W / L / D</th>
              <th className="leader-extra">Action</th>
            </tr>
          </thead>
          <tbody>
            {loading && <tr><td colSpan={6}><div className="skeleton" style={{ width: '75%' }} /></td></tr>}
            {!loading && !err && data && data.entries.length === 0 && (
              <tr><td colSpan={6} className="muted" style={{ textAlign: 'center', padding: 24 }}>No ranked entries match this filter yet.</td></tr>
            )}
            {!loading && data?.entries.map((r) => (
              <tr key={`${r.isAi ? 'ai' : 'u'}-${r.id}`} className={!r.isAi && user?.id === r.id ? 'me-row' : ''}>
                <td style={{ fontWeight: 800, width: 64 }}>#{r.rank}</td>
                <td>
                  <div style={{ display: 'inline-flex', alignItems: 'center', gap: 7 }}>
                    <CountryFlag code={r.countryCode} width={20} height={15} />
                    <Link to={r.isAi ? `/ai/${r.id}` : `/profile/${r.id}`} style={{ color: 'var(--text)', fontWeight: 700 }}>
                      {r.displayName}
                    </Link>
                    {r.isAi && <span className="badge badge-ai">AI</span>}

                    {!r.fixedRating && r.provisional && <span className="muted tiny" title="Provisional rating">?</span>}
                  </div>
                  <div className="tiny muted" style={{ paddingLeft: 27 }}>{r.handle}</div>
                </td>
                <td style={{ fontWeight: 800, fontVariantNumeric: 'tabular-nums' }}>{r.rating}</td>
                <td className="leader-extra">{r.gamesPlayed}</td>
                <td className="secondary leader-extra">{r.wins} / {r.losses} / {r.draws}</td>
                <td className="leader-extra">
                  <Link to={r.isAi ? `/ai/${r.id}` : `/profile/${r.id}`} className="btn btn-sm">Profile</Link>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      {data && (data.total > 50 || page > 1) && (
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 12 }}>
          <button className="btn btn-sm" disabled={page <= 1} onClick={() => setPage(page - 1)}>Previous</button>
          <span className="tiny muted">Page {page} of {Math.ceil(data.total / 50)}</span>
          <button className="btn btn-sm" disabled={page * 50 >= data.total} onClick={() => setPage(page + 1)}>Next</button>
        </div>
      )}
    </div>
  );
};
