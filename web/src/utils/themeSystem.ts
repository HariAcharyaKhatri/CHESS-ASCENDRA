export type AppThemeId =
  | 'obsidian_emerald'
  | 'classic_olive'
  | 'midnight_blue'
  | 'royal_gold'
  | 'graphite'
  | 'ivory_light';

export type BoardThemeId =
  | 'ascendra_sage'
  | 'classic_olive'
  | 'walnut_wood'
  | 'icy_sea'
  | 'midnight_slate'
  | 'royal_parchment';

export type SoundPackId = 'classic' | 'wood' | 'soft' | 'silent';

export interface AppThemeDef {
  id: AppThemeId;
  name: string;
  description: string;
  isLight: boolean;
  bg: string;
  nav: string;
  surface: string;
  elevated: string;
  secondary: string;
  hover: string;
  primary: string;
  primaryHover: string;
  accent: string;
  gold: string;
  text: string;
  textSecondary: string;
  muted: string;
  border: string;
  onPrimary: string;
}

export const APP_THEMES: AppThemeDef[] = [
  {
    id: 'obsidian_emerald',
    name: 'Obsidian Emerald',
    description: 'Deep obsidian with vibrant emerald and restrained royal gold.',
    isLight: false,
    bg: '#081419',
    nav: '#051015',
    surface: '#112329',
    elevated: '#193139',
    secondary: '#172C32',
    hover: '#21414A',
    primary: '#18B981',
    primaryHover: '#32CF99',
    accent: '#62E5AD',
    gold: '#D9B76C',
    text: '#F2F7F5',
    textSecondary: '#B8C9CC',
    muted: '#93A9AE',
    border: '#2D4851',
    onPrimary: '#081419',
  },
  {
    id: 'classic_olive',
    name: 'Classic Olive',
    description: 'Warm espresso-charcoal with tournament olive.',
    isLight: false,
    bg: '#302E2B',
    nav: '#262522',
    surface: '#262421',
    elevated: '#3C3A36',
    secondary: '#35332F',
    hover: '#47443E',
    primary: '#81B64C',
    primaryHover: '#8EC456',
    accent: '#9FD16B',
    gold: '#E3B341',
    text: '#F5F3EF',
    textSecondary: '#BEB9B1',
    muted: '#938E86',
    border: '#4A4741',
    onPrimary: '#141B0D',
  },
  {
    id: 'midnight_blue',
    name: 'Midnight Blue',
    description: 'Crisp navy surfaces with restrained cobalt.',
    isLight: false,
    bg: '#111827',
    nav: '#0B1120',
    surface: '#1A2438',
    elevated: '#25334F',
    secondary: '#1F2C45',
    hover: '#2E3F60',
    primary: '#3B82F6',
    primaryHover: '#4F92FF',
    accent: '#7AB2FF',
    gold: '#E7BD76',
    text: '#F1F5FB',
    textSecondary: '#A3B3CC',
    muted: '#788AA8',
    border: '#334466',
    onPrimary: '#FFFFFF',
  },
  {
    id: 'royal_gold',
    name: 'Royal Gold',
    description: 'Obsidian bronze paired with antique royal gold.',
    isLight: false,
    bg: '#181613',
    nav: '#110F0D',
    surface: '#24201A',
    elevated: '#322C23',
    secondary: '#2B261E',
    hover: '#3E362B',
    primary: '#B58A32',
    primaryHover: '#C89B3F',
    accent: '#E3BE6A',
    gold: '#F0CE7D',
    text: '#F7F2E8',
    textSecondary: '#C2B7A3',
    muted: '#948977',
    border: '#4A4131',
    onPrimary: '#181308',
  },
  {
    id: 'graphite',
    name: 'Graphite',
    description: 'Neutral steel slate for distraction-free focus.',
    isLight: false,
    bg: '#1C1E21',
    nav: '#141618',
    surface: '#26292E',
    elevated: '#32363D',
    secondary: '#2C3036',
    hover: '#3C414A',
    primary: '#5C6F82',
    primaryHover: '#6B8095',
    accent: '#90A8BF',
    gold: '#DEC07C',
    text: '#F2F3F5',
    textSecondary: '#B0B6BF',
    muted: '#858C96',
    border: '#434952',
    onPrimary: '#F8FAFC',
  },
  {
    id: 'ivory_light',
    name: 'Ivory Light',
    description: 'High-readability daylight ivory with forest green.',
    isLight: true,
    bg: '#F3F1EC',
    nav: '#E9E6DE',
    surface: '#FFFFFF',
    elevated: '#F4F2ED',
    secondary: '#ECE9E2',
    hover: '#E2DED5',
    primary: '#3C7A57',
    primaryHover: '#458A63',
    accent: '#2D6646',
    gold: '#9A6E1C',
    text: '#1D2125',
    textSecondary: '#4E565E',
    muted: '#6E7780',
    border: '#CFCAC0',
    onPrimary: '#FFFFFF',
  },
];

