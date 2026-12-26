import React from 'react';
import { ArrowRight, BookOpen, Check, Star, ThumbsUp, X } from 'lucide-react';
import { LABEL_META, type MoveLabel } from '../chess/classifier';

interface MoveBadgeGlyphProps {
  label: MoveLabel;
  size?: number;
  color?: string;
}

/**
 * Crisp, cross-platform vector glyph for every move-classification tier.
 * Avoids emoji (blurry/inconsistent book glyph), missing-glyph boxes, and tiny dots.
 */
export const MoveBadgeGlyph: React.FC<MoveBadgeGlyphProps> = ({
  label,
  size = 12,
  color = 'currentColor',
}) => {
  switch (label) {
    case 'best':
      return <Star size={size} fill={color} stroke={color} strokeWidth={1.8} aria-hidden="true" />;
    case 'excellent':
      return <ThumbsUp size={size} stroke={color} strokeWidth={2.4} aria-hidden="true" />;
    case 'good':
      return <Check size={size} stroke={color} strokeWidth={3} aria-hidden="true" />;
    case 'book':
      return <BookOpen size={size} stroke={color} strokeWidth={2.3} aria-hidden="true" />;
    case 'forced':
      return <ArrowRight size={size} stroke={color} strokeWidth={2.8} aria-hidden="true" />;
    case 'missed_win':
      return <X size={size} stroke={color} strokeWidth={3} aria-hidden="true" />;
    default:
      return (
        <span
          aria-hidden="true"
          style={{
            color,
            fontSize: Math.max(9, Math.round(size * 0.92)),
            fontWeight: 900,
            lineHeight: 1,
            letterSpacing: '-0.04em',
            display: 'inline-block',
          }}
        >
          {LABEL_META[label]?.short ?? ''}
        </span>
      );
  }
};
