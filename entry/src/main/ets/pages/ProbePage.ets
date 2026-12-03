import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { router } from '@kit.ArkUI';
import { resourceManager } from '@kit.LocalizationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AvPlayerCallbacks, AvPlayerEngine } from '../engine/AvPlayerEngine';

const DOMAIN: number = 0x0000;
const TAG: string = 'ProbePage';

const LOCAL_RAW: string = 'probe_local.mp4';
const HTTP_MP4_URL: string = 'https://media.w3.org/2010/05/sintel/trailer.mp4';
const BAD_URL: string = 'https://media.w3.org/2010/05/sintel/s2-missing-probe.mp4';

const LABEL_LOCAL: string = 'local:rawfile/' + LOCAL_RAW;
const LABEL_HTTP: string = 'http-mp4';
const LABEL_ERROR: string = 'error-404';

interface HlsAttempt {
  url: string;
  label: string;
  viaUrl: boolean;
}

const HLS_ATTEMPTS: HlsAttempt[] = [
  {
    url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
    label: 'hls-mux-mediasource',
    viaUrl: false
  },
  {
    url: 'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8',
    label: 'hls-apple-mediasource',
    viaUrl: false
  },
  {
    url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8',
    label: 'hls-mux-url',
    viaUrl: true
  }
];
const HLS_WATCHDOG_MS: number = 12000;

@Entry
@Component
struct ProbePage {
  private xController: XComponentController = new XComponentController();
  private engine: AvPlayerEngine | undefined = undefined;
  private currentSurfaceId: string = '';
  private rawFd: number = -1;
  private rawOffset: number = 0;
  private rawLength: number = 0;
  private rawFdOpen: boolean = false;
  /** The raw fd may still be read by the engine; only clear after release. */
  private rawFdInUse: boolean = false;
  private releaseInFlight: boolean = false;
  private speedIs15: boolean = false;
  private sourceGeneration: number = 0;
  @State private stateText: string = 'idle';
  @State private reasonText: string = '-';
  @State private sourceText: string = 'none';
  @State private positionText: string = '-- / --';
  @State private durationMs: number = -1;
  @State private videoSizeText: string = '-';
  @State private firstFrameText: string = 'no';
  @State private speedText: string = '1.0x';
  @State private seekText: string = '-';
  @State private errorText: string = 'none';
  @State private surfaceText: string = 'not loaded';
  @State private trackLines: string[] = [];
  @State private logLines: string[] = ['probe page ready'];
  @State private busy: boolean = false;
  @State private blackout: boolean = false;

  aboutToAppear(): void {
    this.ensureEngine();
  }

  aboutToDisappear(): void {
    this.releaseEngine();
  }

  private ensureEngine(): AvPlayerEngine {
    if (this.releaseInFlight) {
      throw new Error('engine release in progress');
    }
    if (this.engine === undefined && this.rawFdInUse) {
      throw new Error('engine ownership unresolved');
    }
    const existing: AvPlayerEngine | undefined = this.engine;
    if (existing !== undefined) {
      return existing;
    }
    const callbacks: AvPlayerCallbacks = {
        onState: (state: string, reason: string, source: string) => {
          this.stateText = state;
          this.reasonText = reason;
          this.sourceText = source;
          if (state === 'released') {
            this.firstFrameText = 'no';
          }
        },
        onError: (code: number, message: string) => {
          this.errorText = 'code=' + code + ' ' + message;
        },
        onTime: (positionMs: number, durationMs: number) => {
          this.positionText = this.formatTime(positionMs) + ' / ' + this.formatTime(durationMs);
          this.durationMs = durationMs;
        },
        onSeekDone: (requestedMs: number) => {
          this.seekText = 'done req=' + requestedMs + 'ms actual=' + this.formatTime(this.engine === undefined ? -1 : this.engine.currentPosition());
        },
        onVideoSize: (width: number, height: number) => {
          this.videoSizeText = width + 'x' + height;
        },
        onFirstFrame: () => {
          this.firstFrameText = 'yes';
          this.blackout = false;
        },
        onTracks: (lines: string[]) => {
          this.trackLines = lines;
        },
        onRate: (rate: number) => {
          this.speedText = rate + 'x';
        },
        onLog: (line: string) => {
          this.appendLog(line);
        },
        onRenderClear: (reason: string) => {
          this.blackout = true;
          this.appendLog('RENDER clear reason=' + reason);
        },
        onSurfaceRebound: (surfaceId: string, epoch: number, state: string) => {
          this.appendLog('SURFACE bound epoch=' + epoch + ' state=' + state + ' len=' + surfaceId.length);
        }
      };
    const created: AvPlayerEngine = new AvPlayerEngine(callbacks);
    this.engine = created;
    this.appendLog('AvPlayerEngine created');
    if (this.currentSurfaceId.length > 0) {
      created.setSurfaceId(this.currentSurfaceId);
    }
    return created;
  }

