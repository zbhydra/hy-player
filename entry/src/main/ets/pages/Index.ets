import { common } from '@kit.AbilityKit';
import { accessibility } from '@kit.AccessibilityKit';
import { BusinessError, deviceInfo, systemDateTime } from '@kit.BasicServicesKit';
import { AnimatorOptions, AnimatorResult, curves, FrameCallback, promptAction, uiObserver } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PerformanceTier } from '../core/performance/AdaptivePolicy';
import { FolderAccessService } from '../features/folders/FolderAccessService';
import { SettingsRepository } from '../data/SettingsRepository';
import { BackupService } from '../features/backup/BackupService';
import { LockNavigator } from '../features/privacy/LockNavigator';
import { NetworkConsentMode, PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { PrivacyLockService } from '../features/privacy/PrivacyLockService';
import { ExternalOpenService } from '../features/share/ExternalOpenService';
import { AuthorizedHlsSelection } from '../features/share/AuthorizedHlsSelection';
import {
  ExternalOpenDecision,
  ExternalOpenError,
  ExternalOpenKind,
  ExternalOpenRequest
} from '../features/share/ExternalOpenTypes';
import { HomeContent } from './HomePage';
import {
  INLINE_CHROME_FADE_MS,
  INLINE_COLLAPSE_SPRING_RESPONSE,
  INLINE_EXPAND_SPRING_RESPONSE,
  INLINE_MOTION_SETTLE_LIMIT_MS,
  InlinePlayerBounds,
  inlinePlayerBounds,
  InlinePlayerFrame,
  InlinePlayerMotion
} from '../features/player/InlinePlayerMotion';
import { PlayerView, PlayerViewLifecycle } from '../features/player/PlayerView';
import { WINDOW_PLAYBACK_ROUTE_KEY, WindowPlaybackAdmission } from '../features/player/WindowPlaybackAdmission';
import { LayoutTokens, SpacingTokens } from '../theme/Tokens';

const DOMAIN: number = 0x0000;
const TAG: string = 'Index';

@AnimatableExtend(Stack)
function inlinePlayerSize(bounds: InlinePlayerBounds) {
  .width(bounds.width === 0 ? '100%' : Math.max(1, bounds.width))
  .height(bounds.height === 0 ? '100%' : Math.max(1, bounds.height))
  .margin({ right: Math.max(0, bounds.right), bottom: Math.max(0, bounds.bottom) })
}

class InlineMotionFrame extends FrameCallback {
  private readonly sample: (timeNs: number) => void;

  constructor(sample: (timeNs: number) => void) {
    super();
    this.sample = sample;
  }

  onFrame(frameTimeInNano: number): void {
    this.sample(frameTimeInNano);
  }

  onIdle(_timeLeftInNano: number): void {}
}

enum BackupRecoveryState {
  PENDING,
  READY,
  FAILED
}

/**
 * Application entry. The adaptive shell lives in HomeContent so the same
 * layout can also be registered as pages/HomePage without duplicating it.
 *
 * Index is also the single consumer of external-open requests and the privacy
 * lock gate. While locked it renders a neutral placeholder (no library or
 * player content) and never processes queued deep links.
 */
@Entry
@Component
struct Index {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @StorageLink('privacy.locked') @Watch('onLockedChanged') locked: boolean = false;
  @StorageProp('privacy.network.mode') @Watch('onNetworkModeChanged') networkMode: number = NetworkConsentMode.UNDECIDED;
  @State private consentBusy: boolean = false;
  @State private recoveryState: BackupRecoveryState = BackupRecoveryState.PENDING;
  @State private inlineRoutes: Record<string, Object>[] = [];
  @State private inlineMini: boolean = false;
  @State private inlineBounds: InlinePlayerBounds = new InlinePlayerBounds(0, 0);
  @State private inlineBoundsAnimation: AnimateParam = { duration: 0 };
  @State private inlineFrame: InlinePlayerFrame | undefined = undefined;
  @State private inlineChromeOpacity: number = 1;
  @StorageProp('performance.tier') @Watch('onInlineMotionPreferenceChanged')
  private performanceTier: PerformanceTier = PerformanceTier.MEDIUM;
  private shellWidthVp: number = 0;
  private shellHeightVp: number = 0;
  private inlineSafeRight: number = SpacingTokens.L;
  private inlineSafeBottom: number = SpacingTokens.L;
  private inlineMotion: InlinePlayerMotion | undefined = undefined;
  private inlineChromeAnimator: AnimatorResult | undefined = undefined;
  private inlinePlacementRevision: number = 0;
  private inlineSystemMotionListening: boolean = false;
  private inlineMotionSettings: SettingsRepository = SettingsRepository.instance();
  private inlineMotionSettingsListener: () => void = (): void => this.onInlineMotionPreferenceChanged();
  private inlineMotionSystemListener: (reduced: boolean) => void = (_reduced: boolean): void => {
    this.onInlineMotionPreferenceChanged();
  };
  private inlineLifecycle: PlayerViewLifecycle | undefined = undefined;
  @State private pageVisible: boolean = false;
  private context: common.UIAbilityContext | undefined = undefined;
  private ready: boolean = false;
  private scheduled: boolean = false;
  private routeListener: ((info: uiObserver.RouterPageInfo) => void) | undefined = undefined;
  private deferConfirmation: (() => void) | undefined = undefined;
  private external: ExternalOpenService = ExternalOpenService.instance();
  private consent: PrivacyConsentService = PrivacyConsentService.instance();
  private recoveringBackup: boolean = false;

  aboutToAppear(): void {
    this.context = getContext(this) as common.UIAbilityContext;
    this.inlineMotionSettings.addListener(this.inlineMotionSettingsListener);
    this.consent.initSync(this.context);
    PrivacyLockService.instance().initSync(this.context);
    this.locked = PrivacyLockService.instance().needsLock();
    this.recoverBackup();
  }

  onPageShow(): void {
    this.pageVisible = true;
    this.listenToInlineSystemMotion();
    this.inlineLifecycle?.show();
    if (!this.ready) {
      this.ready = true;
      const listener = (): void => this.scheduleExternal();
      this.external.setListener(listener);
      LockNavigator.setListener(listener);
      const routeListener = (info: uiObserver.RouterPageInfo): void => {
        if (info.state === uiObserver.RouterPageState.ON_PAGE_SHOW) {
          this.scheduleExternal();
        }
      };
      try {
        this.getUIContext().getUIObserver().on('routerPageUpdate', routeListener);
        this.routeListener = routeListener;
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'external route observer failed code=%{public}d', e.code);
      }
    }
    this.onLockedChanged();
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.stopListeningToInlineSystemMotion();
    this.inlineLifecycle?.hide();
    this.settleInlineMotion();
  }

  onBackPress(): boolean {
    if (!this.locked && (this.inlineMini || this.inlineRoutes.length === 0)) {
      const closeFolder: (() => void) | undefined = FolderAccessService.instance().backHandler;
      closeFolder?.();
      return closeFolder !== undefined;
    }
    if (this.locked) {
      return false;
    }
    return this.inlineLifecycle?.back() === true || this.changeInlineMode(this.inlineRoutes[0], true);
  }

  aboutToDisappear(): void {
    this.ready = false;
    this.pageVisible = false;
    this.stopListeningToInlineSystemMotion();
    this.inlineMotionSettings.removeListener(this.inlineMotionSettingsListener);
    this.settleInlineMotion();
    this.context = undefined;
    this.external.setListener(undefined);
    LockNavigator.setListener(undefined);
    this.deferConfirmation?.();
    const routeListener: ((info: uiObserver.RouterPageInfo) => void) | undefined = this.routeListener;
    if (routeListener !== undefined) {
      this.getUIContext().getUIObserver().off('routerPageUpdate', routeListener);
      this.routeListener = undefined;
    }
  }

  private presentInlinePlayback(route: Record<string, Object>): Promise<void> {
    if (!this.pageVisible || this.locked || this.recoveryState !== BackupRecoveryState.READY ||
      typeof route[WINDOW_PLAYBACK_ROUTE_KEY] !== 'number') {
      return Promise.reject(new Error('Playback window is unavailable'));
    }
    this.clearInlineMotion();
    this.inlineLifecycle = undefined;
    this.inlineMini = false;
    this.placeInlinePlayer();
    this.inlineRoutes = [route];
    return Promise.resolve();
  }

  private matchesInlineRoute(route: Record<string, Object>): boolean {
    return this.inlineRoutes.length > 0 &&
      this.inlineRoutes[0][WINDOW_PLAYBACK_ROUTE_KEY] === route[WINDOW_PLAYBACK_ROUTE_KEY];
  }

  private receiveInlineLifecycle(route: Record<string, Object>, lifecycle: PlayerViewLifecycle | undefined): void {
    if (!this.matchesInlineRoute(route)) {
      return;
    }
    this.inlineLifecycle = lifecycle;
    if (lifecycle === undefined) {
      this.settleInlineMotion();
      return;
    }
    if (this.pageVisible) {
      lifecycle?.show();
    } else {
      lifecycle?.hide();
    }
  }

  private changeInlineMode(route: Record<string, Object>, mini: boolean): boolean {
    if (!this.pageVisible || this.locked || !this.matchesInlineRoute(route)) {
      return false;
    }
    if (this.inlineMini === mini) {
      return true;
    }
    const current: (() => boolean) | undefined = this.inlineLifecycle?.captureInlineMotion();
    const full: InlinePlayerBounds = this.boundsForInlineMode(false);
    const small: InlinePlayerBounds = this.boundsForInlineMode(true);
    const before: InlinePlayerBounds = this.inlineMini ? small : full;
    this.inlineMini = mini;
    if (current === undefined || !current() || !InlinePlayerMotion.canAnimate(full, small)) {
      this.settleInlineMotion();
      return true;
    }
    const reduced: boolean = this.reduceInlineMotion();
    const next: InlinePlayerMotion = new InlinePlayerMotion(current, full, small, mini, reduced, this.inlineMotionTime());
    const logSpring = (event: string): void => {
      const sample: InlinePlayerFrame | undefined = next.latestFrame;
      const sampleSize: string = sample === undefined ? 'none' : `${sample.width.toFixed(2)}x${sample.height.toFixed(2)}`;
      const targetSize: string = `${next.target.width.toFixed(2)}x${next.target.height.toFixed(2)}`;
      const viewport: string = `${this.shellWidthVp.toFixed(2)}x${this.shellHeightVp.toFixed(2)}`;
      const elapsed: number = this.inlineMotionTime() - next.startedAt;
      const callbackSeen: boolean = event === 'callback' || next.springFinished;
      hilog.info(DOMAIN, TAG, 'inline spring observation %{public}s',
        `event=${event} started_ms=${next.startedAt} elapsed_ms=${elapsed} active=${this.inlineMotion === next ? 1 : 0} ` +
        `target_mini=${mini ? 1 : 0} callback_seen=${callbackSeen ? 1 : 0} target_frame=${next.hasTargetFrame() ? 1 : 0} ` +
        `sample_vp=${sampleSize} target_vp=${targetSize} viewport_vp=${viewport}`);
    };
    this.clearInlineMotion();
    this.inlineMotion = next;
    if (reduced) {
      this.inlineFrame = undefined;
      this.inlineChromeOpacity = 0;
      this.placeInlinePlayer();
      this.startInlineChromeFade(next);
    } else {
      if (this.inlineFrame === undefined) {
        next.observe(before.width, before.height);
        this.inlineFrame = next.latestFrame;
      }
      this.inlineChromeOpacity = 1;
      this.inlineBoundsAnimation = {
        curve: curves.springMotion(mini ? INLINE_COLLAPSE_SPRING_RESPONSE : INLINE_EXPAND_SPRING_RESPONSE, 0.86, 0),
        finishCallbackType: FinishCallbackType.REMOVED,
        onFinish: (): void => {
          logSpring('callback');
          this.inlineMotionFinished(next);
        }
      };
      this.inlineBounds = mini ? small : full;
    }
    if (this.inlineMotion === next) {
      next.fallbackTimer = setTimeout((): void => {
        if (this.inlineMotion === next) {
          if (!reduced) {
            logSpring('fallback');
          }
          hilog.info(DOMAIN, TAG, 'inline motion fallback elapsed_ms=%{public}d', this.inlineMotionTime() - next.startedAt);
          this.settleInlineMotion();
        }
      }, INLINE_MOTION_SETTLE_LIMIT_MS);
    }
    return true;
  }

  private inlineMotionTime(): number {
    return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false);
  }

  private boundsForInlineMode(mini: boolean): InlinePlayerBounds {
    return inlinePlayerBounds(mini, this.shellWidthVp, this.shellHeightVp, this.inlineSafeRight,
      LayoutTokens.TAB_BAR_HEIGHT + this.inlineSafeBottom, SpacingTokens.M);
  }

  private placeInlinePlayer(): void {
    const bounds: InlinePlayerBounds = this.boundsForInlineMode(this.inlineMini);
    this.inlineBoundsAnimation = { duration: 0 };
    this.inlineBounds = new InlinePlayerBounds(bounds.width, bounds.height, bounds.right, bounds.bottom,
      ++this.inlinePlacementRevision);
  }

  private clearInlineMotion(): void {
    const motion: InlinePlayerMotion | undefined = this.inlineMotion;
    this.inlineMotion = undefined;
    if (motion !== undefined && motion.fallbackTimer >= 0) {
      clearTimeout(motion.fallbackTimer);
    }
    const animator: AnimatorResult | undefined = this.inlineChromeAnimator;
    this.inlineChromeAnimator = undefined;
    try {
      animator?.cancel();
    } catch (_err) {
      // The previous animator can no longer publish opacity or completion.
    }
  }

  private settleInlineMotion(frame?: InlinePlayerFrame): void {
    const running: boolean = this.inlineMotion !== undefined;
    this.clearInlineMotion();
    this.inlineFrame = undefined;
    this.inlineChromeOpacity = 1;
    this.placeInlinePlayer();
    if (running && this.pageVisible && !this.locked) {
      this.inlineLifecycle?.flushInlineImmersive(frame);
    }
  }

  private applyInlineShellSize(width: number, height: number): void {
    if (Number.isFinite(width) && width > 0 && Number.isFinite(height) && height > 0 &&
      (this.shellWidthVp !== width || this.shellHeightVp !== height)) {
      this.shellWidthVp = width;
      this.shellHeightVp = height;
      this.settleInlineMotion();
    }
  }

  private updateInlineInsets(right: number, bottom: number): void {
    const safeRight: number = Math.max(SpacingTokens.M, right);
    const safeBottom: number = Math.max(SpacingTokens.M, bottom);
    if (safeRight !== this.inlineSafeRight || safeBottom !== this.inlineSafeBottom) {
      this.inlineSafeRight = safeRight;
      this.inlineSafeBottom = safeBottom;
      this.settleInlineMotion();
    }
  }

  private isCurrentFullInlineArea(width: number, height: number): boolean {
    return (this.shellWidthVp <= 0 || Math.abs(this.shellWidthVp - width) <= 0.5) &&
      (this.shellHeightVp <= 0 || Math.abs(this.shellHeightVp - height) <= 0.5);
  }

  private queueInlineFrame(route: Record<string, Object>, width: number, height: number): void {
    const motion: InlinePlayerMotion | undefined = this.inlineMotion;
    if (motion === undefined || motion.reduced || !this.matchesInlineRoute(route)) {
      return;
    }
    if (!motion.current()) {
      this.settleInlineMotion();
      return;
    }
    if (!motion.observe(width, height)) {
      return;
    }
    if (motion.springFinished && motion.hasTargetFrame()) {
      this.inlineMotionFinished(motion);
      return;
    }
    if (motion.framePosted) {
      return;
    }
    motion.framePosted = true;
    this.getUIContext().postFrameCallback(new InlineMotionFrame((timeNs: number): void => {
      motion.framePosted = false;
      if (this.inlineMotion !== motion) {
        return;
      }
      if (!motion.current()) {
        this.settleInlineMotion();
        return;
      }
      const frame: InlinePlayerFrame | undefined = motion.takeFrame(timeNs);
      if (frame !== undefined) {
        this.inlineFrame = frame;
      }
    }));
  }

  private inlineMotionFinished(motion: InlinePlayerMotion): void {
    if (this.inlineMotion !== motion) {
      return;
    }
    if (!motion.current()) {
      this.settleInlineMotion();
      return;
    }
    if (!motion.reduced) {
      motion.springFinished = true;
      if (!motion.hasTargetFrame()) {
        return;
      }
    }
    hilog.info(DOMAIN, TAG, 'inline motion finish reduced=%{public}d layout_samples=%{public}d elapsed_ms=%{public}d',
      motion.reduced ? 1 : 0, motion.intermediateFrames, this.inlineMotionTime() - motion.startedAt);
    this.settleInlineMotion(this.inlineMini || motion.reduced ? undefined : motion.latestFrame);
  }

  private startInlineChromeFade(motion: InlinePlayerMotion): void {
    const options: AnimatorOptions = {
      duration: INLINE_CHROME_FADE_MS, easing: 'ease-out', delay: 0, fill: 'forwards', direction: 'normal',
      iterations: 1, begin: 0, end: 1
    };
    try {
      const animator: AnimatorResult = this.getUIContext().createAnimator(options);
      animator.onFrame = (value: number): void => {
        if (this.inlineMotion === motion) {
          if (motion.current()) {
            this.inlineChromeOpacity = value;
          } else {
            this.settleInlineMotion();
          }
        }
      };
      animator.onFinish = (): void => {
        if (this.inlineChromeAnimator === animator) {
          this.inlineChromeAnimator = undefined;
        }
        this.inlineMotionFinished(motion);
      };
      this.inlineChromeAnimator = animator;
      animator.play();
    } catch (_err) {
      this.settleInlineMotion();
    }
  }

  private reduceInlineMotion(): boolean {
    if (this.inlineMotionSettings.settings.reduceMotion === true || this.performanceTier === PerformanceTier.LOW) {
      return true;
    }
    try {
      return deviceInfo.sdkApiVersion >= 23 && accessibility.isAnimationReduceEnabledSync();
    } catch (_err) {
      return false;
    }
  }

  onInlineMotionPreferenceChanged(): void {
    if (this.inlineMotion !== undefined && !this.inlineMotion.reduced && this.reduceInlineMotion()) {
      this.settleInlineMotion();
    }
  }

  private listenToInlineSystemMotion(): void {
    if (deviceInfo.sdkApiVersion < 23 || this.inlineSystemMotionListening) {
      return;
    }
    try {
      accessibility.onAnimationReduceStateChange(this.inlineMotionSystemListener);
      this.inlineSystemMotionListening = true;
    } catch (_err) {
      // The application switch remains available.
    }
  }

  private stopListeningToInlineSystemMotion(): void {
    if (!this.inlineSystemMotionListening) {
      return;
    }
    try {
      accessibility.offAnimationReduceStateChange(this.inlineMotionSystemListener);
      this.inlineSystemMotionListening = false;
    } catch (_err) {
      // Retain the registration flag so the next lifecycle pass can retry.
    }
  }

  private finishInlinePlayback(route: Record<string, Object>): void {
    if (this.matchesInlineRoute(route)) {
      this.inlineLifecycle = undefined;
      this.settleInlineMotion();
      this.inlineRoutes = [];
    }
  }

  onLockedChanged(): void {
    if (!this.ready || this.recoveryState !== BackupRecoveryState.READY) {
      return;
    }
    if (this.locked) {
      this.settleInlineMotion();
      WindowPlaybackAdmission.fromContext(this.getUIContext())?.retireInline();
    }
    LockNavigator.ensure(this.getUIContext());
    this.scheduleExternal();
  }

  onNetworkModeChanged(): void {
    if (this.networkMode === NetworkConsentMode.NETWORK) {
      this.scheduleExternal();
    }
  }

  private async recoverBackup(): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined || this.recoveringBackup) {
      return;
    }
    this.recoveringBackup = true;
    this.recoveryState = BackupRecoveryState.PENDING;
    try {
      await BackupService.instance().recoverAtStartup(context);
      if (this.context === context) {
        this.recoveryState = BackupRecoveryState.READY;
        this.onLockedChanged();
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'startup backup recovery failed code=%{public}d', e.code ?? 0);
      if (this.context === context) {
        this.recoveryState = BackupRecoveryState.FAILED;
      }
    } finally {
      this.recoveringBackup = false;
    }
  }

  private scheduleExternal(): void {
    if (this.recoveryState !== BackupRecoveryState.READY || !this.external.canProcess()) {
      this.deferConfirmation?.();
      return;
    }
    if (this.scheduled) {
      return;
    }
    this.scheduled = true;
    Promise.resolve().then((): void => {
      this.scheduled = false;
      this.processExternal();
    });
  }

  private async processExternal(): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (!this.ready || this.recoveryState !== BackupRecoveryState.READY || context === undefined ||
      !this.external.canProcess()) {
      return;
    }
    try {
      await this.external.processPending(context, this.getUIContext(),
        (request: ExternalOpenRequest): Promise<ExternalOpenDecision> => this.confirmExternal(request));
      const error: string = this.external.takeError();
      if (error.length > 0) {
        this.showError(error);
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'external open processing failed code=%{public}d', e.code ?? 0);
      if (this.external.canProcess()) {
        this.showError(ExternalOpenError.INVALID);
      }
    }
  }

  private confirmExternal(request: ExternalOpenRequest): Promise<ExternalOpenDecision> {
    const action = this.getUIContext().getPromptAction();
    const message: Resource = request.kind === ExternalOpenKind.NETWORK ?
      $r('app.string.open_confirm_network', request.target) : $r('app.string.open_confirm_local', request.target);
    const hlsVod: boolean = request.kind === ExternalOpenKind.NETWORK && AuthorizedHlsSelection.canOffer(request.uri);
    return new Promise<ExternalOpenDecision>((resolve: (decision: ExternalOpenDecision) => void): void => {
      let dialogId: number | undefined = undefined;
      let settled: boolean = false;
      const closeDialog = (id: number): void => {
        try {
          action.closeCustomDialog(id);
        } catch (err) {
          const e: BusinessError = err as BusinessError;
          hilog.warn(DOMAIN, TAG, 'external confirmation close failed code=%{public}d', e.code);
        }
      };
      const finish = (decision: ExternalOpenDecision, dismiss: boolean = true): void => {
        if (settled) {
          return;
        }
        settled = true;
        this.deferConfirmation = undefined;
        if (dismiss && dialogId !== undefined) {
          closeDialog(dialogId);
        }
        resolve(decision);
      };
      this.deferConfirmation = (): void => finish(ExternalOpenDecision.DEFER);
      try {
        action.openCustomDialog({
          builder: (): void => this.externalConfirmation(message, hlsVod, finish),
          alignment: DialogAlignment.Center,
          onWillDisappear: (): void => finish(ExternalOpenDecision.CANCEL, false)
        }).then((id: number): void => {
          if (settled) {
            closeDialog(id);
          } else {
            dialogId = id;
          }
        }).catch((): void => finish(ExternalOpenDecision.FAILED));
      } catch (err) {
        finish(ExternalOpenDecision.FAILED);
      }
    });
  }

  @Builder
  private externalConfirmation(message: Resource, hlsVod: boolean, finish: (decision: ExternalOpenDecision) => void) {
    Column({ space: 16 }) {
      Text($r('app.string.open_confirm_title'))
        .fontSize($r('app.float.h2_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Text(message)
        .fontSize($r('app.float.body_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
        .maxLines(8)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: 8 }) {
        Button($r('app.string.action_cancel'))
          .layoutWeight(1)
          .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
          .fontColor($r('app.color.text_primary'))
          .onClick((): void => finish(ExternalOpenDecision.CANCEL))
        Button($r('app.string.open_confirm_action'))
          .layoutWeight(1)
          .backgroundColor($r('app.color.accent'))
          .fontColor($r('app.color.surface'))
          .onClick((): void => finish(ExternalOpenDecision.OPEN))
      }
      .width('100%')
      if (hlsVod) {
        Button($r('app.string.open_confirm_hls_vod'))
          .width('100%')
          .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
          .fontColor($r('app.color.text_primary'))
          .onClick((): void => finish(ExternalOpenDecision.OPEN_HLS_VOD))
      }
    }
    .width('90%')
    .constraintSize({ maxWidth: 400 })
    .padding(20)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_l'))
    .alignItems(HorizontalAlign.Start)
  }

  private showError(error: string): void {
    promptAction.showToast({ message: this.errorText(error), duration: 2600 });
  }

  private errorText(error: string): Resource {
    if (error === ExternalOpenError.NETWORK_DISABLED) {
      return $r('app.string.privacy_network_off');
    }
    if (error === ExternalOpenError.SCHEME) {
      return $r('app.string.open_error_scheme');
    }
    if (error === ExternalOpenError.HOST || error === ExternalOpenError.PATH) {
      return $r('app.string.open_error_host');
    }
    if (error === ExternalOpenError.TRAVERSAL) {
      return $r('app.string.open_error_traversal');
    }
    if (error === ExternalOpenError.CREDENTIALS) {
      return $r('app.string.open_error_credentials');
    }
    if (error === ExternalOpenError.FILE_NETWORK) {
      return $r('app.string.open_error_file_network');
    }
    if (error === ExternalOpenError.TOO_LARGE) {
      return $r('app.string.open_error_too_large');
    }
    if (error === ExternalOpenError.UNSUPPORTED_TYPE) {
      return $r('app.string.open_error_type');
    }
    if (error === ExternalOpenError.PERMISSION) {
      return $r('app.string.open_error_permission');
    }
    if (error === ExternalOpenError.COPY) {
      return $r('app.string.open_error_copy');
    }
    if (error === ExternalOpenError.ROUTE) {
      return $r('app.string.open_error_route');
    }
    return $r('app.string.open_error_invalid');
  }

  private async saveNetworkChoice(allowed: boolean): Promise<void> {
    if (this.consentBusy || !this.external.canProcess()) {
      return;
    }
    this.consentBusy = true;
    const saved: boolean = await this.consent.setNetworkAllowed(allowed);
    this.consentBusy = false;
    if (!saved && this.external.canProcess()) {
      promptAction.showToast({ message: $r('app.string.privacy_network_save_failed') });
    }
  }

  @Builder
  private networkNotice() {
    Column({ space: 8 }) {
      Text($r('app.string.privacy_network_title'))
        .fontSize($r('app.float.body_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Text($r('app.string.privacy_network_disclosure'))
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
        Button($r('app.string.privacy_network_local'))
          .height(44)
          .margin({ right: 8, top: 4 })
          .fontColor($r('app.color.text_primary'))
          .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
          .enabled(!this.consentBusy)
          .onClick((): void => { this.saveNetworkChoice(false); })
        Button($r('app.string.privacy_network_allow'))
          .height(44)
          .margin({ top: 4 })
          .backgroundColor($r('app.color.accent'))
          .enabled(!this.consentBusy)
          .onClick((): void => { this.saveNetworkChoice(true); })
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
  }

  @Builder
  private shellContent() {
    Column() {
      if (this.recoveryState !== BackupRecoveryState.READY) {
        Column({ space: 12 }) {
          if (this.recoveryState === BackupRecoveryState.FAILED) {
            Text($r('app.string.backup_recovery_failed'))
              .fontColor($r('app.color.text_primary'))
              .textAlign(TextAlign.Center)
            Button($r('app.string.action_retry'))
              .onClick((): void => { this.recoverBackup(); })
          } else {
            LoadingProgress()
              .width(36)
              .height(36)
              .accessibilityText($r('app.string.backup_busy'))
          }
        }
        .width('100%')
        .height('100%')
        .padding(24)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
      } else if (this.locked) {
        Column({ space: 12 }) {
          Text('🔒')
            .fontSize(40)
          Text($r('app.string.privacy_lock_title'))
            .fontSize($r('app.float.h2_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text($r('app.string.privacy_locked_placeholder'))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
      } else {
        if (this.networkMode === NetworkConsentMode.UNDECIDED) {
          this.networkNotice()
        }
        HomeContent({
          credentialActionsVisible: this.pageVisible && !this.locked &&
            (this.inlineRoutes.length === 0 || this.inlineMini),
          presentRootPlayback: (params: Record<string, Object>): Promise<void> => this.presentInlinePlayback(params)
        }).layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .enabled(this.inlineRoutes.length === 0 || this.inlineMini || this.locked)
    .accessibilityLevel(this.inlineRoutes.length > 0 && !this.inlineMini && !this.locked ? 'no-hide-descendants' : 'auto')
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      this.shellContent()
      ForEach(this.inlineRoutes, (route: Record<string, Object>) => {
        Stack() {
          PlayerView({
            inlineRoute: route,
            inlineMini: this.inlineMini,
            inlineFrame: this.inlineFrame,
            inlineChromeOpacity: this.inlineChromeOpacity,
            onLifecycle: (lifecycle: PlayerViewLifecycle | undefined): void =>
              this.receiveInlineLifecycle(route, lifecycle),
            onInlineBack: (): void => { this.changeInlineMode(route, true); },
            onInlineExpand: (): void => { this.changeInlineMode(route, false); },
            onInlineInsets: (right: number, bottom: number): void => {
              if (this.matchesInlineRoute(route)) {
                this.updateInlineInsets(right, bottom);
              }
            },
            inlineMotionPending: (): boolean => this.matchesInlineRoute(route) && this.inlineMotion?.reduced === false,
            inlineFullAreaIsCurrent: (width: number, height: number): boolean =>
              this.matchesInlineRoute(route) && this.isCurrentFullInlineArea(width, height),
            onInlineMotionInvalidated: (): void => {
              if (this.matchesInlineRoute(route) && this.inlineMotion !== undefined) {
                this.settleInlineMotion();
              }
            },
            onReleased: (): void => this.finishInlinePlayback(route)
          })
          .width('100%')
          .height('100%')
        }
        .inlinePlayerSize(this.inlineBounds)
        .animation(this.inlineBoundsAnimation)
        .visibility(this.locked ? Visibility.Hidden : Visibility.Visible)
        .onAreaChange((_oldArea: Area, area: Area): void => {
          this.queueInlineFrame(route, parseFloat(area.width.toString()), parseFloat(area.height.toString()));
        })
      }, (route: Record<string, Object>): string => String(route[WINDOW_PLAYBACK_ROUTE_KEY]))
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldArea: Area, area: Area): void => {
      this.applyInlineShellSize(parseFloat(area.width.toString()), parseFloat(area.height.toString()));
    })
  }
}
