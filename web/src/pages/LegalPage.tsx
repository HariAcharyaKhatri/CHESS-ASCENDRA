import React, { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { apiRequest } from '../services/api';

interface LegalDoc {
  id: string;
  docType: string;
  version: string;
  title: string;
  publicationStatus: 'draft' | 'published' | 'archived';
  effectiveDate: string | null;
  summary: string;
  contentMarkdown: string;
  contentHash: string;
}

function renderMarkdownLite(md: string): React.ReactNode[] {
  const lines = md.split(/\r?\n/);
  const nodes: React.ReactNode[] = [];
  let listItems: string[] = [];

  const flushList = (key: string) => {
    if (listItems.length > 0) {
      nodes.push(
        <ul key={`ul-${key}`}>
          {listItems.map((it, idx) => (
            <li key={idx} dangerouslySetInnerHTML={{ __html: inlineFormat(it) }} />
          ))}
        </ul>,
      );
      listItems = [];
    }
  };

  function inlineFormat(s: string): string {
    return s
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>')
      .replace(/`(.+?)`/g, '<code>$1</code>')
      .replace(/\*(.+?)\*/g, '<em>$1</em>');
  }

  lines.forEach((raw, i) => {
    const line = raw.trim();
    if (!line) {
      flushList(String(i));
      return;
    }
    if (line.startsWith('- ')) {
      listItems.push(line.slice(2));
      return;
    }
    flushList(String(i));
    if (line.startsWith('# ')) nodes.push(<h1 key={i}>{line.slice(2)}</h1>);
    else if (line.startsWith('## ')) nodes.push(<h2 key={i}>{line.slice(3)}</h2>);
    else if (line.startsWith('### ')) nodes.push(<h3 key={i}>{line.slice(4)}</h3>);
    else nodes.push(<p key={i} dangerouslySetInnerHTML={{ __html: inlineFormat(line) }} />);
  });
  flushList('end');
  return nodes;
}

export const LegalPage: React.FC = () => {
  const { docType = 'terms_of_service' } = useParams();
  const [docs, setDocs] = useState<LegalDoc[]>([]);
  const [pendingFields, setPendingFields] = useState<string[]>([]);

  useEffect(() => {
    apiRequest('/api/v1/legal/documents', { auth: false })
      .then((d) => {
        setDocs(d.documents ?? []);
        setPendingFields(d.pendingOwnerConfirmations ?? []);
      })
      .catch(async () => {
        const res = await fetch('./config/legal_documents.v1.json');
        if (res.ok) {
          const d = await res.json();
          setDocs(d.documents ?? []);
          setPendingFields(d.pendingOwnerConfirmations ?? []);
        }
      });
  }, []);

  const current = docs.find((d) => d.docType === docType) ?? docs[0];

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Legal Policies & Transparency</h1>
          <div className="muted small">Shared versioned documents synchronized across Android & Website.</div>
        </div>
      </div>

      <div className="chip-row" style={{ marginBottom: 14 }}>
        {docs.map((d) => (
          <Link
            key={d.docType}
            to={`/legal/${d.docType}`}
            className={`chip ${current?.docType === d.docType ? 'active' : ''}`}
          >
            {d.title.replace(' & User Agreement', '').replace(' (Verified Data Flows)', '')}
          </Link>
        ))}
      </div>

      {current ? (
        <div className="card prose">
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, alignItems: 'center', marginBottom: 10 }}>
            <span className="badge">Version {current.version}</span>
            <span className={`badge ${current.publicationStatus === 'draft' ? 'badge-draft' : 'badge-ai'}`}>
              {current.publicationStatus.toUpperCase()}
            </span>
            {current.effectiveDate && <span className="muted small">Effective: {current.effectiveDate}</span>}
            {current.contentHash && <span className="muted small">SHA-256: {current.contentHash.slice(0, 12)}…</span>}
          </div>
          {current.publicationStatus === 'draft' && (
            <div className="notice" style={{ marginBottom: 14 }}>
              <strong>Draft Document:</strong> Pending final owner confirmation ({pendingFields.join(', ') || 'operator contact details'}). Existing production accounts are not blocked.
            </div>
          )}
          {renderMarkdownLite(current.contentMarkdown)}
        </div>
      ) : (
        <div className="card muted">Loading policy document…</div>
      )}
    </div>
  );
};

export const HelpPage: React.FC = () => (
  <div>
    <div className="page-header"><h1>Help & Support</h1></div>
    <div className="grid grid-2">
      <div className="card">
        <h3 style={{ marginTop: 0 }}>Account & Cross-Platform Play</h3>
        <p className="muted small">Use the exact same email & password on Android and Web. Ratings, PGNs, unlocked kingdoms, friends, and challenges synchronize automatically via the authoritative backend.</p>
      </div>
      <div className="card">
        <h3 style={{ marginTop: 0 }}>Fair Play & AI Opponents</h3>
        <p className="muted small">Engine evaluations and best-move arrows are strictly disabled during active competitive games. AI opponents are clearly badged and fictional.</p>
      </div>
      <div className="card">
        <h3 style={{ marginTop: 0 }}>Voice Chess (Android)</h3>
        <p className="muted small">Available in Untimed and &gt;10-minute base-time games only. Starts strictly OFF in every new game; tap the mic button explicitly to activate Hands-Free mode.</p>
      </div>
      <div className="card">
        <h3 style={{ marginTop: 0 }}>Support Contact</h3>
        <p className="muted small">Official support and privacy contact emails are pending owner confirmation in the draft Terms of Service.</p>
      </div>
    </div>
  </div>
);
