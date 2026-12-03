import { ApplicationStateChangeCallback, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { display, PiPWindow, router, window } from '@kit.ArkUI';
import { resourceManager } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AvPlayerCallbacks, AvPlayerEngine } from '../engine/AvPlayerEngine';
import {
  SurfaceLease,
  SurfaceLeaseEvent,
  SurfaceLeaseEventKind,
  SurfaceLeaseState,
  SurfacePool,
  SurfaceRole
} from '../engine/SurfaceLease';

const DOMAIN: number = 0x0000;
const TAG: string = 'SurfaceLeasePage';

const LOCAL_RAW: string = 'probe_local.mp4';
const HTTP_MP4_URL: string = 'https://media.w3.org/2010/05/sintel/trailer.mp4';
const LABEL_LOCAL: string = 'local:rawfile/' + LOCAL_RAW;
const LABEL_HTTP: string = 'http-mp4';
const REBIND_CLEAR_DELAY_MS: number = 450;

/** XComponentController subclass: surface lifecycle reaches the page as callbacks. */
class LeaseSurfaceController extends XComponentController {
  onCreated: (surfaceId: string) => void = (surfaceId: string): void => {};
  onChanged: (surfaceId: string, rect: SurfaceRect) => void =
    (surfaceId: string, rect: SurfaceRect): void => {};
  onDestroyed: (surfaceId: string) => void = (surfaceId: string): void => {};

  onSurfaceCreated(surfaceId: string): void {
    this.onCreated(surfaceId);
  }

  onSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    this.onChanged(surfaceId, rect);
  }

  onSurfaceDestroyed(surfaceId: string): void {
    this.onDestroyed(surfaceId);
  }
}

class LeaseAppStateCallback extends ApplicationStateChangeCallback {
  onForeground: () => void = (): void => {};
  onBackground: () => void = (): void => {};

  onApplicationForeground(): void {
    this.onForeground();
  }

  onApplicationBackground(): void {
    this.onBackground();
  }
}

@Entry
@Component
struct SurfaceLeasePage {
  private surfaceController: LeaseSurfaceController = new LeaseSurfaceController();
  private engine: AvPlayerEngine | undefined = undefined;
  private pool: SurfacePool | undefined = undefined;
  private win: window.Window | undefined = undefined;
  private appStateCallback: LeaseAppStateCallback | undefined = undefined;
  private pipController: PiPWindow.PiPController | undefined = undefined;
  private pipActive: boolean = false;
  private pipStarting: boolean = false;
  private autoPip: boolean = false;
  private rawFd: number = -1;
  private rawOffset: number = 0;
  private rawLength: number = 0;
  private rawFdOpen: boolean = false;
  private surfaceId: string = '';
  private videoW: number = 0;
  private videoH: number = 0;
  private sourceGeneration: number = 0;
  private rebindGeneration: number = 0;
  private disposed: boolean = false;
  private surfaceHostTeardownPending: boolean = false;
  private windowEventListener: ((event: window.WindowEventType) => void) | undefined = undefined;
  private windowSizeListener: ((size: window.Size) => void) | undefined = undefined;
  private visibilityListener: ((visible: boolean) => void) | undefined = undefined;
  private foldListener: ((status: display.FoldStatus) => void) | undefined = undefined;

  @State private stateText: string = 'idle';
  @State private reasonText: string = '-';
  @State private sourceText: string = 'none';
  @State private positionText: string = '-- / --';
  @State private videoSizeText: string = '-';
  @State private firstFrameText: string = 'no';
  @State private surfaceText: string = 'not loaded';
  @State private leaseText: string = 'lease=none';
  @State private poolText: string = 'UNINITIALIZED';
  @State private pipText: string = 'idle';
  @State private pipErrorText: string = 'none';
  @State private rotationText: string = 'portrait';
  @State private lifecycleText: string = 'app:foreground';
  @State private errorText: string = 'none';
  @State private autoPipText: string = '自动PiP 关';
  @State private logLines: string[] = ['SurfaceLease page ready'];
  @State private blackout: boolean = true;
  @State private isLandscape: boolean = false;
  @State private surfaceHostVisible: boolean = true;

  aboutToAppear(): void {
    this.pool = new SurfacePool((event: SurfaceLeaseEvent): void => {
      this.onLeaseEvent(event);
    });
    this.surfaceController.onCreated = (surfaceId: string): void => {
      this.handleSurfaceCreated(surfaceId);
    };
    this.surfaceController.onChanged = (surfaceId: string, rect: SurfaceRect): void => {
      this.handleSurfaceChanged(surfaceId, rect);
    };
    this.surfaceController.onDestroyed = (surfaceId: string): void => {
      this.handleSurfaceDestroyed(surfaceId);
    };
    this.ensureEngine();
    this.logLine('PAGE aboutToAppear');
    this.setupWindowObservers();
  }

  aboutToDisappear(): void {
    this.disposeAsync();
  }

