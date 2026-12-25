import React, { createContext, useCallback, useContext, useEffect, useState } from 'react';
import { apiRequest, getStoredToken, setStoredToken } from './api';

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
    aiPracticeRatings?: Record<string, { rating: number; rd: number; gamesPlayed: number; provisional: boolean }>;
  };
  ratings: Record<'bullet' | 'blitz' | 'rapid' | 'classical', { rating: number; rd: number; gamesPlayed: number; provisional: boolean }>;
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
  refreshUser: () => Promise<void>;
  setSession: (token: string, user: UserSummary) => void;
  logout: () => void;
}

const AuthContext = createContext<AuthCtx>({
  user: null,
  token: null,
  loading: false,
  refreshUser: async () => {},
  setSession: () => {},
  logout: () => {},
});

export const AuthProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [token, setToken] = useState<string | null>(() => getStoredToken());
  const [user, setUser] = useState<UserSummary | null>(null);
  const [loading, setLoading] = useState<boolean>(() => Boolean(getStoredToken()));

  const refreshUser = useCallback(async () => {
    const tok = getStoredToken();
    if (!tok) {
      setUser(null);
      setToken(null);
      setLoading(false);
      return;
    }
    try {
      const data = await apiRequest<{ user: UserSummary }>('/api/v1/auth/me');
      setToken(tok);
      setUser(data.user ?? (data as unknown as UserSummary));
    } catch {
      // Clear stale/revoked session cleanly (e.g. after password change or deletion).
      setStoredToken(null);
      setToken(null);
      setUser(null);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void refreshUser();
  }, [refreshUser]);

  const setSession = useCallback((newToken: string, newUser: UserSummary) => {
    setStoredToken(newToken);
    setToken(newToken);
    setUser(newUser);
  }, []);

  const logout = useCallback(() => {
    setStoredToken(null);
    setToken(null);
    setUser(null);
  }, []);

  return (
    <AuthContext.Provider value={{ user, token, loading, refreshUser, setSession, logout }}>
      {children}
    </AuthContext.Provider>
  );
};

export const useAuth = () => useContext(AuthContext);
