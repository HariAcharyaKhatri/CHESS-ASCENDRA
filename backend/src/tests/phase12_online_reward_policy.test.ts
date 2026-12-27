import {describe,it,expect} from 'vitest';
import {loadConfig} from '../config/index.js';
import {AscendraStore} from '../store/inMemoryStore.js';
import {opsState, remoteSettingsSchema, defaultRemoteSettings} from '../admin/adminOpsState.js';
import {serializeStorePayload, hydrateStoreFromPayload} from '../database/postgresPersistence.js';
import {onlineRewardTierSchema} from '../modules/economy/onlineRewardPolicy.js';
import type { MatchRecord } from '../store/types.js';

const tier={winXp:250,drawXp:125,lossXpMin:25,lossXpMax:60,winAp:95,drawAp:0 as const,lossAp:0 as const};
function setup(){
  const store=new AscendraStore(structuredClone(loadConfig()));
  const p=Array.from({length:6},(_,i)=>store.createUser({username:`PolicyPlayer${i}`}));
  const mod=store.createUser({username:'PolicyMod',role:'moderator'});
  const make=(i:number,mode:'ranked_online'|'casual_online'='ranked_online',initialSeconds=180)=>store.createOnlineMatch({mode,timeCategory:'blitz',timeControlLabel:'3+0',initialSeconds,incrementSeconds:0,whiteUserId:p[i].id,blackUserId:p[i+1].id});
  return {store,p,mod,make};
}
function finish(store:AscendraStore,m:MatchRecord,moderatorId:string){
  const moves=['e2e4','e7e5','d1h5','b8c6','f1c4','g8f6','h5f7'];
  moves.forEach((uci,i)=>store.applyOnlineMove(m.id,i%2===0?m.whiteUserId!:m.blackUserId!,uci));
  const inv=[...store.investigations.values()].find(x=>x.matchId===m.id);
  if(inv)store.resolveInvestigation(moderatorId,inv.id,'cleared','Legitimate local regression game');
  expect(m.status).toBe('completed');
}

describe('Phase12 online reward policy',()=>{
  it('validates bounded integer whole tiers, category keys and non-farmable draw/loss AP',()=>{
    expect(onlineRewardTierSchema.safeParse(tier).success).toBe(true);
    for(const invalid of [{winXp:-1},{winXp:1001},{winAp:301},{winXp:1.1},{drawAp:1},{lossAp:1},{lossXpMin:61},{drawXp:59},{winXp:124}]){
      expect(onlineRewardTierSchema.safeParse({...tier,...invalid}).success).toBe(false);
    }
    expect(remoteSettingsSchema.parse(defaultRemoteSettings).onlineRewardOverrides).toEqual({});
    expect(remoteSettingsSchema.safeParse({...defaultRemoteSettings,onlineRewardOverrides:{blitz:tier}}).success).toBe(true);
    expect(remoteSettingsSchema.safeParse({...defaultRemoteSettings,onlineRewardOverrides:{unknown:tier}}).success).toBe(false);
  });
  it('captures only new ranked human matches and preserves old/in-flight and persisted snapshots',()=>{
    const {store,make,mod}=setup();
    const old=make(0);
    const legacy=make(2); delete legacy.onlineRewardTierSnapshot;
    opsState(store).settings={...defaultRemoteSettings,onlineRewardOverrides:{blitz:tier}};
    const newer=make(4);
    expect(old.onlineRewardTierSnapshot?.winXp).toBe(100);
    expect(newer.onlineRewardTierSnapshot).toEqual(tier);
    expect(store.config.economy.onlineRewards.blitz.winXp).toBe(100);
    // A separate hydrated store simulates a restart after a config rollback.
    const restored=new AscendraStore(structuredClone(loadConfig()));
    hydrateStoreFromPayload(restored,JSON.parse(JSON.stringify(serializeStorePayload(store))));
    opsState(restored).settings={...defaultRemoteSettings,onlineRewardOverrides:{blitz:{...tier,winXp:300}}};
    for(const [original,xp,ap] of [[old,100,40],[legacy,100,40],[newer,250,95]] as const){
      const m=restored.matches.get(original.id)!;
      finish(restored,m,mod.id);
      expect(m.xpAwardedWhite).toBe(xp);
      expect(m.apAwardedWhite).toBe(ap);
    }
    expect(newer.onlineRewardTierSnapshot).toEqual(tier);
  });
  it('awards reduced casual XP without AP or ranked overrides; does not apply overrides to another category',()=>{
    const {store,make,mod}=setup();
    opsState(store).settings={...defaultRemoteSettings,onlineRewardOverrides:{blitz:tier}};
    const casual=make(0,'casual_online');
    const rapid=make(2,'ranked_online',600);
    expect(casual.onlineRewardTierSnapshot).toBeUndefined();
    expect(rapid.onlineRewardTierSnapshot).toEqual(store.config.economy.onlineRewards.rapid);
    finish(store,casual,mod.id);
    expect(casual.xpAwardedWhite).toBe(50);
    expect(casual.apAwardedWhite).toBe(0);
    finish(store,rapid,mod.id);
    expect(rapid.xpAwardedWhite).toBe(200);
  });
});
