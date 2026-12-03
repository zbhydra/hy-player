import { UIContext, window } from '@kit.ArkUI';

export const PLAYLIST_PROTECTION_CONTROLS: boolean = false;
export const PLAYLIST_PROTECTION_WINDOW: string = 'window.playlistProtection';

/** Bound to the WindowStage's main window, never the last active window of the ability. */
export class PlaylistLockWindow {
  private readonly owner: window.Window;
  private readonly listener: (event: window.WindowEventType) => void;
  private readonly dismissals: Set<() => void> = new Set<() => void>();
  private active: boolean = false;

  constructor(owner: window.Window) {
    this.owner = owner;
    this.listener = (event: window.WindowEventType): void => {
      if (event === window.WindowEventType.WINDOW_ACTIVE) {
        this.active = true;
      } else if (event === window.WindowEventType.WINDOW_INACTIVE ||
        event === window.WindowEventType.WINDOW_HIDDEN || event === window.WindowEventType.WINDOW_DESTROYED) {
        this.suspend();
      }
    };
    this.owner.on('windowEvent', this.listener);
  }

  static fromContext(context: UIContext): PlaylistLockWindow | undefined {
    return context.getSharedLocalStorage()?.get<PlaylistLockWindow>(PLAYLIST_PROTECTION_WINDOW);
  }

  isActive(): boolean {
    return this.active;
  }

  track(dismiss: () => void): void {
    this.dismissals.add(dismiss);
  }

  remove(dismiss: () => void): void {
    this.dismissals.delete(dismiss);
  }

  suspend(): void {
    this.active = false;
    for (const dismiss of this.dismissals) {
      dismiss();
    }
  }

  dispose(): void {
    this.suspend();
    this.dismissals.clear();
    this.owner.off('windowEvent', this.listener);
  }
}