  private releaseEngine(): void {
    if (this.releaseInFlight) {
      this.appendLog('release already in flight');
      return;
    }
    const current: AvPlayerEngine | undefined = this.engine;
    this.sourceGeneration++;
    this.speedIs15 = false;
    this.speedText = '1.0x';
    hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION release');
    if (current === undefined) {
      if (!this.rawFdInUse) {
        this.closeRawFdIfOpen();
      }
      return;
    }
    this.releaseInFlight = true;
    current.release().then(() => {
      if (this.engine === current) {
        this.engine = undefined;
      }
      this.rawFdInUse = false;
      this.closeRawFdIfOpen().then((): void => {
        this.releaseInFlight = false;
      }).catch((): void => {
        this.releaseInFlight = false;
      });
    }).catch((err: BusinessError) => {
      this.releaseInFlight = false;
      // Keep the engine reference and fd ownership: release() now supports an
      // explicit retry, and no other branch may close the fd meanwhile.
      this.rawFdInUse = true;
      hilog.error(DOMAIN, TAG, 'release failed code=%{public}d', err.code);
      this.appendLog('release failed; engine retained for retry');
    });
    this.appendLog('release() requested');
  }

  private appendLog(line: string): void {
    const next: string[] = this.logLines.concat([line]);
    while (next.length > 12) {
      next.shift();
    }
    this.logLines = next;
  }

  private formatTime(ms: number): string {
    if (ms < 0) {
      return '--';
    }
    const totalSeconds: number = Math.floor(ms / 1000);
    const minutes: number = Math.floor(totalSeconds / 60);
    const seconds: number = totalSeconds % 60;
    const tenths: number = Math.floor((ms % 1000) / 100);
    const secondsText: string = seconds < 10 ? '0' + seconds : '' + seconds;
    return minutes + ':' + secondsText + '.' + tenths;
  }

  private resetSourceStatus(label: string): void {
    this.sourceText = label;
    this.errorText = 'none';
    this.positionText = '-- / --';
    this.videoSizeText = '-';
    this.firstFrameText = 'no';
    this.speedIs15 = false;
    this.speedText = '1.0x';
    this.seekText = '-';
  }

  private async openLocal(): Promise<void> {
    if (this.busy) {
      this.appendLog('busy, local ignored');
      return;
    }
    this.sourceGeneration++;
    this.busy = true;
    hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION local rawfile');
    this.appendLog('ACTION local rawfile');
    this.resetSourceStatus(LABEL_LOCAL);
    let openedHere: boolean = false;
    try {
      const engine: AvPlayerEngine = this.ensureEngine();
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      if (!this.rawFdOpen) {
        const raw: resourceManager.RawFileDescriptor = await context.resourceManager.getRawFd(LOCAL_RAW);
        this.rawFd = raw.fd;
        this.rawOffset = raw.offset;
        this.rawLength = raw.length;
        this.rawFdOpen = true;
        this.rawFdInUse = false;
        openedHere = true;
        this.appendLog('getRawFd fd=' + raw.fd + ' off=' + raw.offset + ' len=' + raw.length);
      }
      if (this.engine !== engine || this.releaseInFlight) {
        // Only a fd opened by this call can be closed here; a pre-existing fd
        // may still be read by the player being released.
        if (openedHere) {
          await this.closeRawFdIfOpen();
        }
        return;
      }
      this.rawFdInUse = true;
      await engine.openFd(this.rawFd, this.rawOffset, this.rawLength, LABEL_LOCAL);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.errorText = 'local code=' + e.code + ' ' + e.message;
      this.appendLog(this.errorText);
      hilog.error(DOMAIN, TAG, 'local open failed code=%{public}d', e.code);
    } finally {
      this.busy = false;
    }
  }

