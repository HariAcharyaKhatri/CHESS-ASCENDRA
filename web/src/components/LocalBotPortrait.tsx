import React, { useEffect, useState } from 'react';

const backgrounds = ['#386d65','#8e604b','#665c83','#436984','#836344','#486b52'];
const skins = ['#c58b64','#a96848','#e0ad86','#86543d','#d49a70'];
const shirts = ['#538db0','#bd7154','#6d8b68','#bba15f','#8677ac'];

/** Offline bot portrait: renders bundled 320×320 WebP illustration with SVG fallback. */
export const LocalBotPortrait: React.FC<{ seed: number; size?: number; src?: string }> = ({ seed, size = 44, src }) => {
  const [failure, setFailure] = useState<{ src: string; attempts: number } | null>(null);
  const attempts = failure && failure.src === src ? failure.attempts : 0;
  useEffect(() => {
    const retry = () => setFailure(null);
    window.addEventListener('online', retry);
    return () => window.removeEventListener('online', retry);
  }, []);
  if (src && attempts < 2) {
    return (
      <img
        aria-hidden="true"
        className="bot-portrait-img"
        src={attempts ? src + (src.includes('?') ? '&' : '?') + 'retry=1' : src}
        alt=""
        width={size}
        height={size}
        loading="eager"
        decoding="async"
        onError={() => setFailure({ src, attempts: attempts + 1 })}
        style={{ width: size, height: size }}
      />
    );
  }
  const skin = skins[seed % skins.length];
  const hair = seed % 4 === 0 ? '#51372d' : '#29252b';
  return <svg aria-hidden="true" width={size} height={size} viewBox="0 0 100 100" style={{borderRadius:'8%', flexShrink:0}}>
    <rect width="100" height="100" fill={backgrounds[seed % backgrounds.length]}/>
    {seed % 3 === 0 && <ellipse cx="50" cy="48" rx="29" ry="38" fill={hair}/>}
    <ellipse cx="50" cy="101" rx="43" ry="28" fill={shirts[seed % shirts.length]}/>
    <rect x="42" y="61" width="16" height="23" rx="6" fill={skin}/>
    <ellipse cx="31" cy="44" rx="5" ry="8" fill={skin}/><ellipse cx="69" cy="44" rx="5" ry="8" fill={skin}/>
    <ellipse cx="50" cy="45" rx="19" ry="26" fill={skin}/>
    <ellipse cx="50" cy="26" rx="22" ry="13" fill={hair}/>
    <ellipse cx={seed % 2 === 0 ? 42 : 58} cy="25" rx="13" ry="8" fill={hair}/>
    <path d="M37 39l7 -1 M56 38l7 1 M44 58h11" stroke={hair} strokeWidth="2" strokeLinecap="round" fill="none"/>
    <ellipse cx="41" cy="45" rx="2" ry="2.5" fill={hair}/><ellipse cx="59" cy="45" rx="2" ry="2.5" fill={hair}/>
    {seed % 4 === 1 && <g fill="none" stroke={hair} strokeWidth="1.7"><rect x="35" y="40" width="12" height="9" rx="3"/><rect x="53" y="40" width="12" height="9" rx="3"/><path d="M47 43h6"/></g>}
    {seed % 5 === 2 && <path d="M34 53 Q50 70 66 53 Q64 71 50 75 Q36 71 34 53Z" fill={hair}/>}
    {seed % 6 === 3 && <g fill={shirts[(seed + 2) % shirts.length]}>
      <rect x="27" y="11" width="46" height="19" rx="10"/><rect x="25" y="26" width="55" height="5" rx="3"/>
    </g>}
  </svg>;
};
