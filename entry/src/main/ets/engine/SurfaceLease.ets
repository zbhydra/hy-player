import { SurfaceBinding } from '../core/player/PlayerTypes';

/**
 * Minimal project-defined SurfaceLease / SurfacePool (not a system API).
 *
 * The pool owns lease lifecycle and role indexes. Renderers (the AVPlayer
 * probe engine and the page) only hold a lease, never a bare surfaceId.
 * SurfaceLease states: free -> bound -> pinned -> lost -> released.
 * Epoch is monotonic; a rebind/loss always increments it so stale surface
 * callbacks can be discarded by the consumer.
 *
 * F1: binding() returns the (leaseId, surfaceId, epoch) token handed to the
 * engine; the engine rejects stale tokens/epochs and never writes a lost or
 * old surface id back to AVPlayer.
 */

export enum SurfaceRole {
  FULLSCREEN = 'fullscreen',
  MINI = 'mini',
  PIP = 'pip',
  PREVIEW = 'preview',
  CAST_PLACEHOLDER = 'cast-local-placeholder'
}

export enum SurfaceLeaseState {
  FREE = 'free',
  BOUND = 'bound',
  PINNED = 'pinned',
  LOST = 'lost',
  RELEASED = 'released'
}

export enum SurfacePoolState {
  UNINITIALIZED = 'UNINITIALIZED',
  READY = 'READY',
  DRAINING = 'DRAINING',
  DISPOSED = 'DISPOSED'
}

export enum SurfaceLeaseEventKind {
  ACQUIRED = 'acquired',
  REBOUND = 'rebound',
  LOST = 'lost',
  PINNED = 'pinned',
  UNPINNED = 'unpinned',
  RELEASED = 'released',
  REFUSED = 'refused'
}

export interface SurfaceLeaseSnapshot {
  leaseId: string;
  role: SurfaceRole;
  surfaceId: string;
  epoch: number;
  refs: number;
  pinCount: number;
  pinned: boolean;
  state: SurfaceLeaseState;
}

export interface SurfaceLeaseEvent {
  kind: SurfaceLeaseEventKind;
  snapshot: SurfaceLeaseSnapshot;
  detail: string;
}

export type SurfaceLeaseListener = (event: SurfaceLeaseEvent) => void;

export class SurfaceLease {
  readonly id: string;
  readonly role: SurfaceRole;
  private surfaceIdValue: string = '';
  private epochValue: number = 0;
  private refsValue: number = 0;
  private pinCountValue: number = 0;
  private stateValue: SurfaceLeaseState = SurfaceLeaseState.FREE;
  private listener: SurfaceLeaseListener | undefined = undefined;

  constructor(id: string, role: SurfaceRole, listener?: SurfaceLeaseListener) {
    this.id = id;
    this.role = role;
    this.listener = listener;
  }

  get surfaceId(): string {
    return this.surfaceIdValue;
  }

  get epoch(): number {
    return this.epochValue;
  }

  get refs(): number {
    return this.refsValue;
  }

  get pinCount(): number {
    return this.pinCountValue;
  }

  get pinned(): boolean {
    return this.pinCountValue > 0;
  }

  get state(): SurfaceLeaseState {
    return this.stateValue;
  }

  snapshot(): SurfaceLeaseSnapshot {
    return {
      leaseId: this.id,
      role: this.role,
      surfaceId: this.surfaceIdValue,
      epoch: this.epochValue,
      refs: this.refsValue,
      pinCount: this.pinCountValue,
      pinned: this.pinned,
      state: this.stateValue
    };
  }

  /** Token shared with PlaybackEngine.attachSurface/detachSurface. */
  binding(): SurfaceBinding {
    return {
      leaseId: this.id,
      surfaceId: this.surfaceIdValue,
      epoch: this.epochValue
    };
  }

  get token(): string {
    return this.id + '@' + this.epochValue;
  }

  private emit(kind: SurfaceLeaseEventKind, detail: string): void {
    const cb: SurfaceLeaseListener | undefined = this.listener;
    if (cb !== undefined) {
      cb({ kind: kind, snapshot: this.snapshot(), detail: detail });
    }
  }

  /** Idempotent acquire: a repeated call for the same surfaceId is a no-op. */
  acquire(surfaceId: string): boolean {
    if (surfaceId.length === 0) {
      this.emit(SurfaceLeaseEventKind.REFUSED, 'acquire rejected: empty surfaceId');
      return false;
    }
    if (this.stateValue === SurfaceLeaseState.RELEASED) {
      this.emit(SurfaceLeaseEventKind.REFUSED, 'acquire rejected: lease released');
      return false;
    }
    if (this.stateValue === SurfaceLeaseState.BOUND || this.stateValue === SurfaceLeaseState.PINNED) {
      if (this.surfaceIdValue === surfaceId) {
        return true;
      }
      return this.rebind(surfaceId);
    }
    const wasLost: boolean = this.stateValue === SurfaceLeaseState.LOST;
    this.surfaceIdValue = surfaceId;
    this.epochValue++;
    this.refsValue = 1;
    this.stateValue = this.pinCountValue > 0 ? SurfaceLeaseState.PINNED : SurfaceLeaseState.BOUND;
    this.emit(wasLost ? SurfaceLeaseEventKind.REBOUND : SurfaceLeaseEventKind.ACQUIRED,
      'acquire len=' + surfaceId.length + ' epoch=' + this.epochValue);
    return true;
  }

