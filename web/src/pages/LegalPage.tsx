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

/**
 * Pure React inline markdown formatter (ZERO `dangerouslySetInnerHTML` XSS surface!).
 */
function renderInline(text: string): React.ReactNode[] {
  const tokens = text.split(/(\*\*[^*]+\*\*|`[^`]+`|\*[^*]+\*)/g);
  return tokens.map((tok, i) => {
    if (tok.startsWith('**') && tok.endsWith('**')) return <strong key={i}>{tok.slice(2, -2)}</strong>;
    if (tok.startsWith('`') && tok.endsWith('`')) return <code key={i}>{tok.slice(1, -1)}</code>;
    if (tok.startsWith('*') && tok.endsWith('*')) return <em key={i}>{tok.slice(1, -1)}</em>;
    return <React.Fragment key={i}>{tok}</React.Fragment>;
  });
}

function renderMarkdownSafe(md: string): React.ReactNode[] {
  const lines = md.split(/\r?\n/);
  const nodes: React.ReactNode[] = [];
  let listItems: string[] = [];

  const flush = (key: string) => {
    if (listItems.length) {
      nodes.push(<ul key={`ul-${key}`}>{listItems.map((it, idx) => <li key={idx}>{renderInline(it)}</li>)}</ul>);
      listItems = [];
    }
  };

  lines.forEach((raw, i) => {
    const line = raw.trim();
    if (!line) { flush(String(i)); return; }
    if (line.startsWith('- ')) { listItems.push(line.slice(2)); return; }
    flush(String(i));
    if (line.startsWith('# ')) nodes.push(<h1 key={i}>{renderInline(line.slice(2))}</h1>);
    else if (line.startsWith('## ')) nodes.push(<h2 key={i}>{renderInline(line.slice(3))}</h2>);
    else if (line.startsWith('### ')) nodes.push(<h3 key={i}>{renderInline(line.slice(4))}</h3>);
    else nodes.push(<p key={i}>{renderInline(line)}</p>);
  });
  flush('end');
  return nodes;
}

export const LegalPage: React.FC = () => {
  const { docType = 'terms_of_service' } = useParams();
  const [docs, setDocs] = useState<LegalDoc[]>([]);
  const [pendingFields, setPendingFields] = useState<string[]>([]);

  useEffect(() => {
    apiRequest('/api/v1/legal/documents', { auth: false })
      .then((d) => { setDocs(d.documents ?? []); setPendingFields(d.pendingOwnerConfirmations ?? []); })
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
          <h1>Legal Policies &amp; Transparency</h1>
          <div className="page-sub">Shared versioned documents synchronized across Android &amp; Website.</div>
        </div>
      </div>

      <div className="chip-row" style={{ marginBottom: 14 }}>
        {docs.map((d) => (
          <Link key={d.docType} to={`/legal/${d.docType}`} className={`chip ${current?.docType === d.docType ? 'active' : ''}`}>
            {d.title.replace(' & User Agreement', '').replace(' (Verified Data Flows)', '')}
          </Link>
        ))}
      </div>

      {current ? (
        <div className="card prose">
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, alignItems: 'center', marginBottom: 12 }}>
            <span className="badge">Version {current.version}</span>
            <span className={`badge ${current.publicationStatus === 'draft' ? 'badge-draft' : 'badge-ok'}`}>
              {current.publicationStatus.toUpperCase()}
            </span>
            {current.effectiveDate && <span className="muted small">Effective: {current.effectiveDate}</span>}
            {current.contentHash && <span className="muted small">SHA-256: {current.contentHash.slice(0, 12)}…</span>}
          </div>
          {current.publicationStatus === 'draft' && (
            <div className="notice" style={{ marginBottom: 14 }}>
              <strong>Draft Document:</strong> Pending final owner confirmation ({pendingFields.join(', ') || 'operator contact details'}). Existing accounts are never blocked.
            </div>
          )}
          {renderMarkdownSafe(current.contentMarkdown)}
        </div>
      ) : (
        <div className="card"><div className="skeleton" style={{ width: '60%', marginBottom: 10 }} /><div className="skeleton" style={{ width: '90%' }} /></div>
      )}
    </div>
  );
};

export const HelpPage: React.FC = () => (
  <div>
    <div className="page-header"><h1>Help &amp; Support</h1><Link to="/support" className="btn btn-primary">Open support ticket</Link></div>
    <div className="grid grid-2">
      <div className="card">
        <h3 style={{ marginTop: 0 }}>Account &amp; Cross-Platform Play</h3>
        <p className="secondary small">Use the exact same email &amp; password on Android and Web. Ratings, PGNs, unlocked kingdoms, friends, and challenges synchronize automatically via the authoritative backend.</p>
      </div>
      <div className="card">
        <h3 style={{ marginTop: 0 }}>Fair Play &amp; AI Opponents</h3>
        <p className="secondary small">Engine evaluations and best-move arrows are strictly disabled during active competitive games. AI opponents are clearly badged and fictional.</p>
      </div>
      <div className="card">
        <h3 style={{ marginTop: 0 }}>Voice Chess (Android)</h3>
        <p className="secondary small">Available in Untimed and &gt;10-minute base-time games only. Starts strictly OFF in every new game; tap the mic button explicitly to activate Hands-Free mode.</p>
      </div>
      <div className="card">
        <h3 style={{ marginTop: 0 }}>Age Policy &amp; Contact</h3>
        <p className="secondary small">Chess Ascendra welcomes players of all ages for offline play, computer games, and learning. Online accounts follow applicable local age &amp; parental-consent laws. Support/privacy contacts are pending owner confirmation in the draft Terms.</p>
      </div>
    </div>
  </div>
);
