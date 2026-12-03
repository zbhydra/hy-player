import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DEBUG_DIAGNOSTICS_ENABLED } from '../../core/DebugBuild';
import { LibraryRepository, MediaEntry, MediaType } from '../../data/LibraryRepository';
import { SettingsRepository } from '../../data/SettingsRepository';
import { ImportJobState, ImportService, ImportSnapshot } from './ImportService';
import { LibraryPlayback } from './PlaybackHandoff';
import { NetworkConsentError } from '../privacy/NetworkConsentHttp';
import { MediaCard } from './components/MediaCard';
import { PrivateMediaService } from '../privacy/PrivateMediaService';

const DOMAIN: number = 0x0000;
const TAG: string = 'FilesView';

@Component
export struct FilesView {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @StorageProp('windowWidthVp') windowWidthVp: number = 360;
  @State private entries: MediaEntry[] = [];
  @State private jobs: ImportJobState[] = [];
  @State private active: boolean = false;
  @State private total: number = 0;
  @State private done: number = 0;
  @State private failed: number = 0;
  @State private skipped: number = 0;
  @State private cancelRequested: boolean = false;
  @State private currentName: string = '';
  @State private currentProgress: number = 0;
  @State private errorKey: string = '';
  @State private contentOpacity: number = 0;
  onOpenLibrary: () => void = (): void => {};

  private repo: LibraryRepository = LibraryRepository.instance();
  private settings: SettingsRepository = SettingsRepository.instance();
  private importService: ImportService = ImportService.instance();
  private visibleMediaIds: Set<string> = new Set<string>();
  private libraryListener: () => void = (): void => {};
  private importListener: () => void = (): void => {};

  aboutToAppear(): void {
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.settings.initSync(context);
    this.importService.setContext(context);
    this.libraryListener = (): void => {
      this.refreshEntries();
      this.refreshImport();
    };
    this.importListener = (): void => {
      this.refreshImport();
    };
    this.repo.addListener(this.libraryListener);
    this.importService.addListener(this.importListener);
    this.repo.init(context).then(async (): Promise<void> => {
      await this.repo.validateSandboxFiles();
      this.refreshEntries();
      this.refreshImport();
      if (this.settings.settings.reduceMotion) {
        this.contentOpacity = 1;
      } else {
        animateTo({ duration: 220, curve: Curve.EaseOut }, (): void => {
          this.contentOpacity = 1;
        });
      }
    }).catch((err: BusinessError): void => {
      hilog.error(DOMAIN, TAG, 'files init failed code=%{public}d', err.code);
      this.contentOpacity = 1;
    });
  }

  aboutToDisappear(): void {
    this.repo.removeListener(this.libraryListener);
    this.importService.removeListener(this.importListener);
  }

  private refreshEntries(): void {
    this.entries = PrivateMediaService.instance().visible(this.repo.items());
    this.visibleMediaIds = new Set<string>(this.entries.map((entry: MediaEntry) => entry.id));
  }

  private refreshImport(): void {
    const snapshot: ImportSnapshot = this.importService.snapshot();
    this.active = snapshot.active;
    this.total = snapshot.total;
    this.done = snapshot.done;
    this.failed = snapshot.failed;
    this.skipped = snapshot.skipped;
    this.cancelRequested = snapshot.cancelRequested;
    this.currentName = this.showImportName(snapshot.currentMediaId) ? snapshot.currentName : '';
    this.currentProgress = snapshot.currentProgress;
    this.errorKey = snapshot.errorKey;
    this.jobs = this.importService.jobs().filter((job: ImportJobState) => this.showImportName(job.mediaId));
  }

  private showImportName(mediaId: string): boolean {
    return mediaId.length === 0 || this.visibleMediaIds.has(mediaId);
  }

  private importErrorText(): Resource {
    if (this.errorKey === 'permission') {
      return $r('app.string.import_detail_permission');
    }
    if (this.errorKey === 'photoPicker') {
      return $r('app.string.import_detail_photo');
    }
    return $r('app.string.import_detail_picker');
  }

  private jobStatusText(job: ImportJobState): Resource {
    if (job.state === 'done') {
      return $r('app.string.import_job_done');
    }
    if (job.state === 'failed') {
      return $r('app.string.import_job_failed');
    }
    if (job.state === 'skipped') {
      return $r('app.string.import_job_skipped');
    }
    if (job.state === 'cancelled') {
      return $r('app.string.import_job_cancelled');
    }
    if (job.state === 'copying') {
      return $r('app.string.import_job_copying');
    }
    return $r('app.string.import_job_queued');
  }