export interface BoardThemeDef {
  id: BoardThemeId;
  name: string;
  light: string;
  dark: string;
  coordOnLight: string;
  coordOnDark: string;
}

export const BOARD_THEMES: BoardThemeDef[] = [
  { id: 'ascendra_sage', name: 'Ascendra Sage', light: '#DCE5D8', dark: '#5D816B', coordOnLight: '#3A5445', coordOnDark: '#E8F1E4' },
  { id: 'classic_olive', name: 'Olive Tournament', light: '#EBECD0', dark: '#779556', coordOnLight: '#4C6432', coordOnDark: '#F4F5E2' },
  { id: 'walnut_wood', name: 'Walnut Wood', light: '#F0D9B5', dark: '#B58863', coordOnLight: '#735032', coordOnDark: '#FBF0DD' },
  { id: 'icy_sea', name: 'Icy Sea', light: '#DEE3E6', dark: '#8CA2AD', coordOnLight: '#455D69', coordOnDark: '#F2F6F8' },
  { id: 'midnight_slate', name: 'Midnight Slate', light: '#CBD5E1', dark: '#475569', coordOnLight: '#334155', coordOnDark: '#E2E8F0' },
  { id: 'royal_parchment', name: 'Royal Parchment', light: '#EFE6CF', dark: '#8C7245', coordOnLight: '#5C4827', coordOnDark: '#FAF3E3' },
];

export const SOUND_PACKS: Array<{ id: SoundPackId; name: string; description: string }> = [
  { id: 'classic', name: 'Classic Crisp', description: 'Balanced competitive click & capture cues.' },
  { id: 'wood', name: 'Warm Wood', description: 'Deeper wooden thud inspired by OTB boards.' },
  { id: 'soft', name: 'Soft Minimal', description: 'Quiet sine ticks for calm long games.' },
  { id: 'silent', name: 'Silent', description: 'Disable all move and game-event sounds.' },
];

export interface UserUiPreferences {
  appTheme: AppThemeId;
  boardTheme: BoardThemeId;
  pieceSet: string;
  opponentPieceSet: string;
  soundPack: SoundPackId;
  showCoordinates: boolean;
  showLegalHighlights: boolean;
  animateMoves: boolean;
  animationSpeed: number;
  showPlayerRatings: boolean;
  showRelicBadges: boolean;
  notifyChallenges: boolean;
  notifyFriendRequests: boolean;
  notifyGameOver: boolean;
  notifyLowTime: boolean;
  directMessagesScope: 'everyone' | 'friends' | 'nobody';
  gameChatScope: 'everyone' | 'friends' | 'nobody';
  reviewAutoStart: boolean;
  reviewShowEvalBar: boolean;
  reviewShowBestArrow: boolean;
  highContrast: boolean;
  reducedMotion: boolean;
}

