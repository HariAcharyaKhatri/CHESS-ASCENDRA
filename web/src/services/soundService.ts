import { type SoundPackId } from '../utils/themeSystem';

// Lightweight synthesized Web Audio chess cues (zero extra asset downloads, user-mutable).
const MUTE_KEY = 'ascendra_web_muted';
export const SOUND_PREFS_EVENT = 'ascendra:sound-preference';
const PACK_KEY = 'ascendra_web_sound_pack';

class WebSoundService {
  private ctx: AudioContext | null = null;

  isMuted(): boolean {
    try { return localStorage.getItem(MUTE_KEY) === '1'; } catch { return false; }
  }

  setMuted(muted: boolean): void {
    try { localStorage.setItem(MUTE_KEY, muted ? '1' : '0'); window.dispatchEvent(new CustomEvent(SOUND_PREFS_EVENT)); } catch {}
  }

  getPack(): SoundPackId {
    try {
      const v = localStorage.getItem(PACK_KEY);
      if (v === 'wood' || v === 'soft' || v === 'silent') return v;
      return 'classic';
    } catch {
      return 'classic';
    }
  }

  setPack(pack: SoundPackId): void {
    try { localStorage.setItem(PACK_KEY, pack); window.dispatchEvent(new CustomEvent(SOUND_PREFS_EVENT)); } catch {}
  }

  private ensureCtx(): AudioContext | null {
    if (this.isMuted() || this.getPack() === 'silent' || typeof window === 'undefined') return null;
    try {
      if (!this.ctx) {
        const Ctx = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
        if (!Ctx) return null;
        this.ctx = new Ctx();
      }
      if (this.ctx.state === 'suspended') void this.ctx.resume();
      return this.ctx;
    } catch {
      return null;
    }
  }

  private tone(freq: number, durMs: number, type: OscillatorType = 'triangle', gainPeak = 0.08, delayMs = 0) {
    const ctx = this.ensureCtx();
    if (!ctx) return;
    const now = ctx.currentTime + delayMs / 1000;
    const osc = ctx.createOscillator();
    const gain = ctx.createGain();
    osc.type = type;
    osc.frequency.setValueAtTime(freq, now);
    gain.gain.setValueAtTime(0.0001, now);
    gain.gain.exponentialRampToValueAtTime(gainPeak, now + 0.01);
    gain.gain.exponentialRampToValueAtTime(0.0001, now + durMs / 1000);
    osc.connect(gain);
    gain.connect(ctx.destination);
    osc.start(now);
    osc.stop(now + durMs / 1000 + 0.02);
  }

  playMove() {
    const p = this.getPack();
    if (p === 'wood') { this.tone(210, 60, 'sine', 0.11); this.tone(140, 45, 'triangle', 0.06, 8); }
    else if (p === 'soft') { this.tone(320, 45, 'sine', 0.045); }
    else { this.tone(360, 55, 'triangle', 0.07); }
  }
  playCapture() {
    const p = this.getPack();
    if (p === 'wood') { this.tone(175, 85, 'triangle', 0.12); this.tone(120, 60, 'sine', 0.08, 18); }
    else if (p === 'soft') { this.tone(260, 65, 'sine', 0.06); }
    else { this.tone(240, 75, 'sawtooth', 0.08); this.tone(180, 60, 'triangle', 0.06, 25); }
  }
  playLowTime() { this.tone(540, 65, 'sine', 0.055, 0); this.tone(540, 65, 'sine', 0.055, 100); }
  playCastle() { this.tone(340, 50, 'triangle', 0.07); this.tone(440, 60, 'triangle', 0.07, 70); }
  playCheck() { this.tone(620, 95, 'sine', 0.09); this.tone(760, 95, 'sine', 0.06, 75); }
  playGameEnd() {
    this.tone(440, 120, 'triangle', 0.08, 0);
    this.tone(554, 140, 'triangle', 0.08, 100);
    this.tone(659, 220, 'triangle', 0.08, 210);
  }
}

export const soundService = new WebSoundService();