  private jobDetailText(job: ImportJobState): Resource {
    if (job.detailKey === 'permission') {
      return $r('app.string.import_detail_permission');
    }
    if (job.detailKey === 'photo') {
      return $r('app.string.import_detail_photo');
    }
    if (job.detailKey === 'picker') {
      return $r('app.string.import_detail_picker');
    }
    if (job.detailKey === 'folder') {
      return $r('app.string.import_detail_folder');
    }
    if (job.detailKey === 'folderEmpty') {
      return $r('app.string.import_detail_folder_empty');
    }
    if (job.detailKey === 'unsupported') {
      return $r('app.string.import_detail_unsupported');
    }
    if (job.detailKey === 'duplicate') {
      return $r('app.string.import_detail_duplicate');
    }
    if (job.detailKey === 'space') {
      return $r('app.string.import_detail_space');
    }
    if (job.detailKey === 'save') {
      return $r('app.string.library_save_failed');
    }
    if (job.detailKey === 'cancelled') {
      return $r('app.string.import_detail_cancelled');
    }
    if (job.detailKey === 'folderSkipped') {
      return $r('app.string.import_detail_folder_skipped');
    }
    if (job.detailKey === 'copy') {
      return $r('app.string.import_detail_copy');
    }
    return $r('app.string.import_detail_copy');
  }

  private jobColor(job: ImportJobState): Resource {
    if (job.state === 'failed') {
      return $r('app.color.danger');
    }
    if (job.state === 'done') {
      return $r('app.color.success');
    }
    return $r('app.color.text_secondary');
  }

  private importColumns(): number {
    if (this.windowWidthVp < 600) {
      return 1;
    }
    if (this.windowWidthVp < 840) {
      return 2;
    }
    return 3;
  }

  private importTemplate(): string {
    const columns: number = this.importColumns();
    let template: string = '';
    for (let i = 0; i < columns; i++) {
      template += i === 0 ? '1fr' : ' 1fr';
    }
    return template;
  }

  private importGridHeight(): number {
    const columns: number = this.importColumns();
    const rows: number = Math.ceil((DEBUG_DIAGNOSTICS_ENABLED ? 6 : 4) / columns);
    return rows * 76 + (rows - 1) * 8 + 4;
  }

  private toast(message: Resource | string): void {
    promptAction.showToast({ message: message, duration: 2000 });
  }

  private async playEntry(entry: MediaEntry): Promise<void> {
    if (entry.mediaType === MediaType.SUBTITLE || entry.mediaType === MediaType.OTHER) {
      this.toast($r('app.string.subtitle_not_playable'));
      return;
    }
    if (entry.missing) {
      this.toast($r('app.string.toast_file_missing'));
      return;
    }
    const list: MediaEntry[] = PrivateMediaService.instance().visible(this.repo.items());
    try {
      if (!await LibraryPlayback.launch(this.getUIContext(), list, entry, '',
        (): boolean => this.visibleMediaIds.has(entry.id))) {
        hilog.warn(DOMAIN, TAG, 'launch failed id=%{public}s', entry.id);
      }
    } catch (err) {
      this.toast(err instanceof NetworkConsentError ? $r('app.string.privacy_network_off') :
        $r('app.string.toast_playback_failed'));
    }
  }

