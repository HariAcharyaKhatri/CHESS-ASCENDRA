import { COUNTRY_NAMES } from '../data/countries';

/**
 * Privacy-preserving country suggestion from browser locale ONLY.
 * Never requests GPS permission, never infers nationality from names,
 * and always allows the user to confirm, change, or decline.
 */
export function suggestCountryFromLocale(): { code: string; name: string } | null {
  try {
    const candidates = [
      ...(Array.isArray(navigator.languages) ? navigator.languages : []),
      navigator.language,
      Intl.DateTimeFormat().resolvedOptions().locale,
    ].filter(Boolean) as string[];

    for (const tag of candidates) {
      const m = tag.match(/[-_]([A-Za-z]{2})\b/);
      if (m) {
        const cc = m[1].toUpperCase();
        if (cc !== 'UN' && COUNTRY_NAMES[cc]) {
          return { code: cc, name: COUNTRY_NAMES[cc] };
        }
      }
    }
  } catch {
    // ignore
  }
  return null;
}
