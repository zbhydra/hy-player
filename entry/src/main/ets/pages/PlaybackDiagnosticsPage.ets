import { common } from '@kit.AbilityKit';
import { router, RouterState, UIObserver, uiObserver } from '@kit.ArkUI';
import {
  PlaybackDiagnosticCapture, PlaybackDiagnostics, PlaybackDiagnosticScope
} from '../core/metrics/PlaybackDiagnostics';
import {
  DIAGNOSTIC_DEVICE, DIAGNOSTIC_MANIFEST, DIAGNOSTIC_PLAYBACK,
  PlaybackDiagnosticExport, PlaybackDiagnosticResult, PlaybackDiagnosticSaveGuard
} from '../features/player/PlaybackDiagnosticExport';
import { LockNavigator } from '../features/privacy/LockNavigator';
import { PrivacyLockService } from '../features/privacy/PrivacyLockService';

const PAGE_NAME: string = 'PlaybackDiagnosticsPage';
const PICKER_RETURN_CHECKS: number = 50;
const PICKER_RETURN_INTERVAL_MS: number = 40;

@Entry
@Component
struct PlaybackDiagnosticsPage {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @State private scope: PlaybackDiagnosticScope = PlaybackDiagnosticScope.BASIC;
  @State private eventCount: number = 0;
  @State private droppedEvents: number = 0;
  @State private saving: boolean = false;
  @State private notice: Resource | undefined = undefined;
  private mounted: boolean = false;
  private visible: boolean = false;
  private waitingForPicker: boolean = false;
  private exportGeneration: number = 0;
  private exportRouteIndex: number = -1;
  private capture: PlaybackDiagnosticCapture | undefined = undefined;

  aboutToAppear(): void {
    const capture: PlaybackDiagnosticCapture = PlaybackDiagnostics.instance().capture();
    this.capture = capture;
    this.eventCount = capture.eventCount;
    this.droppedEvents = capture.droppedEvents;
    this.mounted = true;
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.visible = false;
    this.exportGeneration++;
    this.capture = undefined;
  }

  onPageShow(): void {
    this.visible = true;
  }

  onPageHide(): void {
    this.visible = false;
    if (!this.waitingForPicker || this.routeIndex() !== this.exportRouteIndex || LockNavigator.blocksExternalOpen()) {
      this.exportGeneration++;
    }
  }

  private async save(): Promise<void> {
    const capture: PlaybackDiagnosticCapture | undefined = this.capture;
    if (capture === undefined || !this.mounted || this.saving) {
      return;
    }
    const guard: PlaybackDiagnosticSaveGuard | undefined = this.createSaveGuard(capture);
    if (guard === undefined) {
      return;
    }
    this.saving = true;
    this.notice = undefined;
    let observer: UIObserver | undefined;
    const onRoute = (page: uiObserver.RouterPageInfo): void => {
      if (page.state === uiObserver.RouterPageState.ON_PAGE_SHOW) {
        const index: number = this.routeIndex();
        if (page.name !== PAGE_NAME || (index >= 0 && index !== this.exportRouteIndex)) {
          this.exportGeneration++;
        }
      }
    };
    try {
      observer = this.getUIContext().getUIObserver();
      observer.on('routerPageUpdate', onRoute);
      const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const result: PlaybackDiagnosticResult = await PlaybackDiagnosticExport.instance().save(
        context, capture, this.scope, guard);
      if (this.mounted && this.capture === capture) {
        this.notice = this.resultText(result);
      }
    } catch (_) {
      if (this.mounted && this.capture === capture) {
        this.notice = $r('app.string.playback_diagnostics_failed');
      }
    } finally {
      try {
        observer?.off('routerPageUpdate', onRoute);
      } catch (_) {
        // The page context can already be gone when the Picker returns.
      }
      this.waitingForPicker = false;
      this.exportRouteIndex = -1;
      this.saving = false;
    }
  }

  private createSaveGuard(capture: PlaybackDiagnosticCapture): PlaybackDiagnosticSaveGuard | undefined {
    const route: number = this.routeIndex();
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    if (!this.visible || route < 0 || session < 0 || LockNavigator.blocksExternalOpen()) {
      return undefined;
    }
    const exporter: PlaybackDiagnosticExport = PlaybackDiagnosticExport.instance();
    const backgrounds: number = exporter.backgroundTransitions();
    const blocked: number = exporter.lockedForegroundTransitions();
    const generation: number = ++this.exportGeneration;
    this.exportRouteIndex = route;
    let commitSession: number = -1;
    const isCurrent = (): boolean => this.mounted && this.capture === capture &&
      this.exportGeneration === generation && this.routeIndex() === route && !LockNavigator.blocksExternalOpen() &&
      exporter.lockedForegroundTransitions() === blocked;
    const awaitCommit = async (): Promise<boolean> => {
      for (let i = 0; i < PICKER_RETURN_CHECKS && isCurrent(); i++) {
        await new Promise<void>((resolve): void => {
          setTimeout(resolve, PICKER_RETURN_INTERVAL_MS);
        });
        if (!isCurrent()) {
          return false;
        }
        if (lock.isForeground()) {
          const current: number = lock.foregroundSession();
          // The Picker can background the ability without changing the authorization.
          const expected: number = session + exporter.backgroundTransitions() - backgrounds;
          if (current < 0 || current !== expected) {
            return false;
          }
          if (this.visible) {
            commitSession = current;
            this.waitingForPicker = false;
            return true;
          }
        }
      }
      return false;
    };
    return new PlaybackDiagnosticSaveGuard(
      (): boolean => isCurrent() && this.visible && lock.foregroundSession() === session,
      (): void => { this.waitingForPicker = true; },
      awaitCommit,
      (): boolean => isCurrent() && this.visible && commitSession >= 0 && lock.foregroundSession() === commitSession);
  }