  @Builder
  private importAction(title: Resource, description: Resource, emphasized: boolean, action: () => void) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize($r('app.float.body_font_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(description)
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('›')
        .fontSize(22)
        .fontColor($r('app.color.text_tertiary'))
    }
    .width('100%')
    .height(76)
    .padding({ left: 14, right: 10 })
    .backgroundColor(emphasized ? $r('app.color.warning_soft') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
    .onClick(action)
    .accessibilityText(title)
    .accessibilityLevel('yes')
  }

  @Builder
  private importGrid() {
    Grid() {
      GridItem() {
        this.importAction($r('app.string.import_documents'), $r('app.string.import_documents_desc'), false, (): void => {
          this.importService.pickDocuments(false).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'pick documents rejected code=%{public}d', err.code);
          });
        })
      }
      GridItem() {
        this.importAction($r('app.string.import_folder'), $r('app.string.import_folder_desc'), false, (): void => {
          this.importService.pickDocuments(true).catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'pick folder rejected code=%{public}d', err.code);
          });
        })
      }
      GridItem() {
        this.importAction($r('app.string.import_photos'), $r('app.string.import_photos_desc'), false, (): void => {
          this.importService.pickPhotos().catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'pick photos rejected code=%{public}d', err.code);
          });
        })
      }
      GridItem() {
        this.importAction($r('app.string.import_audio'), $r('app.string.import_audio_desc'), false, (): void => {
          this.importService.pickAudio().catch((err: BusinessError): void => {
            hilog.warn(DOMAIN, TAG, 'pick audio rejected code=%{public}d', err.code);
          });
        })
      }
      if (DEBUG_DIAGNOSTICS_ENABLED) {
        GridItem() {
          this.importAction($r('app.string.import_sample_video'), $r('app.string.import_sample_video_desc'),
            true, (): void => {
              this.importService.importRawfileSample('video').catch((err: BusinessError): void => {
                hilog.warn(DOMAIN, TAG, 'sample video import rejected code=%{public}d', err.code);
              });
            })
        }
        GridItem() {
          this.importAction($r('app.string.import_sample_audio'), $r('app.string.import_sample_audio_desc'),
            true, (): void => {
              this.importService.importRawfileSample('audio').catch((err: BusinessError): void => {
                hilog.warn(DOMAIN, TAG, 'sample audio import rejected code=%{public}d', err.code);
              });
            })
        }
      }
    }
    .columnsTemplate(this.importTemplate())
    .columnsGap(8)
    .rowsGap(8)
    .height(this.importGridHeight())
    .width('100%')
  }

  @Builder
  private progressCard() {
    if (this.active || this.total > 0 || this.errorKey.length > 0) {
      Column({ space: 8 }) {
        if (this.active || this.total > 0) {
          Row() {
            Text(this.active ? $r('app.string.import_active') : $r('app.string.action_done'))
              .fontSize($r('app.float.body_font_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Blank()
            Text($r('app.string.import_summary', this.done, this.failed, this.skipped))
              .fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
        }
        if (this.active) {
          if (this.currentName.length > 0) {
            Text($r('app.string.import_current', this.currentName))
              .fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          Progress({ value: this.currentProgress, total: 100, type: ProgressType.Linear })
            .width('100%')
            .height(4)
            .color($r('app.color.progress_fill'))
            .backgroundColor($r('app.color.progress_track'))
          Row() {
            if (this.cancelRequested) {
              Text($r('app.string.import_detail_cancelled'))
                .fontSize($r('app.float.micro_font_size'))
                .fontColor($r('app.color.text_secondary'))
            }
            Blank()
            Button($r('app.string.import_cancel'))
              .height(40)
              .fontSize($r('app.float.micro_font_size'))
              .enabled(!this.cancelRequested)
              .onClick((): void => {
                this.importService.cancel();
              })
          }
          .width('100%')
        }
        if (this.errorKey.length > 0) {
          Text(this.importErrorText())
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.danger'))
            .width('100%')
        }
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
      .borderRadius($r('app.float.radius_m'))
      .border({ width: 1, color: $r('app.color.divider') })
      .margin({ top: 8 })
    }
  }

  @Builder
  private jobsCard() {
    if (this.jobs.length > 0) {
      Column({ space: 6 }) {
        Text($r('app.string.action_import'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        ForEach(this.jobs.slice(0, 20), (job: ImportJobState) => {
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text(job.name.length > 0 ? job.name : '-')
                .fontSize($r('app.float.micro_font_size'))
                .fontColor($r('app.color.text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              if (job.detailKey.length > 0 && (job.state === 'failed' || job.state === 'skipped')) {
                Text(this.jobDetailText(job))
                  .fontSize($r('app.float.micro_font_size'))
                  .fontColor($r('app.color.text_tertiary'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width('100%')
              }
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Text(this.jobStatusText(job))
              .fontSize($r('app.float.micro_font_size'))
              .fontColor(this.jobColor(job))
          }
          .width('100%')
        }, (job: ImportJobState): string => job.id)
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
      .borderRadius($r('app.float.radius_m'))
      .margin({ top: 8 })
    }
  }

  @Builder
  private recentCard() {
    if (this.entries.length > 0) {
      Column({ space: 6 }) {
        Row() {
          Text($r('app.string.files_recent'))
            .fontSize($r('app.float.body_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Blank()
          Text($r('app.string.files_go_library'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.accent'))
            .height(44)
            .padding({ left: 8, right: 8 })
            .textAlign(TextAlign.Center)
            .onClick((): void => {
              this.onOpenLibrary();
            })
        }
        .width('100%')
        ForEach(this.entries.slice(0, 5), (entry: MediaEntry) => {
          MediaCard({
            entry: entry,
            grid: false,
            selected: false,
            selectionMode: false,
            showRemove: false,
            onOpen: (item: MediaEntry): void => {
              this.playEntry(item).catch((err: BusinessError): void => {
                hilog.warn(DOMAIN, TAG, 'play recent failed code=%{public}d', err.code);
              });
            },
            onLongPress: (item: MediaEntry): void => {},
            onToggleFavorite: (item: MediaEntry): void => {
              this.repo.toggleFavorite(item.id);
            }
          })
        }, (entry: MediaEntry): string => 'recent-' + entry.id + '|' + entry.thumbPath + '|' +
          entry.favorite + '|' + entry.metadataState + '|' + entry.durationMs)
      }
      .width('100%')
      .margin({ top: 12 })
    }
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Column({ space: 2 }) {
            Text($r('app.string.files_title'))
              .fontSize($r('app.float.h1_font_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text($r('app.string.files_subtitle'))
              .fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Text($r('app.string.library_count', this.entries.length))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
        .padding({ top: 4 })
        this.importGrid()
        this.progressCard()
        this.jobsCard()
        Text($r('app.string.import_note'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .maxLines(3)
        this.recentCard()
        if (this.entries.length === 0) {
          Column({ space: 6 }) {
            Text($r('app.string.files_empty_title'))
              .fontSize($r('app.float.body_font_size'))
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text($r('app.string.files_empty_body'))
              .fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_secondary'))
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding(16)
        }
        Row().height(24)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 16 })
      .opacity(this.contentOpacity)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
