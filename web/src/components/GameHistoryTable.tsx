import { CATEGORY_LABEL, validCategory } from '../chess/timeCategory';
import React from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { BarChart3, Clock, Flame, Hourglass, Zap } from 'lucide-react';
import { PlayerAvatar } from './PlayerAvatar';
import { CountryFlag } from './CountryFlag';

export interface HistoryMatchRow {
  id: string;
  mode?: string;
  timeCategory?: string;
  timeControlLabel?: string;
  status?: string;
  outcome?: string | null;
  ratingScope?: string;
  ratingSystem?: string;
  whiteUserId?: string | null;
  blackUserId?: string | null;
  whiteRatingBefore?: number | null;
  whiteRatingAfter?: number | null;
  blackRatingBefore?: number | null;
  blackRatingAfter?: number | null;
  ratingDeltaWhite?: number | null;
  ratingDeltaBlack?: number | null;
  moves?: unknown[];
  totalPlies?: number;
  createdAt?: string;
  completedAt?: string | null;
  pgn?: string;
  reviewStatus?: 'completed' | 'pending' | 'none';
  participants?: {
    white?: { id?: string | null; displayName?: string; username?: string; countryCode?: string; avatarVersion?: number; isAi?: boolean };
    black?: { id?: string | null; displayName?: string; username?: string; countryCode?: string; avatarVersion?: number; isAi?: boolean };
  };
}

function historyProfileHref(match: HistoryMatchRow, side: 'white' | 'black'): string | undefined {
  const player = match.participants?.[side];
  const userId = side === 'white' ? match.whiteUserId : match.blackUserId;
  const id = player?.isAi ? player.id : userId ?? player?.id;
  if (typeof id !== 'string' || !id.trim()) return undefined;
  return `/${player?.isAi ? 'ai' : 'profile'}/${encodeURIComponent(id)}`;
}

function HistoryPlayerName({ name, match, side }: { name: string; match: HistoryMatchRow; side: 'white' | 'black' }) {
  const href = historyProfileHref(match, side);
  return href
    ? <Link to={href} className="gh-name gh-profile-link" title={`Open ${name}'s profile`}>{name}</Link>
    : <span className="gh-name">{name}</span>;
}

interface GameHistoryTableProps {
  matches: HistoryMatchRow[];
  viewerUserId?: string;
  emptyText?: string;
  compact?: boolean;
}

function tcIcon(cat?: string) {
  if (cat === 'bullet') return <Zap size={14} style={{ color: '#E0B35F' }} />;
  if (cat === 'blitz') return <Flame size={14} style={{ color: '#E07A5F' }} />;
  if (cat === 'classical') return <Hourglass size={14} style={{ color: '#7AB2FF' }} />;
  return <Clock size={14} style={{ color: 'var(--accent)' }} />;
}

