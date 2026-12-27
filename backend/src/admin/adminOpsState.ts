import type { AscendraStore } from '../store/inMemoryStore.js';
import { z } from 'zod';
import fs from 'node:fs';
import path from 'node:path';
import { resolveConfigDir } from '../config/index.js';
import { ownerEntitled } from './playerAccess.js';
import { onlineRewardTierSchema } from '../modules/economy/onlineRewardPolicy.js';

export const remoteSettingsSchema = z.object({
  maintenanceMode: z.boolean(),
  registrationEnabled: z.boolean(),
  matchmakingEnabled: z.boolean(),
  aiFallbackEnabled: z.boolean(),
  aiFallbackWaitSeconds: z.number().int().min(3).max(300).nullable(),
  friendChallengesEnabled: z.boolean(),
  privateRoomsEnabled: z.boolean(),
  gameReviewEnabled: z.boolean(),
  voiceChessEnabled: z.boolean(),
  minimumSupportedWebVersion: z.string().regex(/^\d{1,4}\.\d{1,4}\.\d{1,4}$/).nullable(),
  mandatoryWebUpdate: z.boolean(),
  onlineRewardOverrides:z.object({bullet:onlineRewardTierSchema,blitz:onlineRewardTierSchema,rapid:onlineRewardTierSchema,classical:onlineRewardTierSchema}).partial().strict(),
  optionalUpdateNotice: z.string().trim().max(300).nullable(),
}).strict();
export type AdminRemoteSettings = z.infer<typeof remoteSettingsSchema>;
export const defaultRemoteSettings: Readonly<AdminRemoteSettings> = Object.freeze({
  maintenanceMode: false, registrationEnabled: true, matchmakingEnabled: true,
  aiFallbackEnabled: true, aiFallbackWaitSeconds: null, friendChallengesEnabled: true,
  privateRoomsEnabled: true, gameReviewEnabled: true, voiceChessEnabled:true, minimumSupportedWebVersion:null, mandatoryWebUpdate:false, onlineRewardOverrides:{}, optionalUpdateNotice: null,
});
export interface AdminGrant {
  id:string; userId:string; kind:'army'|'kingdom'|'relic'; resourceId:string; reason:string;
  issuedBy:string; createdAt:string; revokedAt:string|null; revokedBy:string|null; revokeReason:string|null;
}
export const kingdomOverrideSchema=z.object({
  enabled:z.boolean(),armyAvailable:z.boolean(),requiredConquestWins:z.number().int().min(1).max(1000),
  requiredOnlineGamesGate:z.number().int().min(0).max(100_000),pointsPrice:z.number().int().min(1).max(10_000_000),
  veteranGamesRequired:z.number().int().min(1).max(100_000),veteranWinsRequired:z.number().int().min(1).max(100_000),
}).strict();
export type KingdomOverride=z.infer<typeof kingdomOverrideSchema>;
export interface OpsState {
  grants: Map<string, AdminGrant>;
  kingdomOverrides: Map<string,KingdomOverride>;
  changingKingdoms: Set<string>;
  changingAi: Set<string>;
  settings: AdminRemoteSettings;
  version: string|null;
  updatedAt: string|null;
}
const states = new WeakMap<AscendraStore, OpsState>();
export function opsState(store: AscendraStore): OpsState {
  let s = states.get(store);
  if (!s) { s={grants:new Map(),kingdomOverrides:new Map(),changingKingdoms:new Set(),changingAi:new Set(),settings:{...defaultRemoteSettings},version:null,updatedAt:null};states.set(store,s); }
  return s;
}
export function getAdminRemoteConfig(store: AscendraStore): Readonly<AdminRemoteSettings> {
  return opsState(store).settings;
}
export function manualArmyIds(store: AscendraStore, userId:string): string[] {
  return [...opsState(store).grants.values()].filter(g=>g.userId===userId && g.kind==='army' && !g.revokedAt).map(g=>g.resourceId);
}
export function manualKingdomIds(store: AscendraStore, userId:string): string[] {
  return [...opsState(store).grants.values()].filter(g=>g.userId===userId && g.kind==='kingdom' && !g.revokedAt).map(g=>g.resourceId);
}
/** Computed, non-persisted entitlements; never mutate earned progression.
 * A future owner configuration change removes the old owner's overlay. */