  private async openHttp(): Promise<void> {
    if (this.busy) {
      this.appendLog('busy, http ignored');
      return;
    }
    this.sourceGeneration++;
    this.busy = true;
    hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION http mp4');
    this.appendLog('ACTION http mp4');
    this.resetSourceStatus(LABEL_HTTP);
    try {
      const engine: AvPlayerEngine = this.ensureEngine();
      await engine.openUrl(HTTP_MP4_URL, LABEL_HTTP);
      this.rawFdInUse = false;
      await this.closeRawFdIfOpen();
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.errorText = 'http code=' + e.code + ' ' + e.message;
      this.appendLog(this.errorText);
      hilog.error(DOMAIN, TAG, 'http open failed code=%{public}d', e.code);
    } finally {
      this.busy = false;
    }
  }

  private async openHls(): Promise<void> {
    await this.beginHlsAttempt(0);
  }

  private async beginHlsAttempt(index: number): Promise<void> {
    if (this.busy) {
      this.appendLog('busy, hls ignored');
      return;
    }
    if (index >= HLS_ATTEMPTS.length) {
      this.errorText = 'HLS: no prepared state after all attempts';
      this.appendLog(this.errorText);
      return;
    }
    const attempt: HlsAttempt = HLS_ATTEMPTS[index];
    const generation: number = ++this.sourceGeneration;
    this.busy = true;
    hilog.info(DOMAIN, TAG, 'ACTION hls attempt=%{public}d viaUrl=%{public}s',
      index, attempt.viaUrl ? 'true' : 'false');
    this.appendLog('ACTION hls attempt ' + index + ' ' + attempt.label);
    this.resetSourceStatus(attempt.label);
    try {
      const engine: AvPlayerEngine = this.ensureEngine();
      if (attempt.viaUrl) {
        await engine.openUrl(attempt.url, attempt.label);
      } else {
        await engine.openHls(attempt.url, attempt.label);
      }
      this.rawFdInUse = false;
      await this.closeRawFdIfOpen();
      setTimeout(() => {
        if (generation !== this.sourceGeneration) {
          return;
        }
        const state: string = engine.avState;
        if (state === 'prepared' || state === 'playing' || state === 'paused' || state === 'completed') {
          return;
        }
        this.appendLog('HLS attempt ' + index + ' not prepared after ' + HLS_WATCHDOG_MS +
          'ms, state=' + state);
        if (index + 1 < HLS_ATTEMPTS.length) {
          this.beginHlsAttempt(index + 1);
        } else if (this.errorText === 'none') {
          this.errorText = 'HLS prepare timeout, no AVPlayer error event';
        }
      }, HLS_WATCHDOG_MS);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.errorText = 'hls code=' + e.code + ' ' + e.message;
      this.appendLog(this.errorText);
      hilog.error(DOMAIN, TAG, 'hls open failed code=%{public}d', e.code);
      if (index + 1 < HLS_ATTEMPTS.length) {
        setTimeout(() => {
          if (generation === this.sourceGeneration) {
            this.beginHlsAttempt(index + 1);
          }
        }, 0);
      }
    } finally {
      this.busy = false;
    }
  }

