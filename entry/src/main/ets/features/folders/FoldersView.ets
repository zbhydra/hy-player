import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LibraryRepository, MediaType } from '../../data/LibraryRepository';
import { formatSize } from '../library/Formatters';
import { LibraryPlayback } from '../library/PlaybackHandoff';
import { PrivacyLockService } from '../privacy/PrivacyLockService';
import { DirectThumbnail } from './DirectThumbnail';
import { DirectThumbnailService } from './DirectThumbnailService';
import { DirectMediaFile, DirectMediaFolder } from './DirectMedia';
import { addFolder } from './FolderPicker';
import { FolderAccessService, FolderRoot, FolderRootState } from './FolderAccessService';

const DOMAIN: number = 0x0000;
const TAG: string = 'FoldersView';

class RowSource<T> implements IDataSource {
  private listeners: DataChangeListener[] = [];
  private rows: T[] = [];
  private keys: string = '';

  totalCount(): number {
    return this.rows.length;
  }

  getData(index: number): T {
    return this.rows[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners = this.listeners.filter((item: DataChangeListener): boolean => item !== listener);
  }

  setRows(rows: T[], key: (row: T) => string): void {
    const keys: string = rows.map(key).join('\n');
    this.rows = rows;
    if (keys === this.keys) {
      return;
    }
    this.keys = keys;
    for (const listener of this.listeners.slice()) {
      listener.onDataReloaded();
    }
  }
}

function fileKey(file: DirectMediaFile): string {
  return file.location + '|' + file.size + '|' + file.mtime;
}

function coverOf(folder: DirectMediaFolder): DirectMediaFile {
  return folder.files.find((file: DirectMediaFile): boolean => file.mediaType === MediaType.VIDEO) ?? folder.files[0];
}

function folderKey(folder: DirectMediaFolder): string {
  return folder.path + '|' + folder.files.length + '|' + fileKey(coverOf(folder));
}

/** Lists every granted folder that contains media and plays the original files. */
@Component
export struct FoldersView {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @Prop @Watch('onActiveChanged') active: boolean = false;
  @State private folders: DirectMediaFolder[] = [];
  @State private roots: FolderRoot[] = [];
  @State private scanning: boolean = false;
  @State private folderScanning: boolean = false;
  /** Bound to the pull-to-refresh indicator. */
  @State private pulling: boolean = false;
  @State private truncated: boolean = false;
  @State private openPath: string = '';
  private launching: boolean = false;
  private alive: boolean = true;
  private source: RowSource<DirectMediaFile> = new RowSource<DirectMediaFile>();
  private folderSource: RowSource<DirectMediaFolder> = new RowSource<DirectMediaFolder>();
  onDetail: (open: boolean) => void = (): void => {};
  private service: FolderAccessService = FolderAccessService.instance();
  private repo: LibraryRepository = LibraryRepository.instance();
  private listener: () => void = (): void => this.update();
  private back: () => void = (): void => this.openFolder('');

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  aboutToAppear(): void {
    this.service.initSync(this.context());
    DirectThumbnailService.instance().initSync(this.context().cacheDir);
    this.service.addListener(this.listener);
    // The scan adds its files to the library, so the library loads first.
    this.repo.init(this.context()).then((): void => {
      if (!this.alive) {
        return;
      }
      this.update();
      this.service.refresh();
    }).catch((err: BusinessError): void => {
      hilog.error(DOMAIN, TAG, 'library init failed code=%{public}d', err.code);
      if (this.alive) {
        this.service.refresh();
      }
    });
  }

  aboutToDisappear(): void {
    this.alive = false;
    DirectThumbnailService.instance().setVisible(false);
    this.service.removeListener(this.listener);
    if (this.service.backHandler === this.back) {
      this.service.backHandler = undefined;
    }
  }

  private update(): void {
    this.roots = this.service.roots();
    this.scanning = this.service.scanning;
    this.folderScanning = this.service.folderScanning;
    if (this.pulling && !this.scanning && !this.folderScanning) {
      this.pulling = false;
    }
    this.truncated = this.service.truncated;
    this.folders = this.service.folders();
    this.folderSource.setRows(this.folders, folderKey);
    this.source.setRows(this.current()?.files ?? [], fileKey);
    if (this.openPath.length > 0 && this.current() === undefined) {
      this.openFolder('');
    }
  }

