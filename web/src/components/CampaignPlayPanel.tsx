import React, { useMemo, useState } from 'react';
import { Chess } from 'chess.js';
import { Flag, Handshake, RefreshCw, X } from 'lucide-react';
import { GameSettingsMenu } from './GameSettingsMenu';
import { ConfirmResign } from './ConfirmResign';
import { useGameControls, vibrateMove } from '../utils/useGameControls';
import { ChessBoard, computeCapturedMaterial, pieceUrl } from './ChessBoard';
import { PostGameResultModal } from './PostGameResultModal';
import { kingdomAvatar, kingdomSheet } from '../utils/kingdomArt';
import { PlayerAvatar } from './PlayerAvatar';
import { MoveList } from './MoveList';
import { CountryFlag } from './CountryFlag';
import { formatTerminationReason } from './PostGameResultModal';
import { soundService } from '../services/soundService';
import {
  buildCampaignMoveKey,
  getCampaignMatchSnapshot,
  offerCampaignDraw,
  claimCampaignDraw,
  resignCampaignMatch,
  submitCampaignMove,
  type CampaignMoveResponse,
} from '../services/campaignClient';

interface Props {
  match: CampaignMoveResponse['match'];
  botName: string;
  botElo: number;
  armyId?: string;
  armyName?: string;
  bots?: Array<{ id: string; kingName: string; targetElo: number; armyId: string }>;
  onNextOpponent?: (botId: string) => void;
  playerName: string;
  playerId?: string;
  playerAvatarVersion?: number;
  playerCountryCode?: string;
  onClose: () => void;
  onMatchUpdated: (m: CampaignMoveResponse['match']) => void;
  onFinalized: () => void;
}

