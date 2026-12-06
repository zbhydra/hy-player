import { SurfaceBinding } from '../core/player/PlayerTypes';

export enum SurfaceRole {
  FULLSCREEN = 'fullscreen', MINI = 'mini', PIP = 'pip', PREVIEW = 'preview', CAST_PLACEHOLDER = 'cast-local-placeholder'
}
export enum SurfaceLeaseState { FREE = 'free', BOUND = 'bound', PINNED = 'pinned', LOST = 'lost', RELEASED = 'released' }
export enum SurfacePoolState { UNINITIALIZED = 'UNINITIALIZED', READY = 'READY', DRAINING = 'DRAINING', DISPOSED = 'DISPOSED' }
export enum SurfaceLeaseEventKind {
  ACQUIRED = 'acquired', REBOUND = 'rebound', LOST = 'lost', PINNED = 'pinned',
  UNPINNED = 'unpinned', RELEASED = 'released', REFUSED = 'refused'
}

export interface SurfaceLeaseSnapshot {
  leaseId: string; role: SurfaceRole; surfaceId: string; epoch: number;
  refs: number; pinCount: number; pinned: boolean; state: SurfaceLeaseState;
}
export interface SurfaceLeaseEvent { kind: SurfaceLeaseEventKind; snapshot: SurfaceLeaseSnapshot; detail: string; }
export type SurfaceLeaseListener = (event: SurfaceLeaseEvent) => void;

export class SurfaceLease {
  readonly id: string;
  readonly role: SurfaceRole;
  private surfaceIdValue: string = '';
  private epochValue: number = 0;
  private refsValue: number = 0;
  private pinCountValue: number = 0;
  private stateValue: SurfaceLeaseState = SurfaceLeaseState.FREE;
  private listener: SurfaceLeaseListener | undefined;

  constructor(id: string, role: SurfaceRole, listener?: SurfaceLeaseListener) {
    this.id = id; this.role = role; this.listener = listener;
  }

  get surfaceId(): string { return this.surfaceIdValue; }
  get epoch(): number { return this.epochValue; }
  get refs(): number { return this.refsValue; }
  get pinCount(): number { return this.pinCountValue; }
  get pinned(): boolean { return this.pinCountValue > 0; }
  get state(): SurfaceLeaseState { return this.stateValue; }
  get token(): string { return this.id + '@' + this.epochValue; }

  snapshot(): SurfaceLeaseSnapshot {
    return {
      leaseId: this.id, role: this.role, surfaceId: this.surfaceIdValue, epoch: this.epochValue,
      refs: this.refsValue, pinCount: this.pinCountValue, pinned: this.pinned, state: this.stateValue
    };
  }
  binding(): SurfaceBinding { return { leaseId: this.id, surfaceId: this.surfaceIdValue, epoch: this.epochValue }; }
  private emit(kind: SurfaceLeaseEventKind, detail: string): void {
    this.listener?.({ kind: kind, snapshot: this.snapshot(), detail: detail });
  }

  acquire(surfaceId: string): boolean {
    if (surfaceId.length === 0 || this.stateValue === SurfaceLeaseState.RELEASED) {
      this.emit(SurfaceLeaseEventKind.REFUSED, 'acquire rejected'); return false;
    }
    if (this.stateValue === SurfaceLeaseState.BOUND || this.stateValue === SurfaceLeaseState.PINNED) {
      return this.surfaceIdValue === surfaceId ? true : this.rebind(surfaceId);
    }
    const wasLost: boolean = this.stateValue === SurfaceLeaseState.LOST;
    this.surfaceIdValue = surfaceId; this.epochValue++; this.refsValue = 1;
    this.stateValue = this.pinCountValue > 0 ? SurfaceLeaseState.PINNED : SurfaceLeaseState.BOUND;
    this.emit(wasLost ? SurfaceLeaseEventKind.REBOUND : SurfaceLeaseEventKind.ACQUIRED, 'epoch=' + this.epochValue);
    return true;
  }

