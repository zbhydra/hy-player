import { common } from '@kit.AbilityKit';
import { promptAction, router } from '@kit.ArkUI';
import { MediaEntry } from '../data/LibraryRepository';
import {
  DownloadErrorKey, DownloadFailure, DownloadRecord, DownloadRequest, DownloadState,
  downloadProgressPercent, formatDownloadBytes
} from '../features/download/DownloadTypes';
import { DownloadService } from '../features/download/DownloadService';
import { LibraryPlayback } from '../features/library/PlaybackHandoff';
import { WindowPlaybackAdmission } from '../features/player/WindowPlaybackAdmission';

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
    this.listener = (): void => { this.refresh(); this.maybeRefreshFree(); };
    this.service.addListener(this.listener);
    this.service.init(context).then((): void => { this.refresh(); this.refreshFree(); })
      .catch((err: Error): void => { this.showError(err); });
  }

  onPageShow(): void { this.refresh(); this.service.refresh().catch((): void => {}); }
  aboutToDisappear(): void { this.service.removeListener(this.listener); this.listener = (): void => {}; }
  private refresh(): void { if (this.service.isReady()) { this.tasks = this.service.records(); } }
  private maybeRefreshFree(): void { if (Date.now() - this.lastFreeAt >= 2000) { this.refreshFree(); } }

  private refreshFree(): void {
    this.lastFreeAt = Date.now();
    this.service.offlineFreeSpace().then((free: number): void => {
      if (free > 0) {
        this.freeText = (getContext(this) as common.UIAbilityContext).resourceManager.getStringSync(
          $r('app.string.download_storage_free').id, formatDownloadBytes(free));
      } else {
        this.freeText = this.resourceText($r('app.string.download_free_unknown'));
      }
    }).catch((): void => {});
  }

  private toast(message: string | Resource): void { promptAction.showToast({ message: message, duration: 2400 }); }

  private stateText(state: string): Resource {
    switch (state) {
      case DownloadState.RUNNING: return $r('app.string.download_state_running');
      case DownloadState.PAUSED: return $r('app.string.download_state_paused');
      case DownloadState.COMPLETED: return $r('app.string.download_state_completed');
      case DownloadState.FAILED: return $r('app.string.download_state_failed');
      default: return $r('app.string.download_state_queued');
    }
  }

  private stateColor(state: string): Resource {
    if (state === DownloadState.COMPLETED) { return $r('app.color.success'); }
    if (state === DownloadState.FAILED) { return $r('app.color.danger'); }
    return state === DownloadState.PAUSED ? $r('app.color.favorite') : $r('app.color.accent');
  }

  private errorText(key: string): Resource {
    switch (key) {
      case DownloadErrorKey.NETWORK_DISABLED: return $r('app.string.privacy_network_off');
      case DownloadErrorKey.INVALID_URL: return $r('app.string.download_error_invalid_url');
      case DownloadErrorKey.UNSUPPORTED_SCHEME: return $r('app.string.download_error_unsupported_scheme');
      case DownloadErrorKey.CREDENTIALS_IN_URL: return $r('app.string.download_error_credentials_in_url');
      case DownloadErrorKey.SENSITIVE_QUERY: return $r('app.string.download_error_sensitive_query');
      case DownloadErrorKey.UNSUPPORTED_TYPE: return $r('app.string.download_error_unsupported_type');
      case DownloadErrorKey.HLS: return $r('app.string.download_error_hls');
      case DownloadErrorKey.DASH: return $r('app.string.download_error_dash');
      case DownloadErrorKey.DUPLICATE: return $r('app.string.download_error_duplicate');
      case DownloadErrorKey.TASK_LIMIT: return $r('app.string.download_error_task_limit');
      case DownloadErrorKey.SPACE: return $r('app.string.download_error_space');
      case DownloadErrorKey.CHECKSUM_FORMAT: return $r('app.string.download_error_checksum_format');
      case DownloadErrorKey.CHECKSUM: return $r('app.string.download_error_checksum');
      case DownloadErrorKey.SIZE: return $r('app.string.download_error_size');
      case DownloadErrorKey.FILE: return $r('app.string.download_error_file');
      case DownloadErrorKey.PATH: return $r('app.string.download_error_path');
      case DownloadErrorKey.SERVICE: return $r('app.string.download_error_service');
      case DownloadErrorKey.HTTP_403: return $r('app.string.download_error_http_403');
      case DownloadErrorKey.HTTP_404: return $r('app.string.download_error_http_404');
      case DownloadErrorKey.SERVER: return $r('app.string.download_error_server');
      case DownloadErrorKey.INTERRUPTED: return $r('app.string.download_error_interrupted');
      case DownloadErrorKey.NETWORK: return $r('app.string.download_error_network');
      case DownloadErrorKey.WIFI: return $r('app.string.download_error_wifi');
      case DownloadErrorKey.SAVE: return $r('app.string.download_error_save');
      case DownloadErrorKey.LIBRARY: return $r('app.string.download_error_library');
      default: return $r('app.string.download_error_unknown');
    }
  }

  private showError(err: Error): void {
    this.toast(this.errorText(err instanceof DownloadFailure ? err.key : DownloadErrorKey.UNKNOWN));
  }

  private metaText(r: DownloadRecord): string {
    if (r.state === DownloadState.COMPLETED) {
      const suffix: string = r.expectedSha256.length > 0 ? ' · ' + this.resourceText($r('app.string.download_checksum_ok')) :
        (r.sha256.length > 0 ? ' · ' + this.resourceText($r('app.string.download_checksum_recorded')) : '');
      return formatDownloadBytes(r.bytes) + suffix;
    }
    if (r.state === DownloadState.FAILED) { return this.resourceText(this.errorText(r.errorKey)); }
    if (r.state === DownloadState.QUEUED) { return this.resourceText($r('app.string.download_state_queued')); }
    let text: string = formatDownloadBytes(r.bytes) + ' / ' + (r.total > 0 ? formatDownloadBytes(r.total) : '?') +
      ' · ' + downloadProgressPercent(r) + '%';
    if (r.errorKey.length > 0 && r.errorKey !== DownloadErrorKey.INTERRUPTED) {
      text += ' · ' + this.resourceText(this.errorText(r.errorKey));
    } else if (r.interrupted) { text += ' · ' + this.resourceText($r('app.string.download_interrupted_hint')); }
    else if (r.transport === 'stream') { text += ' · ' + this.resourceText($r('app.string.download_stream_hint')); }
    return text;
  }

  private resourceText(resource: Resource): string {
    try { return (getContext(this) as common.UIAbilityContext).resourceManager.getStringSync(resource.id); }
    catch (_err) { return ''; }
  }

  private async submit(): Promise<void> {
    if (this.busy) { return; }
    this.busy = true;
    const req: DownloadRequest = new DownloadRequest();
    req.url = this.urlInput; req.title = this.nameInput;
    req.fileName = this.nameInput.trim().length > 0 ? this.nameInput : '';
    req.expectedSha256 = this.hashInput; req.source = 'manual';
    try {
      await this.service.enqueue(req);
      this.urlInput = ''; this.nameInput = ''; this.hashInput = ''; this.addOpen = false;
      this.toast($r('app.string.download_toast_queued'));
    } catch (err) {
      this.showError(err as Error);
    } finally {
      this.busy = false;
    }
  }

  private confirmRemove(record: DownloadRecord): void {
    if (!this.service.canAccess(record.id)) { return; }
    if (record.state !== DownloadState.COMPLETED) {
      this.service.remove(record.id).catch((err: Error): void => this.showError(err));
      return;
    }
    AlertDialog.show({
      title: $r('app.string.download_action_confirm_delete_title'),
      message: $r('app.string.download_action_confirm_delete_body'),
      primaryButton: { value: $r('app.string.download_action_cancel'), action: (): void => {} },
      secondaryButton: {
        value: $r('app.string.download_action_remove'), fontColor: $r('app.color.danger'),
        action: (): void => { this.service.remove(record.id).catch((err: Error): void => this.showError(err)); }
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
      if (!pageAlive() || !origin()) { return; }
      if (entry !== undefined && await LibraryPlayback.launch(context, [entry], entry, '',
        (): boolean => this.service.canPlay(record.id, entry.sandboxPath), undefined, pageAlive)) { return; }
      if (pageAlive() && origin() && this.service.canAccess(record.id)) {
        this.toast($r('app.string.download_error_file'));
      }
    } catch (err) {
      if (pageAlive()) { this.showError(err as Error); }
    }
  }

  @Builder private actionBtn(label: Resource, emphasized: boolean, action: () => void) {
    Button(label).height(40).fontSize($r('app.float.micro_font_size'))
      .fontColor(emphasized ? $r('app.color.surface') : $r('app.color.text_primary'))
      .backgroundColor(emphasized ? $r('app.color.accent') : $r('app.color.chip_background'))
      .onClick(action)
  }

  @Builder private inputField(value: string, placeholder: Resource, onChange: (v: string) => void) {
    TextInput({ text: value, placeholder: placeholder }).height(44)
      .backgroundColor($r('app.color.input_background')).fontColor($r('app.color.text_primary'))
      .placeholderColor($r('app.color.text_tertiary')).onChange(onChange)
  }

  @Builder private taskCard(r: DownloadRecord) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(r.title.length > 0 ? r.title : r.fileName).fontSize($r('app.float.body_font_size'))
            .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.metaText(r)).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary'))
            .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text(this.stateText(r.state)).fontSize($r('app.float.micro_font_size')).fontColor(this.stateColor(r.state))
          .padding({ left: 8, right: 8 }).height(28).textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.chip_background')).borderRadius(14)
      }.width('100%')
      if (r.state === DownloadState.RUNNING || r.state === DownloadState.PAUSED) {
        Progress({ value: downloadProgressPercent(r), total: 100, type: ProgressType.Linear })
          .width('100%').height(4).color($r('app.color.progress_fill')).backgroundColor($r('app.color.progress_track'))
      }
      Row({ space: 8 }) {
        if (r.removePending) {
          this.actionBtn($r('app.string.download_action_remove'), false, (): void => { this.confirmRemove(r); })
        } else if (r.state === DownloadState.RUNNING) {
          this.actionBtn($r('app.string.download_action_pause'), false, (): void => {
            this.service.pause(r.id).then((ok: boolean): void => {
              if (ok) { this.toast($r('app.string.download_toast_paused')); }
            }).catch((e: Error): void => this.showError(e));
          })
          this.actionBtn($r('app.string.download_action_cancel'), false, (): void => {
            this.service.cancel(r.id).catch((e: Error): void => this.showError(e));
          })
        } else if (r.state === DownloadState.PAUSED) {
          this.actionBtn($r('app.string.download_action_resume'), true, (): void => {
            this.service.resume(r.id).then((ok: boolean): void => {
              if (ok) { this.toast($r('app.string.download_toast_queued')); }
            }).catch((e: Error): void => this.showError(e));
          })
          this.actionBtn($r('app.string.download_action_cancel'), false, (): void => {
            this.service.cancel(r.id).catch((e: Error): void => this.showError(e));
          })
        } else if (r.state === DownloadState.QUEUED) {
          this.actionBtn($r('app.string.download_action_cancel'), false, (): void => {
            this.service.cancel(r.id).catch((e: Error): void => this.showError(e));
          })
        } else if (r.state === DownloadState.FAILED) {
          this.actionBtn($r('app.string.download_action_retry'), true, (): void => {
            this.service.retry(r.id).catch((e: Error): void => this.showError(e));
          })
          this.actionBtn($r('app.string.download_action_remove'), false, (): void => { this.confirmRemove(r); })
        } else {
          this.actionBtn($r('app.string.download_action_play'), true, (): void => { this.play(r).catch((): void => {}); })
          this.actionBtn($r('app.string.download_action_remove'), false, (): void => { this.confirmRemove(r); })
        }
      }.width('100%')
    }.width('100%').padding(12).borderRadius($r('app.float.radius_m'))
      .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
  }

  build() {
    Column() {
      Column({ space: 6 }) {
        Row({ space: 8 }) {
          Text('‹').fontSize(28).fontColor($r('app.color.text_primary')).width(44).height(44)
            .textAlign(TextAlign.Center).accessibilityText($r('app.string.action_back'))
            .accessibilityLevel('yes').onClick((): void => { router.back(); })
          Column({ space: 2 }) {
            Text($r('app.string.download_title')).fontSize($r('app.float.h2_font_size'))
              .fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).width('100%')
            Text($r('app.string.download_subtitle')).fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_secondary')).width('100%').maxLines(2)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Button(this.addOpen ? $r('app.string.download_action_close') : $r('app.string.download_action_add'))
            .height(44).fontSize($r('app.float.micro_font_size')).backgroundColor($r('app.color.chip_background'))
            .fontColor($r('app.color.text_primary')).onClick((): void => { this.addOpen = !this.addOpen; })
        }.width('100%')
        if (this.freeText.length > 0) {
          Text(this.freeText).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%')
        }
      }.width('100%').padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))

      Scroll() {
        Column({ space: 10 }) {
          if (this.addOpen) {
            Column({ space: 8 }) {
              this.inputField(this.urlInput, $r('app.string.download_url_placeholder'), (v: string): void => { this.urlInput = v; })
              this.inputField(this.nameInput, $r('app.string.download_name_placeholder'), (v: string): void => { this.nameInput = v; })
              this.inputField(this.hashInput, $r('app.string.download_hash_placeholder'), (v: string): void => { this.hashInput = v; })
              Button($r('app.string.download_action_enqueue')).height(44).width('100%').enabled(!this.busy)
                .backgroundColor($r('app.color.accent')).fontColor($r('app.color.surface'))
                .onClick((): void => { this.submit().catch((): void => {}); })
            }.width('100%').padding(12).borderRadius($r('app.float.radius_m'))
              .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
          }
          if (this.tasks.length === 0) {
            Column({ space: 8 }) {
              Text($r('app.string.download_empty_title')).fontSize($r('app.float.h2_font_size'))
                .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              Text($r('app.string.download_empty_body')).fontSize($r('app.float.caption_font_size'))
                .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center).maxLines(4)
            }.width('100%').padding(24).justifyContent(FlexAlign.Center)
          } else {
            ForEach(this.tasks, (r: DownloadRecord): void => { this.taskCard(r) },
              (r: DownloadRecord): string => r.id + '|' + r.state + '|' + r.bytes + '|' + r.total + '|' +
                r.errorKey + '|' + r.interrupted + '|' + r.completedAt + '|' + r.removePending)
          }
        }.width('100%').constraintSize({ maxWidth: 820 }).padding({ left: 16, right: 16, top: 10, bottom: 120 })
          .alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off).align(Alignment.Top)
    }.width('100%').height('100%')
      .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
