import React, { useEffect, useRef, useState } from 'react';
import { Link } from 'react-router-dom';
import { Swords, X } from 'lucide-react';
import { useRealtime } from '../services/realtimeContext';
import { matchModeIsRanked, matchModeLabel } from '../chess/timeCategory';
import { CountryFlag } from './CountryFlag';
import { PlayerAvatar } from './PlayerAvatar';

/**
 * Single non-stacking Challenge Popup with 8-second auto-dismiss.
 * During an active game, collapses silently into a tiny non-obstructive pill badge!
 */
export const ChallengePopup: React.FC = () => {
  const {
    activePopup,
    challengeBadgeCount,
    isInActiveGame,
    dismissPopup,
    respondChallenge,
    lastNotice,
    clearLastNotice,
  } = useRealtime();
  const [remainingMs, setRemainingMs] = useState(8000);
  const pendingRef = useRef(new Set<string>());
  const [pendingIds, setPendingIds] = useState<string[]>([]);
  const busy = !!activePopup && pendingIds.includes(activePopup.id);

  const respond = async (challengeId: string, accept: boolean, mode?: 'ranked' | 'casual') => {
    if (pendingRef.current.has(challengeId)) return;
    pendingRef.current.add(challengeId);
    setPendingIds([...pendingRef.current]);
    try {
      await respondChallenge(challengeId, accept, mode);
    } finally {
      pendingRef.current.delete(challengeId);
      setPendingIds([...pendingRef.current]);
    }
  };

  useEffect(() => {
    if (!activePopup) return;
    const start = Date.now();
    const duration = Math.max(0, Math.min(8000, Date.parse(activePopup.expiresAt) - start));
    setRemainingMs(duration);
    const tick = setInterval(() => {
      const left = duration - (Date.now() - start);
      if (left <= 0) {
        clearInterval(tick);
        dismissPopup(activePopup.id);
      } else {
        setRemainingMs(left);
      }
    }, 100);
    return () => clearInterval(tick);
  }, [activePopup?.id, activePopup?.expiresAt, dismissPopup]);

  useEffect(() => {
    if (!lastNotice) return;
    const t = setTimeout(() => clearLastNotice(), 4500);
    return () => clearTimeout(t);
  }, [lastNotice, clearLastNotice]);

  if (isInActiveGame && challengeBadgeCount > 0) {
    return (
      <Link
        to="/friends"
        className="challenge-mini-pill"
        title="Pending friend challenge"
        aria-label={`${challengeBadgeCount} pending challenge`}
      >
        <Swords size={14} />
        <span>{challengeBadgeCount}</span>
      </Link>
    );
  }

  return (
    <>
      {activePopup && (
        <div className="challenge-popup" role="dialog" aria-live="assertive" aria-label="Incoming friend challenge">
          <div className="challenge-popup-head">
            <span className="badge badge-gold">
              <Swords size={12} /> Friend Challenge
            </span>
            <button
              className="btn btn-ghost btn-icon"
              style={{ width: 28, height: 28 }}
              onClick={() => dismissPopup(activePopup.id)}
              aria-label="Dismiss challenge popup"
            >
              <X size={15} />
            </button>
          </div>

          <div style={{ display: 'flex', alignItems: 'center', gap: 10, marginTop: 8 }}>
            <PlayerAvatar
              userId={activePopup.challengerId}
              avatarVersion={activePopup.challengerAvatarVersion}
              displayName={activePopup.challengerDisplayName}
              size={42}
            />
            <div style={{ minWidth: 0, flex: 1 }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: 6, fontWeight: 800 }}>
                <CountryFlag code={activePopup.challengerCountryCode} width={18} height={13} />
                <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                  {activePopup.challengerDisplayName}
                </span>
              </div>
              <div className="tiny secondary">
                Rating {activePopup.challengerRating} · <strong>{activePopup.timeControlLabel}</strong> · {matchModeLabel(activePopup.mode)} 1v1
              </div>
            </div>
          </div>

          <div className="tiny muted" style={{ marginTop: 8 }}>Popup closes in {Math.ceil(remainingMs / 1000)}s. Request remains in Social → Challenges until expiry.</div>
          <div className="challenge-popup-progress">
            <div style={{ width: `${Math.max(0, Math.min(100, (remainingMs / 8000) * 100))}%` }} />
          </div>

          {lastNotice && (
            <div className="notice-warn tiny" role="status" style={{ marginTop: 8, padding: 8, overflowWrap: 'anywhere' }}>
              {lastNotice}
            </div>
          )}
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr auto', gap: 6, marginTop: 10 }}>
            <button
              className="btn btn-primary btn-sm"
              disabled={busy}
              onClick={() => void respond(activePopup.id, true, matchModeIsRanked(activePopup.mode) ? 'ranked' : 'casual')}
            >
              {matchModeIsRanked(activePopup.mode) ? 'Accept Ranked' : 'Accept'}
            </button>
            <button
              className="btn btn-sm"
              disabled={busy}
              onClick={() => void respond(activePopup.id, false)}
            >
              Decline
            </button>
            <button
              className="btn btn-ghost btn-sm"
              disabled={busy}
              onClick={() => dismissPopup(activePopup.id)}
            >
              Later
            </button>
          </div>
        </div>
      )}

      {!activePopup && lastNotice && (
        <div className="toast-pill" role="status">
          <span>{lastNotice}</span>
          <button className="btn btn-ghost btn-icon" style={{ width: 22, height: 22 }} onClick={clearLastNotice} aria-label="Close notice">
            <X size={13} />
          </button>
        </div>
      )}
    </>
  );
};