export function ownerEntitlements(store:AscendraStore,userId:string) {
  if(!ownerEntitled(store,userId))return null;
  return {kingdomIds:store.config.registry.bots.map(b=>b.id),
    armyIds:store.config.registry.bots.map(b=>b.armyId),
    relicIds:relicCatalogue().filter(r=>r.requiredVerifiedWins>0).map(r=>r.id)};
}
export function effectiveArmyIds(store:AscendraStore,userId:string):string[]{
  return [...new Set([...manualArmyIds(store,userId),...(ownerEntitlements(store,userId)?.armyIds??[])])];
}
export function effectiveKingdomIds(store:AscendraStore,userId:string):string[]{
  return [...new Set([...manualKingdomIds(store,userId),...(ownerEntitlements(store,userId)?.kingdomIds??[])])];
}
export function effectiveArmyOwned(store:AscendraStore,userId:string,armyId:string):boolean{
  return effectiveArmyIds(store,userId).includes(armyId);
}
export function effectiveKingdomUnlocked(store:AscendraStore,userId:string,botId:string):boolean{
  return effectiveKingdomIds(store,userId).includes(botId);
}
export function manualArmyOwned(store: AscendraStore,userId:string,armyId:string):boolean {
 return manualArmyIds(store,userId).includes(armyId);
}
export function manualKingdomUnlocked(store: AscendraStore,userId:string,botId:string):boolean {
 return manualKingdomIds(store,userId).includes(botId);
}

export function kingdomEnabled(store:AscendraStore,botId:string):boolean {
  return opsState(store).kingdomOverrides.get(botId)?.enabled??true;
}
export function kingdomArmyAvailable(store:AscendraStore,botId:string):boolean {
  return opsState(store).kingdomOverrides.get(botId)?.armyAvailable??true;
}
export function applyKingdomOverride(store:AscendraStore,botId:string,control:KingdomOverride) {
  const bot=store.getBotById(botId);
  if(!bot)return;
  const {enabled,armyAvailable,...rules}=control;
  Object.assign(bot,rules);
  // evaluateOnlineGate checks this map preferentially over bot fields.
  store.config.gates.onlineGatesByElo[String(bot.targetElo)]=rules.requiredOnlineGamesGate;
  opsState(store).kingdomOverrides.set(botId,control);
}

export function kingdomChanging(store:AscendraStore,id:string):boolean {return opsState(store).changingKingdoms.has(id);}
export function aiOpponentChanging(store:AscendraStore,id:string):boolean {return opsState(store).changingAi.has(id);}

const relicTierSchema=z.object({id:z.string().regex(/^relic_[a-z0-9_]+$/),name:z.string().min(1).max(80),requiredVerifiedWins:z.number().int().nonnegative(),colorHex:z.string().regex(/^#[0-9A-Fa-f]{6}$/),accentHex:z.string().regex(/^#[0-9A-Fa-f]{6}$/),assetPath:z.string().nullable()});
type RelicTier=z.infer<typeof relicTierSchema>;
let relics:RelicTier[]|undefined;
export function relicCatalogue():ReadonlyArray<RelicTier> {
  if(!relics){
    try {const content=JSON.parse(fs.readFileSync(path.join(resolveConfigDir(),'relics.v1.json'),'utf8'));
      relics=z.object({tiers:z.array(relicTierSchema)}).parse(content).tiers;}
    catch {relics=[];}
  }
  return relics;
}
export function grantedRelics(store:AscendraStore,userId:string) {
  const ids=new Set([...opsState(store).grants.values()].filter(g=>g.userId===userId&&g.kind==='relic'&&!g.revokedAt).map(g=>g.resourceId));
  // All grants are separately displayed as cosmetics, never the public earned
  // ranked-win relic. Do not disclose the configured owner identity publicly.
  for(const id of ownerEntitlements(store,userId)?.relicIds??[])ids.add(id);
  return relicCatalogue().filter(r=>ids.has(r.id)).map(r=>({id:r.id,name:r.name,colorHex:r.colorHex,accentHex:r.accentHex,assetPath:r.assetPath,provenance:'admin_granted' as const}));
}
