import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

export interface LegalDocumentDefinition {
  id: string;
  docType: string;
  version: string;
  title: string;
  language: string;
  publicationStatus: 'draft' | 'published' | 'archived';
  requiresMandatoryAcceptanceWhenPublished: boolean;
  materialChange: boolean;
  effectiveDate: string | null;
  summary: string;
  contentMarkdown: string;
  contentHash: string;
}

export interface LegalAcceptanceRecord {
  id: string;
  userId: string;
  documentId: string;
  docType: string;
  version: string;
  contentHash: string;
  acceptedAt: string;
  clientPlatform: 'android' | 'web' | 'api';
  appVersion: string | null;
}

export interface AccountDeletionRequestRecord {
  id: string;
  userId: string;
  status: 'pending' | 'completed' | 'cancelled';
  reason: string | null;
  anonymizedLabel: string;
  requestedAt: string;
  completedAt: string | null;
}

export interface LegalCatalog {
  schemaVersion: string;
  documentsVersion: string;
  language: string;
  pendingOwnerConfirmations: string[];
  documents: LegalDocumentDefinition[];
}

export const PILOT_AI_HANDLES: readonly string[] = [
  'ai_0048', // Anna Weber (810, rank 179)
  'ai_0052', // Oscar Lindberg (1200, rank 139)
  'ai_0186', // Omar Tiwari (1600, rank 98)
  'ai_0017', // Ananya Singh (2000, rank 57)
  'ai_0086', // Gaurav Khanna (2400, rank 15)
];

function computeHash(markdown: string): string {
  return crypto.createHash('sha256').update(markdown.trim(), 'utf-8').digest('hex');
}

function resolveLegalFile(): string {
  const candidates = [
    process.env.CONFIG_DIR ? path.join(process.env.CONFIG_DIR, 'legal_documents.v1.json') : '',
    path.resolve(process.cwd(), '../config/legal_documents.v1.json'),
    path.resolve(process.cwd(), 'config/legal_documents.v1.json'),
    path.resolve(__dirname, '../../../../config/legal_documents.v1.json'),
  ].filter(Boolean);
  for (const fp of candidates) {
    if (fs.existsSync(fp)) return fp;
  }
  throw new Error('Unable to locate config/legal_documents.v1.json');
}

let cachedCatalog: LegalCatalog | null = null;

export function loadLegalCatalog(): LegalCatalog {
  if (cachedCatalog) return cachedCatalog;
  const raw = JSON.parse(fs.readFileSync(resolveLegalFile(), 'utf-8')) as {
    schemaVersion: string;
    documentsVersion: string;
    language: string;
    pendingOwnerConfirmations: string[];
    documents: Array<Omit<LegalDocumentDefinition, 'contentHash'>>;
  };
  cachedCatalog = {
    ...raw,
    documents: raw.documents.map((d) => ({
      ...d,
      contentHash: computeHash(d.contentMarkdown),
    })),
  };
  return cachedCatalog;
}
