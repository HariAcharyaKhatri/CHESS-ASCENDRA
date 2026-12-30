import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, useLayoutEffect } from 'react';
import { useNavigate } from 'react-router-dom';
import { io, type Socket } from 'socket.io-client';
import { ACTIVE_MATCH_KEY, API_BASE_URL, apiRequest, getStoredToken } from './api';
import { useAuth } from './authContext';
import { runSilentBackgroundReviewPass } from './backgroundReviewWorker';
import { useThemePrefs } from './themeContext';
import { formatTerminationReason } from '../components/PostGameResultModal';

export interface IncomingChallengeItem {
  id: string;
  challengerId: string;
  challengerUsername: string;
  challengerDisplayName: string;
  challengerRating: number;
  challengerCountryCode: string;
  challengerAvatarVersion: number;
  timeControlLabel: string;
  initialSeconds: number;
  incrementSeconds: number;
  mode: string;
  expiresAt: string;
  createdAt: string;
}

interface RealtimeContextValue {
  socket: Socket | null;
  connected: boolean;
  incomingChallenges: IncomingChallengeItem[];
  outgoingChallenges: any[];
  challengeBadgeCount: number;
  challengeStatus: 'idle' | 'loading' | 'ready' | 'error';
  isInActiveGame: boolean;
  setIsInActiveGame: (active: boolean) => void;
  lastNotice: string | null;
  clearLastNotice: () => void;
  dismissPopup: (challengeId: string) => void;
  activePopup: IncomingChallengeItem | null;
  respondChallenge: (challengeId: string, accept: boolean, mode?: 'ranked' | 'casual') => Promise<void>;
  refreshChallenges: () => Promise<void>;
  lastAbortedMatchId: string | null;
  lastAbortedMatchReason: string | null;
  clearLastAbortedMatchId: () => void;
}

const RealtimeContext = createContext<RealtimeContextValue>({
  socket: null,
  connected: false,
  incomingChallenges: [],
  outgoingChallenges: [],
  challengeBadgeCount: 0,
  challengeStatus: 'idle',
  isInActiveGame: false,
  setIsInActiveGame: () => {},
  lastNotice: null,
  clearLastNotice: () => {},
  dismissPopup: () => {},
  activePopup: null,
  respondChallenge: async () => {},
  refreshChallenges: async () => {},
  lastAbortedMatchId: null,
  lastAbortedMatchReason: null,
  clearLastAbortedMatchId: () => {},
});

export function localExpiry(raw: any, serverNow?: number): string {
  serverNow = serverNow ?? (typeof raw?.serverTimestampMs === 'number' ? raw.serverTimestampMs : undefined);
  const serverExpiry = Date.parse(raw.expiresAt ?? '') || (Date.parse(raw.createdAt ?? '') || Date.now()) + 30_000;
  return new Date(serverExpiry + (Number.isFinite(serverNow) ? Date.now() - serverNow! : 0)).toISOString();
}
function normalizeChallenge(raw: any, serverNow?: number): IncomingChallengeItem | null {
  if (!raw?.id) return null;
  const expiresAt = localExpiry(raw, serverNow);
  if (Date.parse(expiresAt) <= Date.now()) return null;
  const username = raw.challengerUsername ?? raw.username ?? 'Friend';
  return {
    id: String(raw.id),
    challengerId: String(raw.challengerId ?? ''),
    challengerUsername: String(username),
    challengerDisplayName: String(raw.challengerDisplayName ?? raw.displayName ?? username),
    challengerRating: Math.round(Number(raw.challengerRating ?? raw.rating ?? 1200)),
    challengerCountryCode: String(raw.challengerCountryCode ?? raw.countryCode ?? 'UN'),
    challengerAvatarVersion: Number(raw.challengerAvatarVersion ?? raw.avatarVersion ?? 0),
    timeControlLabel: String(raw.timeControlLabel ?? '5+0'),
    initialSeconds: Number(raw.initialSeconds ?? 300),
    incrementSeconds: Number(raw.incrementSeconds ?? 0),
    mode: String(raw.mode ?? 'friend_online'),
    expiresAt,
    createdAt: String(raw.createdAt ?? new Date().toISOString()),
  };
}

