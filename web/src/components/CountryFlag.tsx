import React, { useEffect, useState } from 'react';
import { Globe } from 'lucide-react';
import { countryName } from '../data/countries';

interface Props {
  code?: string | null;
  width?: number;
  height?: number;
}

/**
 * Lightweight SVG country flag (zero emoji rendering variance across OSes!).
 * - Desktop: hover or keyboard-focus reveals the full country name tooltip.
 * - Mobile/Touch: tap toggles the country name tooltip cleanly.
 * - Neutral Globe icon for 'UN' / unspecified / missing codes.
 */
export const CountryFlag: React.FC<Props> = ({ code, width = 20, height = 15 }) => {
  const [open, setOpen] = useState(false);
  const [imgErr, setImgErr] = useState(false);
  const iso = (code || 'UN').trim().toUpperCase();
  const isNeutral = !iso || iso === 'UN' || !/^[A-Z]{2}$/.test(iso) || imgErr;
  const label = countryName(iso);

  useEffect(() => {
    setImgErr(false);
  }, [iso]);

  useEffect(() => {
    if (!open) return;
    const t = setTimeout(() => setOpen(false), 2600);
    return () => clearTimeout(t);
  }, [open]);

  return (
    <span
      className="flag-wrap"
      role="button"
      tabIndex={0}
      aria-label={label}
      onMouseEnter={() => setOpen(true)}
      onMouseLeave={() => setOpen(false)}
      onFocus={() => setOpen(true)}
      onBlur={() => setOpen(false)}
      onClick={(e) => {
        e.preventDefault();
        e.stopPropagation();
        setOpen((v) => !v);
      }}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          setOpen((v) => !v);
        }
      }}
    >
      {isNeutral ? (
        <span
          className="flag-img"
          style={{
            width,
            height,
            background: '#2C3540',
            display: 'inline-grid',
            placeItems: 'center',
            color: '#A8B3C0',
          }}
        >
          <Globe size={Math.max(10, Math.round(height * 0.78))} strokeWidth={2} />
        </span>
      ) : (
        <img
          src={`./flags/${iso.toLowerCase()}.svg`}
          alt={label}
          width={width}
          height={height}
          loading="lazy"
          className="flag-img"
          style={{ width, height }}
          onError={() => setImgErr(true)}
        />
      )}
      {open && <span className="flag-tip" role="tooltip">{label}</span>}
    </span>
  );
};