export const DEFAULT_UI_PREFS: UserUiPreferences = {
  appTheme: 'obsidian_emerald',
  boardTheme: 'ascendra_sage',
  pieceSet: 'standard',
  opponentPieceSet: 'standard',
  soundPack: 'classic',
  showCoordinates: true,
  showLegalHighlights: true,
  animateMoves: true,
  animationSpeed: 1.0,
  showPlayerRatings: true,
  showRelicBadges: true,
  notifyChallenges: true,
  notifyFriendRequests: true,
  notifyGameOver: true,
  notifyLowTime: true,
  directMessagesScope: 'friends',
  gameChatScope: 'friends',
  reviewAutoStart: true,
  reviewShowEvalBar: true,
  reviewShowBestArrow: true,
  highContrast: false,
  reducedMotion: false,
};

const STORAGE_KEY = 'ascendra_ui_prefs_v2';

export function getAppThemeDef(id: string | undefined): AppThemeDef {
  return APP_THEMES.find((t) => t.id === id) ?? APP_THEMES[0];
}

export function getBoardThemeDef(id: string | undefined): BoardThemeDef {
  return BOARD_THEMES.find((t) => t.id === id) ?? BOARD_THEMES[0];
}

export function loadUiPrefs(): UserUiPreferences {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    if (!raw) return { ...DEFAULT_UI_PREFS };
    const p = JSON.parse(raw) as Partial<UserUiPreferences>;
    return normalizeUiPrefs(p);
  } catch {
    return { ...DEFAULT_UI_PREFS };
  }
}

export function normalizeUiPrefs(p: Partial<UserUiPreferences> | null | undefined): UserUiPreferences {
  const validApp = APP_THEMES.some((t) => t.id === p?.appTheme) ? (p!.appTheme as AppThemeId) : DEFAULT_UI_PREFS.appTheme;
  const validBoard = BOARD_THEMES.some((t) => t.id === p?.boardTheme) ? (p!.boardTheme as BoardThemeId) : DEFAULT_UI_PREFS.boardTheme;
  const validSound = SOUND_PACKS.some((t) => t.id === p?.soundPack) ? (p!.soundPack as SoundPackId) : DEFAULT_UI_PREFS.soundPack;
  const dm = p?.directMessagesScope === 'everyone' || p?.directMessagesScope === 'nobody' ? p.directMessagesScope : 'friends';
  const gc = p?.gameChatScope === 'everyone' || p?.gameChatScope === 'nobody' ? p.gameChatScope : 'friends';
  return {
    appTheme: validApp,
    boardTheme: validBoard,
    pieceSet: typeof p?.pieceSet === 'string' && p.pieceSet.length > 0 ? p.pieceSet : 'standard',
    opponentPieceSet: typeof p?.opponentPieceSet === 'string' && p.opponentPieceSet.length > 0 ? p.opponentPieceSet : 'standard',
    soundPack: validSound,
    showCoordinates: typeof p?.showCoordinates === 'boolean' ? p.showCoordinates : true,
    showLegalHighlights: typeof p?.showLegalHighlights === 'boolean' ? p.showLegalHighlights : true,
    animateMoves: typeof p?.animateMoves === 'boolean' ? p.animateMoves : true,
    animationSpeed: typeof p?.animationSpeed === 'number' && p.animationSpeed >= 0.5 && p.animationSpeed <= 2.0 ? p.animationSpeed : 1.0,
    showPlayerRatings: typeof p?.showPlayerRatings === 'boolean' ? p.showPlayerRatings : true,
    showRelicBadges: typeof p?.showRelicBadges === 'boolean' ? p.showRelicBadges : true,
    notifyChallenges: typeof p?.notifyChallenges === 'boolean' ? p.notifyChallenges : true,
    notifyFriendRequests: typeof p?.notifyFriendRequests === 'boolean' ? p.notifyFriendRequests : true,
    notifyGameOver: typeof p?.notifyGameOver === 'boolean' ? p.notifyGameOver : true,
    notifyLowTime: typeof p?.notifyLowTime === 'boolean' ? p.notifyLowTime : true,
    directMessagesScope: dm,
    gameChatScope: gc,
    reviewAutoStart: typeof p?.reviewAutoStart === 'boolean' ? p.reviewAutoStart : true,
    reviewShowEvalBar: typeof p?.reviewShowEvalBar === 'boolean' ? p.reviewShowEvalBar : true,
    reviewShowBestArrow: typeof p?.reviewShowBestArrow === 'boolean' ? p.reviewShowBestArrow : true,
    highContrast: Boolean(p?.highContrast),
    reducedMotion: Boolean(p?.reducedMotion),
  };
}

