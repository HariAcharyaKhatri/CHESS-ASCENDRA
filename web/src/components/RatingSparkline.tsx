import React, { useId } from 'react';

export interface RatingPoint {
  matchId?: string;
  timestamp: string;
  rating: number;
  delta?: number;
  outcome?: string;
}

interface RatingSparklineProps {
  points: RatingPoint[];
  currentRating: number;
  color?: string;
  height?: number;
}

/**
 * Lightweight SVG rating history graph using ONLY real persisted match ratings.
 * Displays an honest flat reference line when fewer than 2 rated points exist.
 */
export const RatingSparkline: React.FC<RatingSparklineProps> = ({
  points,
  currentRating,
  color = 'var(--accent)',
  height = 56,
}) => {
  const graphId=useId().replace(/:/g,'');
  const width = 220;
  const padX = 4;
  const padY = 6;
  const usableW = width - padX * 2;
  const usableH = height - padY * 2;

  if (!points || points.length < 2) {
    const midY = Math.round(height / 2);
    return (
      <svg
        viewBox={`0 0 ${width} ${height}`}
        preserveAspectRatio="none"
      className="rating-sparkline"
        style={{ width: '100%', height, display: 'block' }}
        role="img"
        aria-label={`Rating graph: ${currentRating} (insufficient rating history)`}
      >
        <line
          x1={padX}
          y1={midY}
          x2={width - padX}
          y2={midY}
          stroke="var(--border)"
          strokeWidth="1.5"
          strokeDasharray="4 4"
        />
        <circle cx={width - padX - 2} cy={midY} r="3" fill={color} />
      </svg>
    );
  }

  const values = points.map((p) => p.rating);
  const minVal = Math.min(...values);
  const maxVal = Math.max(...values);
  const span = Math.max(20, maxVal - minVal);
  const toX = (i: number) => padX + (i / (points.length - 1)) * usableW;
  const toY = (v: number) => padY + usableH - ((v - minVal) / span) * usableH;

  const linePath = points
    .map((p, i) => `${i === 0 ? 'M' : 'L'} ${toX(i).toFixed(1)} ${toY(p.rating).toFixed(1)}`)
    .join(' ');
  const areaPath = `${linePath} L ${toX(points.length - 1).toFixed(1)} ${height - 2} L ${toX(0).toFixed(1)} ${height - 2} Z`;
  const last = points[points.length - 1];
  const gradId = `rg-${graphId}`;

  return (
    <svg
      viewBox={`0 0 ${width} ${height}`}
      preserveAspectRatio="none"
      className="rating-sparkline"
      style={{ width: '100%', height, display: 'block' }}
      role="img"
      aria-label={`Rating trend: ${points[0].rating} to ${last.rating} across ${points.length} rating points`}
    >
      <defs>
        <linearGradient id={gradId} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor={color} stopOpacity="0.28" />
          <stop offset="100%" stopColor={color} stopOpacity="0.02" />
        </linearGradient>
      </defs>
      <path d={areaPath} fill={`url(#${gradId})`} />
      <path d={linePath} fill="none" stroke={color} strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
      <circle cx={toX(points.length - 1)} cy={toY(last.rating)} r="3.2" fill={color} />
    </svg>
  );
};
