import React, { useMemo, useState } from 'react';
import { Chess } from 'chess.js';
import { Flag, Handshake, RefreshCw, X } from 'lucide-react';
import { ChessBoard, computeCapturedMaterial, pieceUrl } from './ChessBoard';
import { PostGameResultModal } from './PostGameResultModal';
import { soundService } from '../services/soundService';
import {
  buildCampaignMoveKey,
  formatCampaignRewardLabel,
  getCampaignMatchSnapshot,
  offerCampaignDraw,
  resignCampaignMatch,
  submitCampaignMove,
  type CampaignMoveResponse,
} from '../services/campaignClient';

interface Props {
  match: CampaignMoveResponse['match'];
  botName: string;
  botElo: number;
  playerName: string;
  onClose: () => void;
  onMatchUpdated: (m: CampaignMoveResponse['match']) => void;
  onFinalized: () => void;
}

export const CampaignPlayPanel: React.FC<Props> = ({
  match: initialMatch,
  botName,
  botElo,
  playerName,
  onClose,
  onMatchUpdated,
  onFinalized,
}) => {
  const [match, setMatch] = useState(initialMatch);
  const [busy, setBusy] = useState(false);
  const [statusNote, setStatusNote] = useState<string | null>(null);
  const [pendingRetry, setPendingRetry] = useState<{
    uci: string;
    expectedPly: number;
    idempotencyKey: string;
  } | null>(null);
  const [completion, setCompletion] = useState<CampaignMoveResponse['completion']>(null);
  const [resultOpen, setResultOpen] = useState(false);

  const playerColor = match.playerColor === 'black' ? 'b' : 'w';
  const flipped = playerColor === 'b';
  const game = useMemo(() => {
    try {
      return new Chess(match.currentFen);
    } catch {
      return new Chess();
    }
  }, [match.currentFen]);

  const lastMove = useMemo(() => {
    const mv = match.moves[match.moves.length - 1];
    return mv ? { from: mv.uci.slice(0, 2), to: mv.uci.slice(2, 4) } : null;
  }, [match.moves]);

  const mat = useMemo(() => computeCapturedMaterial(match.currentFen), [match.currentFen]);
  const topSide = flipped ? 'w' : 'b';
  const bottomSide = flipped ? 'b' : 'w';

  const sendMove = async (uci: string, expectedPly: number, idempotencyKey: string) => {
    setBusy(true);
    setPendingRetry({ uci, expectedPly, idempotencyKey });
    setStatusNote(null);
    try {
      const res = await submitCampaignMove({
        botId: match.botId,
        matchId: match.id,
        uci,
        expectedPly,
        idempotencyKey,
      });
      setPendingRetry(null);
      setMatch(res.match);
      onMatchUpdated(res.match);
      if (res.botMove?.san?.includes('+')) soundService.playCheck();
      else if (res.botMove?.san?.includes('O-O')) soundService.playCastle();
      else if (res.botMove) soundService.playMove();
      if (res.completion) {
        soundService.playGameEnd();
        setCompletion(res.completion);
        setResultOpen(true);
        onFinalized();
      }
    } catch (e: any) {
      if (e?.status === 409 && String(e?.code) === 'STALE_PLY') {
        try {
          const snap = await getCampaignMatchSnapshot(match.botId, match.id);
          setMatch(snap.match);
          onMatchUpdated(snap.match);
          setPendingRetry(null);
          setStatusNote('Synced to latest server move.');
        } catch {
          setStatusNote('Could not sync — please retry.');
        }
      } else if (e?.status === 503 || e?.status >= 500 || !e?.status) {
        setStatusNote('Connection interrupted or engine busy — retry safely (no victory awarded offline).');
      } else {
        setPendingRetry(null);
        setStatusNote(e?.message || 'Move rejected by server.');
      }
    } finally {
      setBusy(false);
    }
  };

  const handlePlayerMove = (from: string, to: string, promotion?: string) => {
    if (busy || pendingRetry || match.status !== 'active' || game.turn() !== playerColor) return false;
    const probe = new Chess(match.currentFen);
    const mv = probe.move({ from, to, promotion: promotion ?? undefined });
    if (!mv) return false;
    const uci = `${mv.from}${mv.to}${mv.promotion ?? ''}`;
    const expectedPly = match.moves.length;
    const key = buildCampaignMoveKey(match.id, expectedPly, uci);
    soundService.playMove();
    void sendMove(uci, expectedPly, key);
    return true;
  };

  const handleResign = async () => {
    if (busy || match.status !== 'active') return;
    setBusy(true);
    try {
      const res = await resignCampaignMatch(match.botId, match.id);
      setMatch(res.match);
      onMatchUpdated(res.match);
      setCompletion(res.completion ?? null);
      setResultOpen(true);
      onFinalized();
    } catch (e: any) {
      setStatusNote(e?.message || 'Could not resign right now.');
    } finally {
      setBusy(false);
    }
  };

  const handleOfferDraw = async () => {
    if (busy || match.status !== 'active') return;
    setBusy(true);
    try {
      const res = await offerCampaignDraw(match.botId, match.id);
      if (res.accepted) {
        setMatch(res.match);
        onMatchUpdated(res.match);
        setCompletion(res.completion ?? null);
        setResultOpen(true);
        onFinalized();
      } else {
        setStatusNote(res.reason);
      }
    } catch (e: any) {
      setStatusNote(e?.message || 'Could not evaluate draw offer.');
    } finally {
      setBusy(false);
    }
  };

  const scoreLabel =
    match.outcome === 'white_win' ? '1 – 0' : match.outcome === 'black_win' ? '0 – 1' : '½ – ½';
  const playerWon =
    (match.outcome === 'white_win' && playerColor === 'w') ||
    (match.outcome === 'black_win' && playerColor === 'b');
  const rewardLine = formatCampaignRewardLabel({
    isCustomPosition: match.isCustomPosition,
    isPracticeOnly: completion?.isPracticeOnly ?? !match.isRewardEligible,
    verificationLevel: completion?.verificationLevel ?? match.verificationLevel,
    xp: completion?.xp,
    ap: completion?.ap,
  });

  return (
    <div className="card" style={{ marginBottom: 18 }}>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 10, gap: 8, flexWrap: 'wrap' }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
          <strong>{botName} ({botElo})</strong>
          <span className={`badge ${match.isRewardEligible ? 'badge-gold' : ''}`}>
            {match.isCustomPosition
              ? 'Custom FEN · Practice'
              : match.isRewardEligible
                ? 'Verified Conquest'
                : 'Practice Only'}
          </span>
        </div>
        <button className="btn btn-sm btn-ghost" onClick={onClose} title="Close board"><X size={15} /></button>
      </div>

      {statusNote && (
        <div className="notice" style={{ marginBottom: 10, display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8 }}>
          <span className="small">{statusNote}</span>
          {pendingRetry && (
            <button
              className="btn btn-sm btn-primary"
              disabled={busy}
              onClick={() => void sendMove(pendingRetry.uci, pendingRetry.expectedPly, pendingRetry.idempotencyKey)}
            >
              <RefreshCw size={13} /> Retry Move
            </button>
          )}
        </div>
      )}

      <div className="play-layout" style={{ gap: 14 }}>
        <div className="board-col">
          <div className="player-bar">
            <div className="player-meta">
              <div className="player-avatar">👑</div>
              <div>
                <div className="player-name">{botName} <span className="tiny muted">· {botElo}</span></div>
                <div className="captured-row">
                  {(topSide === 'w' ? mat.whiteCaptured : mat.blackCaptured).map((p, i) => (
                    <img key={i} src={pieceUrl(topSide === 'w' ? 'b' : 'w', p)} alt={p} />
                  ))}
                </div>
              </div>
            </div>
            <span className="tiny muted">{busy ? 'Server thinking…' : `Ply ${match.moves.length}`}</span>
          </div>

          <ChessBoard
            fen={match.currentFen}
            flipped={flipped}
            interactive={!busy && !pendingRetry && match.status === 'active' && game.turn() === playerColor}
            lastMove={lastMove}
            onMove={handlePlayerMove}
          />

          <div className="player-bar">
            <div className="player-meta">
              <div className="player-avatar me">♟</div>
              <div>
                <div className="player-name">{playerName}</div>
                <div className="captured-row">
                  {(bottomSide === 'w' ? mat.whiteCaptured : mat.blackCaptured).map((p, i) => (
                    <img key={i} src={pieceUrl(bottomSide === 'w' ? 'b' : 'w', p)} alt={p} />
                  ))}
                </div>
              </div>
            </div>
            <span className="tiny muted">{match.status !== 'active' ? 'Finished' : game.turn() === playerColor ? 'Your turn' : 'Bot turn'}</span>
          </div>
        </div>

        <div className="side-panel">
          <div className="tiny muted">
            {match.isRewardEligible
              ? 'Server-authoritative campaign match: every bot reply, result, XP, AP, and unlock is decided strictly by the backend.'
              : 'Practice-only match: zero server XP, AP, or Kingdom unlocks.'}
          </div>
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
            <button className="btn btn-sm" disabled={busy || match.status !== 'active'} onClick={() => void handleOfferDraw()}>
              <Handshake size={14} /> Offer Draw
            </button>
            <button className="btn btn-danger btn-sm" disabled={busy || match.status !== 'active'} onClick={() => void handleResign()}>
              <Flag size={14} /> Resign
            </button>
            {match.status !== 'active' && (
              <button className="btn btn-primary btn-sm" onClick={() => setResultOpen(true)}>View Result</button>
            )}
          </div>
          <div className="small" style={{ maxHeight: 200, overflowY: 'auto', fontFamily: 'monospace', opacity: 0.85 }}>
            {match.pgn || 'No moves yet.'}
          </div>
        </div>
      </div>

      <PostGameResultModal
        open={resultOpen && match.status !== 'active'}
        onClose={() => setResultOpen(false)}
        title={match.outcome === 'draw' ? 'Draw' : playerWon ? 'Victory!' : 'Defeat'}
        subtitle={`${match.terminationReason ?? 'Completed'} · ${rewardLine}`}
        scoreLabel={scoreLabel}
        whiteName={match.playerColor === 'white' ? playerName : botName}
        blackName={match.playerColor === 'black' ? playerName : botName}
        moveCount={match.moves.length}
        pgn={match.pgn}
        reviewHref={match.id ? `/review?matchId=${encodeURIComponent(match.id)}` : '/review'}
        analysisHref="/analysis"
      />
    </div>
  );
};
