import React, { useEffect, useState } from 'react';
import { API_BASE_URL } from '../services/api';

interface Props {
  userId?: string | null;
  avatarVersion?: number | null;
  displayName?: string;
  size?: number;
  isMe?: boolean;
  isAi?: boolean;
}

/**
 * Square avatar with an uppercase initial when a person has no photo.
 */
export const PlayerAvatar: React.FC<Props> = ({
  userId,
  avatarVersion,
  displayName = 'Player',
  size = 36,
  isMe = false,
  isAi = false,
}) => {
  const [failed, setFailed] = useState(false);
  const [retry,setRetry]=useState(0);
  useEffect(() => { setFailed(false);setRetry(0); }, [userId, avatarVersion]);
  useEffect(() => {
    if (!failed || retry >= 3) return;
    const t=setTimeout(()=>{setRetry(n=>n+1);setFailed(false);}, 2000 * (retry+1));
    return ()=>clearTimeout(t);
  }, [failed,retry,userId,avatarVersion]);
  useEffect(()=>{const refresh=()=>{setRetry(0);setFailed(false);};window.addEventListener('online',refresh);return ()=>window.removeEventListener('online',refresh);},[]);

  const showImg = Boolean(userId && !isAi && (avatarVersion ?? 0) > 0 && !failed);
  const thumbUrl = showImg
    ? `${API_BASE_URL}/api/v1/profiles/${userId}/avatar?size=${size > 68 ? 'master' : 'thumb'}&v=${avatarVersion}`
    : '';

  return (
    <div
      className="avatar-circle"
      style={{
        width: size,
        height: size,
        background: isMe ? 'var(--primary)' : 'var(--elevated)',
        borderColor: isMe ? 'var(--accent)' : 'var(--border)',
      }}
      title={displayName}
    >
      {showImg ? (
        <img src={thumbUrl} alt={displayName} onError={() => setFailed(true)} />
      ) : !isAi ? (
        <span aria-label={displayName} style={{fontSize: size * .48, fontWeight: 800}}>{displayName.match(/[a-zA-Z]/)?.[0].toUpperCase() ?? '?'}</span>
      ) : (
        <img
          src={isAi ? './pieces/cburnett/bK.svg' : './pieces/cburnett/wP.svg'}
          alt=""
          style={{ width: '74%', height: '74%', objectFit: 'contain' }}
        />
      )}
    </div>
  );
};
