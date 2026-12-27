import type { AscendraStore } from '../store/inMemoryStore.js';
import { DomainError } from '../store/inMemoryStore.js';

const reservations=new WeakMap<AscendraStore,Map<string,string>>();
const locks=new WeakMap<AscendraStore,Set<string>>();
export function assertEmailNotReserved(store:AscendraStore,address:string|null|undefined,userId?:string):void {
  if(!address)return;
  const holder=reservations.get(store)?.get(address.trim().toLowerCase());
  if(holder&&holder!==userId)throw new DomainError(409,'Email unavailable','EMAIL_EXISTS');
}
export function assertNoEmailChangeInProgress(store:AscendraStore,userId:string):void {
  if(locks.get(store)?.has(userId))throw new DomainError(409,'Account security update in progress. Try again shortly.','EMAIL_CHANGE_IN_PROGRESS');
}
export function reserveEmailChange(store:AscendraStore,userId:string,address:string):()=>void {
  assertNoEmailChangeInProgress(store,userId);
  assertEmailNotReserved(store,address,userId);
  const l=locks.get(store)??new Set<string>();locks.set(store,l);l.add(userId);
  const rs=reservations.get(store)??new Map<string,string>();reservations.set(store,rs);rs.set(address,userId);
  return ()=>{l.delete(userId);if(rs.get(address)===userId)rs.delete(address);};
}
