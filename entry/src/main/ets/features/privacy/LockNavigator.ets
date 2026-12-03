import { BusinessError } from '@kit.BasicServicesKit';
import { RouterState, UIContext } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PrivacyLockService } from './PrivacyLockService';
import { PrivacyWindow } from './PrivacyWindow';

const DOMAIN: number = 0x0000;
const TAG: string = 'LockNavigator';
const LOCK_PAGE: string = 'PrivacyLockPage';

/**
 * Pushes the lock page at most once. Both UIAbility.onForeground and Index
 * call ensure(); the visible flag plus the router state prevent duplicates.
 */
export class LockNavigator {
  private static visible: boolean = false;
  private static pushing: boolean = false;
  private static externalRouting: boolean = false;
  private static pendingLockContext: UIContext | undefined = undefined;
  private static listener: (() => void) | undefined = undefined;

  static setListener(listener: (() => void) | undefined): void {
    LockNavigator.listener = listener;
  }

  static onLockPageShown(): void {
    LockNavigator.visible = true;
    LockNavigator.pushing = false;
    PrivacyWindow.setLockPageVisible(true);
    LockNavigator.listener?.();
  }

  static onLockPageHidden(): void {
    LockNavigator.visible = false;
    LockNavigator.pushing = false;
    PrivacyWindow.setLockPageVisible(false);
    LockNavigator.listener?.();
  }

  static blocksExternalOpen(): boolean {
    return LockNavigator.visible || LockNavigator.pushing;
  }

  static beginExternalRoute(): boolean {
    if (LockNavigator.blocksExternalOpen() || LockNavigator.externalRouting ||
      PrivacyLockService.instance().foregroundSession() < 0) {
      return false;
    }
    LockNavigator.externalRouting = true;
    return true;
  }

  static endExternalRoute(): void {
    LockNavigator.externalRouting = false;
    const context: UIContext | undefined = LockNavigator.pendingLockContext;
    LockNavigator.pendingLockContext = undefined;
    LockNavigator.ensure(context);
  }

  static ensure(uiContext: UIContext | undefined): void {
    if (uiContext === undefined) {
      return;
    }
    const lock: PrivacyLockService = PrivacyLockService.instance();
    if (!lock.isForeground() || !lock.needsLock()) {
      return;
    }
    if (LockNavigator.blocksExternalOpen()) {
      return;
    }
    if (LockNavigator.externalRouting) {
      LockNavigator.pendingLockContext = uiContext;
      return;
    }
    try {
      const state: RouterState = uiContext.getRouter().getState();
      if (state !== undefined && state.name === LOCK_PAGE) {
        LockNavigator.onLockPageShown();
        return;
      }
    } catch (err) {
      // Router state is best-effort; pushUrl below still has a catch.
    }
    LockNavigator.pushing = true;
    LockNavigator.listener?.();
    try {
      uiContext.getRouter().pushUrl({ url: 'pages/' + LOCK_PAGE }).then((): void => {
        if (LockNavigator.pushing) {
          LockNavigator.onLockPageShown();
        }
      }).catch((err: BusinessError): void => {
        LockNavigator.pushing = false;
        LockNavigator.listener?.();
        hilog.warn(DOMAIN, TAG, 'lock page push failed code=%{public}d', err.code);
      });
    } catch (err) {
      LockNavigator.pushing = false;
      LockNavigator.listener?.();
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'lock page push threw code=%{public}d', e.code);
    }
  }
}
