// Reuse the Android Kingdom asset pack; Vite emits hashed static URLs.
// Only artwork actually shown by a screen is downloaded by the browser.
const avatars = import.meta.glob('../../../app/assets/chess/armies/kingdoms_v1/avatars/*.png', { eager: true, query: '?url', import: 'default' }) as Record<string, string>;
const sheets = import.meta.glob('../../../app/assets/chess/armies/kingdoms_v1/sheets/*.webp', { eager: true, query: '?url', import: 'default' }) as Record<string, string>;
export function kingdomAvatar(armyId?: string | null) {
  return armyId ? avatars[`../../../app/assets/chess/armies/kingdoms_v1/avatars/${armyId}.png`] : undefined;
}
export function kingdomSheet(armyId?: string | null) {
  return armyId ? sheets[`../../../app/assets/chess/armies/kingdoms_v1/sheets/${armyId}.webp`] : undefined;
}
