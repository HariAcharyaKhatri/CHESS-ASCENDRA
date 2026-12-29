import React from 'react';
import { createPortal } from 'react-dom';
import { Link } from 'react-router-dom';
import { ArrowRight, Ban, Check, Copy, Download, Handshake, ShieldAlert, Share2, Crown, X } from 'lucide-react';
import { CATEGORY_LABEL, type RatedCategory } from '../chess/timeCategory';
import { CountryFlag } from './CountryFlag';
import { PlayerAvatar } from './PlayerAvatar';
import { formatGamePgn } from '../chess/gamePgn';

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

  if (r === 'ai_engine_unavailable' || r === 'ai_engine_timeout') {
    return 'Game interrupted by server engine. No rating change.';
  }
  if (r === 'disconnect_abort') return 'Game aborted due to disconnection. No rating change.';
  if (r.includes('readiness') || ['aborted_by_player', 'aborted_timeout', 'aborted_agreement'].includes(r)) {
    return 'Game aborted before play began';
  }
  if (outcome === 'aborted' || r.includes('abort')) return 'Game aborted. No rating change.';
  if (r.includes('checkmate') || r === 'mate') {
    if (won) return 'You won by checkmate';
    if (lost) return 'You lost by checkmate';
    return 'Ended by checkmate';
  }
  if (r === 'timeout_insufficient_material') return 'Draw on time — insufficient mating material';
  if (r.includes('disconnect')) {
    if (outcome === 'draw') return 'Draw by disconnection';
    if (won) return 'Opponent disconnected';
    if (lost) return 'Lost due to disconnection';
    return 'Ended by disconnection';
  }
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
  if (r.includes('stalemate')) return 'Draw by stalemate';
  if (r.includes('repetition') || r.includes('threefold') || r.includes('fivefold')) return 'Draw by repetition';
  if (r.includes('insufficient')) return 'Draw by insufficient material';
  if (r.includes('50') || r.includes('75') || r.includes('fifty') || r.includes('seventy_five')) return 'Draw by move rule';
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
  avatarSrc?: string;
  fixedRating?: boolean;
}