  private routeIndex(): number {
    try {
      const state: RouterState | undefined = this.getUIContext().getRouter().getState();
      return state !== undefined && state.name === PAGE_NAME ? state.index : -1;
    } catch (_) {
      return -1;
    }
  }

  private selectScope(scope: PlaybackDiagnosticScope): void {
    if (!this.saving && this.scope !== scope) {
      this.scope = scope;
      this.notice = undefined;
    }
  }

  private resultText(result: PlaybackDiagnosticResult): Resource {
    switch (result) {
      case PlaybackDiagnosticResult.SAVED:
        return $r('app.string.playback_diagnostics_saved');
      case PlaybackDiagnosticResult.SAVED_JSONL:
        return $r('app.string.playback_diagnostics_saved_jsonl');
      case PlaybackDiagnosticResult.CANCELLED:
        return $r('app.string.playback_diagnostics_cancelled');
      case PlaybackDiagnosticResult.RATE_LIMITED:
        return $r('app.string.playback_diagnostics_rate_limited');
      default:
        return $r('app.string.playback_diagnostics_failed');
    }
  }

  @Builder
  private scopeChoice(scope: PlaybackDiagnosticScope, title: Resource, description: Resource) {
    Row({ space: 10 }) {
      Radio({ value: scope, group: 'playback-diagnostics' })
        .width(44)
        .height(44)
        .checked(this.scope === scope)
        .accessibilityText(title)
        .accessibilityDescription(description)
        .enabled(!this.saving)
        .onChange((checked: boolean): void => {
          if (checked) {
            this.selectScope(scope);
          }
        })
      Column({ space: 4 }) {
        Text(title)
          .fontSize($r('app.float.body_font_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Text(description)
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(12)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
    .onClick((): void => {
      this.selectScope(scope);
    })
  }

  @Builder
  private fileRow(name: string, description: Resource) {
    Column({ space: 3 }) {
      Text(name)
        .fontSize($r('app.float.body_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Text(name === DIAGNOSTIC_PLAYBACK && this.scope === PlaybackDiagnosticScope.DETAILED ?
        $r('app.string.playback_diagnostics_events', this.eventCount) : description)
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row({ space: 12 }) {
        Button($r('app.string.action_back'))
          .height(44)
          .onClick((): void => router.back())
        Text($r('app.string.playback_diagnostics_title'))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      Scroll() {
        Column({ space: 12 }) {
          this.scopeChoice(PlaybackDiagnosticScope.BASIC, $r('app.string.playback_diagnostics_basic'),
            $r('app.string.playback_diagnostics_basic_desc'))
          this.scopeChoice(PlaybackDiagnosticScope.DETAILED, $r('app.string.playback_diagnostics_detailed'),
            $r('app.string.playback_diagnostics_detailed_desc'))
          Column({ space: 12 }) {
            Text($r('app.string.playback_diagnostics_contents'))
              .fontSize($r('app.float.body_font_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            this.fileRow(DIAGNOSTIC_MANIFEST, $r('app.string.playback_diagnostics_manifest'))
            this.fileRow(DIAGNOSTIC_DEVICE, $r('app.string.playback_diagnostics_device'))
            this.fileRow(DIAGNOSTIC_PLAYBACK, $r('app.string.playback_diagnostics_summary'))
            if (this.scope === PlaybackDiagnosticScope.DETAILED && this.droppedEvents > 0) {
              Text($r('app.string.playback_diagnostics_dropped', this.droppedEvents))
                .fontSize($r('app.float.caption_font_size'))
                .fontColor($r('app.color.text_secondary'))
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding(16)
          .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
          .borderRadius($r('app.float.radius_m'))
          Text($r('app.string.playback_diagnostics_privacy'))
            .width('100%')
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
          Text($r('app.string.playback_diagnostics_fallback'))
            .width('100%')
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
          Button($r('app.string.playback_diagnostics_save'))
            .width('100%')
            .height(48)
            .enabled(!this.saving)
            .onClick((): void => { this.save(); })
          if (this.saving) {
            Row({ space: 8 }) {
              LoadingProgress().width(20).height(20).color($r('app.color.accent'))
              Text($r('app.string.playback_diagnostics_saving'))
                .fontSize($r('app.float.caption_font_size'))
                .fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
          } else if (this.notice !== undefined) {
            Text(this.notice)
              .width('100%')
              .fontSize($r('app.float.body_font_size'))
              .fontColor($r('app.color.text_primary'))
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 760 })
        .padding({ left: 16, right: 16, bottom: 20 })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
