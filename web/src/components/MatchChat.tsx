import React, { useEffect, useState } from 'react';
import type { Socket } from 'socket.io-client';

export function MatchChat({ socket, matchId }: { socket: Socket | null; matchId: string }) {
  const [open, setOpen] = useState(false);
  const [messages, setMessages] = useState<string[]>([]);
  const [draft, setDraft] = useState('');
  const [error, setError] = useState('');
  const [sending, setSending] = useState(false);
  useEffect(() => {
    setMessages([]); setOpen(false); setDraft(''); setError('');
    if (!socket) return;
    const receive = (m: { matchId: string; username: string; text: string }) => {
      if (m.matchId === matchId) setMessages(old => [...old.slice(-99), `${m.username}: ${m.text}`]);
    };
    socket.on('match:chat', receive);
    return () => { socket.off('match:chat', receive); };
  }, [socket, matchId]);
  const send = (e: React.FormEvent) => {
    e.preventDefault();
    const text = draft.trim();
    if (!text || sending) return;
    if (!socket?.connected) { setError('Chat is unavailable. Check your connection.'); return; }
    setSending(true); setError('');
    socket.timeout(8000).emit('match:chat', { matchId, text }, (err: Error | null, result: { ok?: boolean; message?: string }) => {
      setSending(false);
      if (err || !result?.ok) setError(result?.message ?? 'Message could not be confirmed.');
      else setDraft('');
    });
  };
  return <>
    <button type="button" className="btn btn-sm" onClick={() => setOpen(true)}>Game chat</button>
    {open && <div className="match-chat-backdrop" onClick={() => setOpen(false)}>
      <section role="dialog" aria-modal="true" aria-label="Game chat" className="card" onClick={e => e.stopPropagation()}>
        <header><strong>Game chat</strong> <button type="button" onClick={() => setOpen(false)}>Close</button></header>
        <div aria-live="polite" style={{ maxHeight: 220, overflow: 'auto' }}>
          {messages.length ? messages.map((m, i) => <p key={i}>{m}</p>) : <p>No messages yet.</p>}
        </div>
        {error && <p role="alert">{error}</p>}
        <form onSubmit={send}><input aria-label="Message opponent" maxLength={240} value={draft} onChange={e => setDraft(e.target.value)} />
          <button disabled={sending || !draft.trim()}>Send</button></form>
      </section>
    </div>}
  </>;
}
