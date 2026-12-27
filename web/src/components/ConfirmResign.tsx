import React from 'react';
export const ConfirmResign: React.FC<{open:boolean;onCancel:()=>void;onConfirm:()=>void}> = ({open,onCancel,onConfirm}) => !open ? null :
  <div className="modal-backdrop" onClick={onCancel}><div className="modal-card" role="dialog" aria-label="Confirm Resignation" onClick={e=>e.stopPropagation()}>
    <h3>Confirm Resignation</h3><p className="secondary small">Are you sure you want to resign this match?</p>
    <div style={{display:'flex',justifyContent:'flex-end',gap:8}}>
      <button className="btn" type="button" onClick={onCancel}>Cancel</button>
      <button className="btn btn-danger" type="button" onClick={()=>{onCancel();onConfirm()}}>Resign Match</button>
    </div>
  </div></div>;
