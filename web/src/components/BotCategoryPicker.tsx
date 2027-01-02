import React, { useState } from 'react';
import { ChevronDown, ChevronRight } from 'lucide-react';
import { LocalBotPortrait } from './LocalBotPortrait';

type Bot = { id: string; kingName: string; targetElo: number; displayElo?: string; category?: string; avatarSeed?: number; avatar?: string };
export const botTiers = ['Beginner', 'Intermediate', 'Advanced', 'Master', 'Indian GMs', 'Final Boss'];
export const botTier = (b: { id: string; targetElo: number; category?: string }) => {
  const index = botTiers.indexOf(b.category ?? '');
  return index >= 0 ? index : b.id === 'local-narendra-modi' ? 5 :
    b.targetElo < 1000 ? 0 : b.targetElo < 1600 ? 1 : b.targetElo < 2200 ? 2 : 3;
};

export function BotCategoryPicker({ bots, selectedId, onSelect, stars, disabled }: {
  bots: Bot[]; selectedId: string; onSelect: (id: string) => void;
  stars: Record<string, number>; disabled: boolean;
}) {
  const [openTier, setOpenTier] = useState<number | null>(null);
  return <div className="web-bot-categories" aria-label="Choose an opponent">
    <div className="web-bot-categories-label">All bots</div>
    {botTiers.map((tier, index) => {
      const members = bots.filter(b => botTier(b) === index);
      if (!members.length) return null;
      const open = openTier === index;
      return <section className="web-bot-tier" key={tier}>
        <button type="button" className="web-bot-tier-toggle" aria-expanded={open}
          aria-controls={`bot-tier-${index}`}
          onClick={() => {
            setOpenTier(open ? null : index);
            if (!open && !disabled && !members.some(b => b.id === selectedId)) onSelect(members[0].id);
          }}>
          <span className="web-bot-tier-icon">
            <LocalBotPortrait seed={members[0].avatarSeed ?? 0} src={members[0].avatar} size={38} />
          </span>
          <strong>{tier}</strong><span className="web-bot-tier-count">{members.length} bots</span>
          {open ? <ChevronDown size={16} /> : <ChevronRight size={16} />}
        </button>
        {open && <div id={`bot-tier-${index}`} className="web-bot-tier-grid">
          {members.map(b => <button type="button" key={b.id}
            className={`web-bot-tile ${selectedId === b.id ? 'selected' : ''}`}
            aria-label={`${b.kingName}, ${b.displayElo ?? b.targetElo} Elo, ${stars[b.id] || 0} stars`}
            aria-pressed={selectedId === b.id} disabled={disabled}
            title={`${b.kingName} · ${b.displayElo ?? b.targetElo} Elo`}
            onClick={() => onSelect(b.id)}>
            <LocalBotPortrait seed={b.avatarSeed ?? 0} src={b.avatar} size={72} />
            {(stars[b.id] || 0) > 0 && <span className="web-bot-tile-stars" aria-hidden="true">{'★'.repeat(Math.min(3, stars[b.id]))}</span>}
          </button>)}
        </div>}
      </section>;
    })}
  </div>;
}
