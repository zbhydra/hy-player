import { util } from '@kit.ArkTS';
import { LibraryRepository } from '../../data/LibraryRepository';
import { PlaylistLockRepository, PlaylistLockResult, PlaylistLockView, PlaylistReadWindow } from './PlaylistLockRepository';
import { PrivacyLockService } from './PrivacyLockService';

export enum PlaylistLockAction {
  ENROLL = 'enroll',
  OPEN = 'open',
  REMOVE = 'remove'
}

/** One selected list, one window, and one explicit confirmation at a time. */
export class PlaylistLockController {
  private readonly scope: PlaylistReadWindow;
  private readonly library: LibraryRepository;
  private readonly id: string;
  private readonly enrollmentOperation: string = util.generateRandomUUID(true);
  private store: PlaylistLockRepository | undefined = undefined;
  private busy: boolean = false;

  constructor(library: LibraryRepository, id: string,
    windowCurrent: () => boolean, expired: () => void) {
    this.library = library;
    this.id = id;
    const foreground: number = PrivacyLockService.instance().foregroundSession();
    this.scope = new PlaylistReadWindow((): boolean => foreground >= 0 && windowCurrent() &&
      PrivacyLockService.instance().foregroundSession() === foreground, expired);
  }

  async submit(action: PlaylistLockAction, pin: string, repeatedPin: string, approved: () => boolean):
    Promise<PlaylistLockResult | PlaylistLockView> {
    const active = (): boolean => this.scope.isCurrent() && approved();
    if (this.busy || this.store !== undefined || !active()) {
      return PlaylistLockResult.DENIED;
    }
    this.busy = true;
    let show: boolean = false;
    try {
      this.store = await this.library.openPlaylistProtection();
      const store: PlaylistLockRepository | undefined = this.store;
      if (store === undefined || !active()) {
        return PlaylistLockResult.DENIED;
      }
      if (action === PlaylistLockAction.ENROLL) {
        return await this.library.changePlaylistProtection(store, active,
          (): Promise<PlaylistLockResult> => store.enablePlaylistPinWithSetup(this.id, this.enrollmentOperation, pin,
            repeatedPin, this.scope, active));
      }
      const recovered: PlaylistLockResult = await this.library.changePlaylistProtection(store, active,
        (): Promise<PlaylistLockResult> => store.settlePlaylistPinChange(this.id));
      if (recovered !== PlaylistLockResult.APPLIED && recovered !== PlaylistLockResult.NOT_FOUND) {
        return recovered;
      }
      if (recovered === PlaylistLockResult.APPLIED && this.library.findPlaylist(this.id) !== undefined) {
        return PlaylistLockResult.APPLIED;
      }
      const verified: PlaylistLockResult = await store.verifyPlaylistReadPin(this.id, pin, this.scope, active);
      if (verified !== PlaylistLockResult.APPLIED || !active()) {
        return verified === PlaylistLockResult.APPLIED ? PlaylistLockResult.DENIED : verified;
      }
      if (action === PlaylistLockAction.REMOVE) {
        // This is a separate, explicitly approved action. Opening never changes a policy.
        return await this.library.changePlaylistProtection(store, active,
          (): Promise<PlaylistLockResult> => store.removePlaylistPin(this.id, util.generateRandomUUID(true),
            this.scope, active));
      }
      const result: PlaylistLockResult | PlaylistLockView = await store.readProtectedPlaylist(this.id, this.scope);
      if (!active()) {
        return PlaylistLockResult.DENIED;
      }
      show = result instanceof PlaylistLockView;
      return result;
    } catch (err) {
      return PlaylistLockResult.FAILED;
    } finally {
      this.busy = false;
      if (!show) {
        await this.closeStore();
      }
    }
  }

  dismiss(): void {
    this.scope.invalidate();
    if (!this.busy) {
      void this.closeStore();
    }
  }

  private async closeStore(): Promise<void> {
    const store: PlaylistLockRepository | undefined = this.store;
    this.store = undefined;
    if (store !== undefined) {
      try {
        await store.close();
      } catch (err) {
        // The owning scope is invalidated on dismissal independently of the database handle.
      }
    }
  }
}