export const GameHistoryTable: React.FC<GameHistoryTableProps> = ({
  matches,
  viewerUserId,
  emptyText = 'No completed games yet.',
  compact = false,
}) => {
  const navigate = useNavigate();
  if (matches.length === 0) {
    return <div className="small muted" style={{ padding: 20, textAlign: 'center' }}>{emptyText}</div>;
  }

  return (
    <div className="gh-table">
      {!compact && (
        <div className="gh-head">
          <span>Players</span>
          <span style={{ textAlign: 'center' }}>Result</span>
          <span style={{ textAlign: 'center' }}>Review</span>
          <span className="gh-col-hide-sm" style={{ textAlign: 'center' }}>Moves</span>
          <span className="gh-col-hide-sm" style={{ textAlign: 'right' }}>Date</span>
        </div>
      )}
      {matches.map((m) => {
        const w = m.participants?.white;
        const b = m.participants?.black;
        const wName = w?.displayName ?? w?.username ?? 'White';
        const bName = b?.displayName ?? b?.username ?? 'Black';
        const wRating = m.whiteRatingAfter ?? m.whiteRatingBefore;
        const bRating = m.blackRatingAfter ?? m.blackRatingBefore;
        const viewerIsWhite = viewerUserId && m.whiteUserId === viewerUserId;
        const viewerIsBlack = viewerUserId && m.blackUserId === viewerUserId;
        const isDraw = m.outcome === 'draw';
        const wScore = isDraw ? '½' : m.outcome === 'white_win' ? '1' : m.outcome === 'black_win' ? '0' : '–';
        const bScore = isDraw ? '½' : m.outcome === 'black_win' ? '1' : m.outcome === 'white_win' ? '0' : '–';
        const viewerWon =
          (viewerIsWhite && m.outcome === 'white_win') || (viewerIsBlack && m.outcome === 'black_win');
        const viewerLost =
          (viewerIsWhite && m.outcome === 'black_win') || (viewerIsBlack && m.outcome === 'white_win');
        const myDelta = viewerIsWhite ? m.ratingDeltaWhite : viewerIsBlack ? m.ratingDeltaBlack : null;
        const fullMoves = Math.ceil((m.totalPlies ?? m.moves?.length ?? 0) / 2);
        const dateStr = (m.completedAt ?? m.createdAt ?? '');
        const formattedDate = dateStr && Number.isFinite(Date.parse(dateStr))
          ? new Date(dateStr).toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: compact ? undefined : 'numeric' })
          : '';
        const badgeCls = isDraw ? 'draw' : viewerWon ? 'win' : viewerLost ? 'loss' : 'neutral';
        const badgeSym = isDraw ? '=' : viewerWon ? '+' : viewerLost ? '−' : '·';

        return (
          <div key={m.id} className="gh-row" onClick={e => {
            if (m.status === 'completed' && !(e.target as HTMLElement).closest('a,button'))
              navigate(`/replay/${encodeURIComponent(m.id)}`);
          }}>
            <div className="gh-players">
              <div className="gh-tc" title={`${m.timeControlLabel??'Untimed'} · ${validCategory(m.timeCategory)?CATEGORY_LABEL[m.timeCategory]:'Match'}`}>
                {tcIcon(m.timeCategory)}
                <span>{m.timeControlLabel ?? '–'}</span>
                {validCategory(m.timeCategory)&&<span className="gh-category-label">{CATEGORY_LABEL[m.timeCategory]}</span>}
              </div>
              <div className="gh-pair">
                <div className="gh-player-line">
                  <span className="gh-color-sq white" />
                  <PlayerAvatar userId={w?.id ?? undefined} avatarVersion={w?.avatarVersion} displayName={wName} isAi={w?.isAi} size={18} />
                  <CountryFlag code={w?.countryCode ?? 'UN'} width={14} height={10} />
                  <HistoryPlayerName name={wName} match={m} side="white"/>
                  {wRating != null && <span className="tiny muted">({Math.round(wRating)})</span>}
                  {w?.isAi && <span className="gh-ai-tag">AI</span>}
                </div>
                <div className="gh-player-line">
                  <span className="gh-color-sq black" />
                  <PlayerAvatar userId={b?.id ?? undefined} avatarVersion={b?.avatarVersion} displayName={bName} isAi={b?.isAi} size={18} />
                  <CountryFlag code={b?.countryCode ?? 'UN'} width={14} height={10} />
                  <HistoryPlayerName name={bName} match={m} side="black"/>
                  {bRating != null && <span className="tiny muted">({Math.round(bRating)})</span>}
                  {b?.isAi && <span className="gh-ai-tag">AI</span>}
                </div>
              </div>
            </div>

            <div className="gh-result">
              <Link to={m.status === 'completed' ? `/replay/${encodeURIComponent(m.id)}` : '#'} aria-label="Open game" className="gh-open-game" onClick={e => { if (m.status !== 'completed') e.preventDefault(); }}>
              <div className="gh-scores">
                <span>{wScore}</span>
                <span>{bScore}</span>
              </div>
              <span className={`gh-outcome-box ${badgeCls}`} title={myDelta != null ? `${m.ratingSystem === 'category_v2' && validCategory(m.timeCategory) ? `${CATEGORY_LABEL[m.timeCategory]} Elo` : 'Historical rating'}: ${myDelta >= 0 ? '+' : ''}${Math.round(myDelta)}` : undefined}>
                {badgeSym}
              </span>
              {!compact && myDelta != null && myDelta !== 0 && (
                <span title={m.ratingSystem === 'category_v2' && validCategory(m.timeCategory) ? `${CATEGORY_LABEL[m.timeCategory]} Elo change` : 'Historical rating change'} className={`tiny ${myDelta > 0 ? 'gh-delta-pos' : 'gh-delta-neg'}`}>
                  {myDelta > 0 ? `+${Math.round(myDelta)}` : Math.round(myDelta)}
                </span>
              )}
              </Link>
            </div>

            <div className="gh-review">
              {m.status === 'completed' ? (
                <Link to={`/review?matchId=${encodeURIComponent(m.id)}`} className="btn btn-sm gh-review-btn">
                  <BarChart3 size={13} />
                  <span>{m.reviewStatus === 'completed' ? 'Reviewed' : m.reviewStatus === 'pending' ? 'Queued' : 'Review'}</span>
                </Link>
              ) : (
                <span className="tiny muted">{m.status === 'aborted' ? 'Aborted' : m.status === 'invalidated' ? 'Invalidated' : m.status === 'waiting_for_players' ? 'Waiting' : m.status === 'active' ? 'Live' : 'Unavailable'}</span>
              )}
            </div>

            <div className="gh-moves gh-col-hide-sm"><span className="gh-mobile-label">Moves: </span>{fullMoves}</div>
            <div className="gh-date gh-col-hide-sm tiny muted"><span className="gh-mobile-label">Date: </span>{formattedDate}</div>
          </div>
        );
      })}
    </div>
  );
};
