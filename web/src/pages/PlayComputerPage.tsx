import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import { Flag, RotateCw, Search } from 'lucide-react';
import { apiRequest, getStoredToken } from '../services/api';
import { useAuth } from '../services/authContext';
import { soundService } from '../services/soundService';
import { GameSettingsMenu, VoiceChessStatus } from '../components/GameSettingsMenu';
import { ConfirmResign } from '../components/ConfirmResign';
import { useGameControls, vibrateMove } from '../utils/useGameControls';
import { usePremoveQueue } from '../utils/usePremoveQueue';
import { resolvePremove } from '../chess/premove';
import { ChessBoard, computeCapturedMaterial, pieceUrl } from '../components/ChessBoard';
import { PostGameResultModal } from '../components/PostGameResultModal';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { CountryFlag } from '../components/CountryFlag';
import { StockfishWorkerClient } from '../engine/stockfishWorker';
import { replayOnlineAiMoves, boardTermination } from '../chess/onlineAiGame';
import { scoreToCentipawns } from '../chess/accuracyCore.mjs';

interface AiOpp {
  id: string;
  handle: string;
  displayName: string;
  countryCode: string;
  countryFlag: string;
  bio?: string;
  personality: string;
  openingPreferences?: string[];
  calibratedStrengthElo: number;
  totalGames?: number;
  wins?: number;
  losses?: number;
  draws?: number;
  ratings: Record<string, { rating: number }>;
  engineConfig?: { searchDepth?: number; movetimeMs?: number; blunderRate?: number; inaccuracyRate?: number; topMoveTemperature?: number };
}

const BANDS = [
  { id: 'all', label: 'All Ratings', min: 0, max: 4000 },
  { id: 'b1', label: '400–999', min: 0, max: 999 },
  { id: 'b2', label: '1000–1499', min: 1000, max: 1499 },
  { id: 'b3', label: '1500–1999', min: 1500, max: 1999 },
  { id: 'b4', label: '2000+', min: 2000, max: 4000 },
];

export const PlayComputerPage: React.FC = () => {
  const { user, token } = useAuth();
  // A local practice game belongs to the account/session that started it.
  // Account switches must discard its pending moves, history and result modal.
  return <PlayComputerSession key={JSON.stringify([user?.id ?? null, token ?? null])} />;
};

