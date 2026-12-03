import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { promptAction, router } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MediaEntry } from '../data/LibraryRepository';
import {
  DownloadErrorKey,
  DownloadFailure,
  DownloadRecord,
  DownloadRequest,
  DownloadState,
  downloadProgressPercent,
  formatDownloadBytes
} from '../features/download/DownloadTypes';
import { DownloadService } from '../features/download/DownloadService';
import { LibraryPlayback } from '../features/library/PlaybackHandoff';
import { WindowPlaybackAdmission } from '../features/player/WindowPlaybackAdmission';

const DOMAIN: number = 0x0000;
const TAG: string = 'DownloadsPage';

/**
 * L-19 queue/offline page. It shows transfer state only; the completed file is
 * registered as a normal media-library entry and is played through the frozen
 * LibraryPlayback handoff. No credentials are displayed or stored here.
 */
@Entry
@Component
struct DownloadsPage {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @State private tasks: DownloadRecord[] = [];
  @State private freeText: string = '';
  @State private addOpen: boolean = false;
  @State private urlInput: string = '';
  @State private nameInput: string = '';
  @State private hashInput: string = '';
  @State private busy: boolean = false;
  private service: DownloadService = DownloadService.instance();
  private listener: () => void = (): void => {};
  private lastFreeAt: number = 0;