export function saveUiPrefsLocal(prefs: UserUiPreferences): void {
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(prefs));
  } catch {
    // ignore storage errors
  }
}

export function applyThemeToDocument(prefs: Pick<UserUiPreferences, 'appTheme' | 'boardTheme' | 'highContrast' | 'reducedMotion'>): void {
  if (typeof document === 'undefined') return;
  const root = document.documentElement;
  const t = getAppThemeDef(prefs.appTheme);
  const b = getBoardThemeDef(prefs.boardTheme);
  root.setAttribute('data-theme', t.id);
  root.setAttribute('data-board', b.id);
  root.setAttribute('data-contrast', prefs.highContrast ? 'high' : 'normal');
  root.setAttribute('data-motion', prefs.reducedMotion ? 'reduced' : 'normal');
  root.style.colorScheme = t.isLight ? 'light' : 'dark';
  root.style.setProperty('--bg', prefs.highContrast && !t.isLight ? '#000000' : t.bg);
  root.style.setProperty('--sidebar', prefs.highContrast && !t.isLight ? '#050505' : t.nav);
  root.style.setProperty('--surface', prefs.highContrast && !t.isLight ? '#0D0D0D' : t.surface);
  root.style.setProperty('--elevated', prefs.highContrast && !t.isLight ? '#181818' : t.elevated);
  root.style.setProperty('--secondary', prefs.highContrast && !t.isLight ? '#151515' : t.secondary);
  root.style.setProperty('--hover', t.hover);
  root.style.setProperty('--primary', t.primary);
  root.style.setProperty('--primary-hover', t.primaryHover);
  root.style.setProperty('--primary-soft', t.isLight ? 'rgba(60, 122, 87, 0.14)' : `${t.primary}38`);
  root.style.setProperty('--accent', t.accent);
  root.style.setProperty('--gold', t.gold);
  root.style.setProperty('--success', t.accent);
  root.style.setProperty('--danger', t.isLight ? '#9F263B' : '#F19AA1');
  root.style.setProperty('--warning', t.gold);
  root.style.setProperty('--text', prefs.highContrast ? (t.isLight ? '#000000' : '#FFFFFF') : t.text);
  root.style.setProperty('--text-secondary', prefs.highContrast ? (t.isLight ? '#1A1A1A' : '#E8EDF2') : t.textSecondary);
  root.style.setProperty('--muted', t.muted);
  root.style.setProperty('--border', prefs.highContrast ? (t.isLight ? '#000000' : '#FFFFFF') : t.border);
  root.style.setProperty('--border-subtle', t.isLight ? 'rgba(29, 33, 37, 0.12)' : 'rgba(241, 244, 248, 0.11)');
  root.style.setProperty('--on-primary', t.onPrimary);
  root.style.setProperty('--board-light', prefs.highContrast ? '#FFFFFF' : b.light);
  root.style.setProperty('--board-dark', prefs.highContrast ? '#2D4739' : b.dark);
  root.style.setProperty('--coord-light', prefs.highContrast ? '#111111' : b.coordOnLight);
  root.style.setProperty('--coord-dark', prefs.highContrast ? '#FFFFFF' : b.coordOnDark);
}