export const CampaignPlayPanel: React.FC<Props> = ({
  match: initialMatch,
  botName,
  botElo,
  armyId,
  armyName,
  bots = [],
  onNextOpponent,
  playerName,
  playerId,
  playerAvatarVersion,
  playerCountryCode,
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
  const [resignPrompt,setResignPrompt]=useState(false);
  const [reviewPly, setReviewPly] = useState<number | null>(null);

  const playerColor = match.playerColor === 'black' ? 'b' : 'w';
  const flipped = playerColor === 'b';
  const game = useMemo(() => {
    try {
      return new Chess(match.currentFen);
    } catch {
      return new Chess();
    }
  }, [match.currentFen]);

  const canClaim=useMemo(()=>{
    if(match.status!=='active'||game.turn()!==playerColor)return false;
    try{const replay=new Chess(match.initialFen);for(const m of match.moves)replay.move({from:m.uci.slice(0,2),to:m.uci.slice(2,4),promotion:m.uci[4]});return replay.isThreefoldRepetition()||replay.isDrawByFiftyMoves();}catch{return false;}
  },[match,game,playerColor]);
  const finished = match.status !== 'active';
  const shownMove = finished && reviewPly !== null ? match.moves.find(m => m.ply === reviewPly) : match.moves[match.moves.length - 1];
  const shownFen = finished && reviewPly !== null ? shownMove?.fenAfter ?? match.initialFen : match.currentFen;
  const initialFields = match.initialFen.split(' ');
  const lastMove = useMemo(() => {
    const mv = shownMove;
    return mv ? { from: mv.uci.slice(0, 2), to: mv.uci.slice(2, 4) } : null;
  }, [shownMove]);

  const mat = useMemo(() => computeCapturedMaterial(shownFen), [shownFen]);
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
      if (!res.duplicate) vibrateMove(controls.prefs.vibration);
      onMatchUpdated(res.match);
      if (!res.duplicate && res.botMove?.san?.includes('+')) soundService.playCheck();
      else if (!res.duplicate && res.botMove?.san?.includes('O-O')) soundService.playCastle();
      else if (!res.duplicate && res.botMove) soundService.playMove();
      if (res.match.status !== 'active') {
        soundService.playGameEnd();
        setCompletion((res.receiptPly ?? res.ply) === res.match.moves.length ? (res.completion ?? null) : null);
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
          if (snap.match.status !== 'active') { setResultOpen(true); onFinalized(); }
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
    let mv;try{mv=probe.move({from,to,promotion})}catch{return false}
    if (!mv) return false;
    const uci = `${mv.from}${mv.to}${mv.promotion ?? ''}`;
    const expectedPly = match.moves.length;
    const key = buildCampaignMoveKey(match.id, expectedPly, uci);
    soundService.playMove();
    void sendMove(uci, expectedPly, key);
    return true;
  };

  const controls=useGameControls({sessionKey:match.id,active:match.status==='active',voiceEligible:false,
    canMove:!busy&&!pendingRetry&&match.status==='active'&&game.turn()===playerColor,fen:match.currentFen,move:handlePlayerMove});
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

  const handleClaimDraw=async()=>{
    if(busy||match.status!=='active')return;
    setBusy(true);
    try{const res=await claimCampaignDraw(match.botId,match.id);setMatch(res.match);onMatchUpdated(res.match);setCompletion(res.completion??null);setResultOpen(true);onFinalized();}
    catch(e:any){setStatusNote(e?.message||'Could not claim draw.');}
    finally{setBusy(false);}
  };
  const scoreLabel =
    match.outcome === 'white_win' ? '1 – 0' : match.outcome === 'black_win' ? '0 – 1' : '½ – ½';
  const playerWon =
    (match.outcome === 'white_win' && playerColor === 'w') ||
    (match.outcome === 'black_win' && playerColor === 'b');
  const rewardEligible = match.isRewardEligible && !completion?.isPracticeOnly && !match.isCustomPosition && completion?.verificationLevel === 'server_authoritative';
  const nextBot = completion?.nextBotUnlocked ? bots.find(bot => bot.id === completion.nextBotUnlocked) : null;
  const botAvatar = kingdomAvatar(armyId);
  const player = { id: playerId, displayName: playerName, avatarVersion: playerAvatarVersion, countryCode: playerCountryCode };
  const opponent = { displayName: botName, isAi: true, rating: botElo, avatarSrc: botAvatar };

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
        <div style={{display:'flex',gap:6}}>{match.status==='active'&&<GameSettingsMenu controls={controls} premovesSupported={false}/>}<button className="btn btn-sm btn-ghost" onClick={onClose} title="Close board"><X size={15}/></button></div>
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
              {botAvatar ? <img className="campaign-bot-avatar" src={botAvatar} alt="" /> : <PlayerAvatar displayName={botName} isAi size={42} />}
              <div>
                <div className="player-name">{botName} <span className="tiny muted">· {botElo}</span></div>
                <div className="captured-row">
                  {(topSide === 'w' ? mat.whiteCaptured : mat.blackCaptured).map((p, i) => (
                    <img key={i} src={pieceUrl(topSide === 'w' ? 'b' : 'w', p)} alt={p} />
                  ))}
                </div>
              </div>
            </div>
            <span className="tiny muted">{busy ? 'Server thinking…' : `${Math.ceil(match.moves.length / 2)} moves`}</span>
          </div>

          <ChessBoard
            fen={shownFen}
            flipped={flipped}
            interactive={!busy && !pendingRetry && match.status === 'active' && game.turn() === playerColor}
            lastMove={lastMove}
            onMove={handlePlayerMove}
            interactionMode={controls.prefs.interactionMode} autoQueen={controls.prefs.autoQueen} animateMoves={true}
          />

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar userId={playerId} avatarVersion={playerAvatarVersion} displayName={playerName} size={42} isMe />
              <div>
                <div className="player-name"><CountryFlag code={playerCountryCode} width={15} height={11} /> {playerName}</div>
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
            {match.isRewardEligible ? 'Kingdom campaign · Unrated' : 'Practice · Unrated'}
          </div>
          {finished ? (
            <div className="notice" role="status">
              <strong>{match.outcome === 'aborted' ? 'Game aborted' : scoreLabel}</strong>
              <div className="small">{formatTerminationReason(match.terminationReason, match.outcome, match.playerColor)}</div>
              <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 8 }}>
                <button className="btn btn-primary btn-sm" onClick={() => setResultOpen(true)}>View Result</button>
                <button className="btn btn-sm" onClick={onClose}>Kingdom Map</button>
              </div>
            </div>
          ) : (
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
            <button className="btn btn-sm" disabled={busy || Boolean(pendingRetry)} onClick={() => void handleOfferDraw()}>
              <Handshake size={14} /> Offer Draw
            </button>
            {canClaim&&<button className="btn btn-sm" disabled={busy||Boolean(pendingRetry)} onClick={()=>void handleClaimDraw()}>Claim Draw</button>}
            <button className="btn btn-danger btn-sm" disabled={busy || Boolean(pendingRetry)} onClick={()=>setResignPrompt(true)}>
              <Flag size={14} /> Resign
            </button>
          </div>
          )}
          {finished && match.moves.length > 0 && <div style={{ display: 'flex', gap: 8 }}>
            <button className="btn btn-sm" onClick={() => setReviewPly(0)}>Starting position</button>
            <button className="btn btn-sm" onClick={() => setReviewPly(null)}>Final position</button>
          </div>}
          <MoveList moves={match.moves} initialTurn={initialFields[1] === 'b' ? 'b' : 'w'}
            initialMoveNumber={Number(initialFields[5]) || 1}
            selectedPly={finished ? (reviewPly ?? match.moves.at(-1)?.ply) : match.moves.at(-1)?.ply}
            onSelectPly={finished ? setReviewPly : undefined} />
        </div>
      </div>

      <ConfirmResign open={resignPrompt} onCancel={()=>setResignPrompt(false)} onConfirm={()=>void handleResign()}/>
      <PostGameResultModal
        open={resultOpen && match.status !== 'active'}
        onClose={() => setResultOpen(false)}
        title={match.outcome === 'draw' ? 'Draw' : match.outcome === 'aborted' ? 'Game Aborted' : playerWon ? 'Victory!' : 'Defeat'}
        outcome={match.outcome}
        outcomeKind={match.outcome === 'draw' ? 'draw' : match.outcome === 'aborted' ? 'abort' : playerWon ? 'victory' : 'defeat'}
        myColor={match.playerColor}
        terminationReason={match.terminationReason}
        whiteMeta={match.playerColor === 'white' ? player : opponent}
        blackMeta={match.playerColor === 'black' ? player : opponent}
        xpAwarded={rewardEligible ? completion?.xp : undefined}
        apAwarded={rewardEligible ? completion?.ap : undefined}
        ratingScopeLabel={match.isRewardEligible ? 'Kingdom campaign · Unrated' : 'Practice · Unrated'}
        onKingdomMap={onClose}
        kingdomUnlock={rewardEligible && completion?.armyUnlocked ? {
          armyName: armyName ?? botName,
          avatarSrc: botAvatar,
          artSrc: kingdomSheet(armyId),
          nextBotName: nextBot?.kingName,
          nextBotElo: nextBot?.targetElo,
          nextBotAvatarSrc: kingdomAvatar(nextBot?.armyId),
          onNextOpponent: nextBot && onNextOpponent ? () => onNextOpponent(nextBot.id) : undefined,
          onKingdomMap: onClose,
        } : undefined}
        scoreLabel={scoreLabel}
        whiteName={match.playerColor === 'white' ? playerName : botName}
        blackName={match.playerColor === 'black' ? playerName : botName}
        moveCount={match.moves.length}
        pgn={match.pgn}
        pgnEvent={match.mode === 'bot_campaign' ? 'Kingdom Campaign' : 'Kingdom Practice'}
        pgnStartedAt={match.createdAt}
        pgnTimeControl="-"
        reviewHref={match.id ? `/review?matchId=${encodeURIComponent(match.id)}` : '/review'}
        analysisHref="/analysis"
      />
    </div>
  );
};
