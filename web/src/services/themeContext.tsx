import React, { createContext, useCallback, useContext, useEffect, useState } from 'react';
import { apiRequest } from './api';
import { useAuth } from './authContext';
import { hydrateGameplayPrefs } from '../utils/gameplayPrefs';
import { soundService } from './soundService';
import {
  DEFAULT_UI_PREFS,
  applyThemeToDocument,
  loadUiPrefs,
  normalizeUiPrefs,
  saveUiPrefsLocal,
  type UserUiPreferences,
} from '../utils/themeSystem';

interface ThemeContextValue {
  prefs: UserUiPreferences;
  draftPrefs: UserUiPreferences | null;
  activePrefs: UserUiPreferences;
  setDraftPatch: (patch: Partial<UserUiPreferences>) => void;
  applyDraft: () => Promise<void>;
  cancelDraft: () => void;
  updateImmediate: (patch: Partial<UserUiPreferences>) => Promise<void>;
  resetToDefault: () => Promise<void>;
}

const ThemeContext = createContext<ThemeContextValue | null>(null);

export const ThemeProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const { user } = useAuth();
  const [prefs, setPrefs] = useState<UserUiPreferences>(() => {
    const initial = loadUiPrefs();
    applyThemeToDocument(initial);
    soundService.setPack(initial.soundPack);
    return initial;
  });
  const [draftPrefs, setDraftPrefs] = useState<UserUiPreferences | null>(null);

  const activePrefs = draftPrefs ?? prefs;

  // Apply live preview (or saved prefs) immediately to DOM root.
  useEffect(() => {
    applyThemeToDocument(activePrefs);
    soundService.setPack(activePrefs.soundPack);
  }, [activePrefs]);

  // Hydrate account-level preferences on sign-in and subsequent server sync.
  useEffect(() => {
    if (!user) return;
    const serverPrefs = (user.profile as { preferences?: Partial<UserUiPreferences> }).preferences;
    hydrateGameplayPrefs(user.profile.preferences);
    if (serverPrefs && Object.keys(serverPrefs).length > 0) {
      const merged = normalizeUiPrefs({ ...loadUiPrefs(), ...serverPrefs });
      setPrefs(merged);
      saveUiPrefsLocal(merged);
    }
  }, [user?.id, user?.profile.preferences]);

  const persistServer = useCallback(async (patch: Partial<UserUiPreferences>) => {
    if (!user) return;
    try {
      await apiRequest('/api/v1/profiles/me/preferences', {
        method: 'PUT',
        body: patch,
      });
    } catch {
      // Keep local preference applied even when temporarily offline.
    }
  }, [user]);

  const setDraftPatch = useCallback((patch: Partial<UserUiPreferences>) => {
    setDraftPrefs((prev) => normalizeUiPrefs({ ...(prev ?? prefs), ...patch }));
  }, [prefs]);

  const applyDraft = useCallback(async () => {
    if (!draftPrefs) return;
    const committed = normalizeUiPrefs(draftPrefs);
    setPrefs(committed);
    saveUiPrefsLocal(committed);
    setDraftPrefs(null);
    await persistServer(committed);
  }, [draftPrefs, persistServer]);

  const cancelDraft = useCallback(() => {
    setDraftPrefs(null);
  }, []);

  const updateImmediate = useCallback(async (patch: Partial<UserUiPreferences>) => {
    const next = normalizeUiPrefs({ ...prefs, ...patch });
    setPrefs(next);
    saveUiPrefsLocal(next);
    if (draftPrefs) setDraftPrefs(normalizeUiPrefs({ ...draftPrefs, ...patch }));
    await persistServer(patch);
  }, [prefs, draftPrefs, persistServer]);

  const resetToDefault = useCallback(async () => {
    const def = { ...DEFAULT_UI_PREFS };
    setPrefs(def);
    setDraftPrefs(null);
    saveUiPrefsLocal(def);
    await persistServer(def);
  }, [persistServer]);

  return (
    <ThemeContext.Provider
      value={{
        prefs,
        draftPrefs,
        activePrefs,
        setDraftPatch,
        applyDraft,
        cancelDraft,
        updateImmediate,
        resetToDefault,
      }}
    >
      {children}
    </ThemeContext.Provider>
  );
};

export function useThemePrefs(): ThemeContextValue {
  const ctx = useContext(ThemeContext);
  if (!ctx) throw new Error('useThemePrefs must be used inside ThemeProvider');
  return ctx;
}