  /** Rebind an existing lease to a new/valid surface; always bumps epoch. */
  rebind(surfaceId: string): boolean {
    if (surfaceId.length === 0) {
      this.emit(SurfaceLeaseEventKind.REFUSED, 'rebind rejected: empty surfaceId');
      return false;
    }
    if (this.stateValue === SurfaceLeaseState.RELEASED || this.stateValue === SurfaceLeaseState.FREE) {
      this.emit(SurfaceLeaseEventKind.REFUSED, 'rebind rejected: state=' + this.stateValue);
      return false;
    }
    this.surfaceIdValue = surfaceId;
    this.epochValue++;
    this.stateValue = this.pinCountValue > 0 ? SurfaceLeaseState.PINNED : SurfaceLeaseState.BOUND;
    this.emit(SurfaceLeaseEventKind.REBOUND,
      'rebind len=' + surfaceId.length + ' epoch=' + this.epochValue);
    return true;
  }

  /** Mark the underlying surface invalid; always bumps epoch. */
  markLost(): boolean {
    if (this.stateValue === SurfaceLeaseState.LOST || this.stateValue === SurfaceLeaseState.RELEASED ||
      this.stateValue === SurfaceLeaseState.FREE) {
      return false;
    }
    this.epochValue++;
    this.surfaceIdValue = '';
    this.stateValue = SurfaceLeaseState.LOST;
    this.emit(SurfaceLeaseEventKind.LOST, 'surface lost epoch=' + this.epochValue);
    return true;
  }

  /** Pin keeps the lease alive while PiP owns the current XComponent. */
  pin(reason: string): boolean {
    if (this.stateValue === SurfaceLeaseState.LOST || this.stateValue === SurfaceLeaseState.RELEASED ||
      this.stateValue === SurfaceLeaseState.FREE) {
      this.emit(SurfaceLeaseEventKind.REFUSED, 'pin rejected state=' + this.stateValue + ' reason=' + reason);
      return false;
    }
    this.pinCountValue++;
    this.stateValue = SurfaceLeaseState.PINNED;
    this.emit(SurfaceLeaseEventKind.PINNED,
      'pin reason=' + reason + ' count=' + this.pinCountValue + ' epoch=' + this.epochValue);
    return true;
  }

  unpin(reason: string): boolean {
    if (this.pinCountValue === 0) {
      return true;
    }
    this.pinCountValue--;
    if (this.stateValue === SurfaceLeaseState.PINNED && this.pinCountValue === 0) {
      this.stateValue = SurfaceLeaseState.BOUND;
    }
    this.emit(SurfaceLeaseEventKind.UNPINNED,
      'unpin reason=' + reason + ' count=' + this.pinCountValue + ' epoch=' + this.epochValue);
    return true;
  }

  /** Release is idempotent and refused while pinned (PiP active). */
  release(reason: string): boolean {
    if (this.stateValue === SurfaceLeaseState.RELEASED) {
      return true;
    }
    if (this.pinCountValue > 0) {
      this.emit(SurfaceLeaseEventKind.REFUSED,
        'release refused: pinned count=' + this.pinCountValue + ' reason=' + reason);
      return false;
    }
    this.surfaceIdValue = '';
    this.refsValue = 0;
    this.stateValue = SurfaceLeaseState.RELEASED;
    this.emit(SurfaceLeaseEventKind.RELEASED, 'release reason=' + reason + ' epoch=' + this.epochValue);
    return true;
  }
}

export class SurfacePool {
  private poolState: SurfacePoolState = SurfacePoolState.UNINITIALIZED;
  private leases: Map<string, SurfaceLease> = new Map<string, SurfaceLease>();
  private roleToLeaseId: Map<string, string> = new Map<string, string>();
  private nextLeaseNumber: number = 0;
  private listener: SurfaceLeaseListener | undefined = undefined;

  constructor(listener?: SurfaceLeaseListener) {
    this.listener = listener;
  }

  get state(): SurfacePoolState {
    return this.poolState;
  }

  get leaseCount(): number {
    return this.leases.size;
  }

