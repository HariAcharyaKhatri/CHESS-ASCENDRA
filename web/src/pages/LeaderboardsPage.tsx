import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Search } from 'lucide-react';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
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
  const [category, setCategory] = useState<'humans' | 'ai_competitive' | 'ai'>('humans');
  const [timeCategory, setTimeCategory] = useState<'bullet' | 'blitz' | 'rapid' | 'classical'>('blitz');
  const [scope, setScope] = useState<'all' | 'pilot'>('all');
  const [search, setSearch] = useState('');
  const [country, setCountry] = useState('');
  const [page, setPage] = useState(1);
  const [data, setData] = useState<{
    total: number;
    disclaimer: string | null;
    currentUserRank: LeaderboardRow | null;
    entries: LeaderboardRow[];
  } | null>(null);
  const [loading, setLoading] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => {
    setLoading(true);
    setErr(null);
    const qs = new URLSearchParams({
      category,
      scope: category === 'ai' ? scope : 'all',
      page: String(page),
      limit: '50',
    });
    if (search.trim()) qs.set('q', search.trim());
    if (country.trim()) qs.set('country', country.trim().toUpperCase());

    apiRequest(`/api/v1/leaderboards/${timeCategory}?${qs.toString()}`)
      .then((d) => setData(d))
      .catch((e: any) => { setData(null); setErr(e?.message || 'Failed to load leaderboard.'); })
      .finally(() => setLoading(false));
  }, [category, timeCategory, scope, search, country, page]);

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Leaderboard</h1>
          <div className="page-sub">Human Competitive (official) · Human vs AI Competitive · Fixed-Rating AI Opponents.</div>
        </div>
        {data?.currentUserRank && (
          <span className="badge badge-gold">Your Rank #{data.currentUserRank.rank} · {data.currentUserRank.rating}</span>
        )}
      </div>

      <div className="card" style={{ marginBottom: 14 }}>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 10, justifyContent: 'space-between', alignItems: 'center', marginBottom: 10 }}>
          <div className="tabs">
            <button className={`tab ${category === 'humans' ? 'active' : ''}`} onClick={() => { setCategory('humans'); setPage(1); }}>Human Competitive</button>
            <button className={`tab ${category === 'ai_competitive' ? 'active' : ''}`} onClick={() => { setCategory('ai_competitive'); setPage(1); }}>AI Competitive</button>
            <button className={`tab ${category === 'ai' ? 'active' : ''}`} onClick={() => { setCategory('ai'); setPage(1); }}>AI Opponents</button>
          </div>
          <div className="chip-row">
            {(['bullet', 'blitz', 'rapid', 'classical'] as const).map((tc) => (
              <button key={tc} className={`chip ${timeCategory === tc ? 'active' : ''}`} onClick={() => { setTimeCategory(tc); setPage(1); }}>
                {tc[0].toUpperCase() + tc.slice(1)}
              </button>
            ))}
          </div>
        </div>

        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, alignItems: 'center' }}>
          <div style={{ position: 'relative', flex: '1 1 200px', maxWidth: 280 }}>
            <Search size={14} style={{ position: 'absolute', left: 10, top: 11, color: 'var(--muted)' }} />
            <input className="input" style={{ paddingLeft: 30 }} placeholder="Search player or handle…" value={search} onChange={(e) => { setSearch(e.target.value); setPage(1); }} />
          </div>
          <input className="input" style={{ width: 120 }} placeholder="Country (IN)" maxLength={2} value={country} onChange={(e) => { setCountry(e.target.value); setPage(1); }} />
          {category === 'ai' && (
            <button className={`chip ${scope === 'pilot' ? 'active' : ''}`} onClick={() => { setScope(scope === 'pilot' ? 'all' : 'pilot'); setPage(1); }}>
              {scope === 'pilot' ? '5-Bot Pilot: ON' : 'Filter: 5-Bot Pilot'}
            </button>
          )}
          <span className="tiny muted">{data ? `${data.total} entries` : ''}</span>
        </div>
      </div>

      {err && <div className="notice notice-error" style={{ marginBottom: 12 }}>{err}</div>}
      {data?.disclaimer && <div className="notice" style={{ marginBottom: 12 }}>{data.disclaimer}</div>}

      <div className="card table-wrap" style={{ padding: 0 }}>
        <table className="data-table">
          <thead>
            <tr>
              <th>Rank</th>
              <th>Player</th>
              <th>Rating</th>
              <th>Games</th>
              <th>W / L / D</th>
              <th>Action</th>
            </tr>
          </thead>
          <tbody>
            {loading && <tr><td colSpan={6}><div className="skeleton" style={{ width: '75%' }} /></td></tr>}
            {!loading && (!data || data.entries.length === 0) && (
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
                    {r.fixedRating && <span className="tiny muted" title="AI rating is fixed">Fixed</span>}
                    {!r.fixedRating && r.provisional && <span className="muted tiny" title="Provisional rating">?</span>}
                  </div>
                  <div className="tiny muted" style={{ paddingLeft: 27 }}>{r.handle}</div>
                </td>
                <td style={{ fontWeight: 800, fontVariantNumeric: 'tabular-nums' }}>{r.rating}</td>
                <td>{r.gamesPlayed}</td>
                <td className="secondary">{r.wins} / {r.losses} / {r.draws}</td>
                <td>
                  <Link to={r.isAi ? `/ai/${r.id}` : `/profile/${r.id}`} className="btn btn-sm">Profile</Link>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      {data && data.total > 50 && (
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 12 }}>
          <button className="btn btn-sm" disabled={page <= 1} onClick={() => setPage(page - 1)}>Previous</button>
          <span className="tiny muted">Page {page} of {Math.ceil(data.total / 50)}</span>
          <button className="btn btn-sm" disabled={page * 50 >= data.total} onClick={() => setPage(page + 1)}>Next</button>
        </div>
      )}
    </div>
  );
};
