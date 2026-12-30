export interface LegalDoc {
  id: string;
  docType: string;
  version: string;
  title: string;
  publicationStatus: 'draft' | 'published' | 'archived';
  effectiveDate: string | null;
  summary: string;
  contentMarkdown: string;
  contentHash?: string;
}

interface LegalCatalog {
  documents: LegalDoc[];
  pendingOwnerConfirmations: string[];
}

function readCatalog(value: unknown): LegalCatalog | null {
  if (!value || typeof value !== 'object') return null;
  const raw = value as Record<string, unknown>;
  if (!Array.isArray(raw.documents)) return null;
  const documents = raw.documents.filter((v): v is LegalDoc => {
    if (!v || typeof v !== 'object') return false;
    return ['id', 'docType', 'version', 'title', 'contentMarkdown'].every(
      key => typeof v[key] === 'string' && v[key].trim().length > 0,
    ) && ['draft', 'published', 'archived'].includes(v.publicationStatus);
  });
  if (!documents.length) return null;
  return {
    documents,
    pendingOwnerConfirmations: Array.isArray(raw.pendingOwnerConfirmations)
      ? raw.pendingOwnerConfirmations.filter((v): v is string => typeof v === 'string')
      : [],
  };
}

/** A bundled snapshot is readable offline, never a claim of current policy. */
export async function loadLegalCatalog(fetchCurrent: () => Promise<unknown>, bundled: unknown) {
  try {
    const current = readCatalog(await fetchCurrent());
    if (current) return { ...current, source: 'server' as const };
  } catch { /* Explicitly fall back to the packaged snapshot. */ }
  const fallback = readCatalog(bundled);
  if (fallback) return { ...fallback, source: 'bundled' as const };
  throw new Error('Legal documents are unavailable. Please try again.');
}
