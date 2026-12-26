import React from 'react';
import { Link } from 'react-router-dom';
import { Ban, Check, Copy, Download, Handshake, ShieldAlert, Share2, Trophy, X } from 'lucide-react';
import { CountryFlag } from './CountryFlag';
import { PlayerAvatar } from './PlayerAvatar';

export function formatTerminationReason(
  rawReason?: string | null,
  outcome?: 'white_win' | 'black_win' | 'draw' | 'aborted' | string | null,
  myColor?: 'white' | 'black' | null,
): string {
  const r = String(rawReason ?? '').toLowerCase();
  const won =
    outcome === 'white_win' ? myColor === 'white' : outcome === 'black_win' ? myColor === 'black' : false;
  const lost =
    outcome === 'white_win' ? myColor === 'black' : outcome === 'black_win' ? myColor === 'white' : false;

  if (outcome === 'aborted' || r.includes('abort') || r.includes('readiness')) {
    return 'Game aborted before play began';
  }
  if (r.includes('checkmate') || r === 'mate') {
    if (won) return 'You won by checkmate';
    if (lost) return 'You lost by checkmate';
    return 'Ended by checkmate';
  }
  if (r === 'timeout_insufficient_material') return 'Draw on time — insufficient mating material';
  if (r.includes('timeout') || r.includes('time')) {
    if (won) return 'You won on time';
    if (lost) return 'You lost on time';
    return 'Ended on time';
  }
  if (r.includes('resign')) {
    if (won) return 'Your opponent resigned';
    if (lost) return 'You resigned';
    return 'Ended by resignation';
  }
  if (r.includes('disconnect')) {
    if (won) return 'Opponent disconnected';
    if (lost) return 'Lost due to disconnection';
    return 'Ended by disconnection';
  }
  if (r.includes('stalemate')) return 'Draw by stalemate';
  if (r.includes('repetition') || r.includes('threefold') || r.includes('fivefold')) return 'Draw by repetition';
  if (r.includes('insufficient')) return 'Draw by insufficient material';
  if (r.includes('50') || r.includes('75') || r.includes('fifty')) return 'Draw by move rule';
  if (r.includes('agreement') || outcome === 'draw') return 'Draw by agreement';
  return 'Game completed';
}

export interface ResultPlayerMeta {
  id?: string;
  displayName: string;
  countryCode?: string;
  avatarVersion?: number;
  rating?: number | null;
  ratingBefore?: number | null;
  ratingAfter?: number | null;
  ratingDelta?: number | null;
  isAi?: boolean;
  fixedRating?: boolean;
}

export interface PostGameResultProps {
  open: boolean;
  onClose: () => void;
  title: string;
  subtitle?: string;
  outcomeKind?: 'victory' | 'defeat' | 'draw' | 'abort';
  terminationReason?: string | null;
  outcome?: string | null;
  myColor?: 'white' | 'black' | null;
  scoreLabel: string;
  whiteName: string;
  blackName: string;
  whiteRating?: string;
  blackRating?: string;
  whiteMeta?: ResultPlayerMeta;
  blackMeta?: ResultPlayerMeta;
  timeControlLabel?: string;
  ratingScopeLabel?: string;
  ratingDelta?: number | null;
  ratingBefore?: number | null;
  ratingAfter?: number | null;
  xpAwarded?: number;
  apAwarded?: number;
  opening?: string | null;
  moveCount: number; // plies; formatted cleanly as full moves!
  durationLabel?: string | null;
  pgn: string;
  reviewHref?: string;
  analysisHref?: string;
  opponentProfileHref?: string;
  onRematch?: () => void;
  onNewGame?: () => void;
}

