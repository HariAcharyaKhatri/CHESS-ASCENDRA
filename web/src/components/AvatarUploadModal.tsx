import React, { useEffect, useRef, useState } from 'react';
import { Trash2, Upload, X } from 'lucide-react';
import { API_BASE_URL, getStoredToken } from '../services/api';

interface Props {
  open: boolean;
  hasCustomAvatar: boolean;
  onClose: () => void;
  onUpdated: (info: { avatarVersion: number; masterSizeBytes?: number; thumbSizeBytes?: number }) => void;
}

const ALLOWED = new Set(['image/jpeg', 'image/png', 'image/webp']);
const CROP_SIZE = 240;

export const AvatarUploadModal: React.FC<Props> = ({ open, hasCustomAvatar, onClose, onUpdated }) => {
  const [imgObj, setImgObj] = useState<HTMLImageElement | null>(null);
  const [zoom, setZoom] = useState(1);
  const [offset, setOffset] = useState({ x: 0, y: 0 });
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const dragRef = useRef<{ x: number; y: number; ox: number; oy: number } | null>(null);
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const imageGeneration = useRef(0);
  const boundedOffset = (x:number,y:number,z=zoom) => {
    if(!imgObj)return {x:0,y:0};
    const scale=Math.max(CROP_SIZE/imgObj.naturalWidth,CROP_SIZE/imgObj.naturalHeight)*z;
    const maxX=Math.max(0,(imgObj.naturalWidth*scale-CROP_SIZE)/2),maxY=Math.max(0,(imgObj.naturalHeight*scale-CROP_SIZE)/2);
    return {x:Math.max(-maxX,Math.min(maxX,x)),y:Math.max(-maxY,Math.min(maxY,y))};
  };

  useEffect(() => {
    if (!open) { imageGeneration.current++; setImgObj(null); setErr(null); setZoom(1); setOffset({ x: 0, y: 0 }); }
  }, [open]);

  useEffect(() => {
    const c = canvasRef.current;
    if (!c || !imgObj) return;
    const ctx = c.getContext('2d');
    if (!ctx) return;
    ctx.clearRect(0, 0, CROP_SIZE, CROP_SIZE);
    ctx.fillStyle = '#13171D';
    ctx.fillRect(0, 0, CROP_SIZE, CROP_SIZE);
    const scale = Math.max(CROP_SIZE / imgObj.naturalWidth, CROP_SIZE / imgObj.naturalHeight) * zoom;
    const w = imgObj.naturalWidth * scale;
    const h = imgObj.naturalHeight * scale;
    const dx = (CROP_SIZE - w) / 2 + offset.x;
    const dy = (CROP_SIZE - h) / 2 + offset.y;
    ctx.drawImage(imgObj, dx, dy, w, h);
  }, [imgObj, zoom, offset]);

  if (!open) return null;

  const pickFile = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    setErr(null);
    if (!ALLOWED.has(file.type)) {
      setErr('Only JPEG, PNG, or WebP images are supported (SVG is blocked for security).');
      return;
    }
    if (file.size > 4 * 1024 * 1024) {
      setErr('Please choose an image smaller than 4 MB.');
      return;
    }
    const generation=++imageGeneration.current;
    const url = URL.createObjectURL(file);
    const img = new Image();
    img.onload = () => {
      if(generation!==imageGeneration.current){URL.revokeObjectURL(url);return;}
      setImgObj(img);
      setZoom(1);
      setOffset({ x: 0, y: 0 });
      URL.revokeObjectURL(url);
    };
    img.onerror = () => {
      URL.revokeObjectURL(url);
      if(generation===imageGeneration.current)setErr('Could not decode selected image.');
    };
    img.src = url;
  };

  const confirmUpload = async () => {
    const token = getStoredToken();
    if (!imgObj || !token) return;
    setBusy(true);
    setErr(null);
    try {
      const out = document.createElement('canvas');
      out.width = 256;
      out.height = 256;
      const ctx = out.getContext('2d')!;
      const scale = Math.max(256 / imgObj.naturalWidth, 256 / imgObj.naturalHeight) * zoom;
      const ratio = 256 / CROP_SIZE;
      const w = imgObj.naturalWidth * scale;
      const h = imgObj.naturalHeight * scale;
      ctx.drawImage(imgObj, (256 - w) / 2 + offset.x * ratio, (256 - h) / 2 + offset.y * ratio, w, h);

      // Adaptive client-side WebP encoding strips EXIF & reduces upload bytes before server validation!
      const blob: Blob = await new Promise((resolve, reject) => {
        out.toBlob((b) => (b ? resolve(b) : reject(new Error('WebP encoding failed'))), 'image/webp', 0.8);
      });

      const res = await fetch(`${API_BASE_URL}/api/v1/profiles/me/avatar`, {
        method: 'PUT',
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': 'image/webp',
        },
        body: blob,
      });
      const data = await res.json().catch(() => ({}));
      if (!res.ok) throw new Error(data.error || `Upload failed (${res.status})`);
      onUpdated({
        avatarVersion: data.avatarVersion,
        masterSizeBytes: data.masterSizeBytes,
        thumbSizeBytes: data.thumbSizeBytes,
      });
      onClose();
    } catch (e: any) {
      setErr(e?.message || 'Upload failed.');
    } finally {
      setBusy(false);
    }
  };

  const removeAvatar = async () => {
    const token = getStoredToken();
    if (!token) return;
    setBusy(true);
    setErr(null);
    try {
      const res = await fetch(`${API_BASE_URL}/api/v1/profiles/me/avatar`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${token}` },
      });
      if (!res.ok) throw new Error(`Remove failed (${res.status})`);
      onUpdated({ avatarVersion: 0 });
      onClose();
    } catch (e: any) {
      setErr(e?.message || 'Could not remove photo.');
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-card" onClick={(e) => e.stopPropagation()} style={{ maxWidth: 420 }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 10 }}>
          <h3 style={{ margin: 0 }}>Profile Photo</h3>
          <button className="btn btn-ghost btn-icon" onClick={onClose} aria-label="Close"><X size={18} /></button>
        </div>
        <p className="tiny muted" style={{ marginTop: 0 }}>
          Cropped to circular 256×256 WebP (max 40 KB) + 64×64 thumb. EXIF/GPS metadata stripped automatically. Synchronized across Web &amp; Android.
        </p>

        {err && <div className="notice notice-error small" style={{ marginBottom: 10 }}>{err}</div>}

        <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 12 }}>
          {imgObj ? (
            <>
              <div
                style={{
                  width: CROP_SIZE,
                  height: CROP_SIZE,
                  borderRadius: '50%',
                  overflow: 'hidden',
                  border: '2px solid var(--accent)',
                  cursor: 'grab',
                  touchAction: 'none',
                  boxShadow: '0 8px 20px rgba(0,0,0,0.35)',
                }}
                onPointerDown={(e) => {
                  (e.currentTarget as HTMLDivElement).setPointerCapture(e.pointerId);
                  dragRef.current = { x: e.clientX, y: e.clientY, ox: offset.x, oy: offset.y };
                }}
                onPointerMove={(e) => {
                  if (!dragRef.current) return;
                  setOffset(boundedOffset(dragRef.current.ox + (e.clientX - dragRef.current.x), dragRef.current.oy + (e.clientY - dragRef.current.y)));
                }}
                onPointerUp={() => { dragRef.current = null; }} onPointerCancel={() => { dragRef.current = null; }}
              >
                <canvas ref={canvasRef} width={CROP_SIZE} height={CROP_SIZE} style={{ display: 'block' }} />
              </div>
              <label className="small secondary" style={{ width: '100%' }}>
                Zoom ({zoom.toFixed(1)}×)
                <input
                  type="range"
                  min={1}
                  max={3}
                  step={0.05}
                  value={zoom}
                  onChange={(e) => { const z=Number(e.target.value);setZoom(z);setOffset(boundedOffset(offset.x,offset.y,z)); }}
                  style={{ width: '100%', accentColor: 'var(--accent)' }}
                />
              </label>
              <div className="tiny muted">Drag the photo inside the circle to reposition.</div>
            </>
          ) : (
            <label className="btn btn-block" style={{ minHeight: 84, borderStyle: 'dashed', cursor: 'pointer' }}>
              <Upload size={18} /> Select JPEG, PNG, or WebP
              <input type="file" accept="image/jpeg,image/png,image/webp" onChange={pickFile} hidden />
            </label>
          )}
        </div>

        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 16, gap: 8 }}>
          <div>
            {hasCustomAvatar && (
              <button className="btn btn-danger btn-sm" disabled={busy} onClick={removeAvatar}>
                <Trash2 size={14} /> Remove
              </button>
            )}
          </div>
          <div style={{ display: 'flex', gap: 8 }}>
            {imgObj && (
              <label className="btn btn-sm" style={{ cursor: 'pointer' }}>
                Change <input type="file" accept="image/jpeg,image/png,image/webp" onChange={pickFile} hidden />
              </label>
            )}
            <button className="btn btn-sm" onClick={onClose} disabled={busy}>Cancel</button>
            {imgObj && (
              <button className="btn btn-primary btn-sm" onClick={confirmUpload} disabled={busy}>
                {busy ? 'Uploading…' : 'Save Photo'}
              </button>
            )}
          </div>
        </div>
      </div>
    </div>
  );
};
