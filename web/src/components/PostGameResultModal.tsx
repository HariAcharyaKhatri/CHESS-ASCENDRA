import React from 'react';
import { Link } from 'react-router-dom';
import { Check, Copy, Download, Share2, X } from 'lucide-react';

export interface PostGameResultProps {
  open: boolean;
  onClose: () => void;
  title: string;
  subtitle: string;
  scoreLabel: string;
  whiteName: string;
  blackName: string;
  whiteRating?: string;
  blackRating?: string;
  ratingDelta?: number | null;
  xpAwarded?: number;
  apAwarded?: number;
  opening?: string | null;
  moveCount: number;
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
  scoreLabel,
  whiteName,
  blackName,
  whiteRating,
  blackRating,
  ratingDelta,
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
      <div className="modal-card" onClick={(e) => e.stopPropagation()}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: 10 }}>
          <div>
            <div style={{ fontSize: '1.4rem', fontWeight: 900 }}>{title}</div>
            <div className="secondary small">{subtitle}</div>
          </div>
          <button className="btn btn-ghost btn-icon" onClick={onClose} aria-label="Close result modal">
            <X size={18} />
          </button>
        </div>

        <div className="card-elevated" style={{ textAlign: 'center', marginBottom: 12 }}>
          <div style={{ fontSize: '1.55rem', fontWeight: 900, letterSpacing: '0.06em', color: 'var(--accent)' }}>
            {scoreLabel}
          </div>
          <div className="small secondary" style={{ marginTop: 4 }}>
            <strong>{whiteName}</strong> {whiteRating ? `(${whiteRating})` : ''} vs <strong>{blackName}</strong> {blackRating ? `(${blackRating})` : ''}
          </div>
          <div className="tiny muted" style={{ marginTop: 6 }}>
            {moveCount} ply{opening ? ` · ${opening}` : ''}{durationLabel ? ` · ${durationLabel}` : ''}
          </div>
        </div>

        {(ratingDelta !== undefined && ratingDelta !== null) || xpAwarded || apAwarded ? (
          <div className="grid grid-3" style={{ marginBottom: 12 }}>
            {ratingDelta !== undefined && ratingDelta !== null && (
              <div className="card-elevated" style={{ textAlign: 'center', padding: 8 }}>
                <div className="tiny muted">Rating</div>
                <div style={{ fontWeight: 800, color: ratingDelta >= 0 ? 'var(--success)' : 'var(--danger)' }}>
                  {ratingDelta >= 0 ? `+${Math.round(ratingDelta)}` : Math.round(ratingDelta)}
                </div>
              </div>
            )}
            {xpAwarded ? (
              <div className="card-elevated" style={{ textAlign: 'center', padding: 8 }}>
                <div className="tiny muted">XP Earned</div>
                <div style={{ fontWeight: 800, color: 'var(--accent)' }}>+{xpAwarded}</div>
              </div>
            ) : null}
            {apAwarded ? (
              <div className="card-elevated" style={{ textAlign: 'center', padding: 8 }}>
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
            {onRematch && <button className="btn" onClick={() => { onClose(); onRematch(); }}>Rematch</button>}
            {onNewGame && <button className="btn" onClick={() => { onClose(); onNewGame(); }}>New Game</button>}
            {analysisHref && <Link to={analysisHref} className="btn" onClick={onClose}>Analysis Board</Link>}
            {opponentProfileHref && <Link to={opponentProfileHref} className="btn" onClick={onClose}>View Opponent</Link>}
          </div>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6, justifyContent: 'center', marginTop: 4 }}>
            <button className="btn btn-sm" onClick={copyPgn}>
              {copied ? <Check size={14} /> : <Copy size={14} />} {copied ? 'Copied' : 'Copy PGN'}
            </button>
            <button className="btn btn-sm" onClick={downloadPgn}><Download size={14} /> PGN</button>
            <button className="btn btn-sm" onClick={sharePgn}><Share2 size={14} /> Share</button>
            <Link to="/" className="btn btn-sm btn-ghost" onClick={onClose}>Home</Link>
          </div>
        </div>
      </div>
    </div>
  );
};