  aboutToAppear(): void {
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.listener = (): void => {
      this.refresh();
      this.maybeRefreshFree();
    };
    this.service.addListener(this.listener);
    this.service.init(context).then((): void => {
      this.refresh();
      this.refreshFree();
    }).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'service init failed code=%{public}d', err.code);
      this.showError(err);
    });
  }

  onPageShow(): void {
    this.refresh();
    this.service.refresh().catch((): void => {});
  }

  aboutToDisappear(): void {
    this.service.removeListener(this.listener);
    this.listener = (): void => {};
  }

  private refresh(): void {
    if (!this.service.isReady()) {
      return;
    }
    this.tasks = this.service.records();
  }

  private maybeRefreshFree(): void {
    const now: number = Date.now();
    if (now - this.lastFreeAt < 2000) {
      return;
    }
    this.refreshFree();
  }

  private refreshFree(): void {
    this.lastFreeAt = Date.now();
    this.service.offlineFreeSpace().then((free: number): void => {
      if (free > 0) {
        const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
        this.freeText = context.resourceManager.getStringSync(
          $r('app.string.download_storage_free').id, formatDownloadBytes(free));
      } else {
        this.freeText = this.resourceText($r('app.string.download_free_unknown'));
      }
    }).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'free space failed code=%{public}d', err.code);
    });
  }

  private toast(message: string | Resource): void {
    promptAction.showToast({ message: message, duration: 2400 });
  }

  private stateText(state: string): Resource {
    if (state === DownloadState.RUNNING) {
      return $r('app.string.download_state_running');
    }
    if (state === DownloadState.PAUSED) {
      return $r('app.string.download_state_paused');
    }
    if (state === DownloadState.COMPLETED) {
      return $r('app.string.download_state_completed');
    }
    if (state === DownloadState.FAILED) {
      return $r('app.string.download_state_failed');
    }
    return $r('app.string.download_state_queued');
  }

  private stateColor(state: string): Resource {
    if (state === DownloadState.COMPLETED) {
      return $r('app.color.success');
    }
    if (state === DownloadState.FAILED) {
      return $r('app.color.danger');
    }
    if (state === DownloadState.PAUSED) {
      return $r('app.color.favorite');
    }
    return $r('app.color.accent');
  }

  private errorText(key: string): Resource {
    if (key === DownloadErrorKey.NETWORK_DISABLED) {
      return $r('app.string.privacy_network_off');
    }
    if (key === DownloadErrorKey.INVALID_URL) {
      return $r('app.string.download_error_invalid_url');
    }
    if (key === DownloadErrorKey.UNSUPPORTED_SCHEME) {
      return $r('app.string.download_error_unsupported_scheme');
    }
    if (key === DownloadErrorKey.CREDENTIALS_IN_URL) {
      return $r('app.string.download_error_credentials_in_url');
    }
    if (key === DownloadErrorKey.SENSITIVE_QUERY) {
      return $r('app.string.download_error_sensitive_query');
    }
    if (key === DownloadErrorKey.UNSUPPORTED_TYPE) {
      return $r('app.string.download_error_unsupported_type');
    }
    if (key === DownloadErrorKey.HLS) {
      return $r('app.string.download_error_hls');
    }
    if (key === DownloadErrorKey.DASH) {
      return $r('app.string.download_error_dash');
    }
    if (key === DownloadErrorKey.DUPLICATE) {
      return $r('app.string.download_error_duplicate');
    }
    if (key === DownloadErrorKey.TASK_LIMIT) {
      return $r('app.string.download_error_task_limit');
    }
    if (key === DownloadErrorKey.SPACE) {
      return $r('app.string.download_error_space');
    }
    if (key === DownloadErrorKey.CHECKSUM_FORMAT) {
      return $r('app.string.download_error_checksum_format');
    }
    if (key === DownloadErrorKey.CHECKSUM) {
      return $r('app.string.download_error_checksum');
    }
    if (key === DownloadErrorKey.SIZE) {
      return $r('app.string.download_error_size');
    }
    if (key === DownloadErrorKey.FILE) {
      return $r('app.string.download_error_file');
    }
    if (key === DownloadErrorKey.PATH) {
      return $r('app.string.download_error_path');
    }
    if (key === DownloadErrorKey.SERVICE) {
      return $r('app.string.download_error_service');
    }
    if (key === DownloadErrorKey.HTTP_403) {
      return $r('app.string.download_error_http_403');
    }
    if (key === DownloadErrorKey.HTTP_404) {
      return $r('app.string.download_error_http_404');
    }
    if (key === DownloadErrorKey.SERVER) {
      return $r('app.string.download_error_server');
    }
    if (key === DownloadErrorKey.INTERRUPTED) {
      return $r('app.string.download_error_interrupted');
    }
    if (key === DownloadErrorKey.NETWORK) {
      return $r('app.string.download_error_network');
    }
    if (key === DownloadErrorKey.WIFI) {
      return $r('app.string.download_error_wifi');
    }
    if (key === DownloadErrorKey.SAVE) {
      return $r('app.string.download_error_save');
    }
    if (key === DownloadErrorKey.LIBRARY) {
      return $r('app.string.download_error_library');
    }
    return $r('app.string.download_error_unknown');
  }

  private showError(err: Error): void {
    const key: string = err instanceof DownloadFailure ? err.key : DownloadErrorKey.UNKNOWN;
    this.toast(this.errorText(key));
  }

  private metaText(record: DownloadRecord): string {
    if (record.state === DownloadState.COMPLETED) {
      let suffix: string = '';
      if (record.expectedSha256.length > 0) {
        suffix = ' · ' + this.resourceText($r('app.string.download_checksum_ok'));
      } else if (record.sha256.length > 0) {
        suffix = ' · ' + this.resourceText($r('app.string.download_checksum_recorded'));
      }
      return formatDownloadBytes(record.bytes) + suffix;
    }
    if (record.state === DownloadState.FAILED) {
      return this.resourceText(this.errorText(record.errorKey));
    }
    if (record.state === DownloadState.QUEUED) {
      return this.resourceText($r('app.string.download_state_queued'));
    }
    const total: string = record.total > 0 ? formatDownloadBytes(record.total) : '?';
    let text: string = formatDownloadBytes(record.bytes) + ' / ' + total + ' · ' +
      downloadProgressPercent(record) + '%';
    if (record.errorKey.length > 0 && record.errorKey !== DownloadErrorKey.INTERRUPTED) {
      text += ' · ' + this.resourceText(this.errorText(record.errorKey));
    } else if (record.interrupted) {
      text += ' · ' + this.resourceText($r('app.string.download_interrupted_hint'));
    } else if (record.transport === 'stream') {
      text += ' · ' + this.resourceText($r('app.string.download_stream_hint'));
    }
    return text;
  }

  private resourceText(resource: Resource): string {
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      return context.resourceManager.getStringSync(resource.id);
    } catch (err) {
      return '';
    }
  }

  private async submit(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    const request: DownloadRequest = new DownloadRequest();
    request.url = this.urlInput;
    request.title = this.nameInput;
    request.fileName = this.nameInput.trim().length > 0 ? this.nameInput : '';
    request.expectedSha256 = this.hashInput;
    request.source = 'manual';
    try {
      await this.service.enqueue(request);
      this.urlInput = '';
      this.nameInput = '';
      this.hashInput = '';
      this.addOpen = false;
      this.toast($r('app.string.download_toast_queued'));
    } catch (err) {
      if (err instanceof DownloadFailure) {
        this.toast(this.errorText(err.key));
      } else {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'enqueue failed code=%{public}d', e.code);
        this.toast($r('app.string.download_error_unknown'));
      }
    } finally {
      this.busy = false;
    }
  }

  private async pause(record: DownloadRecord): Promise<void> {
    try {
      if (await this.service.pause(record.id)) {
        this.toast($r('app.string.download_toast_paused'));
      }
    } catch (err) {
      this.showError(err as Error);
    }
  }

  private async resume(record: DownloadRecord): Promise<void> {
    try {
      if (await this.service.resume(record.id)) {
        this.toast($r('app.string.download_toast_queued'));
      }
    } catch (err) {
      this.showError(err as Error);
    }
  }

  private async cancel(record: DownloadRecord): Promise<void> {
    try {
      await this.service.cancel(record.id);
    } catch (err) {
      this.showError(err as Error);
    }
  }

  private async retry(record: DownloadRecord): Promise<void> {
    try {
      await this.service.retry(record.id);
    } catch (err) {
      this.showError(err as Error);
    }
  }

  private confirmRemove(record: DownloadRecord): void {
    if (!this.service.canAccess(record.id)) {
      return;
    }
    if (record.state !== DownloadState.COMPLETED) {
      this.service.remove(record.id).catch((err: Error): void => this.showError(err));
      return;
    }
    AlertDialog.show({
      title: $r('app.string.download_action_confirm_delete_title'),
      message: $r('app.string.download_action_confirm_delete_body'),
      primaryButton: {
        value: $r('app.string.download_action_cancel'),
        action: (): void => {}
      },
      secondaryButton: {
        value: $r('app.string.download_action_remove'),
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.service.remove(record.id).catch((err: Error): void => this.showError(err));
        }
      }
    });
  }

  private async play(record: DownloadRecord): Promise<void> {
    const pageListener: () => void = this.listener;
    const pageAlive = (): boolean => this.listener === pageListener;
    try {
      const context = this.getUIContext();
      const origin = WindowPlaybackAdmission.routeOrigin(context);
      const entry: MediaEntry | undefined = await this.service.playbackEntry(record.id);
      if (!pageAlive() || !origin()) {
        return;
      }
      if (entry !== undefined && await LibraryPlayback.launch(context, [entry], entry, '',
        (): boolean => this.service.canPlay(record.id, entry.sandboxPath), undefined, pageAlive)) {
        return;
      }
      if (pageAlive() && origin() && this.service.canAccess(record.id)) {
        this.toast($r('app.string.download_error_file'));
      }
    } catch (err) {
      if (pageAlive()) {
        this.showError(err as Error);
      }
    }
  }

  @Builder
  private actionButton(label: Resource, emphasized: boolean, action: () => void) {
    Button(label)
      .height(40)
      .fontSize($r('app.float.micro_font_size'))
      .fontColor(emphasized ? $r('app.color.surface') : $r('app.color.text_primary'))
      .backgroundColor(emphasized ? $r('app.color.accent') : $r('app.color.chip_background'))
      .onClick(action)
  }

  @Builder
  private topBar() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text('‹')
          .fontSize(28)
          .fontColor($r('app.color.text_primary'))
          .width(44)
          .height(44)
          .textAlign(TextAlign.Center)
          .accessibilityText($r('app.string.action_back'))
          .accessibilityLevel('yes')
          .onClick((): void => {
            router.back();
          })
        Column({ space: 2 }) {
          Text($r('app.string.download_title'))
            .fontSize($r('app.float.h2_font_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .width('100%')
          Text($r('app.string.download_subtitle'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
            .maxLines(2)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Button(this.addOpen ? $r('app.string.download_action_close') :
          $r('app.string.download_action_add'))
          .height(44)
          .fontSize($r('app.float.micro_font_size'))
          .backgroundColor($r('app.color.chip_background'))
          .fontColor($r('app.color.text_primary'))
          .onClick((): void => {
            this.addOpen = !this.addOpen;
          })
      }
      .width('100%')
      if (this.freeText.length > 0) {
        Text(this.freeText)
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
  }

  @Builder
  private addPanel() {
    Column({ space: 8 }) {
      TextInput({ text: this.urlInput, placeholder: $r('app.string.download_url_placeholder') })
        .height(44)
        .backgroundColor($r('app.color.input_background'))
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .onChange((value: string): void => {
          this.urlInput = value;
        })
      TextInput({ text: this.nameInput, placeholder: $r('app.string.download_name_placeholder') })
        .height(44)
        .backgroundColor($r('app.color.input_background'))
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .onChange((value: string): void => {
          this.nameInput = value;
        })
      TextInput({ text: this.hashInput, placeholder: $r('app.string.download_hash_placeholder') })
        .height(44)
        .backgroundColor($r('app.color.input_background'))
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .onChange((value: string): void => {
          this.hashInput = value;
        })
      Button($r('app.string.download_action_enqueue'))
        .height(44)
        .width('100%')
        .enabled(!this.busy)
        .backgroundColor($r('app.color.accent'))
        .fontColor($r('app.color.surface'))
        .onClick((): void => {
          this.submit().catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'submit failed code=%{public}d', err.code);
          });
        })
    }
    .width('100%')
    .padding(12)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private taskActions(record: DownloadRecord) {
    Row({ space: 8 }) {
      if (record.removePending) {
        this.actionButton($r('app.string.download_action_remove'), false, (): void => {
          this.confirmRemove(record);
        })
      } else if (record.state === DownloadState.RUNNING) {
        this.actionButton($r('app.string.download_action_pause'), false, (): void => {
          this.pause(record).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'pause action failed code=%{public}d', err.code);
          });
        })
        this.actionButton($r('app.string.download_action_cancel'), false, (): void => {
          this.cancel(record).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'cancel action failed code=%{public}d', err.code);
          });
        })
      } else if (record.state === DownloadState.PAUSED) {
        this.actionButton($r('app.string.download_action_resume'), true, (): void => {
          this.resume(record).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'resume action failed code=%{public}d', err.code);
          });
        })
        this.actionButton($r('app.string.download_action_cancel'), false, (): void => {
          this.cancel(record).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'cancel action failed code=%{public}d', err.code);
          });
        })
      } else if (record.state === DownloadState.QUEUED) {
        this.actionButton($r('app.string.download_action_cancel'), false, (): void => {
          this.cancel(record).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'cancel action failed code=%{public}d', err.code);
          });
        })
      } else if (record.state === DownloadState.FAILED) {
        this.actionButton($r('app.string.download_action_retry'), true, (): void => {
          this.retry(record).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'retry action failed code=%{public}d', err.code);
          });
        })
        this.actionButton($r('app.string.download_action_remove'), false, (): void => {
          this.confirmRemove(record);
        })
      } else {
        this.actionButton($r('app.string.download_action_play'), true, (): void => {
          this.play(record).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'play action failed code=%{public}d', err.code);
          });
        })
        this.actionButton($r('app.string.download_action_remove'), false, (): void => {
          this.confirmRemove(record);
        })
      }
    }
    .width('100%')
  }

  @Builder
  private taskCard(record: DownloadRecord) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(record.title.length > 0 ? record.title : record.fileName)
            .fontSize($r('app.float.body_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.metaText(record))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text(this.stateText(record.state))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor(this.stateColor(record.state))
          .padding({ left: 8, right: 8 })
          .height(28)
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.chip_background'))
          .borderRadius(14)
      }
      .width('100%')
      if (record.state === DownloadState.RUNNING || record.state === DownloadState.PAUSED) {
        Progress({ value: downloadProgressPercent(record), total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(4)
          .color($r('app.color.progress_fill'))
          .backgroundColor($r('app.color.progress_track'))
      }
      this.taskActions(record)
    }
    .width('100%')
    .padding(12)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private emptyState() {
    Column({ space: 8 }) {
      Text($r('app.string.download_empty_title'))
        .fontSize($r('app.float.h2_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Text($r('app.string.download_empty_body'))
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
        .maxLines(4)
    }
    .width('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Column() {
      this.topBar()
      Scroll() {
        Column({ space: 10 }) {
          if (this.addOpen) {
            this.addPanel()
          }
          if (this.tasks.length === 0) {
            this.emptyState()
          } else {
            ForEach(this.tasks, (record: DownloadRecord): void => {
              this.taskCard(record)
            }, (record: DownloadRecord): string => record.id + '|' + record.state + '|' +
              record.bytes + '|' + record.total + '|' + record.errorKey + '|' +
              record.interrupted + '|' + record.completedAt + '|' + record.removePending)
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 820 })
        .padding({ left: 16, right: 16, top: 10, bottom: 120 })
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
