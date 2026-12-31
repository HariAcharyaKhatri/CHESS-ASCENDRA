import React, { useEffect, useState } from 'react';
import { Chess } from 'chess.js';
import { ChessBoard } from './ChessBoard';
import { apiRequest } from '../services/api';

export type SkillLevel = 'beginner' | 'novice' | 'intermediate' | 'advanced' | 'master';
export type Placement = { level: SkillLevel; answers?: string[] };
export const SKILLS: { level: SkillLevel; label: string; rating: number }[] = [
  { level: 'beginner', label: 'Beginner', rating: 400 },
  { level: 'novice', label: 'Novice', rating: 800 },
  { level: 'intermediate', label: 'Intermediate', rating: 1200 },
  { level: 'advanced', label: 'Advanced', rating: 1600 },
  { level: 'master', label: 'Master', rating: 2000 },
];

export function SkillPlacement({ value, onChange }: { value: Placement | null; onChange: (p: Placement) => void }) {
  const [puzzles, setPuzzles] = useState<{ id: number; fen: string }[]>([]);
  const [error, setError] = useState(false);
  const [retry, setRetry] = useState(0);
  const advanced = value?.level === 'advanced' || value?.level === 'master';
  useEffect(() => {
    if (!advanced) return;
    let cancelled = false;
    setError(false); setPuzzles([]);
    apiRequest<{ puzzles: { id: number; fen: string }[] }>('/api/v1/auth/placement-puzzles', { auth: false })
      .then(d => { if (!cancelled && d.puzzles?.length === 3) setPuzzles(d.puzzles); else if (!cancelled) setError(true); })
      .catch(() => { if (!cancelled) setError(true); });
    return () => { cancelled = true; };
  }, [advanced, retry]);
  const answers = value?.answers ?? [];
  const index = Math.min(answers.length, 2);
  const puzzle = puzzles[index];
  return <fieldset className="skill-placement">
    <legend>Choose your chess level</legend>
    <p className="small muted">Your starting rating is provisional. Advanced and Master require two correct puzzles out of three.</p>
    <div className="skill-options">
      {SKILLS.map(s => <button key={s.level} type="button" className={'btn ' + (value?.level === s.level ? 'btn-primary' : '')}
        aria-pressed={value?.level === s.level} onClick={() => onChange({ level: s.level })}>
        <strong>{s.label}</strong><span>{s.rating} Elo</span>
      </button>)}
    </div>
    {advanced && (error ? <p role="alert">Could not load puzzles. <button type="button" onClick={() => setRetry(n => n + 1)}>Retry</button></p>
      : !puzzle ? <p role="status">Loading puzzles…</p> : answers.length === 3 ? <p role="status">All three answers recorded. You can create your account now. <button type="button" onClick={() => onChange({ level: value!.level, answers: [] })}>Reset</button></p>
      : <div className="placement-board">
        <p>Position {index + 1} of 3 · White to move. Find checkmate in one.</p>
        <ChessBoard fen={puzzle.fen} interactive animateMoves={false} onMove={(from, to, promotion) => {
          try {
            const game = new Chess(puzzle.fen);
            game.move({ from, to, promotion: promotion ?? 'q' });
            onChange({ level: value!.level, answers: [...answers, from + to + (promotion ?? '')] });
          } catch { /* illegal move */ }
          return false;
        }} />
      </div>)}
  </fieldset>;
}