  onPageShow(): void {
    this.logLine('PAGE onPageShow');
  }

  onPageHide(): void {
    this.logLine('PAGE onPageHide');
  }

  private appendLog(line: string): void {
    const next: string[] = this.logLines.concat([line]);
    while (next.length > 28) {
      next.shift();
    }
    this.logLines = next;
  }

  private logLine(line: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', line);
    this.appendLog(line);
  }

  private logError(stage: string, err: BusinessError): void {
    const line: string = 'ERROR stage=' + stage + ' code=' + err.code + ' message=' + err.message;
    hilog.error(DOMAIN, TAG, '%{public}s', line);
    this.appendLog(line);
    this.errorText = 'code=' + err.code + ' ' + err.message;
  }

  private shortSurfaceId(surfaceId: string): string {
    return surfaceId.length > 6 ? surfaceId.substring(surfaceId.length - 6) : surfaceId;
  }

  private formatTime(ms: number): string {
    if (ms < 0) {
      return '--';
    }
    const totalSeconds: number = Math.floor(ms / 1000);
    const minutes: number = Math.floor(totalSeconds / 60);
    const seconds: number = totalSeconds % 60;
    const secondsText: string = seconds < 10 ? '0' + seconds : '' + seconds;
    return minutes + ':' + secondsText;
  }

  private ensureEngine(): AvPlayerEngine {
    const existing: AvPlayerEngine | undefined = this.engine;
    if (existing !== undefined) {
      return existing;
    }
    const callbacks: AvPlayerCallbacks = {
      onState: (state: string, reason: string, source: string): void => {
        this.stateText = state;
        this.reasonText = reason;
        this.sourceText = source;
        if (state === 'released') {
          this.firstFrameText = 'no';
          this.blackout = true;
        }
        if (state === 'error') {
          this.blackout = true;
        }
        if (state === 'playing') {
          this.syncPipControls();
        } else if (state === 'paused') {
          this.syncPipControls();
        }
      },
      onError: (code: number, message: string): void => {
        this.errorText = 'code=' + code + ' ' + message;
        this.blackout = true;
      },
      onTime: (positionMs: number, durationMs: number): void => {
        this.positionText = this.formatTime(positionMs) + ' / ' + this.formatTime(durationMs);
      },
      onSeekDone: (requestedMs: number): void => {
        this.appendLog('seekDone requested=' + requestedMs + 'ms');
      },
      onVideoSize: (width: number, height: number): void => {
        this.videoW = width;
        this.videoH = height;
        this.videoSizeText = width + 'x' + height;
      },
      onFirstFrame: (): void => {
        this.firstFrameText = 'yes';
        this.blackout = false;
      },
      onTracks: (lines: string[]): void => {
        this.appendLog('tracks=' + lines.length);
      },
      onRate: (rate: number): void => {
        this.appendLog('rate=' + rate);
      },
      onLog: (line: string): void => {
        this.appendLog(line);
      },
      onRenderClear: (reason: string): void => {
        this.blackout = true;
        this.rebindGeneration++;
        this.appendLog('RENDER clear reason=' + reason);
      },
      onSurfaceRebound: (surfaceId: string, epoch: number, state: string): void => {
        this.appendLog('SURFACE engine bound epoch=' + epoch + ' state=' + state +
          ' id=...' + this.shortSurfaceId(surfaceId));
        const generation: number = ++this.rebindGeneration;
        setTimeout((): void => {
          if (this.disposed || generation !== this.rebindGeneration) {
            return;
          }
          if (this.errorText === 'none') {
            this.blackout = false;
            this.appendLog('RENDER clear blackout after surface rebound');
          }
        }, REBIND_CLEAR_DELAY_MS);
      }
    };
    const created: AvPlayerEngine = new AvPlayerEngine(callbacks);
    this.engine = created;
    this.appendLog('AvPlayerEngine created');
    const lease: SurfaceLease | undefined = this.pool !== undefined ? this.pool.getRootLease() : undefined;
    if (this.surfaceId.length > 0) {
      created.attachSurface(this.surfaceId, lease !== undefined ? lease.epoch : 0,
        lease !== undefined ? lease.id : '');
    }
    return created;
  }

