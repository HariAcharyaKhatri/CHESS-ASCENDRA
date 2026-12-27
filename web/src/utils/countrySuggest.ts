import { COUNTRY_NAMES } from '../data/countries';

/** A region explicitly present in the device/browser locale is a suggestion,
 * not a physical location or a nationality. Never consult network/GPS data,
 * guess from the language, or maximize a regionless locale.
 */
export function countryFromLocaleTag(tag?: string | null): { code: string; name: string } | null {
  if (!tag) return null;
  try {
    const code = new Intl.Locale(tag.replace(/_/g, '-')).region?.toUpperCase();
    if (!code || code === 'UN' || !Object.hasOwn(COUNTRY_NAMES, code)) return null;
    return { code, name: COUNTRY_NAMES[code] };
  } catch { return null; }
}

export function suggestCountryFromLocale(): { code: string; name: string } | null {
  try {
    // Browser.language is the user's primary preference. Avoid using another
    // unrelated secondary language as a substitute for an unknown region.
    return countryFromLocaleTag(navigator.language || navigator.languages?.[0]);
  } catch { return null; }
}