  private onActiveChanged(): void {
    this.syncBack();
    if (this.active) {
      this.service.refresh();
    }
  }

  private openFolder(path: string): void {
    this.openPath = path;
    this.source.setRows(this.current()?.files ?? [], fileKey);
    this.onDetail(path.length > 0);
    this.syncBack();
  }

  private syncBack(): void {
    if (this.active && this.openPath.length > 0) {
      this.service.backHandler = this.back;
    } else if (this.service.backHandler === this.back) {
      this.service.backHandler = undefined;
    }
  }

  /** Inside a folder only that folder is re-read; the folder list rescans every root. */
  private reload(): void {
    if (this.openPath.length > 0) {
      this.service.refreshFolder(this.openPath).then((): void => {
        if (this.alive) {
          this.update();
        }
      });
    } else {
      this.service.refresh();
    }
    this.update();
  }

  private current(): DirectMediaFolder | undefined {
    return this.folders.find((folder: DirectMediaFolder): boolean => folder.path === this.openPath);
  }

  private toast(message: Resource): void {
    if (!this.alive || PrivacyLockService.instance().foregroundSession() < 0) {
      return;
    }
    this.getUIContext().getPromptAction().showToast({ message: message, duration: 2500 });
  }

  private confirmRemove(root: FolderRoot): void {
    const session: number = PrivacyLockService.instance().foregroundSession();
    this.getUIContext().getPromptAction().showDialog({
      title: $r('app.string.folders_remove'),
      message: $r('app.string.folders_remove_note'),
      buttons: [
        { text: $r('app.string.action_cancel'), color: $r('app.color.text_secondary') },
        { text: $r('app.string.folders_remove'), color: $r('app.color.danger') }
      ]
    }).then(async (choice): Promise<void> => {
      if (choice.index === 1 && this.alive && session >= 0 && PrivacyLockService.instance().foregroundSession() === session &&
        !await this.service.removeRoot(root.uri)) {
        this.toast($r('app.string.library_save_failed'));
      }
    }).catch((): void => {
      // The dialog was dismissed.
    });
  }

  private async play(file: DirectMediaFile): Promise<void> {
    if (this.launching) {
      return;
    }
    this.launching = true;
    try {
      if (!await LibraryPlayback.launchDirect(this.getUIContext(),
        this.current()?.files ?? [file], file)) {
        this.toast($r('app.string.toast_playback_failed'));
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'direct launch failed code=%{public}d', (err as BusinessError).code ?? 0);
      this.toast($r('app.string.toast_playback_failed'));
    } finally {
      this.launching = false;
    }
  }

