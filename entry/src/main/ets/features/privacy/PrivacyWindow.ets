import { BusinessError } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PRIVACY_WINDOW_ENABLED } from './PrivacyRuntime';

const DOMAIN: number = 0x0000;
const TAG: string = 'PrivacyWindow';

export class PrivacyWindow {
  private static mainWindow: window.Window | undefined = undefined;
  private static applied: boolean | undefined = undefined;
  private static updateTail: Promise<boolean> = Promise.resolve(false);
  private static foreground: boolean = false;
  private static lockEnabled: boolean = false;
  private static locked: boolean = false;
  private static lockPageVisible: boolean = false;
  private static backgroundProtected: boolean = false;
  private static overlays: Set<number> = new Set<number>();
  private static nextOverlay: number = 0;

  static attach(win: window.Window | undefined): void {
    PrivacyWindow.mainWindow = win;
    PrivacyWindow.applied = undefined;
    PrivacyWindow.update();
  }

  static setForeground(foreground: boolean): void {
    PrivacyWindow.foreground = foreground;
    if (foreground) {
      PrivacyWindow.backgroundProtected = false;
    } else {
      PrivacyWindow.backgroundProtected = PrivacyWindow.backgroundProtected ||
        PrivacyWindow.lockEnabled || PrivacyWindow.lockPageVisible || PrivacyWindow.overlays.size > 0;
    }
    PrivacyWindow.update();
  }

  static setLockState(enabled: boolean, locked: boolean): void {
    PrivacyWindow.lockEnabled = enabled;
    PrivacyWindow.locked = locked;
    PrivacyWindow.update();
  }

  static setLockPageVisible(visible: boolean): void {
    PrivacyWindow.lockPageVisible = visible;
    PrivacyWindow.update();
  }

  static holdPrivateOverlay(): number {
    const owner: number = ++PrivacyWindow.nextOverlay;
    PrivacyWindow.overlays.add(owner);
    return owner;
  }

  static async protectPrivateOverlay(owner: number): Promise<boolean> {
    const applied: boolean = await PrivacyWindow.update();
    return applied && PrivacyWindow.applied === true && PrivacyWindow.foreground &&
      PrivacyWindow.overlays.has(owner);
  }

  static releasePrivateOverlay(owner: number): void {
    if (PrivacyWindow.overlays.delete(owner)) {
      PrivacyWindow.update();
    }
  }

  private static needsProtection(): boolean {
    return PrivacyWindow.locked || PrivacyWindow.lockPageVisible || PrivacyWindow.overlays.size > 0 ||
      (!PrivacyWindow.foreground && (PrivacyWindow.lockEnabled || PrivacyWindow.backgroundProtected));
  }

  private static update(): Promise<boolean> {
    const current: Promise<boolean> = PrivacyWindow.updateTail.then(async (): Promise<boolean> => {
      const enabled: boolean = PrivacyWindow.needsProtection();
      if (!PRIVACY_WINDOW_ENABLED) {
        PrivacyWindow.applied = enabled;
        return true;
      }
      const win: window.Window | undefined = PrivacyWindow.mainWindow;
      if (win === undefined) {
        return false;
      }
      if (PrivacyWindow.applied === enabled) {
        return true;
      }
      try {
        await win.setWindowPrivacyMode(enabled);
        if (win !== PrivacyWindow.mainWindow) {
          return false;
        }
        PrivacyWindow.applied = enabled;
        hilog.info(DOMAIN, TAG, 'window privacy mode=%{public}s', enabled ? 'on' : 'off');
        return true;
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'window privacy mode failed code=%{public}d', e.code);
        return false;
      }
    });
    PrivacyWindow.updateTail = current;
    return current;
  }
}
