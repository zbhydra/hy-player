import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { KeyCode } from '@kit.InputKit';
import { router } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LockNavigator } from '../features/privacy/LockNavigator';
import { PinVerifyResult, PinVerifyState, PrivacyLockService } from '../features/privacy/PrivacyLockService';

const DOMAIN: number = 0x0000;
const TAG: string = 'PrivacyLockPage';

/**
 * Full-screen app lock. Uses a self-drawn numeric keypad (no third-party IME),
 * blocks back navigation and enables window privacy mode for its lifetime.
 */
@Entry
@Component
struct PrivacyLockPage {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @State private pin: string = '';
  @State private errorText: Resource | string = '';
  @State private busy: boolean = false;
  @State private lockoutMs: number = 0;
  @State private shakeX: number = 0;
  private service: PrivacyLockService = PrivacyLockService.instance();
  private timer: number = -1;

  aboutToAppear(): void {
    this.service.initSync(getContext(this) as common.UIAbilityContext);
    LockNavigator.onLockPageShown();
    if (!this.service.isEnabled()) {
      router.back();
      return;
    }
    this.lockoutMs = this.service.lockoutRemainingMs();
    this.startTicker();
    hilog.info(DOMAIN, TAG, 'lock page shown');
  }

  aboutToDisappear(): void {
    LockNavigator.onLockPageHidden();
    this.stopTicker();
  }