  @Builder
  private row(file: DirectMediaFile, folder: boolean, title: string, detail: string | Resource, action: () => void) {
    Row({ space: 12 }) {
      DirectThumbnail({ file: file, folder: folder })
      Column({ space: 2 }) {
        Text(title)
          .fontSize($r('app.float.body_font_size'))
          .fontColor($r('app.color.text_primary'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(detail)
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 79 })
    .padding(8)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
    .onClick(action)
  }

  @Builder
  private rootRow(root: FolderRoot) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(root.path.substring(root.path.lastIndexOf('/') + 1))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        if (root.state === FolderRootState.DENIED || root.state === FolderRootState.MISSING) {
          Text(root.state === FolderRootState.DENIED ? $r('app.string.folders_denied') :
            $r('app.string.folders_missing'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.danger'))
            .width('100%')
        }
      }
      .layoutWeight(1)
      if (root.state === FolderRootState.DENIED) {
        Button($r('app.string.folders_reauthorize'))
          .height(40)
          .fontSize($r('app.float.micro_font_size'))
          .onClick((): void => {
            addFolder(this.getUIContext(), root.uri);
          })
      }
      Button() {
        SymbolGlyph($r('sys.symbol.trash')).fontSize(20).fontColor([$r('app.color.text_secondary')])
      }
        .type(ButtonType.Circle)
        .width(44).height(44)
        .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
        .accessibilityText($r('app.string.folders_remove'))
        .onClick((): void => this.confirmRemove(root))
    }
    .width('100%')
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      if (this.current() !== undefined) {
        Button() {
          SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(24).fontColor([$r('app.color.text_primary')])
        }
          .type(ButtonType.Circle)
          .width(44).height(44)
          .backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.action_back'))
          .onClick((): void => this.openFolder(''))
        Text(this.current()?.name ?? '')
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        this.refreshButton()
      } else {
        Text($r('app.string.folders_title'))
          .fontSize($r('app.float.body_font_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        if (this.roots.length > 0) {
          this.refreshButton()
        }
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 4, bottom: 8 })
  }

  @Builder
  private refreshButton() {
    if (this.scanning || this.folderScanning) {
      LoadingProgress().width(24).height(24).color($r('app.color.accent'))
        .margin({ left: 10, right: 10 })
    } else {
      Button() {
        SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(20).fontColor([$r('app.color.text_primary')])
      }
        .type(ButtonType.Circle)
        .width(44).height(44)
        .backgroundColor($r('app.color.chip_background'))
        .accessibilityText($r('app.string.folders_refresh'))
        .onClick((): void => this.reload())
    }
  }

  @Builder
  private empty() {
    Column({ space: 12 }) {
      Text($r('app.string.folders_empty_title'))
        .fontSize($r('app.float.h2_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Text($r('app.string.folders_empty_body'))
        .fontSize($r('app.float.body_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
      Button($r('app.string.folders_add'))
        .height(48)
        .onClick((): void => {
          addFolder(this.getUIContext());
        })
    }
    .width('100%')
    .layoutWeight(1)
    .padding(24)
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Column() {
      this.header()
      if (this.roots.length === 0) {
        this.empty()
      } else {
        Refresh({ refreshing: $$this.pulling }) {
          this.lists()
        }
        .onRefreshing((): void => this.reload())
        .width('100%').layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .onVisibleAreaChange([0.0, 0.5], (isVisible: boolean, ratio: number): void => {
      DirectThumbnailService.instance().setVisible(isVisible && ratio > 0);
    })
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }

  @Builder
  private lists() {
    Column() {
      if (this.current() !== undefined) {
        List({ space: 8 }) {
          LazyForEach(this.source, (file: DirectMediaFile) => {
            ListItem() {
              this.row(file, false, file.name, formatSize(file.size), (): void => {
                this.play(file);
              })
            }
          }, (file: DirectMediaFile): string => fileKey(file))
        }
        .cachedCount(2)
        .width('100%').layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 16 })
      } else {
        List({ space: 8 }) {
          LazyForEach(this.folderSource, (folder: DirectMediaFolder) => {
            ListItem() {
              this.row(coverOf(folder), true, folder.name, $r('app.string.folders_count', folder.files.length), (): void => {
                this.openFolder(folder.path);
              })
            }
          }, (folder: DirectMediaFolder): string => folderKey(folder))
          if (this.folders.length === 0 && !this.scanning) {
            ListItem() {
              Text($r('app.string.folders_none'))
                .fontSize($r('app.float.body_font_size'))
                .fontColor($r('app.color.text_secondary'))
                .padding(16)
            }
          }
          if (this.truncated) {
            ListItem() {
              Text($r('app.string.folders_truncated'))
                .fontSize($r('app.float.micro_font_size'))
                .fontColor($r('app.color.danger'))
            }
          }
          ListItem() {
            Column({ space: 10 }) {
              Text($r('app.string.folders_roots'))
                .fontSize($r('app.float.caption_font_size'))
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
              ForEach(this.roots, (root: FolderRoot) => {
                this.rootRow(root)
              }, (root: FolderRoot): string => root.uri + '|' + root.state)
            }
            .width('100%')
            .padding({ top: 16 })
          }
        }
        .width('100%').layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 16 })
      }
    }
    .width('100%')
    .height('100%')
  }
}
