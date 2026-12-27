import { useEffect, useState } from 'react';
import { Ban, ChevronRight, Coins, Crown, Flag, Gift, ImageMinus, KeyRound, Lock, Mail, MessageSquareOff, ShieldAlert, Swords, UserPen, UserRound, Users, LogOut, UserCheck, Trophy } from 'lucide-react';
import registry from '../../../config/bot_army_registry.v1.json';
import { API_BASE_URL } from '../services/api';
import { kingdomAvatar } from '../utils/kingdomArt';
import { ActionRow, Badge, DataState, ErrorState, KeyValues, Loading, Pagination, Panel, SearchBox, SectionTitle, Table, useAdminData } from './primitives';
import { categories, dateOf, idOf, numeric, opts, row, rows, textOf, titleCase, type Action, type AdminRequest, type Field, type Row } from './types';

const dur = [
  [3600,'1 Hour'],[21600,'6 Hours'],[43200,'12 Hours'],[86400,'24 Hours'],[259200,'3 Days'],
  [604800,'7 Days'],[1296000,'15 Days'],[2592000,'30 Days'],[7776000,'90 Days'],
  [15552000,'6 Months'],[31536000,'1 Year'],[63072000,'2 Years'],
] as const;
const durations = [...dur.map(([value,label])=>({value:String(value),label})),{value:'permanent',label:'Permanent'},{value:'custom',label:'Custom expiry'}];
const reasonCategories = ['abusive_language','harassment','hate_speech','spam','cheating','engine_assistance','rating_manipulation','intentional_disconnection','inappropriate_username','inappropriate_profile_image','impersonation','repeated_misconduct','other'];
const moderationFields: Field[] = [
  {key:'duration',label:'Restriction duration',type:'select',choices:durations,initial:'604800',required:true},
  {key:'customExpiry',label:'Custom expiry (only if selected)',type:'datetime-local'},
  {key:'reasonCategory',label:'Reason category',type:'select',choices:opts(reasonCategories),initial:'other',required:true},
  {key:'message',label:'Player-facing message',type:'textarea'},
  {key:'evidence',label:'Evidence / report reference',type:'text'},
];
const restrictionLabels: Record<string,string>={account:'Account',chat:'Chat',ranked:'Ranked matchmaking',friend:'Friend challenges',social:'Social interaction',profile:'Profile editing',username:'Username change',avatar:'Avatar upload',leaderboard:'Leaderboard'};
export function restrictionAction(id:string,type:string,name:string): Action {
  return {title: type==='account'?'Ban account':'Restrict '+(restrictionLabels[type]??type).toLowerCase(),
    explanation:`${name} • ${type==='account'?'Block sign-in and revoke sessions.':type==='chat'?'Disable communication without blocking chess.':'Apply only the selected restriction.'} A permanent restriction has no automatic expiry.`,
    path:`/players/${encodeURIComponent(id)}/restrictions`,danger:type==='account',fields:moderationFields,
    confirmation:'I confirm this player, restriction and duration.',
    transform: v=> {
      let durationSeconds: number|null;
      if(v.duration==='permanent') durationSeconds=null;
      else if(v.duration==='custom') { durationSeconds = Math.ceil((new Date(String(v.customExpiry??'')).getTime()-Date.now())/1000); if(!Number.isFinite(durationSeconds)||durationSeconds<60) throw new Error('Choose a custom expiry at least one minute in the future.'); }
      else durationSeconds=Number(v.duration);
      return {type,durationSeconds,reasonCategory:v.reasonCategory,message:v.message,evidence:v.evidence};
    }};
}
const safeAuditCols = [
  {label:'When',render:(r:Row)=>dateOf(r.createdAt)},{label:'Action',render:(r:Row)=>titleCase(textOf(r.action))},
  {label:'Reason',field:'reason'},{label:'Outcome',render:(r:Row)=><Badge value={r.success===true?'Success':r.success===false?'Failed':r.status}/>},
];
function RatingStrip({ ratings }: {ratings:Row}) {return <div className="ac-rating-strip">{categories.map(c=><div key={c}><span>{titleCase(c)}</span><strong>{typeof (row(ratings[c]).rating??ratings[c])==='number'?Intl.NumberFormat().format(Math.round(Number(row(ratings[c]).rating??ratings[c]))):'—'}</strong></div>)}</div>;}
function Avatar({ player, large=false }: {player:Row;large?:boolean}) {
  const name = textOf(player.displayName||player.username,'Player');
  const code = name.slice(0,2).toUpperCase();
  const color=(String(player.id||name).split('').reduce((a,b)=>a+b.charCodeAt(0),0)%4);
  const src=typeof player.avatarUrl==='string' && /^\/api\/v1\/profiles\/[a-zA-Z0-9_-]+\/avatar(?:\?[a-zA-Z0-9&=]+)?$/.test(player.avatarUrl) ? API_BASE_URL+player.avatarUrl : null;
  const [failed,setFailed]=useState(false);
  useEffect(()=>setFailed(false),[src]);
  return <span className={`ac-avatar av-${color} ${large?'large':''}`} aria-hidden="true">{src&&!failed?<img src={src} alt="" onError={()=>setFailed(true)}/>:code}</span>;
}
export interface PlayersProps { request:AdminRequest; refresh:number; openAction:(a:Action)=>void; initialPlayer?:string|null; ownerId:string; navigation?: (screen:string)=>void; }
export function Players({request,refresh,openAction,initialPlayer,ownerId}: PlayersProps) {
  const [query,setQuery]=useState('');
  const [search,setSearch]=useState('');
  const [page,setPage]=useState(1), limit=20;
  const [selected,setSelected]=useState<string|null>(initialPlayer??null);
  const [tab,setTab]=useState('Moderation');
  useEffect(()=>{const t=setTimeout(()=>{setSearch(query.trim());setPage(1)},240);return()=>clearTimeout(t)},[query]);
  const list=useAdminData<Row>(request,`/players?q=${encodeURIComponent(search)}&limit=${limit}&offset=${(page-1)*limit}`,refresh);
  const items=rows(list.data?.items);
  useEffect(()=>{ if (initialPlayer) setSelected(initialPlayer); },[initialPlayer]);
  useEffect(()=>{if(!selected&&items.length) setSelected(idOf(items[0]));},[list.data,selected]);
  const detail=useAdminData<Row>(request,selected?`/players/${encodeURIComponent(selected)}`:null,refresh);
  const grants=useAdminData<Row>(request,selected&&tab==='Unlocks'?`/players/${encodeURIComponent(selected)}/grants`:null,refresh);
  const adjustments=useAdminData<Row>(request,selected&&tab==='Ratings'?`/players/${encodeURIComponent(selected)}/adjustments`:null,refresh);
  const recovery=useAdminData<Row>(request,selected&&tab==='Recovery'?`/players/${encodeURIComponent(selected)}/recovery`:null,refresh);
  const player=row(detail.data?.player);
  const pName=textOf(player.displayName||player.username,'Player');
  const id=idOf(player), safeId=encodeURIComponent(id);
  const owner=id===ownerId||player.isOwner===true;
  const restrictions=rows(detail.data?.restrictions);
  const activeRestrictions=restrictions.filter(r=> !r.revokedAt && !/expired|revoked/i.test(textOf(r.status,'')));
  const ratingData=row(player.ratings);
  const profile=row(player.profile);
  const progression=row(detail.data?.progression);
  const stats=row(detail.data?.onlineProgression);
  const showRestrict=(type:string)=>openAction(restrictionAction(id,type,pName));
  const downloadPGN=(game:Row)=>{if(typeof game.pgn!=='string'||!game.pgn)return;const url=URL.createObjectURL(new Blob([game.pgn],{type:'application/x-chess-pgn'}));const a=document.createElement('a');a.href=url;a.download=`ascendra-${idOf(game).replace(/[^a-zA-Z0-9_-]/g,'')}.pgn`;a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);};
  const warning=()=>openAction({title:'Send warning',explanation:`Record a warning for ${pName} without blocking chess.`,path:`/players/${safeId}/warnings`,fields:[{key:'message',label:'Player-facing warning',type:'textarea'},{key:'evidence',label:'Evidence / report reference'}]});
  const ratingAdjust=(category:string)=>openAction({title:`Correct ${titleCase(category)} rating`,explanation:'Apply an audited adjustment rather than replacing or deleting rating history.',path:`/players/${safeId}/ratings`,fields:[{key:'delta',label:'Rating adjustment (+ / −)',type:'number',required:true},{key:'matchId',label:'Associated match ID'}],transform:v=>({category,delta:Number(v.delta),matchId:v.matchId,idempotencyKey:crypto.randomUUID()}),danger:true});
  const grantReward=(kind:'xp'|'ap')=>openAction({title:`Correct ${kind.toUpperCase()} balance`,path:`/players/${safeId}/rewards`,fields:[{key:'delta',label:'Balance adjustment (+ / −)',type:'number',required:true}],transform:v=>({[kind+'Delta']:Number(v.delta),idempotencyKey:crypto.randomUUID()}),confirmation:'I confirm this balance adjustment for the selected player.'});
  const grant=(kind:'kingdom'|'army'|'relic')=>{
    const catalog=row(grants.data?.catalog), items=rows(catalog[kind==='army'?'armies':kind==='relic'?'relics':'kingdoms']);
    openAction({title:kind==='kingdom'?'Manual Kingdom Unlock':kind==='relic'?'Manual Relic Grant':'Manual Army Unlock',explanation:`Grant selected ${kind}s to ${pName}. Legitimately earned entitlements must remain independent.`,
      path:`/players/${safeId}/grants`,fields:[{key:'ids',label:kind==='kingdom'?'Kingdoms':kind==='relic'?'Relics':'Armies',type:'multi',required:true,choices:items.map(r=>({value:idOf(r),label:textOf(r.name||r.displayName||r.title||r.id),image:kind==='relic'?undefined:kingdomAvatar(textOf(r.armyId??registry.bots.find(b=>b.id===r.id)?.armyId??r.id,'')),color:kind==='relic'?textOf(r.colorHex,''):undefined}))}],
      transform:v=>({kind,ids:v.ids,confirmBulk:true}),confirmation:'I confirm the selected unlocks and target player.'});
  };
  return <>
    <SectionTitle title="Player management" subtitle="Manage access, rewards and account recovery."/>
    <div className="ac-player-layout">
      <Panel title="Players" end={<span className="ac-muted">{list.data?.total!==undefined?`${list.data.total} accounts`:'Accounts'}</span>} className="ac-player-directory">
        <div className="ac-pad"><SearchBox value={query} onChange={setQuery} placeholder="Search name, email or player ID"/></div>
        {list.loading?<Loading/>:list.error?<ErrorState error={list.error} retry={list.retry}/>:items.length===0?<div className="ac-empty">No players found.</div>:items.map(item=><button type="button" key={idOf(item)} onClick={()=>{setSelected(idOf(item));setTab('Moderation')}} className={`ac-player-list-row ${idOf(item)===selected?'selected':''}`}>
          <Avatar player={item}/><span><strong>{textOf(item.displayName||item.username)}</strong><small>{textOf(item.playerCode||item.id)}</small></span>{item.online===true||item.isOnline===true?<i className="ac-online-dot" title="Online"/>:null}
        </button>)}
        <Pagination total={Number(list.data?.total??0)} page={page} limit={limit} onPage={setPage}/>
      </Panel>
      <Panel className="ac-player-record">
        {!selected?<div className="ac-empty">Select a player to review their account.</div>:detail.loading?<Loading/>:detail.error?<ErrorState error={detail.error} retry={detail.retry}/>:!id?<div className="ac-empty">No player record returned.</div>:<>
          <header className="ac-player-hero"><Avatar player={player} large/><div><h2>{pName}</h2><p>{textOf(player.playerCode||id)} <span>/</span> {textOf(player.countryCode)}</p></div><Badge value={player.status}/></header>
          <RatingStrip ratings={ratingData}/>
          <div className="ac-tabs" role="tablist" aria-label="Player management sections">{['Overview','Moderation','Ratings','Unlocks','Recovery','Games','History'].map(t=><button key={t} role="tab" aria-selected={t===tab} className={t===tab?'selected':''} onClick={()=>setTab(t)}>{t}</button>)}</div>
          <div role="tabpanel">
          {tab==='Overview'&&<div className="ac-pad">
            <KeyValues fields={[
              {label:'Username',value:textOf(player.username)},{label:'Account ID',value:id},{label:'Registered email',value:textOf(player.email)},
              {label:'Email verification',value:<Badge value={player.emailVerified===true?'Verified':player.emailVerified===false?'Unverified':'Unavailable'}/>},
              {label:'Country',value:textOf(player.countryCode)},{label:'Registered',value:dateOf(player.createdAt)},
              {label:'Last active',value:dateOf(player.lastSeenAt||player.lastActiveAt||player.lastActive)},{label:'Account type',value:player.isGuest?'Guest':titleCase(textOf(player.role,'Player'))},
              {label:'Online status',value:player.isOnline===undefined&&player.online===undefined?'—':(player.isOnline||player.online?'Online':'Offline')},
              {label:'App version',value:textOf(player.appVersion)},{label:'XP',value:numeric(profile.totalXp??progression.totalXp??player.totalXp??player.xp)},{label:'AP',value:numeric(profile.apBalance??progression.apBalance??player.apBalance??player.ap)},
              {label:'Kingdom progression',value:numeric(progression.highestDefeatedBotElo??player.highestDefeatedBotElo)},{label:'Ranked games',value:numeric(stats.verifiedRankedGames)},{label:'Active sessions',value:numeric(player.activeSessionCount)},
            ]}/>
          </div>}
          {tab==='Moderation'&&<>
            {owner?<div className="ac-pad"><div className="ac-notice"><ShieldAlert size={17}/> Owner account is protected from self-lockout.</div></div>:<>
              <ActionRow icon={<Ban size={20}/>} title="Ban account" subtitle="Block sign-in and end all sessions" kind="red" onClick={()=>showRestrict('account')}/>
              <ActionRow icon={<MessageSquareOff size={20}/>} title="Restrict chat" subtitle="Disable messages while keeping game access" kind="gold" onClick={()=>showRestrict('chat')}/>
              <ActionRow icon={<Swords size={20}/>} title="Restrict ranked play" subtitle="Keep casual and practice games available" onClick={()=>showRestrict('ranked')}/>
              <ActionRow icon={<ShieldAlert size={20}/>} title="Send warning" subtitle="Record a warning and explain the rule" kind="gold" onClick={warning}/>
              <details className="ac-more"><summary>Additional independent restrictions</summary>{[
                ['friend','Friend challenges'],['social','Social interaction'],['profile','Profile editing'],['username','Username changes'],['avatar','Avatar uploads'],['leaderboard','Leaderboard visibility'],
              ].map(([k,label])=><ActionRow key={k} icon={<Lock size={19}/>} title={`Restrict ${label.toLowerCase()}`} subtitle="Apply an independent timed or permanent restriction" onClick={()=>showRestrict(k)}/>)}</details>
            </>}
            {activeRestrictions.length>0&&<div className="ac-pad"><h3>Active restrictions</h3>{activeRestrictions.map(r=><article className="ac-mini-record" key={idOf(r)}><div><strong>{restrictionLabels[textOf(r.type)]??titleCase(textOf(r.type))}</strong><p>{textOf(r.reason)}</p><small>{r.expiresAt?dateOf(r.expiresAt):'Permanent'} · {titleCase(textOf(r.status))}</small></div><button className="ac-button small" onClick={()=>openAction({title:'Remove restriction',explanation:'Only this restriction is revoked; other restrictions remain in effect.',method:'DELETE',path:`/players/${safeId}/restrictions/${encodeURIComponent(idOf(r))}`,confirmation:'I confirm revocation of this restriction only.'})}>Remove</button></article>)}</div>}
            {rows(detail.data?.warnings).length>0&&<div className="ac-pad"><h3>Recorded warnings</h3><Table items={rows(detail.data?.warnings)} columns={[{label:'Reason',field:'reason'},{label:'Message',field:'message'},{label:'Issued',render:r=>dateOf(r.createdAt)}]}/></div>}
          </>}
          {tab==='Ratings'&&<div className="ac-pad">
            <h3>Category rating administration</h3><p className="ac-muted">One competitive pool per time control, shared between online humans and AI. Offline results are excluded. Changes are audited.</p>
            <Table items={categories.map(category=>({category,...row(ratingData[category])}))} columns={[{label:'Category',render:r=>titleCase(String(r.category))},{label:'Current',render:r=>numeric(r.rating)},{label:'Rated games',render:r=>numeric(r.gamesPlayed)},{label:'Highest',render:r=>numeric(r.highestRating??r.highest)},{label:'Action',render:r=> <button className="ac-button small" disabled={owner} onClick={()=>ratingAdjust(String(r.category))}>Adjust</button>}]}/>
            <p className="ac-muted small">An unavailable historical maximum is shown as —. Existing history is never fabricated.</p>
            <h3>Audited adjustments</h3>
            <DataState state={adjustments}>{d=><Table items={rows(d.items)} columns={[{label:'Category',render:r=>titleCase(textOf(r.category))},{label:'Previous',render:r=>numeric(row(r.before).rating??r.before)},{label:'Updated',render:r=>numeric(row(r.after).rating??r.after)},{label:'Reason',field:'reason'},{label:'Status',render:r=><Badge value={r.status}/>},{label:'Action',render:r=>r.status==='applied'&&!r.reversalOf?<button className="ac-button small" disabled={owner} onClick={()=>openAction({title:'Reverse rating adjustment',explanation:'Add a new audited reversal instead of deleting the original adjustment.',path:`/players/${safeId}/adjustments/${encodeURIComponent(idOf(r))}/reverse`,transform:v=>({idempotencyKey:crypto.randomUUID()}),danger:true})}>Reverse</button>:null}]}/>}</DataState>
          </div>}
          {tab==='Unlocks'&&<div className="ac-pad">
            <DataState state={grants}>{data=><>
              {owner&&data.ownerEntitlements&&<div className="ac-notice"><Crown size={17}/> Owner access: {Array.isArray(row(data.ownerEntitlements).kingdomIds)?(row(data.ownerEntitlements).kingdomIds as unknown[]).length:0} kingdoms, all corresponding army cosmetics and granted relics. Ranked results, earned achievements, XP and AP remain genuine.</div>}
              <div className="ac-subhead"><div><h3>Manual grants</h3><p className="ac-muted">Use existing Kingdom or army catalogues.</p></div><div className="ac-flex"><button className="ac-button primary" disabled={owner} onClick={()=>grant('kingdom')}><Crown size={16}/> Unlock Kingdom</button><button className="ac-button" disabled={owner} onClick={()=>grant('army')}><Gift size={16}/> Grant army</button>{Array.isArray(data.availableKinds)&&data.availableKinds.includes('relic')&&<button className="ac-button" disabled={owner} onClick={()=>grant('relic')}><Trophy size={16}/> Grant relic</button>}</div></div>
              <div className="ac-balance"><span>XP <strong>{numeric(row(data.balances).xp)}</strong></span><button className="ac-button small" disabled={owner} onClick={()=>grantReward('xp')}>Correct XP</button><span>AP <strong>{numeric(row(data.balances).ap)}</strong></span><button className="ac-button small" disabled={owner} onClick={()=>grantReward('ap')}>Correct AP</button></div>
              <Table items={rows(data.items)} columns={[{label:'Item',render:r=>textOf(r.itemName||r.name||rows(row(data.catalog)[r.kind==='kingdom'?'kingdoms':r.kind==='relic'?'relics':'armies']).find(item=>item.id===r.resourceId)?.name||r.resourceId||r.itemId||r.kind)},{label:'Kind',render:r=>titleCase(textOf(r.kind))},{label:'Reason',field:'reason'},{label:'Granted',render:r=>dateOf(r.createdAt)},{label:'Action',render:r=>r.revokedAt?<Badge value="Revoked"/>:<button className="ac-button small" disabled={owner} onClick={()=>openAction({title:'Revoke manual grant',explanation:'Only the selected manual grant is revoked. Earned entitlement is not removed.',path:`/players/${safeId}/grants/${encodeURIComponent(idOf(r))}/revoke`,danger:true})}>Revoke grant</button>}]}/>
              <p className="ac-muted small">Other cosmetic and badge grants remain unavailable without an appropriate backend catalogue.</p>
            </>}</DataState>
          </div>}
          {tab==='Recovery'&&(owner?<div className="ac-pad ac-notice"><ShieldAlert size={17}/> Use the normal account recovery workflow for the protected owner account.</div>:<>
            <ActionRow icon={<KeyRound size={20}/>} title="Send Password Reset Link" subtitle="Send a single-use link to the registered address; no password or token shown" kind="gold" onClick={()=>openAction({title:'Send password reset link',explanation:`Initiate verified recovery for ${pName}. The recipient chooses their own password. The console never receives reset tokens.${recovery.data?.emailConfigured===false?' Email delivery is not configured on this server; no link can be sent until configured.':''}`,path:`/players/${safeId}/password-reset`,confirmation:'I confirm a verified support request and the selected account.'})}/>
            <ActionRow icon={<Mail size={20}/>} title="Open Email Recovery Case" subtitle="Record ownership verification request; do not directly transfer ownership" onClick={()=>openAction({title:'Open verified email recovery case',explanation:'A recovery case is recorded. Changing ownership requires separate verification of both the account and the new address; an unverified email is never applied.',path:`/players/${safeId}/recovery`,fields:[{key:'newEmail',label:'Proposed new email (optional)'}],confirmation:'I understand this opens a recovery case, not an immediate email change.'})}/>
            <ActionRow icon={<UserPen size={20}/>} title="Correct player profile" subtitle="Correct username, display name or country; username changes revoke sessions" onClick={()=>openAction({title:'Correct player profile',path:`/players/${safeId}/profile`,fields:[{key:'username',label:'Username',initial:textOf(player.username,'')},{key:'displayName',label:'Display name',initial:pName},{key:'countryCode',label:'Country code',initial:textOf(player.countryCode,'')}],confirmation:'I confirm the profile correction for the selected player.'})}/>
            <ActionRow icon={<LogOut size={20}/>} title="Force logout from all devices" subtitle="Revoke the selected player's existing sessions without changing their password" kind="gold" onClick={()=>openAction({title:'Force player logout',path:`/players/${safeId}/logout`,danger:true})}/>
            <ActionRow icon={<ImageMinus size={20}/>} title="Remove inappropriate avatar" subtitle="Remove the stored profile image; preserve profile and chess progress" kind="red" onClick={()=>openAction({title:'Remove player avatar',path:`/players/${safeId}/avatar/remove`,payload:{confirmation:'REMOVE'},danger:true})}/>
            <div className="ac-pad">
              <h3>Account recovery history</h3>
              <DataState state={recovery}>{d=><>
                <div className="ac-notice">{d.emailConfigured===true?'Email service configured. Delivery is confirmed only by the server.':'Email provider configuration is not confirmed.'}</div>
                <KeyValues fields={[{label:'Email verified',value:textOf(d.verifiedEmail)},{label:'Direct email change',value:d.emailChangeAvailable===true?'Player-verified recovery available':'Unavailable — ownership verification required'}]}/>
                <Table items={rows(d.items)} columns={[{label:'Case ID',field:'id'},{label:'Proposed address',field:'proposedEmail'},{label:'Reason',field:'reason'},{label:'Status',render:r=><Badge value={r.status}/>},{label:'Opened',render:r=>dateOf(r.createdAt)},{label:'Provider',render:r=>textOf(r.providerStatus)},{label:'Action',render:r=>['ownership_verification_required','email_verification_pending'].includes(String(r.status))?<button className="ac-button small" onClick={()=>openAction({title:'Cancel recovery case',path:`/players/${safeId}/recovery/${encodeURIComponent(idOf(r))}/cancel`,confirmation:'Confirm cancellation of this recovery case.'})}>Cancel case</button>:null}]}/>
              </>}</DataState>
              <p className="ac-muted">Account changes beyond the verified recovery APIs are unavailable. No passwords, hashes or recovery tokens are exposed.</p>
            </div>
          </>)}
          {tab==='Games'&&<div className="ac-pad"><h3>Recent game history</h3><Table items={rows(detail.data?.recentGames)} columns={[{label:'Match ID',field:'id'},{label:'Mode',render:r=>titleCase(textOf(r.mode))},{label:'Time',field:'timeControlLabel'},{label:'Status',render:r=><Badge value={r.status}/>},{label:'Completed',render:r=>dateOf(r.completedAt)},{label:'PGN',render:r=>typeof r.pgn==='string'&&r.pgn?<button className="ac-button small" onClick={()=>downloadPGN(r)}>Download PGN</button>:'—'}]}/></div>}
          {tab==='History'&&<div className="ac-pad"><h3>Administrative audit history</h3><Table items={rows(detail.data?.audit)} columns={safeAuditCols}/><h3>Restriction history</h3><Table items={restrictions} columns={[{label:'Type',render:r=>titleCase(textOf(r.type))},{label:'Reason',field:'reason'},{label:'Status',render:r=><Badge value={r.status}/>},{label:'Created',render:r=>dateOf(r.createdAt)},{label:'Expiration',render:r=>r.expiresAt?dateOf(r.expiresAt):'Permanent'}]}/></div>}
          </div>
        </>}
      </Panel>
    </div>
  </>;
}