  rebind(surfaceId: string): boolean {
    if (surfaceId.length === 0 || this.stateValue === SurfaceLeaseState.RELEASED || this.stateValue === SurfaceLeaseState.FREE) {
      this.emit(SurfaceLeaseEventKind.REFUSED, 'rebind rejected'); return false;
    }
    this.surfaceIdValue = surfaceId; this.epochValue++;
    this.stateValue = this.pinCountValue > 0 ? SurfaceLeaseState.PINNED : SurfaceLeaseState.BOUND;
    this.emit(SurfaceLeaseEventKind.REBOUND, 'epoch=' + this.epochValue);
    return true;
  }

  markLost(): boolean {
    if (this.stateValue === SurfaceLeaseState.LOST || this.stateValue === SurfaceLeaseState.RELEASED || this.stateValue === SurfaceLeaseState.FREE) {
      return false;
    }
    this.epochValue++; this.surfaceIdValue = ''; this.stateValue = SurfaceLeaseState.LOST;
    this.emit(SurfaceLeaseEventKind.LOST, 'epoch=' + this.epochValue);
    return true;
  }

  pin(reason: string): boolean {
    if (this.stateValue === SurfaceLeaseState.LOST || this.stateValue === SurfaceLeaseState.RELEASED || this.stateValue === SurfaceLeaseState.FREE) {
      this.emit(SurfaceLeaseEventKind.REFUSED, 'pin rejected reason=' + reason); return false;
    }
    this.pinCountValue++; this.stateValue = SurfaceLeaseState.PINNED;
    this.emit(SurfaceLeaseEventKind.PINNED, 'reason=' + reason + ' count=' + this.pinCountValue);
    return true;
  }

  unpin(reason: string): boolean {
    if (this.pinCountValue === 0) { return true; }
    this.pinCountValue--;
    if (this.stateValue === SurfaceLeaseState.PINNED && this.pinCountValue === 0) { this.stateValue = SurfaceLeaseState.BOUND; }
    this.emit(SurfaceLeaseEventKind.UNPINNED, 'reason=' + reason + ' count=' + this.pinCountValue);
    return true;
  }

  release(reason: string): boolean {
    if (this.stateValue === SurfaceLeaseState.RELEASED) { return true; }
    if (this.pinCountValue > 0) {
      this.emit(SurfaceLeaseEventKind.REFUSED, 'release refused: pinned count=' + this.pinCountValue); return false;
    }
    this.epochValue++; this.surfaceIdValue = ''; this.refsValue = 0; this.stateValue = SurfaceLeaseState.RELEASED;
    this.emit(SurfaceLeaseEventKind.RELEASED, 'reason=' + reason + ' epoch=' + this.epochValue);
    return true;
  }
}

export class SurfacePool {
  private poolState: SurfacePoolState = SurfacePoolState.UNINITIALIZED;
  private leases: Map<string, SurfaceLease> = new Map<string, SurfaceLease>();
  private roleToLeaseId: Map<string, string> = new Map<string, string>();
  private nextLeaseNumber: number = 0;
  private listener: SurfaceLeaseListener | undefined;

  constructor(listener?: SurfaceLeaseListener) { this.listener = listener; }
  get state(): SurfacePoolState { return this.poolState; }
  get leaseCount(): number { return this.leases.size; }

