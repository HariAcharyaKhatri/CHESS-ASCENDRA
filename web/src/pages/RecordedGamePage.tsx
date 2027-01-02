import React, { useEffect, useState } from 'react';
import { Chess } from 'chess.js';
import { Link, useParams } from 'react-router-dom';
import { ChessBoard } from '../components/ChessBoard';
import { MoveList } from '../components/MoveList';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { parsePgnGame } from '../chess/pgnBatch';
import { localBotHistoryMatch } from '../utils/localBotGames';
import { moveStartFromFen } from '../chess/moveStart';

export function recordedTimeline(match: any): { fens: string[]; sans: string[] } {
  const initial = match.initialFen || new Chess().fen();
  const game = new Chess(initial);
  const fens = [game.fen()], sans: string[] = [];
  const moves = Array.isArray(match.moves) ? match.moves : [];
  if (!moves.length && typeof match.pgn === 'string' && match.pgn.trim()) {
    const parsed = parsePgnGame(match.pgn, 0);
    if (parsed.error) throw new Error(parsed.error);
    return { fens: parsed.fens, sans: parsed.sans };
  }
  for (const m of moves) {
    const uci = typeof m === 'string' ? m : m?.uci;
    const move = uci ? game.move({ from: uci.slice(0, 2), to: uci.slice(2, 4), promotion: uci[4] }) : game.move(m?.san);
    if (!move) throw new Error('Recorded move is invalid.');
    sans.push(move.san); fens.push(game.fen());
  }
  if (typeof match.totalPlies === 'number' && match.totalPlies !== sans.length)
    throw new Error('Full replay is unavailable for this game.');
  return { fens, sans };
}

/** Engine-free game viewer. Review is a separate, explicit action. */
export function RecordedGamePage() {
  const { matchId = '' } = useParams();
  const { user } = useAuth();
  const [data, setData] = useState<{ match: any; fens: string[]; sans: string[] } | null>(null);
  const [ply, setPly] = useState(0);
  const [flipped, setFlipped] = useState(false);
  const [error, setError] = useState('');
  const [retry, setRetry] = useState(0);
  useEffect(() => {
    let active = true;
    setData(null); setError('');
    const local = matchId.startsWith('local-game-') ? localBotHistoryMatch(user?.id ?? 'guest', matchId) : undefined;
    const request = matchId.startsWith('local-game-')
      ? local ? Promise.resolve(local) : Promise.reject(new Error('Local game not found on this device.'))
      : apiRequest<any>(`/api/v1/matches/${encodeURIComponent(matchId)}`);
    request.then(match => {
      if (!active) return;
      if (match.status !== 'completed') throw new Error('This game is not completed.');
      const timeline = recordedTimeline(match);
      setData({ match, ...timeline }); setPly(timeline.sans.length);
      setFlipped(Boolean(user?.id && (match.blackUserId ?? match.participants?.black?.id) === user.id));
    }).catch(e => { if (active) setError(e?.message || 'Could not open game.'); });
    return () => { active = false; };
  }, [matchId, retry, user?.id]);
  if (error) return <div className="notice notice-danger" role="alert">{error} <button onClick={() => setRetry(n => n + 1)}>Retry</button></div>;
  if (!data) return <div role="status">Loading game…</div>;
  const { match, fens, sans } = data;
  const moves = sans.map((san, i) => ({ san, ply: i + 1 }));
  return <div className="play-layout play-layout-wide">
    <div className="board-col">
      <h1>Game replay</h1>
      <div className="player-name">{flipped ? (match.participants?.black?.displayName ?? 'Black') : (match.participants?.white?.displayName ?? 'White')} · {flipped ? 'Black' : 'White'}</div>
      <ChessBoard fen={fens[ply]} flipped={flipped} interactive={false} animateMoves={false} />
      <div className="player-name">{flipped ? (match.participants?.white?.displayName ?? 'White') : (match.participants?.black?.displayName ?? 'Black')} · {flipped ? 'White' : 'Black'}</div>
    </div>
    <div className="side-panel">
      <MoveList moves={moves} {...moveStartFromFen(fens[0])} selectedPly={ply} onSelectPly={setPly} />
      <div className="chip-row">
        <button className="btn" disabled={!ply} onClick={() => setPly(0)}>Start</button>
        <button className="btn" disabled={!ply} onClick={() => setPly(p => p - 1)}>Previous</button>
        <button className="btn" disabled={ply === sans.length} onClick={() => setPly(p => p + 1)}>Next</button>
        <button className="btn" disabled={ply === sans.length} onClick={() => setPly(sans.length)}>End</button>
        <button className="btn" onClick={() => setFlipped(v => !v)}>Flip</button>
      </div>
      <Link className="btn btn-primary" to={`/review?matchId=${encodeURIComponent(matchId)}`}>Game Review</Link>
    </div>
  </div>;
}
