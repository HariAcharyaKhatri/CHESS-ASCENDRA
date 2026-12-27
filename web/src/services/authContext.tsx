import React, { createContext, useCallback, useContext, useEffect, useRef, useState } from 'react';
import type { RatedCategory, CategoryRating, CategoryStats } from '../chess/timeCategory';
import { ApiError, apiRequest, getStoredToken, setStoredToken, TOKEN_KEY } from './api';

export interface UserSummary {
  id: string;
  playerCode: string;
  username: string;
  email: string | null;
  isGuest: boolean;
  role: string;
  status: string;
  createdAt?: string;
  profile: {
    displayName: string;
    totalXp: number;
    playerLevel: number;
    apBalance: number;
    puzzleRating: number;
    highestDefeatedBotElo: number;
    equippedArmyId: string;
    countryCode: string;
    countryFlag: string;
    favoriteOpening: string;
    preferredTheme: string;
    bio?: string;
    avatarVersion?: number;
    preferences?: Record<string, unknown>;
    privacySettings: { showCountry: boolean; showRecentGames: boolean; allowChallenges: boolean };
  };
  ratings: Partial<Record<RatedCategory | 'overall', CategoryRating>>;
  competitiveStatsByCategory?: Partial<Record<RatedCategory, CategoryStats>>;
  highestRatings?: Partial<Record<RatedCategory, number>>;
  competitiveStats?: CategoryStats;
  onlineStats?: CategoryStats;
  onlineStatsByCategory?: Partial<Record<RatedCategory, CategoryStats>>;
  sideStats?: Partial<Record<'white' | 'black', CategoryStats>>;
  onlineProgression: {
    totalRecordedGames: number;
    verifiedRankedGames: number;
    verifiedRankedWins: number;
    draws: number;
    losses: number;
  };
  ownedArmyIds: string[];
}

interface AuthCtx {
  user: UserSummary | null;
  token: string | null;
  loading: boolean;
  sessionError: string | null;
  refreshUser: () => Promise<void>;
  confirmAvatarVersion: (ownerId: string, expectedToken: string | null, version: number) => boolean;
  setSession: (token: string, user: UserSummary) => void;
  logout: () => void;
}

const AuthContext = createContext<AuthCtx>({
  user: null,
  token: null,
  loading: false,
  sessionError: null,
  refreshUser: async () => {},
  confirmAvatarVersion: () => false,
  setSession: () => {},
  logout: () => {},
});

export const AuthProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [token, setToken] = useState<string | null>(() => getStoredToken());
  const [user, setUser] = useState<UserSummary | null>(null);
  const [loading, setLoading] = useState<boolean>(() => Boolean(getStoredToken()));

  const [sessionError, setSessionError] = useState<string | null>(null);
  // A response may arrive after logout, login as another account, or a newer refresh.
  const generation = useRef(0);
  const sessionToken = useRef(token);

  const refreshUser = useCallback(async () => {
    const requestGeneration = ++generation.current;
    const tok = getStoredToken();
    if (sessionToken.current !== tok) {
      sessionToken.current = tok;
      setToken(tok);
      setUser(null);
    }
    const isCurrent = () => generation.current === requestGeneration && getStoredToken() === tok;
    setSessionError(null);
    if (!tok) {
      setUser(null);
      setToken(null);
      setLoading(false);
      return;
    }
    setLoading(true);
    try {
      const data = await apiRequest<{ user: UserSummary }>('/api/v1/auth/me');
      if (!isCurrent()) return;
      const summary = data.user ?? (data as unknown as UserSummary);
      if (!summary?.id || !summary.profile || !summary.ratings) throw new Error('Incomplete account response');
      setToken(tok);
      setUser(summary);
      setSessionError(null);
    } catch (err) {
      if (!isCurrent()) return;
      // /auth/me returns 401 for missing, invalid, expired, revoked, or deleted
      // sessions. A timeout, 5xx, rate limit, bad payload or generic 403 does
      // not prove that a valid session was revoked.
      if (err instanceof ApiError && err.status === 401) {
        sessionToken.current = null;
        setStoredToken(null);
        setToken(null);
        setUser(null);
        setSessionError(null);
        setLoading(false);
      } else {
        setSessionError('Could not verify your session. Your sign-in is saved; retry when the connection is available.');
      }
    } finally {
      if (isCurrent()) setLoading(false);
    }
  }, []);

  useEffect(() => {
    void refreshUser();
    const onStorage = (event: StorageEvent) => {
      if (event.key === TOKEN_KEY || event.key === null) void refreshUser();
    };
    const onFocus = () => {
      if (document.visibilityState === 'visible' && getStoredToken()) void refreshUser();
    };
    window.addEventListener('storage', onStorage);
    window.addEventListener('focus', onFocus);
    return () => { generation.current += 1; window.removeEventListener('storage', onStorage); window.removeEventListener('focus', onFocus); };
  }, [refreshUser]);

  const setSession = useCallback((newToken: string, newUser: UserSummary) => {
    generation.current += 1;
    sessionToken.current = newToken;
    setStoredToken(newToken);
    setToken(newToken);
    setUser(newUser);
    setSessionError(null);
    setLoading(false);
  }, []);

  const confirmAvatarVersion = useCallback((ownerId: string, expectedToken: string | null, version: number) => {
    if (!expectedToken || sessionToken.current !== expectedToken || getStoredToken() !== expectedToken ||
        !Number.isInteger(version) || version < 0) return false;
    // Ignore any refresh started before the confirmed upload/delete response.
    generation.current += 1;
    setUser(current => current?.id === ownerId ? { ...current, profile: { ...current.profile, avatarVersion: version }} : current);
    setLoading(false);
    return true;
  }, []);

  const logout = useCallback(() => {
    generation.current += 1;
    sessionToken.current = null;
    setStoredToken(null);
    setToken(null);
    setUser(null);
    setSessionError(null);
    setLoading(false);
  }, []);

  return (
    <AuthContext.Provider value={{ user, token, loading, sessionError, refreshUser, confirmAvatarVersion, setSession, logout }}>
      {children}
    </AuthContext.Provider>
  );
};

export const useAuth = () => useContext(AuthContext);
