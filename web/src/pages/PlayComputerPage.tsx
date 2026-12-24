import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { ChessBoard } from '../components/ChessBoard';
import { StockfishWorkerClient } from '../engine/stockfishWorker';

interface AiOpp {
  id: string;
  handle: string;
  displayName: string;
  countryCode: string;
  countryFlag: string;
  personality: string;
  calibratedStrengthElo: number;
  ratings: Record<string, { rating: number }>;
  engineConfig?: { searchDepth?: number; movetimeMs?: number };
}

export const PlayComputerPage: React.FC = () => {
  const { user } = useAuth();
  const [params] = useSearchParams();
  const [scope, setScope] = useState<'pilot' | 'all'>('pilot');
  const [opponents, setOpponents] = useState<AiOpp[]>([]);
  const [selected, setSelected] = useState<AiOpp | null>(null);
  const [game, setGame] = useState(() => new Chess());
  const [playing, setPlaying] = useState(false);
  const [playerColor, setPlayerColor] = useState<'w' | 'b'>('w');
  const [thinking, setThinking] = useState(false);
  const [engineNote, setEngineNote] = useState<string>('Stockfish WASM (single-thread Web Worker)');
  const [uciHistory, setUciHistory] = useState<string[]>([]);
  const [resultText, setResultText] = useState<string | null>(null);
  const [savedNotice, setSavedNotice] = useState<string | null>(null);
  const sfRef = useRef<StockfishWorkerClient | null>(null);

  useEffect(() => {
    apiRequest<{ opponents: AiOpp[] }>(`/api/v1/ai/opponents?scope=${scope}&limit=100&timeCategory=blitz&sort=rating_asc`, { auth: false })
      .then((d) => {
        setOpponents(d.opponents ?? []);
        const wantId = params.get('aiId');
        const hit = wantId ? d.opponents.find((a) => a.id === wantId) : d.opponents[0];
        if (hit && !selected) setSelected(hit);
      })
      .catch(() => {});
  }, [scope, params]);

  useEffect(() => () => sfRef.current?.dispose(), []);

  const skillFromElo = (elo: number) => Math.max(0, Math.min(20, Math.round((elo - 400) / 110)));

  const persistCompletion = async (finalUcis: string[], declaredResult: 'win' | 'loss' | 'draw', reason: string) => {
    if (!user || !selected || finalUcis.length < 4) return;
    try {
      await apiRequest('/api/v1/ai/matches/complete', {
        method: 'POST',
        body: {
          aiIdentityId: selected.id,
          matchClassification: 'HUMAN_VS_AI_PRACTICE',
          timeCategory: 'rapid',
          timeControlLabel: '10+0',
          initialSeconds: 600,
          incrementSeconds: 0,
          playerColor: playerColor === 'w' ? 'white' : 'black',
          uciMoves: finalUcis,
          terminationReason: reason,
          declaredResult,
          idempotencyKey: `web-ai-${Date.now()}-${Math.random().toString(36).slice(2)}`,
        },
      });
      setSavedNotice('AI match persisted & dynamic AI rating updated (human competitive rating untouched).');
    } catch (e: any) {
      setSavedNotice(`Could not persist match: ${e.message}`);
    }
  };

  const finalizeIfOver = (g: Chess, ucis: string[]) => {
    if (!g.isGameOver()) return false;
    if (g.isCheckmate()) {
      const winner = g.turn() === 'w' ? 'b' : 'w';
      const outcome = winner === playerColor ? 'win' : 'loss';
      setResultText(outcome === 'win' ? 'Victory by Checkmate!' : 'Defeat by Checkmate.');
      void persistCompletion(ucis, outcome, 'checkmate');
    } else {
      setResultText('Draw.');
      void persistCompletion(ucis, 'draw', g.isStalemate() ? 'stalemate' : 'draw');
    }
    setPlaying(false);
    return true;
  };

  const makeAiMove = async (curFen: string, curUcis: string[], opp: AiOpp) => {
    setThinking(true);
    try {
      if (!sfRef.current) sfRef.current = new StockfishWorkerClient();
      const res = await sfRef.current.analyze({
        fen: curFen,
        skillLevel: skillFromElo(opp.calibratedStrengthElo),
        movetimeMs: Math.min(700, opp.engineConfig?.movetimeMs ?? 350),
      });
      setEngineNote(sfRef.current.engineVersion);
      const next = new Chess(curFen);
      const mv = next.move({
        from: res.bestMove.slice(0, 2),
        to: res.bestMove.slice(2, 4),
        promotion: res.bestMove[4] || undefined,
      });
      if (mv) {
        const nextUcis = [...curUcis, `${mv.from}${mv.to}${mv.promotion ?? ''}`];
        setGame(next);
        setUciHistory(nextUcis);
        finalizeIfOver(next, nextUcis);
      }
    } catch {
      // Fallback strictly to a random legal move only if WASM engine fails in browser.
      setEngineNote('Fallback legal mover (Stockfish WASM unavailable)');
      const next = new Chess(curFen);
      const legal = next.moves({ verbose: true });
      if (legal.length > 0) {
        const pick = legal[Math.floor(Math.random() * legal.length)];
        next.move(pick);
        const nextUcis = [...curUcis, `${pick.from}${pick.to}${pick.promotion ?? ''}`];
        setGame(next);
        setUciHistory(nextUcis);
        finalizeIfOver(next, nextUcis);
      }
    } finally {
      setThinking(false);
    }
  };

  const startGame = (color: 'w' | 'b') => {
    if (!selected) return;
    const g = new Chess();
    setPlayerColor(color);
    setGame(g);
    setUciHistory([]);
    setResultText(null);
    setSavedNotice(null);
    setPlaying(true);
    if (color === 'b') {
      void makeAiMove(g.fen(), [], selected);
    }
  };

  const onPlayerMove = (from: string, to: string, promotion?: string) => {
    if (!playing || thinking || game.turn() !== playerColor || !selected) return;
    const next = new Chess(game.fen());
    const mv = next.move({ from, to, promotion: promotion ?? 'q' });
    if (!mv) return;
    const nextUcis = [...uciHistory, `${mv.from}${mv.to}${mv.promotion ?? ''}`];
    setGame(next);
    setUciHistory(nextUcis);
    if (!finalizeIfOver(next, nextUcis)) {
      void makeAiMove(next.fen(), nextUcis, selected);
    }
  };

  const lastMove = useMemo(() => {
    const u = uciHistory[uciHistory.length - 1];
    return u ? { from: u.slice(0, 2), to: u.slice(2, 4) } : null;
  }, [uciHistory]);

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Play Computer</h1>
          <div className="muted small">220 fictional AI opponents powered locally by {engineNote}. AI games never affect human competitive leaderboards.</div>
        </div>
        <div className="chip-row">
          <button className={`chip ${scope === 'pilot' ? 'active' : ''}`} onClick={() => setScope('pilot')}>5-Bot Pilot</button>
          <button className={`chip ${scope === 'all' ? 'active' : ''}`} onClick={() => setScope('all')}>All 220 Bots</button>
        </div>
      </div>

      <div className="board-layout">
        <div className="board-col">
          <div className="player-bar">
            <div>
              <strong>{selected?.countryFlag} {selected?.displayName ?? 'Select Opponent'}</strong>{' '}
              <span className="badge badge-ai">AI</span>{' '}
              {selected && <span className="muted small">({Math.round(selected.ratings.blitz?.rating ?? selected.calibratedStrengthElo)})</span>}
            </div>
            <span className="small muted">{thinking ? 'Thinking…' : selected?.personality}</span>
          </div>

          <ChessBoard
            fen={game.fen()}
            flipped={playerColor === 'b'}
            interactive={playing && !thinking && game.turn() === playerColor}
            lastMove={lastMove}
            onMove={onPlayerMove}
          />

          <div className="player-bar">
            <div><strong>{user ? `${user.profile.countryFlag} ${user.profile.displayName}` : 'You (Guest)'}</strong></div>
            <span className="small muted">{playing ? (game.turn() === playerColor ? 'Your turn' : 'AI turn') : 'Ready'}</span>
          </div>
        </div>

        <div className="grid">
          <div className="card">
            <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginBottom: 10 }}>
              <button className="btn btn-primary btn-sm" disabled={!selected} onClick={() => startGame('w')}>Play as White</button>
              <button className="btn btn-sm" disabled={!selected} onClick={() => startGame('b')}>Play as Black</button>
              {playing && (
                <button className="btn btn-danger btn-sm" onClick={() => { setPlaying(false); setResultText('Resigned.'); void persistCompletion(uciHistory, 'loss', 'resignation'); }}>Resign</button>
              )}
              {resultText && (
                <Link to="/review" className="btn btn-sm">Review</Link>
              )}
            </div>
            {resultText && <div className="notice notice-ok" style={{ marginBottom: 8 }}><strong>{resultText}</strong></div>}
            {savedNotice && <div className="small muted" style={{ marginBottom: 8 }}>{savedNotice}</div>}

            <div className="small muted" style={{ maxHeight: 110, overflowY: 'auto' }}>
              <strong>PGN:</strong> {game.pgn() || '(No moves yet)'}
            </div>
          </div>

          <div className="card" style={{ maxHeight: 330, overflowY: 'auto' }}>
            <h3 style={{ marginTop: 0 }}>Opponents ({opponents.length})</h3>
            {opponents.map((ai) => (
              <div
                key={ai.id}
                onClick={() => setSelected(ai)}
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  padding: '8px 10px',
                  borderRadius: 8,
                  cursor: 'pointer',
                  background: selected?.id === ai.id ? 'var(--accent-soft)' : 'transparent',
                  borderBottom: '1px solid var(--border)',
                }}
              >
                <div>
                  <strong>{ai.countryFlag} {ai.displayName}</strong> <span className="badge badge-ai">AI</span>
                  <div className="small muted">{ai.handle} · {ai.personality}</div>
                </div>
                <span style={{ fontWeight: 800 }}>{Math.round(ai.ratings.blitz?.rating ?? ai.calibratedStrengthElo)}</span>
              </div>
            ))}
          </div>
        </div>
      </div>
    </div>
  );
};
