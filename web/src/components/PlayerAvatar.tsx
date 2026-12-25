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
 * Circular avatar synchronized across Web & Android.
 * Falls back cleanly to the classic pawn mark when no custom photo is uploaded.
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
  useEffect(() => { setFailed(false); }, [userId, avatarVersion]);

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