  acquire(role: SurfaceRole, surfaceId: string): SurfaceLease {
    if (surfaceId.length === 0) { throw new Error('SurfacePool.acquire: empty surfaceId'); }
    if (this.poolState === SurfacePoolState.DRAINING || this.poolState === SurfacePoolState.DISPOSED) {
      throw new Error('SurfacePool.acquire: pool is ' + this.poolState);
    }
    if (this.poolState === SurfacePoolState.UNINITIALIZED) { this.poolState = SurfacePoolState.READY; }
    if (role === SurfaceRole.PIP) {
      const root: SurfaceLease | undefined = this.getRootLease();
      if (root !== undefined && root.state !== SurfaceLeaseState.RELEASED) {
        if (root.surfaceId !== surfaceId || root.state === SurfaceLeaseState.LOST) { root.rebind(surfaceId); }
        this.roleToLeaseId.set(String(role), root.id);
        return root;
      }
    }
    const existingId: string | undefined = this.roleToLeaseId.get(String(role));
    if (existingId !== undefined) {
      const existing: SurfaceLease | undefined = this.leases.get(existingId);
      if (existing !== undefined && existing.state !== SurfaceLeaseState.RELEASED) {
        if (existing.surfaceId !== surfaceId || existing.state === SurfaceLeaseState.LOST) { existing.rebind(surfaceId); }
        return existing;
      }
      this.roleToLeaseId.delete(String(role));
    }
    const lease: SurfaceLease = new SurfaceLease('lease-' + (++this.nextLeaseNumber), role, this.listener);
    this.leases.set(lease.id, lease); this.roleToLeaseId.set(String(role), lease.id);
    lease.acquire(surfaceId);
    return lease;
  }

  getLease(role: SurfaceRole): SurfaceLease | undefined {
    const id: string | undefined = this.roleToLeaseId.get(String(role));
    return id !== undefined ? this.leases.get(id) : undefined;
  }
  getRootLease(): SurfaceLease | undefined { return this.getLease(SurfaceRole.FULLSCREEN) ?? this.getLease(SurfaceRole.MINI); }
  onSurfaceCreated(surfaceId: string): SurfaceLease { return this.acquire(SurfaceRole.FULLSCREEN, surfaceId); }

  onSurfaceChanged(surfaceId: string): SurfaceLease {
    const root: SurfaceLease | undefined = this.getRootLease();
    if (root === undefined || root.state === SurfaceLeaseState.RELEASED) { return this.acquire(SurfaceRole.FULLSCREEN, surfaceId); }
    if (root.surfaceId !== surfaceId || root.state === SurfaceLeaseState.LOST) { root.rebind(surfaceId); }
    return root;
  }

  onSurfaceDestroyed(surfaceId: string): boolean {
    if (surfaceId.length === 0) { return false; }
    let lost: boolean = false;
    this.leases.forEach((l: SurfaceLease): void => { if (l.surfaceId === surfaceId && l.markLost()) { lost = true; } });
    return lost;
  }

  pinPip(reason: string): boolean {
    const root: SurfaceLease | undefined = this.getRootLease();
    if (root === undefined || !root.pin(reason)) { return false; }
    this.roleToLeaseId.set(String(SurfaceRole.PIP), root.id);
    return true;
  }
  unpinPip(reason: string): boolean { const root: SurfaceLease | undefined = this.getRootLease(); return root === undefined ? true : root.unpin(reason); }

  releaseRole(role: SurfaceRole, reason: string): boolean {
    if (role === SurfaceRole.PIP) { return this.unpinPip(reason); }
    const lease: SurfaceLease | undefined = this.getLease(role);
    if (lease === undefined) { return true; }
    if (!lease.release(reason)) { return false; }
    for (const r of [String(role), String(SurfaceRole.FULLSCREEN), String(SurfaceRole.MINI), String(SurfaceRole.PIP)]) {
      if (this.roleToLeaseId.get(r) === lease.id) { this.roleToLeaseId.delete(r); }
    }
    return true;
  }

  startDraining(): void { if (this.poolState !== SurfacePoolState.DISPOSED) { this.poolState = SurfacePoolState.DRAINING; } }

  dispose(): boolean {
    this.startDraining();
    let allReleased: boolean = true;
    this.leases.forEach((l: SurfaceLease): void => { if (!l.release('pool-dispose')) { allReleased = false; } });
    if (allReleased) { this.leases.clear(); this.roleToLeaseId.clear(); this.poolState = SurfacePoolState.DISPOSED; }
    return allReleased;
  }
}
