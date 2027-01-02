import React, { useEffect, useRef, useState } from 'react';
import { MessageSquare, Send, X } from 'lucide-react';
import type { Socket } from 'socket.io-client';

/**
 * Transient, in-match chat panel docked inline so the active board and both
 * clocks remain visible. Never persists messages to PGN, history, logs or storage.
 */
export function MatchChat({ socket, matchId }: { socket: Socket | null; matchId: string }) {
  const [open, setOpen] = useState(false);
  const openRef = useRef(false);
  openRef.current = open;
  const [messages, setMessages] = useState<string[]>([]);
  const [draft, setDraft] = useState('');
  const [error, setError] = useState('');
  const [sending, setSending] = useState(false);
  const [unread, setUnread] = useState(0);

  useEffect(() => {
    setMessages([]);
    setOpen(false);
    setDraft('');
    setError('');
    setUnread(0);
    if (!socket) return;
    const receive = (m: { matchId: string; username: string; text: string }) => {
      if (m.matchId === matchId) {
        setMessages((old) => [...old.slice(-99), `${m.username}: ${m.text}`]);
        if (!openRef.current) setUnread((n) => n + 1);
      }
    };
    socket.on('match:chat', receive);
    return () => {
      socket.off('match:chat', receive);
    };
  }, [socket, matchId]);

  useEffect(() => {
    if (open) setUnread(0);
  }, [open]);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') setOpen(false);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open]);

  const send = (e: React.FormEvent) => {
    e.preventDefault();
    const text = draft.trim();
    if (!text || sending) return;
    if (!socket?.connected) {
      setError('Chat is unavailable. Check your connection.');
      return;
    }
    setSending(true);
    setError('');
    socket.timeout(8000).emit('match:chat', { matchId, text }, (err: Error | null, result: { ok?: boolean; message?: string }) => {
      setSending(false);
      if (err || !result?.ok) setError(result?.message ?? 'Message could not be confirmed.');
      else setDraft('');
    });
  };

  if (!open) {
    return (
      <button
        type="button"
        className="btn btn-sm"
        aria-expanded={false}
        onClick={() => setOpen(true)}
      >
        <MessageSquare size={14} />
        <span>Game chat{unread > 0 ? ` (${unread})` : ''}</span>
      </button>
    );
  }

  return (
    <section className="match-chat-inline" aria-label="Game chat">
      <header className="match-chat-head">
        <strong><MessageSquare size={14} /> Game chat</strong>
        <button
          type="button"
          className="btn btn-ghost btn-sm btn-icon"
          aria-label="Close game chat"
          onClick={() => setOpen(false)}
        >
          <X size={15} />
        </button>
      </header>
      <div className="match-chat-log" aria-live="polite">
        {messages.length ? (
          messages.map((m, i) => <p key={i} className="small">{m}</p>)
        ) : (
          <p className="tiny muted">Messages stay inside this match only.</p>
        )}
      </div>
      {error && <p className="tiny" role="alert" style={{ color: 'var(--danger)', margin: 0 }}>{error}</p>}
      <form className="match-chat-form" onSubmit={send}>
        <input
          className="input"
          aria-label="Message opponent"
          placeholder="Message opponent…"
          maxLength={240}
          value={draft}
          onChange={(e) => setDraft(e.target.value)}
        />
        <button
          type="submit"
          className="btn btn-primary btn-sm"
          aria-label="Send message"
          disabled={sending || !draft.trim()}
        >
          <Send size={14} />
        </button>
      </form>
    </section>
  );
}