const PlayComputerSession: React.FC = () => {
  const { user, token } = useAuth();
  const [params] = useSearchParams();
  const [scope, setScope] = useState<'pilot' | 'all'>('all');
  const wantedId = params.get('aiId');
  const directoryKey = JSON.stringify([scope, wantedId]);
  const directoryRequest = useRef(0);
  const [loadedDirectoryKey, setLoadedDirectoryKey] = useState<string | null>(null);
  const [band, setBand] = useState('all');
  const [query, setQuery] = useState('');
  const [page, setPage] = useState(1);
  const [opponents, setOpponents] = useState<AiOpp[]>([]);
  const [loadingOpps, setLoadingOpps] = useState(true);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [selected, setSelected] = useState<AiOpp | null>(null);
  const directoryLoading = loadingOpps || loadedDirectoryKey !== directoryKey;
  const canStartSelected = !directoryLoading && !loadError && !!selected;
  const [game, setGame] = useState(() => new Chess());
  const [playing, setPlaying] = useState(false);
  const [playerColor, setPlayerColor] = useState<'w' | 'b'>('w');
  const [flipped, setFlipped] = useState(false);
  const [thinking, setThinking] = useState(false);
  const [engineNote, setEngineNote] = useState<string>('Stockfish 18 Lite WASM (human-like MultiPV sampling)');
  const [uciHistory, setUciHistory] = useState<string[]>([]);
  const [sanHistory, setSanHistory] = useState<string[]>([]);
  const [resultMeta, setResultMeta] = useState<{ title: string; subtitle: string; score: string } | null>(null);
  const [resultOpen, setResultOpen] = useState(false);
  const [savedNotice, setSavedNotice] = useState<string | null>(null);
  const [savedMatchId, setSavedMatchId] = useState<string | null>(null);
  const [resignPrompt,setResignPrompt]=useState(false);
  const premoves=usePremoveQueue();
  const botReplyRef=useRef<string|null>(null);
  const moveHandlerRef=useRef<(f:string,t:string,p?:string,queued?:boolean)=>boolean>(()=>false);
  const sfRef = useRef<StockfishWorkerClient | null>(null);
  type Session = { startedAt: string; key: string; color: 'w' | 'b'; opponent: AiOpp; ply: number; finished: boolean; ownerId: string | null; authToken: string | null };
  const sessionRef = useRef<Session | null>(null);
  const invalidateSession = () => {
    sessionRef.current = null;
    botReplyRef.current=null; premoves.clear();
    sfRef.current?.dispose();
    sfRef.current = null;
  };
  const isCurrent = (session: Session, ply: number) =>
    sessionRef.current === session && !session.finished && session.ply === ply &&
    session.ownerId === (user?.id ?? null) && getStoredToken() === session.authToken;
  const controls=useGameControls({
    sessionKey:sessionRef.current?.key??null,active:playing,voiceEligible:false,
    canMove:playing&&!thinking&&game.turn()===playerColor,fen:game.fen(),
    move:(f,t,p)=>moveHandlerRef.current(f,t,p),
  });
  const gPrefs=controls.prefs;
  useEffect(()=>{premoves.clear();},[gPrefs.premoveLimit,premoves.clear]);

  const fetchOpponents = () => {
    const request = ++directoryRequest.current;
    setLoadingOpps(true);
    setLoadError(null);
    const load = async () => {
      if (scope === 'pilot') {
        const d = await apiRequest<{ opponents: AiOpp[] }>('/api/v1/ai/opponents?scope=pilot&limit=100&timeCategory=blitz&sort=rating_asc', { auth: false });
        return d.opponents ?? [];
      }
      const first = await apiRequest<{ opponents: AiOpp[]; total: number; limit: number }>('/api/v1/ai/opponents?scope=all&page=1&limit=100&timeCategory=blitz&sort=rating_asc', { auth: false });
      const items = [...(first.opponents ?? [])];
      const totalPagesNeeded = Math.ceil((first.total ?? items.length) / (first.limit || 100));
      if (totalPagesNeeded > 1) {
        const rest = await Promise.all(
          Array.from({ length: totalPagesNeeded - 1 }, (_, i) =>
            apiRequest<{ opponents: AiOpp[] }>(`/api/v1/ai/opponents?scope=all&page=${i + 2}&limit=100&timeCategory=blitz&sort=rating_asc`, { auth: false })
          )
        );
        for (const r of rest) items.push(...(r.opponents ?? []));
      }
      return items;
    };
    load()
      .then((list) => {
        if (directoryRequest.current !== request) return;
        setOpponents(list);
        setPage(1);
        // A deep link must select its actual opponent, not a previously selected bot.
        setSelected((prev) => wantedId
          ? list.find((a) => a.id === wantedId) ?? null
          : list.find((a) => a.id === prev?.id) ?? list[0] ?? null);
      })
      .catch((e: any) => {
        if (directoryRequest.current !== request) return;
        setLoadError(e?.message || 'Could not reach backend (server may be waking up).');
      })
      .finally(() => {
        if (directoryRequest.current !== request) return;
        setLoadedDirectoryKey(directoryKey);
        setLoadingOpps(false);
      });
  };

  useEffect(() => {
    fetchOpponents();
    return () => { directoryRequest.current++; };
  }, [scope, wantedId]);

  useLayoutEffect(() => () => { invalidateSession(); }, []);

  const filtered = useMemo(() => {
    const b = BANDS.find((x) => x.id === band) ?? BANDS[0];
    const q = query.trim().toLowerCase();
    return opponents.filter((ai) => {
      const r = Math.round(ai.calibratedStrengthElo);
      if (r < b.min || r > b.max) return false;
      if (!q) return true;
      return ai.displayName.toLowerCase().includes(q) || ai.personality.toLowerCase().includes(q) || ai.handle.toLowerCase().includes(q) || ai.countryCode.toLowerCase() === q;
    });
  }, [opponents, band, query]);

  const pageSize = 12;
  const pageItems = filtered.slice((page - 1) * pageSize, page * pageSize);
  const totalPages = Math.max(1, Math.ceil(filtered.length / pageSize));

  const persistCompletion = async (session: Session, finalUcis: string[], declaredResult: 'win' | 'loss' | 'draw', reason: string) => {
    const ownsSession = () => sessionRef.current === session &&
      session.ownerId === (user?.id ?? null) && getStoredToken() === session.authToken;
    if (!session.ownerId || !ownsSession() || finalUcis.length < 4) return;
    try {
      const saved = await apiRequest<{ match?: { id?: string } }>('/api/v1/ai/matches/complete', {
        method: 'POST',
        body: {
          aiIdentityId: session.opponent.id,
          matchClassification: 'HUMAN_VS_AI_PRACTICE',
          timeCategory: 'untimed',
          timeControlLabel: 'untimed',
          initialSeconds: 0,
          incrementSeconds: 0,
          playerColor: session.color === 'w' ? 'white' : 'black',
          uciMoves: finalUcis,
          terminationReason: reason,
          declaredResult,
          idempotencyKey: session.key,
        },
      });
      if (ownsSession()) {
        if (saved?.match?.id) setSavedMatchId(saved.match.id);
        setSavedNotice('Practice game saved. Competitive ratings unchanged.');
      }
    } catch (e: any) {
      if (ownsSession()) setSavedNotice(`Match could not be saved: ${e.message}`);
    }
  };

  const finalizeIfOver = (session: Session, g: Chess, ucis: string[]) => {
    const terminal = boardTermination(g);
    if (!terminal || !isCurrent(session, ucis.length)) return false;
    session.finished = true;
    botReplyRef.current=null;premoves.clear();
    const result = terminal.outcome === 'draw' ? 'draw' : ((terminal.outcome === 'white_win') === (session.color === 'w') ? 'win' : 'loss');
    const score = terminal.outcome === 'draw' ? '1/2-1/2' : terminal.outcome === 'white_win' ? '1-0' : '0-1';
    g.setHeader('Result', score);
    soundService.playGameEnd();
    const subtitles: Record<string, string> = { checkmate: 'Checkmate', stalemate: 'Stalemate', threefold_repetition: 'Threefold repetition', insufficient_material: 'Insufficient material', fifty_move_rule: 'Fifty-move rule' };
    setResultMeta({ title: result === 'draw' ? 'Draw' : result === 'win' ? 'Victory!' : 'Defeat', subtitle: subtitles[terminal.reason] ?? terminal.reason, score: score === '1/2-1/2' ? '½ – ½' : score.replace('-', ' – ') });
    void persistCompletion(session, ucis, result, terminal.reason);
    setPlaying(false); setThinking(false);
    setResultOpen(true);
    return true;
  };

  /**
   * Calibrated human-like candidate selection via Stockfish WASM MultiPV + softmax weighting
   * (uses each AI's calibratedStrengthElo, inaccuracyRate, and blunderRate — NOT random play!).
   * Honest note: optional Maia-3 ONNX weights (MIT, 22.6 MB) are evaluated for future opt-in download.
   */
  const makeAiMove = async (session: Session, curFen: string, curUcis: string[], curSans: string[]) => {
    const opp = session.opponent;
    if (!isCurrent(session, curUcis.length)) return;
    setThinking(true);
    try {
      if (!sfRef.current) sfRef.current = new StockfishWorkerClient();
      const elo = opp.calibratedStrengthElo;
      const multipv = elo < 1900 ? 3 : 1;
      const skill = Math.max(0, Math.min(20, Math.round((elo - 400) / 110)));
      const worker = sfRef.current;
      const res = await worker.analyze({
        fen: curFen,
        skillLevel: skill,
        multipv,
        movetimeMs: Math.min(650, opp.engineConfig?.movetimeMs ?? 320),
      });
      if (!isCurrent(session, curUcis.length)) return;
      setEngineNote(`${worker.engineVersion} · human-like MultiPV sampling`);
      let chosenUci = res.bestMove;
      if (res.lines.length > 1 && elo < 1900) {
        const temp = opp.engineConfig?.topMoveTemperature ?? 0.6;
        const turnSign = curFen.split(' ')[1] === 'w' ? 1 : -1;
        const roll = Math.random();
        const blunderRate = opp.engineConfig?.blunderRate ?? 0.05;
        const inaccuracyRate = opp.engineConfig?.inaccuracyRate ?? 0.12;
        if (roll < blunderRate && res.lines[2]?.pv?.[0]) {
          chosenUci = res.lines[2].pv[0];
        } else if (roll < blunderRate + inaccuracyRate && res.lines[1]?.pv?.[0]) {
          chosenUci = res.lines[1].pv[0];
        } else {
          const scores = res.lines.map((l) => (scoreToCentipawns(l.score) * turnSign) / (100 * Math.max(0.25, temp)));
          const maxS = Math.max(...scores);
          const weights = scores.map((s) => Math.exp(Math.max(-10, s - maxS)));
          const sumW = weights.reduce((a, b) => a + b, 0);
          let pick = Math.random() * sumW;
          for (let i = 0; i < res.lines.length; i++) {
            pick -= weights[i];
            if (pick <= 0 && res.lines[i].pv?.[0]) { chosenUci = res.lines[i].pv[0]; break; }
          }
        }
      }

      const next = replayOnlineAiMoves(curUcis);
      const mv = next.move({ from: chosenUci.slice(0, 2), to: chosenUci.slice(2, 4), promotion: chosenUci[4] || undefined });
      if (mv) {
        if (mv.san.includes('+')) soundService.playCheck();
        else if (mv.san.includes('O-O')) soundService.playCastle();
        else if (mv.captured) soundService.playCapture();
        else soundService.playMove();
        const nu = [...curUcis, `${mv.from}${mv.to}${mv.promotion ?? ''}`];
        const ns = [...curSans, mv.san];
        session.ply = nu.length;
        setGame(next); setUciHistory(nu); setSanHistory(ns);
        vibrateMove(gPrefs.vibration);
        if (!finalizeIfOver(session, next, nu)) botReplyRef.current=`${session.key}:${nu.length}`;
      }
    } catch {
      if (!isCurrent(session, curUcis.length)) return;
      const next = replayOnlineAiMoves(curUcis);
      const legal = next.moves({ verbose: true });
      if (legal.length > 0) {
        const pick = legal[Math.floor(Math.random() * legal.length)];
        next.move(pick);
        const nu = [...curUcis, `${pick.from}${pick.to}${pick.promotion ?? ''}`];
        const ns = [...curSans, pick.san];
        session.ply = nu.length;
        setGame(next); setUciHistory(nu); setSanHistory(ns);
        vibrateMove(gPrefs.vibration);
        if (!finalizeIfOver(session, next, nu)) botReplyRef.current=`${session.key}:${nu.length}`;
      }
      setEngineNote('Fallback legal mover (Stockfish WASM unavailable)');
    } finally {
      if (sessionRef.current === session && !session.finished) setThinking(false);
    }
  };

  const startGame = (color: 'w' | 'b', chosen = selected) => {
    if (!chosen || getStoredToken() !== (token ?? null)) return;
    invalidateSession();
    const session: Session = { startedAt: new Date().toISOString(), key: `web-ai-${Date.now()}-${Math.random().toString(36).slice(2)}`, color, opponent: chosen, ply: 0, finished: false,
      ownerId: user?.id ?? null, authToken: token ?? null };
    sessionRef.current = session;
    const g = new Chess();
    setThinking(false);
    setPlayerColor(color); setFlipped(color === 'b');
    setGame(g); setUciHistory([]); setSanHistory([]);
    setResultMeta(null); setResultOpen(false); setSavedNotice(null); setSavedMatchId(null);
    setPlaying(true);
    if (color === 'b') void makeAiMove(session, g.fen(), [], []);
  };

  const onPlayerMove = (from: string, to: string, promotion?: string, queued=false): boolean => {
    const session = sessionRef.current;
    if (!session || !isCurrent(session, uciHistory.length) || !playing || thinking || game.turn() !== session.color) return false;
    const next = replayOnlineAiMoves(uciHistory);
    let mv;
    try { mv = next.move({ from, to, promotion }); } catch { return false; }
    if (!mv) return false;
    if (!queued) premoves.clear();
    if (mv.san.includes('+')) soundService.playCheck();
    else if (mv.san.includes('O-O')) soundService.playCastle();
    else if (mv.captured) soundService.playCapture();
    else soundService.playMove();
    const nu = [...uciHistory, `${mv.from}${mv.to}${mv.promotion ?? ''}`];
    const ns = [...sanHistory, mv.san];
    session.ply = nu.length;
    setGame(next); setUciHistory(nu); setSanHistory(ns);
    vibrateMove(gPrefs.vibration);
    if (!finalizeIfOver(session, next, nu)) void makeAiMove(session, next.fen(), nu, ns);
    return true;
  };
  moveHandlerRef.current=onPlayerMove;
  useEffect(()=>{
    const session=sessionRef.current;
    if(!playing||thinking||!gPrefs.enablePremoves||!session||game.turn()!==playerColor||
      botReplyRef.current!==`${session.key}:${uciHistory.length}`)return;
    botReplyRef.current=null;
    const first=premoves.queueRef.current[0];
    if(!first)return;
    const mv=resolvePremove(game.fen(),first,playerColor);
    if(!mv){premoves.clear();return}
    premoves.consume();
    if(!moveHandlerRef.current(mv.from,mv.to,mv.promotion,true))premoves.clear();
  },[playing,thinking,game,playerColor,uciHistory.length,gPrefs.enablePremoves,premoves.clear,premoves.consume,premoves.queueRef]);
  useEffect(()=>{if(!playing||!gPrefs.enablePremoves){premoves.clear();botReplyRef.current=null}},[playing,gPrefs.enablePremoves,premoves.clear]);

  const mat = useMemo(() => computeCapturedMaterial(game.fen()), [game]);
  const lastMove = uciHistory.length ? { from: uciHistory[uciHistory.length - 1].slice(0, 2), to: uciHistory[uciHistory.length - 1].slice(2, 4) } : null;
  const topSide = flipped ? 'w' : 'b';
  const botSide = flipped ? 'b' : 'w';
  const gameOpponent = sessionRef.current?.opponent ?? (canStartSelected ? selected : null);
  const me = { id: user?.id, avatarVersion: user?.profile.avatarVersion, countryCode: user?.profile.countryCode, displayName: user?.profile.displayName ?? 'You' };
  const opponent = { displayName: gameOpponent?.displayName ?? 'AI', countryCode: gameOpponent?.countryCode, isAi: true, rating: gameOpponent?.calibratedStrengthElo };
  const topMeta = topSide === playerColor ? me : opponent;
  const bottomMeta = botSide === playerColor ? me : opponent;

  return (
    <div>
      <div className="play-layout play-layout-wide">
        <div className="board-col">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
            <h1 style={{ margin: 0, fontSize: '1.3rem', fontWeight: 800 }}>Play Computer</h1>
            <div style={{display:'flex',gap:6}}><button className="btn btn-sm btn-ghost" onClick={() => setFlipped(!flipped)} title="Flip board"><RotateCw size={15} /></button>{playing&&<GameSettingsMenu controls={controls}/>}</div>
          </div>

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar {...topMeta} isMe={topSide === playerColor} size={36} />
              <div>
                <div className="player-name">
                  <CountryFlag code={topMeta.countryCode} width={15} height={11} /> {topMeta.displayName}
                  {topSide !== playerColor && <span className="badge badge-ai">AI</span>}
                  {topSide !== playerColor && gameOpponent && <span className="muted small"> · {Math.round(gameOpponent.calibratedStrengthElo)}</span>}
                </div>
                <div className="captured-row">
                  {(topSide === 'w' ? mat.whiteCaptured : mat.blackCaptured).map((p, i) => <img key={i} src={pieceUrl(topSide === 'w' ? 'b' : 'w', p)} alt={p} />)}
                </div>
              </div>
            </div>
            <span className="tiny muted">{thinking ? 'Thinking…' : gameOpponent?.personality}</span>
          </div>

          <ChessBoard fen={game.fen()} flipped={flipped} interactive={playing && !thinking && game.turn() === playerColor} lastMove={lastMove} onMove={onPlayerMove}
            interactionMode={gPrefs.interactionMode} autoQueen={gPrefs.autoQueen} animateMoves={true}
            allowPremove={playing&&gPrefs.enablePremoves&&game.turn()!==playerColor}
            premoves={premoves.queue} projectQueuedMoves={gPrefs.premoveLimit>1}
            onPremove={(f,t,p)=>{if(playing&&game.turn()!==playerColor&&gPrefs.enablePremoves)premoves.enqueue(game.fen(),{from:f,to:t,promotion:p},playerColor,gPrefs.premoveLimit)}}
            onCancelPremove={premoves.clear}/>

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar {...bottomMeta} isMe={botSide === playerColor} size={36} />
              <div>
                <div className="player-name"><CountryFlag code={bottomMeta.countryCode} width={15} height={11} /> {bottomMeta.displayName} {botSide !== playerColor && <span className="badge badge-ai">AI</span>}</div>
                <div className="captured-row">
                  {(botSide === 'w' ? mat.whiteCaptured : mat.blackCaptured).map((p, i) => <img key={i} src={pieceUrl(botSide === 'w' ? 'b' : 'w', p)} alt={p} />)}
                </div>
              </div>
            </div>
            <span className="tiny muted">{playing ? (botSide === playerColor ? (game.turn() === playerColor ? 'Your turn' : '') : (thinking ? 'Thinking…' : 'AI')) : (resultMeta ? 'Finished' : 'Ready')}</span>
          </div>
        </div>

        <div className="grid" style={{ gap: 12 }}>
          {/* Selected Opponent Detail Card */}
          <div className="side-panel">
            {canStartSelected && selected && (
              <>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                  <div>
                    <div style={{ fontWeight: 800, fontSize: '1.05rem' }}>{selected.countryFlag} {selected.displayName} <span className="badge badge-ai">AI</span></div>
                    <div className="tiny muted">{selected.handle} · {selected.personality} · Target {selected.calibratedStrengthElo}</div>
                  </div>
                  <Link to={`/ai/${selected.id}`} className="btn btn-sm btn-ghost">Profile</Link>
                </div>
                {selected.bio && <div className="tiny secondary">{selected.bio}</div>}
                {selected.openingPreferences?.length ? (
                  <div className="tiny muted">Openings: {selected.openingPreferences.join(' · ')}</div>
                ) : null}
              </>
            )}
            {!directoryLoading && !loadError && !selected && wantedId && (
              <div className="notice small" role="status">Requested opponent is unavailable in this list. Choose another opponent or change the list.</div>
            )}
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
              <button className="btn btn-primary" disabled={!canStartSelected} onClick={() => { if (canStartSelected) startGame('w'); }}>Play White</button>
              <button className="btn" disabled={!canStartSelected} onClick={() => { if (canStartSelected) startGame('b'); }}>Play Black</button>
            </div>
            {playing && (
              <button className="btn btn-danger btn-sm" onClick={()=>setResignPrompt(true)}><Flag size={14}/> Resign</button>
            )}
            <VoiceChessStatus controls={controls}/>
            {premoves.queue.length>0&&<div className="notice tiny">Premoves queued <button className="btn btn-sm" onClick={premoves.clear}>Cancel All</button></div>}
            {resultMeta && <button className="btn btn-sm" onClick={() => setResultOpen(true)}>View Result ({resultMeta.score})</button>}
            {savedNotice && <div className="tiny secondary">{savedNotice}</div>}
            <div className="tiny muted">{engineNote}</div>
          </div>

          {/* Compact Searchable / Paginated 220-AI Directory */}
          <div className="card card-tight">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
              <strong className="small">Opponents{!directoryLoading && !loadError ? ` (${filtered.length})` : ''}</strong>
              <div className="tabs">
                <button className={`tab ${scope === 'all' ? 'active' : ''}`} style={{ padding: '3px 9px', fontSize: '0.76rem' }} onClick={() => { setScope('all'); setPage(1); }}>All 220</button>
                <button className={`tab ${scope === 'pilot' ? 'active' : ''}`} style={{ padding: '3px 9px', fontSize: '0.76rem' }} onClick={() => { setScope('pilot'); setPage(1); }}>5-Bot Pilot</button>
              </div>
            </div>
            <div style={{ position: 'relative', marginBottom: 8 }}>
              <Search size={14} style={{ position: 'absolute', left: 10, top: 10, color: 'var(--muted)' }} />
              <input className="input" style={{ paddingLeft: 30, paddingTop: 6, paddingBottom: 6 }} placeholder="Search name, style or country…" value={query} onChange={(e) => { setQuery(e.target.value); setPage(1); }} />
            </div>
            <div className="chip-row" style={{ marginBottom: 8 }}>
              {BANDS.map((b) => (
                <button key={b.id} className={`chip ${band === b.id ? 'active' : ''}`} style={{ padding: '3px 8px', fontSize: '0.72rem' }} onClick={() => { setBand(b.id); setPage(1); }}>{b.label}</button>
              ))}
            </div>
            <div style={{ maxHeight: 270, overflowY: 'auto' }}>
              {directoryLoading && (
                <div className="grid" style={{ gap: 6, padding: '4px 0' }}>
                  {[0, 1, 2, 3, 4].map((i) => <div key={i} className="skeleton" style={{ height: 38 }} />)}
                </div>
              )}
              {!directoryLoading && loadError && (
                <div className="notice notice-danger small" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8 }}>
                  <span>{loadError}</span>
                  <button className="btn btn-sm" onClick={fetchOpponents}>Retry</button>
                </div>
              )}
              {!directoryLoading && !loadError && pageItems.length === 0 && (
                <div className="small muted" style={{ padding: '12px 4px', textAlign: 'center' }}>No AI opponents match your filter.</div>
              )}
              {!directoryLoading && !loadError && pageItems.map((ai) => (
                <div
                  key={ai.id}
                  onClick={() => { if (!playing) setSelected(ai); }}
                  style={{
                    display: 'flex', justifyContent: 'space-between', alignItems: 'center',
                    padding: '7px 8px', borderRadius: 7, cursor: 'pointer',
                    background: selected?.id === ai.id ? 'var(--primary-soft)' : 'transparent',
                    borderBottom: '1px solid var(--border-subtle)',
                  }}
                >
                  <div style={{ minWidth: 0 }}>
                    <div className="small" style={{ fontWeight: 700, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                      {ai.countryFlag} {ai.displayName} <span className="badge badge-ai" style={{ fontSize: '0.62rem', padding: '1px 5px' }}>AI</span>
                    </div>
                    <div className="tiny muted">{ai.personality}</div>
                  </div>
                  <strong className="small">{Math.round(ai.calibratedStrengthElo)}</strong>
                </div>
              ))}
            </div>
            {!directoryLoading && !loadError && totalPages > 1 && (
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 8 }}>
                <button className="btn btn-sm" disabled={page <= 1} onClick={() => setPage(page - 1)}>Prev</button>
                <span className="tiny muted">Page {page} / {totalPages}</span>
                <button className="btn btn-sm" disabled={page >= totalPages} onClick={() => setPage(page + 1)}>Next</button>
              </div>
            )}
          </div>
        </div>
      </div>

      <ConfirmResign open={resignPrompt} onCancel={()=>setResignPrompt(false)} onConfirm={()=>{
                const session = sessionRef.current;
                if (!session || !isCurrent(session, uciHistory.length)) return;
                session.finished = true; botReplyRef.current=null;premoves.clear();
                sfRef.current?.dispose(); sfRef.current = null;
                game.setHeader('Result', session.color === 'w' ? '0-1' : '1-0');
                setPlaying(false); setThinking(false); soundService.playGameEnd();
                setResultMeta({ title: 'Defeat', subtitle: 'Resignation', score: playerColor === 'w' ? '0 – 1' : '1 – 0' });
                setResultOpen(true);
                void persistCompletion(session, uciHistory, 'loss', 'resignation');
              }}/>
      <PostGameResultModal
        open={resultOpen && Boolean(resultMeta)}
        onClose={() => setResultOpen(false)}
        title={resultMeta?.title ?? ''}
        subtitle={resultMeta?.subtitle ?? ''}
        scoreLabel={resultMeta?.score ?? ''}
        whiteName={playerColor === 'w' ? me.displayName : opponent.displayName}
        blackName={playerColor === 'b' ? me.displayName : opponent.displayName}
        myColor={playerColor === 'w' ? 'white' : 'black'}
        whiteMeta={playerColor === 'w' ? me : opponent}
        blackMeta={playerColor === 'b' ? me : opponent}
        ratingScopeLabel="Practice · Unrated"
        moveCount={uciHistory.length}
        pgn={game.pgn()}
        pgnEvent="Computer Practice"
        pgnStartedAt={sessionRef.current?.startedAt}
        pgnTimeControl="-"
        reviewHref={savedMatchId ? `/review?matchId=${encodeURIComponent(savedMatchId)}` : '/review'}
        analysisHref="/analysis"
        opponentProfileHref={gameOpponent ? `/ai/${gameOpponent.id}` : undefined}
        onRematch={() => startGame(playerColor, gameOpponent)}
        onNewGame={() => { invalidateSession(); setPlaying(false); setThinking(false); setResultOpen(false); }}
      />
    </div>
  );
};
