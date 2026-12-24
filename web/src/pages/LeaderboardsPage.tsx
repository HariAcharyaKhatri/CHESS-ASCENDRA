import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';

interface LeaderboardRow {
  rank: number;
  id: string;
  handle: string;
  displayName: string;
  countryCode: string;
  countryFlag: string;
  rating: number;
  gamesPlayed: number;
  wins: number;
  losses: number;
  draws: number;
  isAi: boolean;
  provisional: boolean;
}

export const LeaderboardsPage: React.FC = () => {
  const { user } = useAuth();
  const [category, setCategory] = useState<'humans' | 'ai' | 'all'>('humans');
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

  useEffect(() => {
    setLoading(true);
    const qs = new URLSearchParams({
      category,
      scope: category === 'humans' ? 'all' : scope,
      page: String(page),
      limit: '50',
    });
    if (search.trim()) qs.set('q', search.trim());
    if (country.trim()) qs.set('country', country.trim().toUpperCase());

    apiRequest(`/api/v1/leaderboards/${timeCategory}?${qs.toString()}`)
      .then((d) => setData(d))
      .catch(() => setData(null))
      .finally(() => setLoading(false));
  }, [category, timeCategory, scope, search, country, page]);

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Leaderboards</h1>
          <div className="muted small">Official Human rankings (default), 220 Fictional AI Opponents (with 5-Bot Pilot toggle), and Combined view.</div>
        </div>
        {data?.currentUserRank && (
          <span className="badge badge-gold">Your Rank: #{data.currentUserRank.rank} ({data.currentUserRank.rating})</span>
        )}
      </div>

      <div className="card" style={{ marginBottom: 14 }}>
        <div className="chip-row" style={{ marginBottom: 10 }}>
          <button className={`chip ${category === 'humans' ? 'active' : ''}`} onClick={() => { setCategory('humans'); setPage(1); }}>Humans</button>
          <button className={`chip ${category === 'ai' ? 'active' : ''}`} onClick={() => { setCategory('ai'); setPage(1); }}>AI</button>
          <button className={`chip ${category === 'all' ? 'active' : ''}`} onClick={() => { setCategory('all'); setPage(1); }}>All Players</button>
          <span style={{ width: 12 }} />
          {(['bullet', 'blitz', 'rapid', 'classical'] as const).map((tc) => (
            <button key={tc} className={`chip ${timeCategory === tc ? 'active' : ''}`} onClick={() => { setTimeCategory(tc); setPage(1); }}>
              {tc[0].toUpperCase() + tc.slice(1)}
            </button>
          ))}
        </div>

        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, alignItems: 'center' }}>
          <input className="input" style={{ width: 220 }} placeholder="Search name or handle…" value={search} onChange={(e) => { setSearch(e.target.value); setPage(1); }} />
          <input className="input" style={{ width: 120 }} placeholder="Country (IN)" maxLength={2} value={country} onChange={(e) => { setCountry(e.target.value); setPage(1); }} />
          {category !== 'humans' && (
            <button className={`chip ${scope === 'pilot' ? 'active' : ''}`} onClick={() => { setScope(scope === 'pilot' ? 'all' : 'pilot'); setPage(1); }}>
              {scope === 'pilot' ? '5-Bot Pilot: ON' : 'Filter: 5-Bot Pilot'}
            </button>
          )}
          <span className="small muted">{data ? `${data.total} entries` : ''}</span>
        </div>
      </div>

      {data?.disclaimer && <div className="notice" style={{ marginBottom: 12 }}>{data.disclaimer}</div>}

      <div className="card table-wrap">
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
            {loading && <tr><td colSpan={6} className="muted">Loading leaderboard…</td></tr>}
            {!loading && data?.entries.length === 0 && (
              <tr><td colSpan={6} className="muted">No ranked entries yet for this filter.</td></tr>
            )}
            {!loading && data?.entries.map((r) => (
              <tr key={`${r.isAi ? 'ai' : 'u'}-${r.id}`} className={!r.isAi && user?.id === r.id ? 'me-row' : ''}>
                <td style={{ fontWeight: 800 }}>#{r.rank}</td>
                <td>
                  <Link to={r.isAi ? `/ai/${r.id}` : `/profile/${r.id}`}>
                    {r.countryFlag} <strong>{r.displayName}</strong>
                  </Link>{' '}
                  {r.isAi && <span className="badge badge-ai">AI</span>}{' '}
                  {r.provisional && <span className="muted small">?</span>}
                  <div className="small muted">{r.handle}</div>
                </td>
                <td style={{ fontWeight: 800 }}>{r.rating}</td>
                <td>{r.gamesPlayed}</td>
                <td>{r.wins} / {r.losses} / {r.draws}</td>
                <td>
                  {r.isAi ? (
                    <Link to={`/computer?aiId=${r.id}`} className="btn btn-sm">Challenge</Link>
                  ) : (
                    <Link to={`/profile/${r.id}`} className="btn btn-sm">Profile</Link>
                  )}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
        {data && data.total > 50 && (
          <div style={{ display: 'flex', justifyContent: 'space-between', marginTop: 12 }}>
            <button className="btn btn-sm" disabled={page <= 1} onClick={() => setPage(page - 1)}>Previous</button>
            <span className="small muted">Page {page} of {Math.ceil(data.total / 50)}</span>
            <button className="btn btn-sm" disabled={page * 50 >= data.total} onClick={() => setPage(page + 1)}>Next</button>
          </div>
        )}
      </div>
    </div>
  );
};