  private async openBadSource(): Promise<void> {
    if (this.busy) {
      this.appendLog('busy, error probe ignored');
      return;
    }
    this.sourceGeneration++;
    this.busy = true;
    hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION error source');
    this.appendLog('ACTION error source');
    this.resetSourceStatus(LABEL_ERROR);
    try {
      const engine: AvPlayerEngine = this.ensureEngine();
      await engine.openUrl(BAD_URL, LABEL_ERROR);
      this.rawFdInUse = false;
      await this.closeRawFdIfOpen();
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.errorText = 'error-source code=' + e.code + ' ' + e.message;
      this.appendLog(this.errorText);
      hilog.error(DOMAIN, TAG, 'error source open failed code=%{public}d', e.code);
    } finally {
      this.busy = false;
    }
  }

  private async closeRawFdIfOpen(): Promise<void> {
    if (!this.rawFdOpen) {
      return;
    }
    if (this.rawFdInUse) {
      this.appendLog('raw fd retained: engine may still read it');
      return;
    }
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      await context.resourceManager.closeRawFd(LOCAL_RAW);
      this.appendLog('closeRawFd done');
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.appendLog('closeRawFd failed code=' + e.code);
    }
    this.rawFdOpen = false;
    this.rawFd = -1;
    this.rawOffset = 0;
    this.rawLength = 0;
  }

  private engineForControl(): AvPlayerEngine | undefined {
    if (this.releaseInFlight) {
      this.appendLog('control ignored: release in flight');
      return undefined;
    }
    const engine: AvPlayerEngine | undefined = this.engine;
    if (engine === undefined) {
      this.appendLog('control ignored: no engine');
    }
    return engine;
  }

  private doPlay(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION play');
    this.appendLog('ACTION play');
    const engine: AvPlayerEngine | undefined = this.engineForControl();
    if (engine !== undefined) {
      engine.play();
    }
  }

  private doPause(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION pause');
    this.appendLog('ACTION pause');
    const engine: AvPlayerEngine | undefined = this.engineForControl();
    if (engine !== undefined) {
      engine.pause();
    }
  }

  private doSeek10(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION seek +10s');
    this.appendLog('ACTION seek +10s');
    const engine: AvPlayerEngine | undefined = this.engineForControl();
    if (engine !== undefined) {
      engine.seekBy(10000);
    }
  }

  private doToggleRate(): void {
    const engine: AvPlayerEngine | undefined = this.engineForControl();
    if (engine === undefined) {
      return;
    }
    if (this.speedIs15) {
      hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION rate 1.0');
      engine.setRate(1.0);
      this.speedIs15 = false;
      this.speedText = 'request 1.0x';
    } else {
      hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION rate 1.5');
      engine.setRate(1.5);
      this.speedIs15 = true;
      this.speedText = 'request 1.5x';
    }
  }

  private doStop(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION stop');
    this.appendLog('ACTION stop');
    const engine: AvPlayerEngine | undefined = this.engineForControl();
    if (engine !== undefined) {
      engine.stop();
    }
  }

  private doReset(): void {
    hilog.info(DOMAIN, TAG, '%{public}s', 'ACTION reset');
    this.appendLog('ACTION reset');
    const engine: AvPlayerEngine | undefined = this.engineForControl();
    if (engine !== undefined) {
      engine.reset();
    }
  }

  private onSurfaceLoad(): void {
    const id: string = this.xController.getXComponentSurfaceId();
    this.currentSurfaceId = id;
    this.surfaceText = id.length > 0 ? 'surface len=' + id.length : 'surface empty';
    this.appendLog('SURFACE onLoad len=' + id.length);
    hilog.info(DOMAIN, TAG, 'SURFACE onLoad len=%{public}d', id.length);
    if (id.length > 0) {
      const engine: AvPlayerEngine | undefined = this.engineForControl();
      if (engine !== undefined) {
        engine.setSurfaceId(id);
      }
    }
  }

  private onSurfaceDestroy(): void {
    this.surfaceText = 'destroyed';
    this.appendLog('SURFACE onDestroy');
    hilog.info(DOMAIN, TAG, '%{public}s', 'SURFACE onDestroy');
    this.blackout = true;
    const current: AvPlayerEngine | undefined = this.engine;
    if (current !== undefined && this.currentSurfaceId.length > 0) {
      current.handleSurfaceLost(this.currentSurfaceId, 0);
    }
    this.currentSurfaceId = '';
  }

  @Builder
  primaryButton(label: string, action: () => void) {
    Button(label)
      .fontSize(13)
      .height(38)
      .margin(4)
      .onClick(() => {
        action();
      })
  }

  build() {
    Column() {
      Row() {
        Text('AVPlayer 能力探测')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Button('返回')
          .fontSize(13)
          .height(34)
          .onClick(() => {
            router.back();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 4 })

      Stack() {
        XComponent({ type: XComponentType.SURFACE, controller: this.xController })
          .width('100%')
          .height('100%')
          .backgroundColor(Color.Black)
          .onLoad(() => {
            this.onSurfaceLoad();
          })
          .onDestroy(() => {
            this.onSurfaceDestroy();
          })
        if (this.blackout) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(Color.Black)
        }
      }
      .width('100%')
      .height(200)
      .backgroundColor(Color.Black)

      Column({ space: 2 }) {
        Row({ space: 8 }) {
          Text('状态').fontSize(12).fontColor($r('app.color.text_secondary')).width(44)
          Text(this.stateText + ' / ' + this.reasonText)
            .fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 8 }) {
          Text('源').fontSize(12).fontColor($r('app.color.text_secondary')).width(44)
          Text(this.sourceText)
            .fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 8 }) {
          Text('位置').fontSize(12).fontColor($r('app.color.text_secondary')).width(44)
          Text(this.positionText)
            .fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 8 }) {
          Text('画面').fontSize(12).fontColor($r('app.color.text_secondary')).width(44)
          Text(this.videoSizeText + '   首帧: ' + this.firstFrameText)
            .fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 8 }) {
          Text('速率').fontSize(12).fontColor($r('app.color.text_secondary')).width(44)
          Text(this.speedText)
            .fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 8 }) {
          Text('seek').fontSize(12).fontColor($r('app.color.text_secondary')).width(44)
          Text(this.seekText)
            .fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 8 }) {
          Text('surface').fontSize(12).fontColor($r('app.color.text_secondary')).width(44)
          Text(this.surfaceText)
            .fontSize(12).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
        Row({ space: 8 }) {
          Text('错误').fontSize(12).fontColor($r('app.color.text_secondary')).width(44)
          Text(this.errorText)
            .fontSize(12).fontColor('#E84026').layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .backgroundColor('#1F808080')

      Flex({ wrap: FlexWrap.Wrap }) {
        this.primaryButton('本地 rawfile', () => {
          this.openLocal();
        })
        this.primaryButton('HTTP MP4', () => {
          this.openHttp();
        })
        this.primaryButton('HLS', () => {
          this.openHls();
        })
        this.primaryButton('错误源', () => {
          this.openBadSource();
        })
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        this.primaryButton('播放', () => {
          this.doPlay();
        })
        this.primaryButton('暂停', () => {
          this.doPause();
        })
        this.primaryButton('seek+10s', () => {
          this.doSeek10();
        })
        this.primaryButton('1.5x', () => {
          this.doToggleRate();
        })
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        this.primaryButton('Stop', () => {
          this.doStop();
        })
        this.primaryButton('Reset', () => {
          this.doReset();
        })
        this.primaryButton('Release', () => {
          this.releaseEngine();
        })
      }
      .width('100%')

      Text('轨道: ' + (this.trackLines.length > 0 ? this.trackLines.join(' | ') : '-'))
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 12, right: 12, top: 2 })

      Scroll() {
        Text(this.logLines.join('\n'))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .padding({ left: 12, right: 12, top: 2, bottom: 8 })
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