  acquire(role: SurfaceRole, surfaceId: string): SurfaceLease {
    if (surfaceId.length === 0) {
      throw new Error('SurfacePool.acquire: empty surfaceId');
    }
    if (this.poolState === SurfacePoolState.DRAINING || this.poolState === SurfacePoolState.DISPOSED) {
      throw new Error('SurfacePool.acquire: pool is ' + this.poolState);
    }
    if (this.poolState === SurfacePoolState.UNINITIALIZED) {
      this.poolState = SurfacePoolState.READY;
    }
    // PiP uses the current page XComponent lease (the root lease), not a second surface.
    if (role === SurfaceRole.PIP) {
      const root: SurfaceLease | undefined = this.getRootLease();
      if (root !== undefined && root.state !== SurfaceLeaseState.RELEASED) {
        this.roleToLeaseId.set(String(role), root.id);
        return root;
      }
    }
    const existingId: string | undefined = this.roleToLeaseId.get(String(role));
    if (existingId !== undefined) {
      const existing: SurfaceLease | undefined = this.leases.get(existingId);
      if (existing !== undefined) {
        if (existing.state !== SurfaceLeaseState.RELEASED) {
          if (existing.surfaceId !== surfaceId || existing.state === SurfaceLeaseState.LOST) {
            existing.rebind(surfaceId);
          }
          return existing;
        }
        this.roleToLeaseId.delete(String(role));
      }
    }
    this.nextLeaseNumber++;
    const lease: SurfaceLease = new SurfaceLease('lease-' + this.nextLeaseNumber, role, this.listener);
    // Register the lease before acquire() emits, so listeners can resolve it.
    this.leases.set(lease.id, lease);
    this.roleToLeaseId.set(String(role), lease.id);
    lease.acquire(surfaceId);
    return lease;
  }

  getLease(role: SurfaceRole): SurfaceLease | undefined {
    const id: string | undefined = this.roleToLeaseId.get(String(role));
    if (id === undefined) {
      return undefined;
    }
    return this.leases.get(id);
  }

  getRootLease(): SurfaceLease | undefined {
    const fullscreen: SurfaceLease | undefined = this.getLease(SurfaceRole.FULLSCREEN);
    if (fullscreen !== undefined) {
      return fullscreen;
    }
    return this.getLease(SurfaceRole.MINI);
  }

  onSurfaceCreated(surfaceId: string): SurfaceLease {
    return this.acquire(SurfaceRole.FULLSCREEN, surfaceId);
  }

  onSurfaceChanged(surfaceId: string): SurfaceLease {
    const root: SurfaceLease | undefined = this.getRootLease();
    if (root === undefined || root.state === SurfaceLeaseState.RELEASED) {
      return this.acquire(SurfaceRole.FULLSCREEN, surfaceId);
    }
    if (root.surfaceId !== surfaceId || root.state === SurfaceLeaseState.LOST) {
      root.rebind(surfaceId);
    }
    return root;
  }

  onSurfaceDestroyed(surfaceId: string): boolean {
    const root: SurfaceLease | undefined = this.getRootLease();
    if (root === undefined) {
      return false;
    }
    if (root.surfaceId !== surfaceId) {
      return false;
    }
    return root.markLost();
  }

  pinPip(reason: string): boolean {
    const root: SurfaceLease | undefined = this.getRootLease();
    if (root === undefined) {
      return false;
    }
    this.roleToLeaseId.set(String(SurfaceRole.PIP), root.id);
    return root.pin(reason);
  }

  unpinPip(reason: string): boolean {
    const root: SurfaceLease | undefined = this.getRootLease();
    if (root === undefined) {
      return true;
    }
    return root.unpin(reason);
  }

  releaseRole(role: SurfaceRole, reason: string): boolean {
    if (role === SurfaceRole.PIP) {
      return this.unpinPip(reason);
    }
    const lease: SurfaceLease | undefined = this.getLease(role);
    if (lease === undefined) {
      return true;
    }
    const released: boolean = lease.release(reason);
    if (released) {
      this.roleToLeaseId.delete(String(role));
      if (this.roleToLeaseId.get(String(SurfaceRole.FULLSCREEN)) === lease.id) {
        this.roleToLeaseId.delete(String(SurfaceRole.FULLSCREEN));
      }
      if (this.roleToLeaseId.get(String(SurfaceRole.MINI)) === lease.id) {
        this.roleToLeaseId.delete(String(SurfaceRole.MINI));
      }
      if (this.roleToLeaseId.get(String(SurfaceRole.PIP)) === lease.id) {
        this.roleToLeaseId.delete(String(SurfaceRole.PIP));
      }
    }
    return released;
  }

  startDraining(): void {
    if (this.poolState !== SurfacePoolState.DISPOSED) {
      this.poolState = SurfacePoolState.DRAINING;
    }
  }

  /** Returns true when every lease has been released. Pinned leases block disposal. */
  dispose(): boolean {
    this.startDraining();
    let allReleased: boolean = true;
    this.leases.forEach((lease: SurfaceLease) => {
      if (!lease.release('pool-dispose')) {
        allReleased = false;
      }
    });
    if (allReleased) {
      this.leases.clear();
      this.roleToLeaseId.clear();
      this.poolState = SurfacePoolState.DISPOSED;
    }
    return allReleased;
  }
}