export const PostGameResultModal: React.FC<PostGameResultProps> = ({
  open,
  onClose,
  title,
  subtitle,
  outcomeKind,
  terminationReason,
  outcome,
  myColor,
  scoreLabel,
  whiteName,
  blackName,
  whiteRating,
  blackRating,
  whiteMeta,
  blackMeta,
  timeControlLabel,
  ratingScopeLabel,
  ratingDelta,
  ratingBefore,
  ratingAfter,
  xpAwarded,
  apAwarded,
  opening,
  moveCount,
  durationLabel,
  pgn,
  reviewHref,
  analysisHref,
  opponentProfileHref,
  onRematch,
  onNewGame,
}) => {
  const [copied, setCopied] = React.useState(false);

  if (!open) return null;

  const inferredKind: 'victory' | 'defeat' | 'draw' | 'abort' =
    outcomeKind ??
    (/abort/i.test(title) ? 'abort' : /draw/i.test(title) ? 'draw' : /defeat|lost|loss/i.test(title) ? 'defeat' : 'victory');

  const Icon =
    inferredKind === 'victory' ? Trophy : inferredKind === 'defeat' ? ShieldAlert : inferredKind === 'draw' ? Handshake : Ban;

  const fullMoves = Math.max(0, Math.ceil(moveCount / 2));
  const moveLabel = fullMoves === 1 ? '1 move' : `${fullMoves} moves`;
  const reasonText = terminationReason
    ? formatTerminationReason(terminationReason, outcome, myColor)
    : (subtitle ?? '');

  const w: ResultPlayerMeta = whiteMeta ?? {
    displayName: whiteName,
    rating: whiteRating ? Number(whiteRating) : null,
  };
  const b: ResultPlayerMeta = blackMeta ?? {
    displayName: blackName,
    rating: blackRating ? Number(blackRating) : null,
  };

  const fmtDelta = (d?: number | null) => {
    if (d === undefined || d === null) return null;
    const r = Math.round(d);
    if (r === 0) return 'Unchanged';
    return r > 0 ? `+${r}` : `−${Math.abs(r)}`;
  };

  const copyPgn = () => {
    void navigator.clipboard?.writeText(pgn || '');
    setCopied(true);
    setTimeout(() => setCopied(false), 1800);
  };

  const downloadPgn = () => {
    const blob = new Blob([pgn || ''], { type: 'application/x-chess-pgn' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `chess-ascendra-${Date.now()}.pgn`;
    a.click();
    URL.revokeObjectURL(url);
  };

  const sharePgn = async () => {
    if (navigator.share) {
      await navigator.share({ title: `Chess Ascendra — ${title}`, text: pgn }).catch(() => {});
    } else {
      copyPgn();
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose} role="dialog" aria-modal="true" aria-label={title}>
      <div className="modal-card" style={{ maxWidth: 460 }} onClick={(e) => e.stopPropagation()}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 12 }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
            <div
              style={{
                width: 38,
                height: 38,
                borderRadius: 10,
                display: 'grid',
                placeItems: 'center',
                background:
                  inferredKind === 'victory'
                    ? 'rgba(111, 173, 131, 0.18)'
                    : inferredKind === 'defeat'
                      ? 'rgba(215, 107, 112, 0.18)'
                      : 'rgba(165, 177, 192, 0.14)',
                color:
                  inferredKind === 'victory'
                    ? 'var(--success)'
                    : inferredKind === 'defeat'
                      ? 'var(--danger)'
                      : 'var(--text-secondary)',
              }}
            >
              <Icon size={20} />
            </div>
            <div>
              <div style={{ fontSize: '1.35rem', fontWeight: 900, lineHeight: 1.15 }}>{title}</div>
              <div className="secondary small">{reasonText}</div>
            </div>
          </div>
          <button type="button" className="btn btn-ghost btn-icon" onClick={onClose} aria-label="Close result modal">
            <X size={18} />
          </button>
        </div>

        <div className={`result-banner ${inferredKind}`}>
          <div className="result-players-grid">
            <div style={{ display: 'flex', alignItems: 'center', gap: 8, minWidth: 0 }}>
              <PlayerAvatar userId={w.id} avatarVersion={w.avatarVersion} displayName={w.displayName} isAi={w.isAi} size={36} />
              <div style={{ minWidth: 0 }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: 4, fontWeight: 800, fontSize: '0.86rem' }}>
                  <CountryFlag code={w.countryCode} width={15} height={11} />
                  <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{w.displayName}</span>
                </div>
                <div className="tiny muted" style={{ fontVariantNumeric: 'tabular-nums' }}>
                  {w.rating != null ? Math.round(w.rating) : '—'}
                  {w.isAi ? ' · AI' : ''}
                  {w.fixedRating ? ' (Fixed)' : ''}
                </div>
              </div>
            </div>

            <div style={{ textAlign: 'center', padding: '0 4px' }}>
              <div
                className={`result-score-${inferredKind}`}
                style={{ fontSize: '1.5rem', fontWeight: 900, letterSpacing: '0.05em', fontVariantNumeric: 'tabular-nums' }}
              >
                {scoreLabel}
              </div>
            </div>

            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'flex-end', gap: 8, minWidth: 0, textAlign: 'right' }}>
              <div style={{ minWidth: 0 }}>
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'flex-end', gap: 4, fontWeight: 800, fontSize: '0.86rem' }}>
                  <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{b.displayName}</span>
                  <CountryFlag code={b.countryCode} width={15} height={11} />
                </div>
                <div className="tiny muted" style={{ fontVariantNumeric: 'tabular-nums' }}>
                  {b.rating != null ? Math.round(b.rating) : '—'}
                  {b.isAi ? ' · AI' : ''}
                  {b.fixedRating ? ' (Fixed)' : ''}
                </div>
              </div>
              <PlayerAvatar userId={b.id} avatarVersion={b.avatarVersion} displayName={b.displayName} isAi={b.isAi} size={36} />
            </div>
          </div>

          <div className="result-meta-chips">
            <span className="result-chip">{moveLabel}</span>
            {timeControlLabel && <span className="result-chip">{timeControlLabel}</span>}
            {ratingScopeLabel && <span className="result-chip">{ratingScopeLabel}</span>}
            {durationLabel && <span className="result-chip">{durationLabel}</span>}
            {opening && <span className="result-chip">{opening}</span>}
          </div>
        </div>

        {(ratingDelta !== undefined && ratingDelta !== null) || xpAwarded || apAwarded ? (
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(110px, 1fr))', gap: 8, marginBottom: 12 }}>
            {ratingDelta !== undefined && ratingDelta !== null && (
              <div className="card-elevated" style={{ textAlign: 'center', padding: '9px 10px' }}>
                <div className="tiny muted">Rating</div>
                <div
                  style={{
                    fontWeight: 800,
                    fontVariantNumeric: 'tabular-nums',
                    color: ratingDelta > 0 ? 'var(--success)' : ratingDelta < 0 ? 'var(--danger)' : 'var(--text)',
                  }}
                >
                  {ratingBefore != null && ratingAfter != null
                    ? `${Math.round(ratingBefore)} → ${Math.round(ratingAfter)} (${fmtDelta(ratingDelta)})`
                    : fmtDelta(ratingDelta)}
                </div>
              </div>
            )}
            {xpAwarded ? (
              <div className="card-elevated" style={{ textAlign: 'center', padding: '9px 10px' }}>
                <div className="tiny muted">XP Earned</div>
                <div style={{ fontWeight: 800, color: 'var(--accent)' }}>+{xpAwarded}</div>
              </div>
            ) : null}
            {apAwarded ? (
              <div className="card-elevated" style={{ textAlign: 'center', padding: '9px 10px' }}>
                <div className="tiny muted">AP Earned</div>
                <div style={{ fontWeight: 800, color: 'var(--gold)' }}>+{apAwarded}</div>
              </div>
            ) : null}
          </div>
        ) : null}

        <div className="grid" style={{ gap: 8 }}>
          {reviewHref && (
            <Link to={reviewHref} className="btn btn-primary btn-block" onClick={onClose}>
              Game Review
            </Link>
          )}
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
            {onRematch && <button type="button" className="btn" onClick={() => { onClose(); onRematch(); }}>Rematch</button>}
            {onNewGame && <button type="button" className="btn" onClick={() => { onClose(); onNewGame(); }}>New Game</button>}
            {analysisHref && <Link to={analysisHref} className="btn" onClick={onClose}>Analysis Board</Link>}
            {opponentProfileHref && (
              <Link
                to={opponentProfileHref}
                className="btn"
                style={{ gridColumn: !onRematch && onNewGame && analysisHref ? '1 / -1' : undefined }}
                onClick={onClose}
              >
                View Opponent
              </Link>
            )}
          </div>
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(4, minmax(0,1fr))', gap: 6, marginTop: 2 }}>
            <button type="button" className="btn btn-sm" onClick={copyPgn}>
              {copied ? <Check size={13} /> : <Copy size={13} />} {copied ? 'Copied' : 'Copy'}
            </button>
            <button type="button" className="btn btn-sm" onClick={downloadPgn}><Download size={13} /> PGN</button>
            <button type="button" className="btn btn-sm" onClick={sharePgn}><Share2 size={13} /> Share</button>
            <Link to="/" className="btn btn-sm" onClick={onClose}>Home</Link>
          </div>
        </div>
      </div>
    </div>
  );
};
