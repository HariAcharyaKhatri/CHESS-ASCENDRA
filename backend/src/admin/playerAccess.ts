import type { Request, Response } from 'express';
import type { AscendraStore } from '../store/inMemoryStore.js';
import { DomainError } from '../store/inMemoryStore.js';
import type { AdminSecurity, RestrictionType } from './security.js';
import { getAdminRemoteConfig } from './adminOpsState.js';

const securityForStore = new WeakMap<AscendraStore, AdminSecurity>();
export function bindAdminAccess(store: AscendraStore, admin: AdminSecurity): void {
  securityForStore.set(store, admin);
}
// Only the immutable startup owner config is authoritative. This is a
// private entitlement, not a role claim, username, email or request flag.
export function ownerEntitled(store: AscendraStore, userId: string): boolean {
  const user=store.users.get(userId);
  return Boolean(user && !user.isGuest && user.status==='active' && securityForStore.get(store)?.isOwner(userId));
}
export function playerRestricted(store: AscendraStore, userId: string, type: RestrictionType): boolean {
  return securityForStore.get(store)?.hasRestriction(userId, type) ?? false;
}
export function assertPlayerAllowed(store: AscendraStore, userId: string, type: RestrictionType): void {
  securityForStore.get(store)?.assertAllowed(userId, type);
}
export function assertNotOwner(store: AscendraStore, userId: string): void {
  if (securityForStore.get(store)?.isOwner(userId)) throw new DomainError(403,'The owner account is protected','ADMIN_OWNER_PROTECTED');
}
export function assertNoAdminPairConflict(store: AscendraStore, a: string, b: string): void {
  securityForStore.get(store)?.assertNoAdminPairConflict(a,b);
}
export function adminPairConflict(store: AscendraStore, a: string, b: string): boolean {
  return securityForStore.get(store)?.adminPairConflict(a,b) ?? false;
}

export type NewFeature = 'registration' | 'matchmaking' | 'ai' | 'friend' | 'room' | 'review';
export function featureEnabled(store: AscendraStore, feature: NewFeature): boolean {
  const cfg = getAdminRemoteConfig(store);
  // Maintenance prevents new online sessions/matches, not reconnect, moves, resignation
  // or existing review submission. Users can still sign in and see the notice.
  if (cfg.maintenanceMode && feature !== 'review') return false;
  switch (feature) {
    case 'registration': return cfg.registrationEnabled;
    case 'matchmaking': return cfg.matchmakingEnabled;
    case 'ai': return cfg.matchmakingEnabled && cfg.aiFallbackEnabled;
    case 'friend': return cfg.friendChallengesEnabled;
    case 'room': return cfg.privateRoomsEnabled;
    case 'review': return cfg.gameReviewEnabled;
  }
}
export function assertFeature(store: AscendraStore, feature: NewFeature): void {
  if (!featureEnabled(store, feature)) throw new DomainError(503,
    'This feature is temporarily unavailable. Please try again later.', 'FEATURE_UNAVAILABLE');
}
export function fallbackWaitSeconds(store: AscendraStore, defaultValue: number): number {
  return getAdminRemoteConfig(store).aiFallbackWaitSeconds ?? defaultValue;
}

/** Only player-facing restriction details; no admin evidence/internal notes. */
export function restrictionResponse(admin: AdminSecurity, userId: string, res: Response) {
  const restriction = admin.activeRestrictions(userId).find(r => r.type === 'account');
  return res.status(403).json({
    error: restriction?.message ?? 'Account access is restricted. Contact Help & Support to appeal.',
    code: 'ACCOUNT_RESTRICTION',
    restriction: restriction ? { id: restriction.id, type: restriction.type,
      reasonCategory: restriction.reasonCategory, expiresAt: restriction.expiresAt, message: restriction.message } : null,
  });
}

export function assertRequestRestrictions(store: AscendraStore, userId: string, req: Request): void {
  const path = req.path;
  const method = req.method.toUpperCase();
  if (!['POST', 'PUT', 'PATCH', 'DELETE'].includes(method)) return;
  if (path === '/api/v1/profiles/me' && method === 'PUT') {
    assertPlayerAllowed(store, userId, 'profile');
    if (typeof req.body?.username === 'string') assertPlayerAllowed(store, userId, 'username');
  }
  if (path === '/api/v1/profiles/me/avatar' && method === 'PUT') {
    assertPlayerAllowed(store, userId, 'avatar');
  }
  // Blocking/unblocking and declining/cancelling are intentionally allowed;
  // a restriction must not prevent safety or cleanup actions.
  if (path === '/api/v1/friends/requests' && method === 'POST') {
    assertPlayerAllowed(store, userId, 'social');
  }
  if (/^\/api\/v1\/friends\/requests\/[^/]+\/respond$/.test(path) && (req.body?.accept === true || req.body?.action === 'accept')) {
    assertPlayerAllowed(store, userId, 'social');
  }
  if (/^\/api\/v1\/friends\/[^/]+\/challenge$/.test(path) && method === 'POST') {
    assertFeature(store, 'friend');
    assertPlayerAllowed(store, userId, 'friend');
    assertPlayerAllowed(store, userId, 'social');
    if (req.body?.mode === 'ranked') assertPlayerAllowed(store, userId, 'ranked');
  }
  if (/^\/api\/v1\/friends\/challenges\/[^/]+\/respond$/.test(path) && (req.body?.accept === true || req.body?.action === 'accept')) {
    assertFeature(store, 'friend');
    assertPlayerAllowed(store, userId, 'friend');
    assertPlayerAllowed(store, userId, 'social');
    if (req.body?.mode === 'ranked') assertPlayerAllowed(store, userId, 'ranked');
  }
  if (method === 'POST' && (path === '/api/v1/rooms' || /^\/api\/v1\/rooms\/[^/]+\/join$/.test(path))) {
    assertFeature(store, 'room');
    assertPlayerAllowed(store, userId, 'friend');
    if (req.body?.mode === 'ranked') assertPlayerAllowed(store, userId, 'ranked');
  }
  if (method === 'POST' && (/^\/api\/v1\/reviews\/jobs\/[^/]+\/claim$/.test(path) || /^\/api\/v1\/matches\/[^/]+\/review\/jobs$/.test(path))) {
    assertFeature(store, 'review');
  }
}