  private async setupWindowObservers(): Promise<void> {
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const win: window.Window = await window.getLastWindow(context);
      this.win = win;
      const eventListener = (event: window.WindowEventType): void => {
        const name: string = this.windowEventName(event);
        this.lifecycleText = 'window:' + name;
        this.logLine('WINDOW event=' + name);
      };
      const sizeListener = (size: window.Size): void => {
        this.isLandscape = size.width > size.height;
        this.rotationText = this.isLandscape ? 'landscape' : 'portrait';
        this.logLine('WINDOW size=' + size.width + 'x' + size.height + ' -> ' + this.rotationText);
      };
      const visibilityListener = (visible: boolean): void => {
        this.lifecycleText = visible ? 'window:visible' : 'window:hidden';
        this.logLine('WINDOW visibility=' + visible);
      };
      this.windowEventListener = eventListener;
      this.windowSizeListener = sizeListener;
      this.visibilityListener = visibilityListener;
      win.on('windowEvent', eventListener);
      win.on('windowSizeChange', sizeListener);
      win.on('windowVisibilityChange', visibilityListener);
      const props: window.WindowProperties = win.getWindowProperties();
      this.isLandscape = props.windowRect.width > props.windowRect.height;
      this.rotationText = this.isLandscape ? 'landscape' : 'portrait';
      this.logLine('WINDOW observers ready rect=' + props.windowRect.width + 'x' + props.windowRect.height);
    } catch (err) {
      this.logError('window observers', err as BusinessError);
    }
    try {
      const foldable: boolean = display.isFoldable();
      this.logLine('FOLD isFoldable=' + foldable);
      if (foldable) {
        const foldListener = (status: display.FoldStatus): void => {
          this.logLine('FOLD status=' + status);
        };
        this.foldListener = foldListener;
        display.on('foldStatusChange', foldListener);
        this.logLine('FOLD current status=' + display.getFoldStatus());
      }
    } catch (err) {
      this.logError('fold observer', err as BusinessError);
    }
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const callback: LeaseAppStateCallback = new LeaseAppStateCallback();
      callback.onForeground = (): void => {
        this.lifecycleText = 'app:foreground';
        this.logLine('APP foreground');
      };
      callback.onBackground = (): void => {
        this.lifecycleText = 'app:background';
        this.logLine('APP background');
      };
      context.getApplicationContext().on('applicationStateChange', callback);
      this.appStateCallback = callback;
      this.logLine('APP state observer ready');
    } catch (err) {
      this.logError('app state observer', err as BusinessError);
    }
  }

  private windowEventName(event: window.WindowEventType): string {
    if (event === window.WindowEventType.WINDOW_SHOWN) {
      return 'SHOWN';
    }
    if (event === window.WindowEventType.WINDOW_ACTIVE) {
      return 'ACTIVE';
    }
    if (event === window.WindowEventType.WINDOW_INACTIVE) {
      return 'INACTIVE';
    }
    if (event === window.WindowEventType.WINDOW_HIDDEN) {
      return 'HIDDEN';
    }
    if (event === window.WindowEventType.WINDOW_DESTROYED) {
      return 'DESTROYED';
    }
    return 'EVENT(' + event + ')';
  }

  private removeObservers(): void {
    const win: window.Window | undefined = this.win;
    if (win !== undefined) {
      try {
        const eventListener = this.windowEventListener;
        if (eventListener !== undefined) {
          win.off('windowEvent', eventListener);
        }
        const sizeListener = this.windowSizeListener;
        if (sizeListener !== undefined) {
          win.off('windowSizeChange', sizeListener);
        }
        const visibilityListener = this.visibilityListener;
        if (visibilityListener !== undefined) {
          win.off('windowVisibilityChange', visibilityListener);
        }
      } catch (err) {
        // Ignore unregistration failures during page disposal.
      }
      this.win = undefined;
    }
    const foldListener = this.foldListener;
    if (foldListener !== undefined) {
      try {
        display.off('foldStatusChange', foldListener);
      } catch (err) {
        // Ignore unregistration failures during page disposal.
      }
      this.foldListener = undefined;
    }
    const appCallback: LeaseAppStateCallback | undefined = this.appStateCallback;
    if (appCallback !== undefined) {
      try {
        const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
        context.getApplicationContext().off('applicationStateChange', appCallback);
      } catch (err) {
        // Ignore unregistration failures during page disposal.
      }
      this.appStateCallback = undefined;
    }
  }

  private leaseDetail(): string {
    const pool: SurfacePool | undefined = this.pool;
    if (pool === undefined) {
      return 'lease=none pool=none';
    }
    const lease: SurfaceLease | undefined = pool.getRootLease();
    if (lease === undefined) {
      return 'lease=none pool=' + pool.state;
    }
    return 'lease=' + lease.id + ' ' + lease.state + ' e' + lease.epoch +
      ' refs=' + lease.refs + ' pin=' + lease.pinCount + ' pool=' + pool.state;
  }

  private onLeaseEvent(event: SurfaceLeaseEvent): void {
    const line: string = 'LEASE ' + event.kind + ' id=' + event.snapshot.leaseId +
      ' role=' + event.snapshot.role + ' state=' + event.snapshot.state +
      ' e=' + event.snapshot.epoch + ' refs=' + event.snapshot.refs +
      ' pin=' + event.snapshot.pinCount + ' ' + event.detail;
    this.logLine(line);
    this.leaseText = this.leaseDetail();
    const pool: SurfacePool | undefined = this.pool;
    if (pool !== undefined) {
      this.poolText = pool.state;
    }
    if (event.kind === SurfaceLeaseEventKind.LOST) {
      this.blackout = true;
    }
  }

  private handleSurfaceCreated(surfaceId: string): void {
    if (this.disposed || surfaceId.length === 0) {
      return;
    }
    const pool: SurfacePool | undefined = this.pool;
    if (pool === undefined) {
      return;
    }
    const existing: SurfaceLease | undefined = pool.getRootLease();
    if (existing !== undefined && existing.surfaceId === surfaceId &&
      existing.state !== SurfaceLeaseState.LOST) {
      this.appendLog('SURFACE created duplicate ignored len=' + surfaceId.length);
      return;
    }
    this.surfaceId = surfaceId;
    this.surfaceText = 'created len=' + surfaceId.length + ' ...' + this.shortSurfaceId(surfaceId);
    this.logLine('SURFACE created len=' + surfaceId.length + ' ...' + this.shortSurfaceId(surfaceId));
    try {
      const lease: SurfaceLease = pool.onSurfaceCreated(surfaceId);
      this.surfaceHostTeardownPending = false;
      this.blackout = true;
      const engine: AvPlayerEngine | undefined = this.engine;
      if (engine !== undefined) {
        engine.attachSurface(surfaceId, lease.epoch, lease.id);
      }
      this.leaseText = this.leaseDetail();
      this.logLine('SURFACE lease acquired ' + this.leaseDetail());
    } catch (err) {
      this.logError('surface created', err as BusinessError);
    }
  }

  private handleSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    if (this.disposed || surfaceId.length === 0) {
      return;
    }
    const pool: SurfacePool | undefined = this.pool;
    if (pool === undefined) {
      return;
    }
    this.logLine('SURFACE changed len=' + surfaceId.length + ' ...' + this.shortSurfaceId(surfaceId) +
      ' rect=' + rect.surfaceWidth + 'x' + rect.surfaceHeight);
    const same: boolean = surfaceId === this.surfaceId;
    if (!same) {
      this.handleSurfaceCreated(surfaceId);
    } else {
      try {
        const lease: SurfaceLease = pool.onSurfaceChanged(surfaceId);
        const engine: AvPlayerEngine | undefined = this.engine;
        if (engine !== undefined && lease.surfaceId === surfaceId) {
          engine.attachSurface(surfaceId, lease.epoch, lease.id);
        }
      } catch (err) {
        this.logError('surface changed', err as BusinessError);
      }
    }
    this.surfaceText = 'len=' + surfaceId.length + ' rect=' + rect.surfaceWidth + 'x' + rect.surfaceHeight;
  }

  private handleSurfaceDestroyed(surfaceId: string): void {
    if (this.disposed) {
      return;
    }
    if (this.surfaceHostTeardownPending) {
      this.surfaceHostTeardownPending = false;
      this.appendLog('SURFACE onDestroy observed after probe host removal');
      return;
    }
    const current: string = this.surfaceId;
    if (current.length > 0 && surfaceId.length > 0 && current !== surfaceId) {
      this.appendLog('SURFACE destroy ignored stale len=' + surfaceId.length);
      return;
    }
    const pool: SurfacePool | undefined = this.pool;
    const lease: SurfaceLease | undefined = pool !== undefined ? pool.getRootLease() : undefined;
    const leaseId: string = lease !== undefined ? lease.id : '';
    this.surfaceText = 'destroyed';
    this.blackout = true;
    // Mark the lease lost first: the engine must receive the post-loss epoch,
    // otherwise the loss would look stale and the new epoch would be fenced.
    if (pool !== undefined && surfaceId.length > 0) {
      pool.onSurfaceDestroyed(surfaceId);
    }
    const epoch: number = lease !== undefined ? lease.epoch : 0;
    this.logLine('SURFACE destroyed len=' + surfaceId.length + ' lease=' + leaseId + ' epoch=' + epoch);
    const engine: AvPlayerEngine | undefined = this.engine;
    if (engine !== undefined && surfaceId.length > 0) {
      engine.detachSurface(surfaceId, epoch, leaseId, 'surface-destroyed');
    }
    if (this.pipActive) {
      this.logLine('SURFACE destroyed while PiP active -> stopPiP');
      this.exitPip('surface-destroyed');
    }
    this.surfaceId = '';
  }

  private async setOrientation(landscape: boolean): Promise<void> {
    try {
      let win: window.Window | undefined = this.win;
      if (win === undefined) {
        const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
        win = await window.getLastWindow(context);
        this.win = win;
      }
      const target: window.Orientation = landscape ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT;
      this.logLine('ROTATE request=' + (landscape ? 'LANDSCAPE' : 'PORTRAIT'));
      await win.setPreferredOrientation(target);
      this.logLine('ROTATE applied=' + (landscape ? 'LANDSCAPE' : 'PORTRAIT'));
    } catch (err) {
      this.logError('setPreferredOrientation', err as BusinessError);
    }
  }

  private async openLocal(): Promise<void> {
    const generation: number = ++this.sourceGeneration;
    this.errorText = 'none';
    this.firstFrameText = 'no';
    this.blackout = true;
    this.positionText = '-- / --';
    this.sourceText = LABEL_LOCAL;
    this.logLine('ACTION open local rawfile');
    try {
      const engine: AvPlayerEngine = this.ensureEngine();
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      if (!this.rawFdOpen) {
        const raw: resourceManager.RawFileDescriptor = await context.resourceManager.getRawFd(LOCAL_RAW);
        this.rawFd = raw.fd;
        this.rawOffset = raw.offset;
        this.rawLength = raw.length;
        this.rawFdOpen = true;
        this.appendLog('getRawFd fd=' + raw.fd + ' off=' + raw.offset + ' len=' + raw.length);
      }
      if (generation !== this.sourceGeneration || this.disposed) {
        return;
      }
      await engine.openFd(this.rawFd, this.rawOffset, this.rawLength, LABEL_LOCAL);
    } catch (err) {
      this.logError('open local', err as BusinessError);
    }
  }

  private async openHttp(): Promise<void> {
    const generation: number = ++this.sourceGeneration;
    this.errorText = 'none';
    this.firstFrameText = 'no';
    this.blackout = true;
    this.positionText = '-- / --';
    this.sourceText = LABEL_HTTP;
    this.logLine('ACTION open http mp4');
    try {
      const engine: AvPlayerEngine = this.ensureEngine();
      await engine.openUrl(HTTP_MP4_URL, LABEL_HTTP);
      if (generation !== this.sourceGeneration || this.disposed) {
        return;
      }
      await this.closeRawFdIfOpen();
    } catch (err) {
      this.logError('open http', err as BusinessError);
    }
  }

  private async closeRawFdIfOpen(): Promise<void> {
    if (!this.rawFdOpen) {
      return;
    }
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      await context.resourceManager.closeRawFd(LOCAL_RAW);
      this.appendLog('closeRawFd done');
    } catch (err) {
      this.logError('closeRawFd', err as BusinessError);
    }
    this.rawFdOpen = false;
    this.rawFd = -1;
    this.rawOffset = 0;
    this.rawLength = 0;
  }

  private doPlay(): void {
    const engine: AvPlayerEngine | undefined = this.engine;
    this.logLine('ACTION play state=' + (engine !== undefined ? engine.avState : 'none'));
    if (engine !== undefined) {
      engine.play();
    }
  }

  private doPause(): void {
    const engine: AvPlayerEngine | undefined = this.engine;
    this.logLine('ACTION pause state=' + (engine !== undefined ? engine.avState : 'none'));
    if (engine !== undefined) {
      engine.pause();
    }
  }

  private async simulateBackground(): Promise<void> {
    this.logLine('LIFECYCLE moveAbilityToBackground call');
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      await context.moveAbilityToBackground();
      this.logLine('LIFECYCLE moveAbilityToBackground resolved');
    } catch (err) {
      this.logError('moveAbilityToBackground', err as BusinessError);
    }
  }

  private pipStateName(state: PiPWindow.PiPState): string {
    if (state === PiPWindow.PiPState.ABOUT_TO_START) {
      return 'ABOUT_TO_START';
    }
    if (state === PiPWindow.PiPState.STARTED) {
      return 'STARTED';
    }
    if (state === PiPWindow.PiPState.ABOUT_TO_STOP) {
      return 'ABOUT_TO_STOP';
    }
    if (state === PiPWindow.PiPState.STOPPED) {
      return 'STOPPED';
    }
    if (state === PiPWindow.PiPState.ABOUT_TO_RESTORE) {
      return 'ABOUT_TO_RESTORE';
    }
    if (state === PiPWindow.PiPState.ERROR) {
      return 'ERROR';
    }
    return 'STATE(' + state + ')';
  }

  private pipErrorHint(code: number): string {
    if (code === 1300011) {
      return 'failed to destroy PiP window';
    }
    if (code === 1300012) {
      return 'PiP window state abnormal';
    }
    if (code === 1300013) {
      return 'failed to create PiP window';
    }
    if (code === 1300014) {
      return 'PiP internal error';
    }
    if (code === 1300015) {
      return 'repeated PiP operation';
    }
    if (code === 1300034) {
      return 'conflicts with other floating window';
    }
    if (code === 801) {
      return 'capability not supported';
    }
    if (code === 401) {
      return 'parameter error';
    }
    return 'unmapped';
  }

  private recordPipError(stage: string, err: BusinessError): void {
    const line: string = 'PIP ERROR stage=' + stage + ' code=' + err.code +
      ' (' + this.pipErrorHint(err.code) + ') message=' + err.message;
    hilog.error(DOMAIN, TAG, '%{public}s', line);
    this.appendLog(line);
    this.pipErrorText = 'code=' + err.code + ' ' + this.pipErrorHint(err.code);
  }

  private async ensurePipController(): Promise<PiPWindow.PiPController | undefined> {
    const existing: PiPWindow.PiPController | undefined = this.pipController;
    if (existing !== undefined) {
      return existing;
    }
    const enabled: boolean = PiPWindow.isPiPEnabled();
    this.logLine('PIP isPiPEnabled=' + enabled);
    if (!enabled) {
      this.pipErrorText = 'isPiPEnabled=false: capability absent on this device';
      this.appendLog('PIP unavailable: isPiPEnabled=false');
      return undefined;
    }
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const contentWidth: number = this.videoW > 0 ? this.videoW : 960;
      const contentHeight: number = this.videoH > 0 ? this.videoH : 540;
      const config: PiPWindow.PiPConfiguration = {
        context: context,
        componentController: this.surfaceController,
        templateType: PiPWindow.PiPTemplateType.VIDEO_PLAY,
        contentWidth: contentWidth,
        contentHeight: contentHeight
      };
      this.logLine('PIP create template=VIDEO_PLAY content=' + contentWidth + 'x' + contentHeight);
      const controller: PiPWindow.PiPController = await PiPWindow.create(config);
      this.pipController = controller;
      controller.on('stateChange', (state: PiPWindow.PiPState, reason: string): void => {
        this.onPipState(state, reason);
      });
      controller.on('controlEvent', (event: PiPWindow.ControlEventParam): void => {
        this.onPipControlEvent(event);
      });
      controller.on('controlPanelActionEvent',
        (event: PiPWindow.PiPActionEventType, status?: number): void => {
          this.appendLog('PIP legacy action=' + event + ' status=' + (status === undefined ? -1 : status));
        });
      try {
        controller.setAutoStartEnabled(this.autoPip);
        this.appendLog('PIP setAutoStartEnabled=' + this.autoPip);
      } catch (err) {
        this.logError('setAutoStartEnabled', err as BusinessError);
      }
      this.logLine('PIP controller created');
      return controller;
    } catch (err) {
      this.recordPipError('create', err as BusinessError);
      return undefined;
    }
  }

  private async enterPip(): Promise<void> {
    if (this.pipActive) {
      this.pipErrorText = 'startPiP skipped: already active';
      this.appendLog('PIP start skipped: already active');
      return;
    }
    const engine: AvPlayerEngine | undefined = this.engine;
    const state: string = engine !== undefined ? engine.avState : 'none';
    if (state !== 'prepared' && state !== 'playing' && state !== 'paused' && state !== 'completed') {
      this.pipErrorText = 'startPiP skipped: player state=' + state;
      this.appendLog('PIP start skipped: player state=' + state);
      return;
    }
    const controller: PiPWindow.PiPController | undefined = await this.ensurePipController();
    if (controller === undefined || this.disposed) {
      return;
    }
    try {
      controller.setAutoStartEnabled(this.autoPip);
      this.logLine('PIP startPiP call autoStart=' + this.autoPip);
      this.pipStarting = true;
      await controller.startPiP();
      this.logLine('PIP startPiP resolved');
      this.pipText = 'starting';
    } catch (err) {
      this.pipStarting = false;
      this.recordPipError('startPiP', err as BusinessError);
    }
  }

  private async exitPip(reason: string): Promise<void> {
    const controller: PiPWindow.PiPController | undefined = this.pipController;
    if (controller !== undefined && (this.pipActive || this.pipStarting)) {
      try {
        this.logLine('PIP stopPiP call reason=' + reason);
        await controller.stopPiP();
        this.logLine('PIP stopPiP resolved');
      } catch (err) {
        const pipError: BusinessError = err as BusinessError;
        if (pipError.code === 1300012 || pipError.code === 1300015) {
          // Already stopped / repeated operation: stopPiP is idempotent for our state machine.
          this.appendLog('PIP stopPiP benign code=' + pipError.code +
            ' (' + this.pipErrorHint(pipError.code) + ') reason=' + reason);
        } else {
          this.recordPipError('stopPiP', pipError);
        }
      }
    } else {
      this.appendLog('PIP stopPiP skipped: not active reason=' + reason);
    }
    this.pipActive = false;
    this.pipStarting = false;
    const pool: SurfacePool | undefined = this.pool;
    if (pool !== undefined) {
      const ok: boolean = pool.unpinPip('pip-stop-' + reason);
      this.appendLog('PIP unpin result=' + ok + ' ' + this.leaseDetail());
    }
    this.pipText = 'stopped / ' + reason;
    this.blackout = false;
  }

  private onPipState(state: PiPWindow.PiPState, reason: string): void {
    const name: string = this.pipStateName(state);
    this.pipText = name + ' / ' + reason;
    this.logLine('PIP state=' + name + ' reason=' + reason);
    if (state === PiPWindow.PiPState.ABOUT_TO_START) {
      this.pipStarting = true;
    } else if (state === PiPWindow.PiPState.STARTED) {
      this.pipActive = true;
      this.pipStarting = false;
      const pool: SurfacePool | undefined = this.pool;
      if (pool !== undefined) {
        const ok: boolean = pool.pinPip('pip-started');
        this.logLine('PIP pin result=' + ok + ' ' + this.leaseDetail());
      }
      this.syncPipControls();
    } else if (state === PiPWindow.PiPState.ABOUT_TO_STOP ||
      state === PiPWindow.PiPState.STOPPED || state === PiPWindow.PiPState.ERROR) {
      if (state === PiPWindow.PiPState.ERROR) {
        this.pipErrorText = 'PiP ERROR state reason=' + reason;
      }
      const pool: SurfacePool | undefined = this.pool;
      if (pool !== undefined) {
        const ok: boolean = pool.unpinPip('pip-' + name);
        this.appendLog('PIP unpin result=' + ok + ' ' + this.leaseDetail());
      }
      if (state === PiPWindow.PiPState.STOPPED || state === PiPWindow.PiPState.ERROR) {
        this.pipActive = false;
        this.pipStarting = false;
      }
    }
  }

  private onPipControlEvent(event: PiPWindow.ControlEventParam): void {
    const status: number = event.status === undefined ? -1 : event.status;
    this.appendLog('PIP controlEvent type=' + event.controlType + ' status=' + status);
    const engine: AvPlayerEngine | undefined = this.engine;
    if (engine === undefined) {
      return;
    }
    if (event.controlType === PiPWindow.PiPControlType.VIDEO_PLAY_PAUSE) {
      if (status === PiPWindow.PiPControlStatus.PLAY) {
        engine.play();
      } else if (status === PiPWindow.PiPControlStatus.PAUSE) {
        engine.pause();
      } else if (engine.avState === 'playing') {
        engine.pause();
      } else {
        engine.play();
      }
    }
  }

  private syncPipControls(): void {
    const controller: PiPWindow.PiPController | undefined = this.pipController;
    if (controller === undefined || !this.pipActive) {
      return;
    }
    const engine: AvPlayerEngine | undefined = this.engine;
    const playing: boolean = engine !== undefined && engine.avState === 'playing';
    try {
      controller.updatePiPControlStatus(PiPWindow.PiPControlType.VIDEO_PLAY_PAUSE,
        playing ? PiPWindow.PiPControlStatus.PLAY : PiPWindow.PiPControlStatus.PAUSE);
      this.appendLog('PIP control status playing=' + playing);
    } catch (err) {
      this.logError('updatePiPControlStatus', err as BusinessError);
    }
  }

  private toggleSurfaceHost(): void {
    if (this.pipActive) {
      this.pipErrorText = 'surface toggle skipped: PiP active';
      this.appendLog('ACTION surface toggle skipped: PiP active');
      return;
    }
    const dropping: boolean = this.surfaceHostVisible;
    this.surfaceHostVisible = !this.surfaceHostVisible;
    this.logLine('ACTION surface host visible=' + this.surfaceHostVisible);
    const controller: PiPWindow.PiPController | undefined = this.pipController;
    if (controller !== undefined) {
      try {
        controller.off('stateChange');
        controller.off('controlEvent');
        controller.off('controlPanelActionEvent');
      } catch (err) {
        // Ignore PiP listener cleanup for a dropped controller.
      }
      this.pipController = undefined;
      this.appendLog('PIP controller dropped after surface host change');
    }
    if (dropping) {
      const pool: SurfacePool | undefined = this.pool;
      const engine: AvPlayerEngine | undefined = this.engine;
      const current: string = this.surfaceId;
      const lease: SurfaceLease | undefined = pool !== undefined ? pool.getRootLease() : undefined;
      const epoch: number = lease !== undefined ? lease.epoch : 0;
      if (pool !== undefined && current.length > 0) {
        pool.onSurfaceDestroyed(current);
      }
      if (engine !== undefined && current.length > 0) {
        engine.handleSurfaceLost(current, epoch);
      }
      this.surfaceId = '';
      this.blackout = true;
      this.surfaceText = 'destroyed (probe host removal)';
      this.surfaceHostTeardownPending = true;
      this.rebindGeneration++;
      this.logLine('SURFACE probe host removed; lease lost epoch=' + epoch);
    } else {
      this.blackout = true;
      this.appendLog('SURFACE probe host restored; awaiting new surface');
    }
  }

  private toggleAutoPip(): void {
    this.autoPip = !this.autoPip;
    this.autoPipText = this.autoPip ? '自动PiP 开' : '自动PiP 关';
    this.appendLog('PIP autoStart=' + this.autoPip);
    const controller: PiPWindow.PiPController | undefined = this.pipController;
    if (controller !== undefined) {
      try {
        controller.setAutoStartEnabled(this.autoPip);
        this.appendLog('PIP setAutoStartEnabled=' + this.autoPip);
      } catch (err) {
        this.logError('setAutoStartEnabled', err as BusinessError);
      }
    }
  }

  private async disposeAsync(): Promise<void> {
    if (this.disposed) {
      return;
    }
    this.disposed = true;
    this.logLine('PAGE aboutToDisappear');
    await this.exitPip('page-dispose');
    const pool: SurfacePool | undefined = this.pool;
    if (pool !== undefined) {
      pool.startDraining();
      const root: SurfaceLease | undefined = pool.getRootLease();
      if (root !== undefined && root.pinned) {
        root.unpin('page-dispose');
      }
      const disposed: boolean = pool.dispose();
      this.appendLog('POOL dispose result=' + disposed);
    }
    this.pool = undefined;
    const engine: AvPlayerEngine | undefined = this.engine;
    this.engine = undefined;
    if (engine !== undefined) {
      await engine.release();
    }
    await this.closeRawFdIfOpen();
    const controller: PiPWindow.PiPController | undefined = this.pipController;
    if (controller !== undefined) {
      try {
        controller.off('stateChange');
        controller.off('controlEvent');
        controller.off('controlPanelActionEvent');
      } catch (err) {
        // Ignore PiP unregistration failures during page disposal.
      }
      this.pipController = undefined;
    }
    this.removeObservers();
  }

  @Builder
  primaryButton(label: string, action: () => void) {
    Button(label)
      .fontSize(this.isLandscape ? 11 : 12)
      .height(this.isLandscape ? 30 : 34)
      .margin(3)
      .onClick(() => {
        action();
      })
  }

  build() {
    Column() {
      Row() {
        Text('SurfaceLease / 旋转 / PiP')
          .fontSize(this.isLandscape ? 15 : 17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Button('返回')
          .fontSize(12)
          .height(30)
          .onClick(() => {
            router.back();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 4, bottom: 2 })

      Stack() {
        if (this.surfaceHostVisible) {
          XComponent({ type: XComponentType.SURFACE, controller: this.surfaceController })
            .width('100%')
            .height('100%')
            .backgroundColor(Color.Black)
            .onLoad(() => {
              this.handleSurfaceCreated(this.surfaceController.getXComponentSurfaceId());
            })
        }
        if (this.blackout) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(Color.Black)
        }
      }
      .width('100%')
      .height(this.isLandscape ? 118 : 190)
      .backgroundColor(Color.Black)

      Column({ space: 1 }) {
        Row({ space: 4 }) {
          Text('AVPlayer').fontSize(11).fontColor($r('app.color.text_secondary')).width(54)
          Text(this.stateText + ' / ' + this.reasonText + ' | ' + this.sourceText + ' | ' + this.positionText)
            .fontSize(11).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 4 }) {
          Text('画面').fontSize(11).fontColor($r('app.color.text_secondary')).width(54)
          Text(this.videoSizeText + ' | first=' + this.firstFrameText + ' | ' + this.surfaceText)
            .fontSize(11).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 4 }) {
          Text('lease').fontSize(11).fontColor($r('app.color.text_secondary')).width(54)
          Text(this.leaseText + ' | pool=' + this.poolText)
            .fontSize(11).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 4 }) {
          Text('PiP').fontSize(11).fontColor($r('app.color.text_secondary')).width(54)
          Text(this.pipText + ' | ' + this.autoPipText + ' | err=' + this.pipErrorText)
            .fontSize(11)
            .fontColor(this.pipErrorText === 'none' ? $r('app.color.text_primary') : '#E84026')
            .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 4 }) {
          Text('环境').fontSize(11).fontColor($r('app.color.text_secondary')).width(54)
          Text(this.rotationText + ' | ' + this.lifecycleText + ' | err=' + this.errorText)
            .fontSize(11)
            .fontColor(this.errorText === 'none' ? $r('app.color.text_primary') : '#E84026')
            .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 2, bottom: 2 })

      Flex({ wrap: FlexWrap.Wrap }) {
        this.primaryButton('本地', () => {
          this.openLocal();
        })
        this.primaryButton('HTTP', () => {
          this.openHttp();
        })
        this.primaryButton('播放', () => {
          this.doPlay();
        })
        this.primaryButton('暂停', () => {
          this.doPause();
        })
        this.primaryButton('进入PiP', () => {
          this.enterPip();
        })
        this.primaryButton('退出PiP', () => {
          this.exitPip('user');
        })
        this.primaryButton('竖屏', () => {
          this.setOrientation(false);
        })
        this.primaryButton('横屏', () => {
          this.setOrientation(true);
        })
        this.primaryButton('后台(Home)', () => {
          this.simulateBackground();
        })
        this.primaryButton(this.surfaceHostVisible ? '销毁Surface' : '重建Surface', () => {
          this.toggleSurfaceHost();
        })
        this.primaryButton(this.autoPipText, () => {
          this.toggleAutoPip();
        })
      }
      .width('100%')

      Scroll() {
        Text(this.logLines.join('\n'))
          .fontSize(10)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .padding({ left: 10, right: 10, top: 1, bottom: 4 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_background'))
  }
}