  /**
   * Normally back returns to the page below the lock page. If the lock page
   * was pushed before Index became the root (cold-start race), back would exit
   * to the launcher, so reset to Index explicitly.
   */
  private leaveLockPage(): void {
    let depth: number = 1;
    try {
      depth = Number.parseInt(router.getLength(), 10);
    } catch (err) {
      depth = 1;
    }
    if (depth > 1) {
      router.back();
      return;
    }
    try {
      router.clear();
      router.replaceUrl({ url: 'pages/Index' }).catch((err: BusinessError): void => {
        hilog.warn(DOMAIN, TAG, 'replace Index after unlock failed code=%{public}d', err.code);
      });
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'leave lock page failed code=%{public}d', e.code);
      router.back();
    }
  }

  onBackPress(): boolean {
    // The lock page cannot be dismissed without a valid PIN.
    return true;
  }

  private startTicker(): void {
    if (this.timer >= 0) {
      return;
    }
    this.timer = setInterval((): void => {
      const remaining: number = this.service.lockoutRemainingMs();
      this.lockoutMs = remaining;
      if (remaining <= 0 && typeof this.errorText === 'string' && this.errorText.length > 0) {
        this.errorText = '';
      }
    }, 500);
  }

  private stopTicker(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private pressDigit(digit: string): void {
    if (this.busy || this.lockoutMs > 0 || this.pin.length >= 6) {
      return;
    }
    this.pin += digit;
    if (this.errorText !== '') {
      this.errorText = '';
    }
  }

  private backspace(): void {
    if (this.busy || this.pin.length === 0) {
      return;
    }
    this.pin = this.pin.substring(0, this.pin.length - 1);
  }

  private async unlock(): Promise<void> {
    if (this.busy || this.lockoutMs > 0) {
      return;
    }
    if (this.pin.length < 4) {
      this.errorText = $r('app.string.privacy_lock_pin_short');
      this.shake();
      return;
    }
    this.busy = true;
    const result: PinVerifyResult = await this.service.verifyPin(this.pin);
    this.busy = false;
    if (result.state === PinVerifyState.OK) {
      this.pin = '';
      this.errorText = '';
      this.leaveLockPage();
      return;
    }
    this.pin = '';
    this.shake();
    if (result.state === PinVerifyState.LOCKED) {
      this.lockoutMs = result.retryAfterMs;
      this.errorText = $r('app.string.privacy_lock_locked', Math.ceil(result.retryAfterMs / 1000));
    } else if (result.state === PinVerifyState.WRONG) {
      if (result.retryAfterMs > 0) {
        this.lockoutMs = result.retryAfterMs;
        this.errorText = $r('app.string.privacy_lock_locked', Math.ceil(result.retryAfterMs / 1000));
      } else {
        this.errorText = $r('app.string.privacy_lock_wrong', result.remainingAttempts);
      }
    } else {
      this.errorText = $r('app.string.privacy_lock_error');
    }
  }

  /**
   * Hardware/numpad keyboard path. This is also the automation path when a
   * secure window blocks accessibility coordinate injection.
   */
  private onKey(event: KeyEvent): void {
    if (event.type !== KeyType.Down) {
      return;
    }
    const code: number = event.keyCode;
    if (code >= KeyCode.KEYCODE_0 && code <= KeyCode.KEYCODE_9) {
      this.pressDigit((code - KeyCode.KEYCODE_0).toString());
      return;
    }
    if (code >= KeyCode.KEYCODE_NUMPAD_0 && code <= KeyCode.KEYCODE_NUMPAD_9) {
      this.pressDigit((code - KeyCode.KEYCODE_NUMPAD_0).toString());
      return;
    }
    if (code === KeyCode.KEYCODE_ENTER || code === KeyCode.KEYCODE_NUMPAD_ENTER) {
      this.unlock();
      return;
    }
    if (code === KeyCode.KEYCODE_DEL) {
      this.backspace();
    }
  }

  private shake(): void {
    this.shakeX = 0;
    animateTo({ duration: 60, iterations: 3, playMode: PlayMode.Alternate, curve: Curve.EaseInOut }, (): void => {
      this.shakeX = 8;
    });
    setTimeout((): void => {
      this.shakeX = 0;
    }, 200);
  }

  @Builder
  private pinDots() {
    Row({ space: 14 }) {
      ForEach([0, 1, 2, 3, 4, 5], (index: number) => {
        Row()
          .width(16)
          .height(16)
          .borderRadius(8)
          .backgroundColor(index < this.pin.length ? $r('app.color.accent') : $r('app.color.progress_track'))
          .border({ width: 1, color: index < this.pin.length ? $r('app.color.accent') : $r('app.color.divider') })
      }, (index: number): string => 'dot-' + index)
    }
    .translate({ x: this.shakeX })
    .justifyContent(FlexAlign.Center)
    .width('100%')
  }

  @Builder
  private keyButton(label: string, action: () => void, enabled: boolean = true) {
    Button(label)
      .width(76)
      .height(64)
      .fontSize(26)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.text_primary'))
      .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
      .borderRadius(18)
      .opacity(enabled ? 1 : 0.4)
      .accessibilityText(label)
      .accessibilityLevel('yes')
      .onClick(action)
  }

  @Builder
  private keypad() {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        this.keyButton('1', (): void => this.pressDigit('1'))
        this.keyButton('2', (): void => this.pressDigit('2'))
        this.keyButton('3', (): void => this.pressDigit('3'))
      }
      Row({ space: 12 }) {
        this.keyButton('4', (): void => this.pressDigit('4'))
        this.keyButton('5', (): void => this.pressDigit('5'))
        this.keyButton('6', (): void => this.pressDigit('6'))
      }
      Row({ space: 12 }) {
        this.keyButton('7', (): void => this.pressDigit('7'))
        this.keyButton('8', (): void => this.pressDigit('8'))
        this.keyButton('9', (): void => this.pressDigit('9'))
      }
      Row({ space: 12 }) {
        Row().width(76).height(64)
        this.keyButton('0', (): void => this.pressDigit('0'))
        this.keyButton('⌫', (): void => this.backspace(), this.pin.length > 0)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    Column() {
      Column({ space: 18 }) {
        Text('🔒')
          .fontSize(44)
        Text($r('app.string.privacy_lock_title'))
          .fontSize($r('app.float.h1_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .textAlign(TextAlign.Center)
        Text($r('app.string.privacy_lock_subtitle'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
          .maxLines(3)
        this.pinDots()
        Text(this.errorText)
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.danger'))
          .textAlign(TextAlign.Center)
          .height(22)
          .maxLines(2)
        this.keypad()
        Button($r('app.string.privacy_lock_unlock'))
          .height(48)
          .width(200)
          .fontSize($r('app.float.body_font_size'))
          .backgroundColor($r('app.color.accent'))
          .fontColor($r('app.color.surface'))
          .opacity(this.busy || this.lockoutMs > 0 || this.pin.length < 4 ? 0.5 : 1)
          .enabled(!this.busy && this.lockoutMs <= 0 && this.pin.length >= 4)
          .onClick((): void => {
            this.unlock();
          })
      }
      .width('100%')
      .constraintSize({ maxWidth: 420 })
      .padding(24)
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .focusable(true)
    .defaultFocus(true)
    .onKeyEvent((event: KeyEvent): void => {
      this.onKey(event);
    })
  }
}