export const RealtimeProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { user, token: authToken } = useAuth();
  const { prefs } = useThemePrefs();
  const challengePopupsEnabled = prefs.notifyChallenges !== false;
  const challengePopupsRef = useRef(challengePopupsEnabled);
  challengePopupsRef.current = challengePopupsEnabled;
  const navigate = useNavigate();
  const [socket, setSocket] = useState<Socket | null>(null);
  const [connected, setConnected] = useState(false);
  const [incomingChallenges, setIncomingChallenges] = useState<IncomingChallengeItem[]>([]);
  const [outgoingChallenges, setOutgoingChallenges] = useState<any[]>([]);
  const [challengeStatus, setChallengeStatus] = useState<RealtimeContextValue['challengeStatus']>('idle');
  const [challengeOwner, setChallengeOwner] = useState('');
  const viewer = user?.id ?? '';
  const viewerRef = useRef(viewer); viewerRef.current = viewer;
  const challengeGeneration = useRef(0);
  const viewerCurrent = challengeOwner === viewer;
  useLayoutEffect(() => {
    challengeGeneration.current++;
    setChallengeOwner(viewer);
    setChallengeStatus('idle');
    setIncomingChallenges([]); setOutgoingChallenges([]); setPopupQueue([]);
    pendingBySenderRef.current.clear(); seenChallengeIdsRef.current.clear();
    return () => { challengeGeneration.current++; };
  }, [viewer]);
  const [popupQueue, setPopupQueue] = useState<string[]>([]);
  useLayoutEffect(() => {
    if (!challengePopupsEnabled) setPopupQueue([]);
  }, [challengePopupsEnabled]);
  const [isInActiveGame, setIsInActiveGame] = useState(false);
  const [lastNotice, setLastNotice] = useState<string | null>(null);
  const clearLastNotice = useCallback(() => setLastNotice(null), []);
  const [lastAbortedMatchId, setLastAbortedMatchId] = useState<string | null>(null);
  const [lastAbortedMatchReason, setLastAbortedMatchReason] = useState<string | null>(null);

  const navigatedMatchesRef = useRef<Set<string>>(new Set());
  const seenChallengeIdsRef = useRef<Set<string>>(new Set());
  const pendingBySenderRef = useRef<Map<string, IncomingChallengeItem>>(new Map());

  const navigateToMatchOnce = useCallback((matchId: string, initialMatchPayload?: any) => {
    if (!matchId || navigatedMatchesRef.current.has(matchId)) return;
    navigatedMatchesRef.current.add(matchId);
    // Prune guard after 20s so future revisits still work
    setTimeout(() => navigatedMatchesRef.current.delete(matchId), 20_000);
    setLastNotice(null);
    navigate(`/play?matchId=${encodeURIComponent(matchId)}`, {
      state: initialMatchPayload ? { matchHint: initialMatchPayload } : undefined,
    });
  }, [navigate]);

  const enqueueChallenge = useCallback((raw: any) => {
    const norm = normalizeChallenge(raw, typeof raw?.serverTimestampMs === 'number' ? raw.serverTimestampMs : undefined);
    if (!norm) return;
    const senderKey = norm.challengerId || norm.id;
    const pending = pendingBySenderRef.current.get(senderKey);
    if (pending && Date.parse(pending.expiresAt) > Date.now()) return;
    challengeGeneration.current++;
    setChallengeStatus('ready');
    pendingBySenderRef.current.set(senderKey, norm);
    setIncomingChallenges((prev) => {
      if (prev.some((c) => c.id === norm.id)) return prev;
      // Phase 10: enforce at most 1 active pending challenge per sender on the client as well.
      const withoutSameSender = norm.challengerId
        ? prev.filter((c) => c.challengerId !== norm.challengerId)
        : prev;
      return [norm, ...withoutSameSender].slice(0, 10);
    });
    if (!seenChallengeIdsRef.current.has(norm.id)) {
      seenChallengeIdsRef.current.add(norm.id);
      if (challengePopupsRef.current) setPopupQueue((prev) => (prev.includes(norm.id) ? prev : [...prev, norm.id].slice(-5)));
    }
  }, []);

  const removeChallenge = useCallback((challengeId: string) => {
    challengeGeneration.current++;
    setChallengeStatus('ready');
    for (const [key, item] of pendingBySenderRef.current) {
      if (item.id === challengeId) pendingBySenderRef.current.delete(key);
    }
    setIncomingChallenges((prev) => prev.filter((c) => c.id !== challengeId));
    setOutgoingChallenges((prev) => prev.filter((c) => c.id !== challengeId));
    setPopupQueue((prev) => prev.filter((id) => id !== challengeId));
  }, []);

  const refreshChallenges = useCallback(async () => {
    if (!viewer || viewerRef.current !== viewer) return;
    const generation = ++challengeGeneration.current;
    const current = () => viewerRef.current === viewer && challengeGeneration.current === generation;
    setChallengeStatus('loading');
    try {
      const data = await apiRequest<{ incoming?: any[]; outgoing?: any[]; recentlyAccepted?: any[]; serverTimestampMs?: number }>('/api/v1/friends/challenges');
      if (!current()) return;
      const now = Date.now();
      const senderKeys = new Set<string>();
      const validIncoming = (data.incoming ?? [])
        .map(raw => normalizeChallenge(raw, data.serverTimestampMs))
        .filter((x): x is IncomingChallengeItem => x !== null && Date.parse(x.expiresAt) > now)
        .filter(x => { const key = x.challengerId || x.id; if (senderKeys.has(key)) return false; senderKeys.add(key); return true; });
      pendingBySenderRef.current = new Map(validIncoming.map(item => [item.challengerId || item.id, item]));
      setIncomingChallenges(validIncoming);
      setOutgoingChallenges((data.outgoing ?? []).map(raw => ({ ...raw, expiresAt: localExpiry(raw, data.serverTimestampMs) })));
      setChallengeStatus('ready');
      for (const item of validIncoming) {
        if (!seenChallengeIdsRef.current.has(item.id)) {
          seenChallengeIdsRef.current.add(item.id);
          if (challengePopupsRef.current) setPopupQueue((prev) => (prev.includes(item.id) ? prev : [...prev, item.id].slice(-5)));
        }
      }
      // Reconcile missed friend:challenge_accepted event (e.g., PC woken from sleep/reload!)
      const accepted = (data.recentlyAccepted ?? []).find(
        (r) => r?.match?.id && (r.match.status === 'waiting_for_players' || r.match.status === 'active'),
      );
      if (accepted?.match?.id && accepted.match.status === 'waiting_for_players') {
        navigateToMatchOnce(String(accepted.match.id), accepted.match);
      }
    } catch {
      if (current()) setChallengeStatus('error');
    }
  }, [viewer, navigateToMatchOnce]);

  // Periodically prune expired incoming challenges client-side every 1s (zero network!)
  useEffect(() => {
    if (incomingChallenges.length === 0 && outgoingChallenges.length === 0) return;
    const t = setInterval(() => {
      const now = Date.now();
      setOutgoingChallenges((prev) => prev.filter((c) => Date.parse(c.expiresAt) > now));
      setIncomingChallenges((prev) => {
        const next = prev.filter((c) => Date.parse(c.expiresAt) > now);
        if (next.length !== prev.length) {
          const validIds = new Set(next.map((c) => c.id));
          setPopupQueue((q) => q.filter((id) => validIds.has(id)));
        }
        return next;
      });
    }, 1000);
    return () => clearInterval(t);
  }, [incomingChallenges.length, outgoingChallenges.length]);

  useEffect(() => {
    const token = getStoredToken();
    if (!user || !token) {
      setSocket(null);
      setConnected(false);
      pendingBySenderRef.current.clear();
      seenChallengeIdsRef.current.clear();
      setIncomingChallenges([]);
      setOutgoingChallenges([]);
      setPopupQueue([]);
      return;
    }

    const s = io(API_BASE_URL, {
      auth: { token },
      transports: ['websocket', 'polling'],
      reconnection: true,
    });
    setSocket(s);

    const onConnect = () => {
      setConnected(true);
      void refreshChallenges();
    };
    const onDisconnect = () => setConnected(false);
    const onChallenge = (payload: any) => { if (viewerRef.current === viewer) enqueueChallenge(payload); };
    const onAccepted = (payload: any) => {
      if(viewerRef.current !== viewer) return;
      if (payload?.challengeId) removeChallenge(String(payload.challengeId));
      const matchId = payload?.matchId ?? payload?.match?.id;
      if (matchId) {
        if (Number(payload?.match?.initialSeconds ?? payload?.initialSeconds ?? 0) >= 600) {
          try { localStorage.setItem(ACTIVE_MATCH_KEY, String(matchId)); } catch {}
        }
        navigateToMatchOnce(String(matchId), payload?.match ?? payload);
      }
    };
    const onDeclined = (payload: any) => {
      if(viewerRef.current !== viewer) return;
      if (payload?.challengeId) removeChallenge(String(payload.challengeId));
      setLastNotice(payload?.status === 'cancelled' ? 'Challenge cancelled.' : 'Challenge declined.');
    };
    const onExpired = (payload: any) => {
      if(viewerRef.current !== viewer) return;
      if (payload?.challengeId) removeChallenge(String(payload.challengeId));
    };
    const onAborted = (payload: any) => {
      if(viewerRef.current !== viewer) return;
      const mid = payload?.matchId ?? payload?.id;
      if (mid) {
        setLastAbortedMatchId(String(mid));
        setLastAbortedMatchReason(payload?.terminationReason ?? 'aborted');
        try {
          if (localStorage.getItem(ACTIVE_MATCH_KEY) === mid) {
            localStorage.removeItem(ACTIVE_MATCH_KEY);
          }
        } catch {}
      }
      setLastNotice(payload?.abortWarning || formatTerminationReason(payload?.terminationReason, 'aborted'));
    };

    s.on('connect', onConnect);
    s.on('disconnect', onDisconnect);
    s.on('friend:challenge', onChallenge);
    s.on('friend:challenge_accepted', onAccepted);
    s.on('friend:challenge_declined', onDeclined);
    s.on('friend:challenge_expired', onExpired);
    s.on('match:aborted', onAborted);

    return () => {
      s.off('connect', onConnect);
      s.off('disconnect', onDisconnect);
      s.off('friend:challenge', onChallenge);
      s.off('friend:challenge_accepted', onAccepted);
      s.off('friend:challenge_declined', onDeclined);
      s.off('friend:challenge_expired', onExpired);
      s.off('match:aborted', onAborted);
      s.disconnect();
      setSocket(null);
      setConnected(false);
    };
  }, [viewer, authToken, enqueueChallenge, removeChallenge, refreshChallenges, navigateToMatchOnce]);

  // Opportunistic silent background review pass when signed in & idle (zero "Process Now" needed!)
  useEffect(() => {
    if (!user || isInActiveGame || !prefs.reviewAutoStart) return;
    let cancelled = false;
    const pass = () => void runSilentBackgroundReviewPass({
      isInActiveGame, autoStart: prefs.reviewAutoStart,
      isCancelled: () => cancelled || document.hidden,
    });
    const t = setTimeout(pass, 8000);
    const retry = setInterval(pass, 30_000);
    return () => { cancelled = true; clearTimeout(t); clearInterval(retry); };
  }, [user, isInActiveGame, prefs.reviewAutoStart]);

  const dismissPopup = useCallback((challengeId: string) => {
    setPopupQueue((prev) => prev.filter((id) => id !== challengeId));
  }, []);

  const respondChallenge = useCallback(async (challengeId: string, accept: boolean, mode: 'ranked' | 'casual' = 'casual') => {
    const owner = viewerRef.current;
    try {
      const res = await apiRequest<{ match?: { id?: string } }>(`/api/v1/friends/challenges/${challengeId}/respond`, {
        method: 'POST',
        body: accept ? { accept, mode } : { accept },
      });
      if (viewerRef.current !== owner) return;
      removeChallenge(challengeId);
      if (accept && res?.match?.id) {
        if (Number((res.match as any).initialSeconds ?? 0) >= 600) {
          try { localStorage.setItem(ACTIVE_MATCH_KEY, String(res.match.id)); } catch {}
        }
        navigateToMatchOnce(String(res.match.id), res.match);
      }
    } catch (err: any) {
      if (viewerRef.current !== owner) return;
      setLastNotice(err?.message ?? 'Could not respond. Please retry.');
      void refreshChallenges();
    }
  }, [removeChallenge, navigateToMatchOnce, refreshChallenges]);

  const activePopup = useMemo(() => {
    if (!challengePopupsEnabled || isInActiveGame || !viewerCurrent) return null;
    for (const id of popupQueue) {
      const found = incomingChallenges.find((c) => c.id === id);
      if (found && Date.parse(found.expiresAt) > Date.now()) return found;
    }
    return null;
  }, [challengePopupsEnabled, isInActiveGame, popupQueue, incomingChallenges, viewerCurrent]);

  const value = useMemo<RealtimeContextValue>(() => ({
    socket,
    connected,
    incomingChallenges: viewerCurrent ? incomingChallenges : [],
    outgoingChallenges: viewerCurrent ? outgoingChallenges : [],
    challengeBadgeCount: viewerCurrent ? incomingChallenges.length : 0,
    challengeStatus: viewerCurrent ? challengeStatus : 'idle',
    isInActiveGame,
    setIsInActiveGame,
    lastNotice,
    clearLastNotice,
    dismissPopup,
    activePopup,
    respondChallenge,
    refreshChallenges,
    lastAbortedMatchId,
    lastAbortedMatchReason,
    clearLastAbortedMatchId: () => { setLastAbortedMatchId(null); setLastAbortedMatchReason(null); },
  }), [
    socket,
    connected,
    incomingChallenges,
    outgoingChallenges,
    challengeStatus, viewerCurrent,
    isInActiveGame,
    lastNotice, clearLastNotice,
    dismissPopup,
    activePopup,
    respondChallenge,
    refreshChallenges,
    lastAbortedMatchId,
    lastAbortedMatchReason,
  ]);

  return <RealtimeContext.Provider value={value}>{children}</RealtimeContext.Provider>;
};

export function useRealtime() {
  return useContext(RealtimeContext);
}