export interface KingdomUnlock {
  armyName: string;
  avatarSrc?: string;
  artSrc?: string;
  nextBotName?: string;
  nextBotElo?: number;
  nextBotAvatarSrc?: string;
  onNextOpponent?: () => void;
  onKingdomMap: () => void;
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
  ratingCategory?: RatedCategory;
  ratingDelta?: number | null;
  ratingBefore?: number | null;
  ratingAfter?: number | null;
  xpAwarded?: number;
  rewardNote?: string;
  apAwarded?: number;
  opening?: string | null;
  moveCount: number; // plies; formatted cleanly as full moves!
  durationLabel?: string | null;
  pgn: string;
  pgnEvent?: string;
  pgnStartedAt?: string;
  pgnTimeControl?: string;
  reviewHref?: string;
  analysisHref?: string;
  opponentProfileHref?: string;
  onRematch?: () => void;
  rematchPending?: boolean;
  rematchNotice?: string | null;
  keepOpenOnRematch?: boolean;
  onNewGame?: () => void;
  kingdomUnlock?: KingdomUnlock;
  onKingdomMap?: () => void;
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
  ratingCategory,
  ratingDelta,
  ratingBefore,
  ratingAfter,
  xpAwarded,
  rewardNote,
  apAwarded,
  opening,
  moveCount,
  durationLabel,
  pgn,
  pgnEvent,
  pgnStartedAt,
  pgnTimeControl,
  reviewHref,
  analysisHref,
  opponentProfileHref,
  onRematch,
  rematchPending,
  rematchNotice,
  keepOpenOnRematch,
  onNewGame,
  kingdomUnlock,
  onKingdomMap,
}) => {
  const [copied, setCopied] = React.useState(false);
  const [showUnlock, setShowUnlock] = React.useState(false);
  const cardRef = React.useRef<HTMLDivElement | null>(null);
  const closeRef = React.useRef(onClose);
  closeRef.current = onClose;

  React.useEffect(() => {
    if (!open) { setShowUnlock(false); setCopied(false); return; }
    const previous = document.activeElement as HTMLElement | null;
    const card = cardRef.current;
    card?.focus();
    const handleKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') { e.preventDefault(); closeRef.current(); return; }
      if (e.key !== 'Tab' || !card) return;
      const focusables = Array.from(card.querySelectorAll<HTMLElement>('button:not([disabled]), a[href], [tabindex="0"]'));
      const first = focusables[0], last = focusables[focusables.length - 1];
      if (!first || !last) { e.preventDefault(); return; }
      if (!card.contains(document.activeElement) || (e.shiftKey && (document.activeElement === first || document.activeElement === card))) {
        e.preventDefault(); last.focus();
      } else if (!e.shiftKey && (document.activeElement === last || document.activeElement === card)) {
        e.preventDefault(); first.focus();
      }
    };
    document.addEventListener('keydown', handleKey);
    return () => { document.removeEventListener('keydown', handleKey); if (previous?.isConnected) previous.focus(); };
  }, [open]);

  if (!open) return null;

  const inferredKind: 'victory' | 'defeat' | 'draw' | 'abort' =
    outcomeKind ??
    (/abort/i.test(title) ? 'abort' : /draw/i.test(title) ? 'draw' : /defeat|lost|loss/i.test(title) ? 'defeat' : 'victory');

  const Icon =
    inferredKind === 'victory' ? Crown : inferredKind === 'defeat' ? ShieldAlert : inferredKind === 'draw' ? Handshake : Ban;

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

  const exportPgn = formatGamePgn(pgn, { white: whiteName, black: blackName, outcome, scoreLabel, event: pgnEvent, startedAt: pgnStartedAt, timeControl: pgnTimeControl });
  const copyPgn = () => {
    void navigator.clipboard?.writeText(exportPgn).then(() => { setCopied(true); setTimeout(() => setCopied(false), 1800); }).catch(() => {});
  };

  const downloadPgn = () => {
    const blob = new Blob([exportPgn], { type: 'application/x-chess-pgn' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `chess-ascendra-${Date.now()}.pgn`;
    a.click();
    URL.revokeObjectURL(url);
  };

  const sharePgn = async () => {
    if (navigator.share) {
      await navigator.share({ title: `Chess Ascendra — ${title}`, text: exportPgn }).catch(() => {});
    } else {
      copyPgn();
    }
  };

  const showRating = typeof ratingDelta === 'number' && Number.isFinite(ratingDelta) && (
    ratingDelta !== 0 || (ratingBefore != null && ratingAfter != null)
  ) && !/unrated|practice|casual|pending/i.test(ratingScopeLabel ?? '');
  const rewards = [
    typeof xpAwarded === 'number' && xpAwarded > 0 ? { value: xpAwarded, label: 'XP' } : null,
    typeof apAwarded === 'number' && apAwarded > 0 ? { value: apAwarded, label: 'AP' } : null,
  ].filter((reward): reward is { value: number; label: string } => reward !== null);
  const playerCard = (p: ResultPlayerMeta, side: 'white' | 'black') => (
    <div className="result-player-identity">
      {p.avatarSrc ? <img className="result-player-art" src={p.avatarSrc} alt="" /> :
        <PlayerAvatar userId={p.id} avatarVersion={p.avatarVersion} displayName={p.displayName} isAi={p.isAi} size={48} />}
      <div className="result-player-name">
        <CountryFlag code={p.countryCode} width={15} height={11} />
        <span>{side === myColor ? 'You' : p.displayName}</span>
        {p.isAi && <span className="badge badge-ai">AI</span>}
      </div>
      {p.rating != null && Number.isFinite(p.rating) && <span className="tiny muted">{Math.round(p.rating)}</span>}
    </div>
  );

  return createPortal(
    <div className="modal-backdrop phase11-result-backdrop" onClick={onClose}>
      <div ref={cardRef} tabIndex={-1} role="dialog" aria-modal="true" aria-label={showUnlock ? 'Kingdom unlocked' : title} className={`modal-card phase11-result-card ${inferredKind}`} onClick={(e) => e.stopPropagation()}>
        <button type="button" className="btn btn-ghost btn-icon result-close" onClick={onClose} aria-label="Close result modal"><X size={18} /></button>
        {showUnlock && kingdomUnlock ? (
          <div className="kingdom-unlock-stage">
            <div className="rating-eyebrow">KINGDOM UNLOCKED</div>
            <h2>{kingdomUnlock.armyName}</h2>
            <p className="small secondary">Your army is ready.</p>
            {kingdomUnlock.artSrc ? <img className="kingdom-unlock-art" src={kingdomUnlock.artSrc} alt={`${kingdomUnlock.armyName} chess pieces`} /> : <Crown size={72} />}
            {rewards.length > 0 && <div className="result-rewards">{rewards.map(r => <div key={r.label}><strong>+{r.value}</strong><span>{r.label}</span></div>)}</div>}
            {rewardNote && <p className="small secondary" role="status">{rewardNote}</p>}
            {kingdomUnlock.nextBotName && (
              <div className="result-unlock-row">
                {kingdomUnlock.nextBotAvatarSrc ? <img src={kingdomUnlock.nextBotAvatarSrc} alt="" /> : <Crown size={32} />}
                <span><strong>Next: {kingdomUnlock.nextBotName}</strong>{kingdomUnlock.nextBotElo != null && <small>{kingdomUnlock.nextBotElo} Elo</small>}</span>
              </div>
            )}
            {kingdomUnlock.onNextOpponent && <button className="btn btn-primary btn-block" onClick={() => { onClose(); kingdomUnlock.onNextOpponent?.(); }}>Next opponent</button>}
            <button className={`btn btn-block ${!kingdomUnlock.onNextOpponent ? 'btn-primary' : ''}`} onClick={() => { onClose(); kingdomUnlock.onKingdomMap(); }}>Kingdom map</button>
          </div>
        ) : (
          <>
            <div className="result-hero">
              <div className="result-emblem" aria-hidden="true"><Icon size={37} strokeWidth={1.65} /></div>
              <h2>{title.replace(/!$/, '')}</h2>
              {reasonText && <p>{reasonText}</p>}
            </div>
            <div className="phase11-result-players">
              {playerCard(w, 'white')}
              <strong className="phase11-result-score">{scoreLabel}</strong>
              {playerCard(b, 'black')}
            </div>
            <div className="result-meta-chips">
              <span>{moveLabel}</span>
              {timeControlLabel && <span>{timeControlLabel}</span>}
              {ratingScopeLabel && <span>{ratingScopeLabel}</span>}
              {durationLabel && <span>{durationLabel}</span>}
              {opening && <span>{opening}</span>}
            </div>

            {showRating && (
              <div className="phase11-rating-change">
                <span className="rating-eyebrow">{ratingCategory ? `${CATEGORY_LABEL[ratingCategory].toUpperCase()} ELO` : 'RATING CHANGE'}</span>
                {ratingBefore != null && ratingAfter != null ? (
                  <div className="result-rating-transition"><span>{Math.round(ratingBefore).toLocaleString()}</span><ArrowRight size={19}/><strong>{Math.round(ratingAfter).toLocaleString()}</strong></div>
                ) : ratingAfter != null ? <div className="result-rating-transition"><strong>{Math.round(ratingAfter).toLocaleString()}</strong></div> : null}
                <span className={ratingDelta! > 0 ? 'gh-delta-pos' : ratingDelta! < 0 ? 'gh-delta-neg' : 'secondary'}>{fmtDelta(ratingDelta)}</span>
              </div>
            )}
            {rewards.length > 0 && <div className="result-rewards">{rewards.map(r => <div key={r.label}><strong>+{r.value}</strong><span>{r.label}</span></div>)}</div>}
            {rewardNote && <p className="small secondary" role="status">{rewardNote}</p>}
            {kingdomUnlock && (
              <div className="result-unlock-row">
                {kingdomUnlock.avatarSrc ? <img src={kingdomUnlock.avatarSrc} alt="" /> : <Crown size={32} />}
                <span><strong>{kingdomUnlock.armyName} unlocked</strong><small>Your next challenge awaits.</small></span>
                <ArrowRight size={18} />
              </div>
            )}

            <div className="phase11-result-actions">
              {kingdomUnlock && <button type="button" className="btn btn-primary btn-block" onClick={() => setShowUnlock(true)}>Continue</button>}
              {reviewHref && <Link to={reviewHref} className={`btn btn-block ${kingdomUnlock ? '' : 'btn-primary'}`} onClick={onClose}>Game Review</Link>}
              <div className="result-secondary-actions">
                {onRematch && <button type="button" className="btn" disabled={rematchPending} onClick={() => { if (!keepOpenOnRematch) onClose(); onRematch(); }}>{rematchPending ? 'Rematch pending…' : 'Rematch'}</button>}
                {onNewGame && <button type="button" className="btn" onClick={() => { onClose(); onNewGame(); }}>New Game</button>}
                {onKingdomMap && <button type="button" className="btn" onClick={() => { onClose(); onKingdomMap(); }}>Kingdom map</button>}
                <Link to="/" className="btn" onClick={onClose}>Home</Link>
              </div>
              {rematchNotice && <p className="small secondary" role="status">{rematchNotice}</p>}
              <details className="phase11-result-details">
                <summary>More options</summary>
                <div className="result-secondary-actions">
                  {analysisHref && <Link to={analysisHref} state={{pgn:exportPgn}} className="btn" onClick={onClose}>Analysis Board</Link>}
                  {opponentProfileHref && <Link to={opponentProfileHref} className="btn" onClick={onClose}>View Opponent</Link>}
                  {pgn && <>
                    <button type="button" className="btn btn-sm" onClick={copyPgn}>{copied ? <Check size={13} /> : <Copy size={13} />} {copied ? 'Copied' : 'Copy'}</button>
                    <button type="button" className="btn btn-sm" onClick={downloadPgn}><Download size={13} /> PGN</button>
                    <button type="button" className="btn btn-sm" onClick={sharePgn}><Share2 size={13} /> Share</button>
                  </>}
                </div>
              </details>
            </div>
          </>
        )}
      </div>
    </div>, document.body
  );
};
