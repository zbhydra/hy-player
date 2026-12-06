import { common } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { display, LengthMetrics, promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PerformanceTier, thumbnailPrefetchLimit } from '../core/performance/AdaptivePolicy';
import {
  allowsTmdbMatch,
  LibraryRepository,
  MediaDeleteResult,
  MediaEntry,
  MediaType
} from '../data/LibraryRepository';
import { ListViewMode, SettingsRepository, SortMode } from '../data/SettingsRepository';
import { isDirectMediaId } from '../features/folders/DirectMedia';
import { addFolder } from '../features/folders/FolderPicker';
import { FoldersView } from '../features/folders/FoldersView';
import { ImportService } from '../features/library/ImportService';
import { MetadataService } from '../features/library/MetadataService';
import { CoverApplyResult, NfoApplyResult, NfoService } from '../features/library/NfoService';
import { TmdbBatchPanel } from '../features/library/TmdbBatchPanel';
import { TmdbMatchPanel } from '../features/library/TmdbPanels';
import { LibraryPlayback, PlaybackPresentation } from '../features/library/PlaybackHandoff';
import { MediaCard } from '../features/library/components/MediaCard';
import { PosterCard } from '../features/library/components/PosterCard';
import { PosterDataSource } from '../features/library/components/PosterDataSource';
import { RECENT_PAGE_SIZE, RecentKey, RecentLibraryIndex, RecentListWindow } from '../features/library/RecentLibraryIndex';
import { NetworkConsentError } from '../features/privacy/NetworkConsentHttp';
import { ShareError, ShareResult, ShareService } from '../features/share/ShareService';
import {
  filterByMode,
  matchesQuery,
  sortEntries
} from '../features/library/Formatters';
import {
  LayoutTokens,
  libraryGridColumns,
  libraryPosterColumns,
  useSideRail
} from '../theme/Tokens';

const DOMAIN: number = 0x0000;
const FOLDERS_MODE: number = 6;
const TAG: string = 'LibraryPage';
const POSTER_ENTER_WINDOW_MS: number = 600;
const POSTER_SKELETON_CELLS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
const RECENT_PAGE_PREFETCH: number = 10;

/** Empty-state action slot: folder CTA or no button. */
enum EmptyAction {
  ADD_FOLDER = 0,
  NONE = 1
}

@Component
export struct LibraryPage {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @StorageProp('windowWidthVp') windowWidthVp: number = 360;
  @State private entries: MediaEntry[] = [];
  @State private visibleEntries: MediaEntry[] = [];
  @State private recentListPaged: boolean = false;
  /** FOLDERS_MODE lists granted folders; other modes filter library items. */
  @State private mode: number = FOLDERS_MODE;
  @State private folderOpen: boolean = false;
  @Prop tabActive: boolean = false;
  @State private searchText: string = '';
  @State private query: string = '';
  @State private sortMode: string = SortMode.RECENT_ADDED;
  @State private viewMode: string = ListViewMode.LIST;
  @State private reduceMotion: boolean = false;
  @StorageProp('performance.tier') @Watch('onPerformanceTierChanged')
  private performanceTier: PerformanceTier = PerformanceTier.MEDIUM;
  @State private libraryReady: boolean = false;
  @State private posterEnterWindow: boolean = false;
  @State private selectionMode: boolean = false;
  @State private selectedIds: string[] = [];
  @State private deletingEntries: boolean = false;
  @State private nfoBusy: boolean = false;
  @State private coverBusy: boolean = false;
  @State private showCoverPicker: boolean = false;
  @State private tmdbEntryId: string = '';
  @State private tmdbBatchIds: string[] = [];
  @State private contentOpacity: number = 0;
  /**
   * Bumped when this page becomes visible again (e.g. returning from the
   * player). Cards are keyed by id only, so a visibility change is the one
   * cheap moment to rebuild them with the latest resume progress.
   */
  @State private visibilityEpoch: number = 0;
  presentRootPlayback: PlaybackPresentation | undefined = undefined;

  private repo: LibraryRepository = LibraryRepository.instance();
  private settings: SettingsRepository = SettingsRepository.instance();
  private importService: ImportService = ImportService.instance();
  private metadata: MetadataService = MetadataService.instance();
  private nfoService: NfoService = NfoService.instance();
  private posterSource: PosterDataSource = new PosterDataSource();
  private recentSource: PosterDataSource = new PosterDataSource();
  private recentIndex: RecentLibraryIndex = RecentLibraryIndex.instance();
  private recentWindow: RecentListWindow | undefined = undefined;
  private libraryListener: () => void = (): void => {};
  private settingsListener: () => void = (): void => {};
  private searchTimer: number = -1;
  private posterEnterTimer: number = -1;
  private thumbnailAreaVisible: boolean = false;
  private thumbnailViewportKey: string = '';
  private thumbnailFirst: number = 0;
  private thumbnailLast: number = 11;
  /** False after aboutToDisappear; async callbacks must not touch UI state. */
  private pageAlive: boolean = true;
  private foldable: boolean = false;
  private deviceType: string = '';

  aboutToAppear(): void {
    this.pageAlive = true;
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.settings.initSync(context);
    this.importService.setContext(context);
    this.libraryReady = this.repo.isReady();
    this.deviceType = deviceInfo.deviceType;
    try {
      this.foldable = display.isFoldable();
    } catch (err) {
      this.foldable = false;
    }
    const libraryListener = (): void => {
      this.refresh();
    };
    this.libraryListener = libraryListener;
    const active = (): boolean => this.pageAlive && this.libraryListener === libraryListener;
    this.settingsListener = (): void => {
      this.applySettings();
    };
    this.repo.addListener(this.libraryListener);
    this.settings.addListener(this.settingsListener);
    this.applySettings(this.libraryReady);
    this.metadata.setBackgroundThumbnailLimit(thumbnailPrefetchLimit(this.performanceTier));
    this.contentOpacity = 0;
    this.repo.init(context).then((): void => {
      if (!active()) {
        return;
      }
      if (!this.libraryReady) {
        this.libraryReady = true;
        this.refresh();
      }
      if (this.reduceMotion || this.performanceTier === PerformanceTier.LOW) {
        this.contentOpacity = 1;
      } else {
        const duration: number = this.performanceTier === PerformanceTier.MEDIUM ? 100 : 220;
        animateTo({ duration: duration, curve: Curve.EaseOut }, (): void => {
          this.contentOpacity = 1;
        });
      }
      setTimeout((): void => {
        if (active()) {
          this.repo.validateSandboxFiles().catch((): void => {
            hilog.warn(DOMAIN, TAG, 'sandbox validation failed');
          });
        }
      }, 0);
    }).catch((err: BusinessError): void => {
      if (!active()) {
        return;
      }
      hilog.error(DOMAIN, TAG, 'library init failed code=%{public}d', err.code);
      this.libraryReady = true;
      this.contentOpacity = 1;
    });
  }

  aboutToDisappear(): void {
    // In-flight writes may finish after the page is removed (e.g. privacy
    // lock); invalidate their UI callbacks so they cannot toast or update
    // detached component state. The repository step itself still completes.
    this.pageAlive = false;
    this.recentWindow = undefined;
    this.recentSource.setItems([]);
    this.showThumbnailArea(false);
    this.tmdbEntryId = '';
    this.tmdbBatchIds = [];
    this.repo.removeListener(this.libraryListener);
    this.settings.removeListener(this.settingsListener);
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    if (this.posterEnterTimer >= 0) {
      clearTimeout(this.posterEnterTimer);
      this.posterEnterTimer = -1;
    }
  }

  private applySettings(refreshEntries: boolean = false): void {
    const nextView: string = this.settings.settings.listView;
    const viewChanged: boolean = nextView !== this.viewMode;
    this.viewMode = nextView;
    this.sortMode = this.settings.settings.sortMode;
    this.reduceMotion = this.settings.settings.reduceMotion;
    if (this.reduceMotion || this.performanceTier === PerformanceTier.LOW) {
      this.contentOpacity = 1;
    }
    if (this.reduceMotion || this.performanceTier !== PerformanceTier.HIGH) {
      this.stopPosterEnterWindow();
    }
    if (refreshEntries) {
      this.refresh();
    } else {
      this.rebuildVisible();
    }
    if (viewChanged && this.viewMode === ListViewMode.POSTER) {
      this.startPosterEnterWindow();
    }
  }

  private onPerformanceTierChanged(): void {
    if (this.performanceTier !== PerformanceTier.HIGH) {
      this.stopPosterEnterWindow();
    }
    if (this.performanceTier === PerformanceTier.LOW) {
      this.contentOpacity = 1;
    }
    this.metadata.setBackgroundThumbnailLimit(thumbnailPrefetchLimit(this.performanceTier));
    this.syncThumbnailViewport(false);
  }

  /**
   * V-08: cards may animate only during the short window after the poster
   * wall becomes visible. LazyForEach can create cached rows outside the
   * viewport too; the window plus the row<6 check stops scroll replays.
   */
  private startPosterEnterWindow(): void {
    if (this.reduceMotion || this.performanceTier !== PerformanceTier.HIGH) {
      this.stopPosterEnterWindow();
      return;
    }
    if (this.posterEnterTimer >= 0) {
      clearTimeout(this.posterEnterTimer);
    }
    this.posterEnterWindow = true;
    this.posterEnterTimer = setTimeout((): void => {
      this.posterEnterWindow = false;
      this.posterEnterTimer = -1;
    }, POSTER_ENTER_WINDOW_MS);
  }

  private stopPosterEnterWindow(): void {
    if (this.posterEnterTimer >= 0) {
      clearTimeout(this.posterEnterTimer);
      this.posterEnterTimer = -1;
    }
    this.posterEnterWindow = false;
  }

  /** Folder files that are gone or no longer granted keep their record, but are not listed. */
  private listed(entry: MediaEntry): boolean {
    return !entry.missing || !isDirectMediaId(entry.id);
  }

  private refresh(): void {
    const hadVisible: boolean = this.visibleEntries.length > 0;
    this.entries = this.repo.items().filter((entry: MediaEntry): boolean => this.listed(entry));
    const keptSelection: string[] = [];
    for (let i = 0; i < this.selectedIds.length; i++) {
      const selected: MediaEntry | undefined = this.repo.findEntry(this.selectedIds[i]);
      if (selected !== undefined && this.listed(selected)) {
        keptSelection.push(this.selectedIds[i]);
      }
    }
    this.selectedIds = keptSelection;
    this.rebuildVisible();
    if (this.viewMode === ListViewMode.POSTER && !hadVisible && this.visibleEntries.length > 0) {
      this.startPosterEnterWindow();
    }
  }

  private rebuildVisible(): void {
    if (this.mode === FOLDERS_MODE) {
      this.visibleEntries = [];
      this.syncPosterSource();
      return;
    }
    let list: MediaEntry[] = filterByMode(this.entries, this.mode);
    const clean: string = this.query.trim();
    if (clean.length > 0) {
      const filtered: MediaEntry[] = [];
      for (let i = 0; i < list.length; i++) {
        if (matchesQuery(list[i], clean)) {
          filtered.push(list[i]);
        }
      }
      list = filtered;
    }
    this.visibleEntries = sortEntries(list, this.mode === 1 ? SortMode.LAST_PLAYED : this.sortMode);
    this.syncPosterSource();
  }

  /**
   * LazyForEach only re-diffs keys when its data source notifies. The poster
   * key includes the fields that change card content (missing,
   * selection, visibility epoch), so a reload re-creates just those cards.
   */
  private syncPosterSource(): void {
    this.posterSource.setItems(this.visibleEntries);
    this.syncRecentList();
    this.syncThumbnailViewport(false);
  }

  private syncRecentList(): void {
    this.recentListPaged = this.pageAlive && this.libraryReady && this.mode === 0 &&
      this.viewMode === ListViewMode.LIST && this.sortMode === SortMode.RECENT_ADDED && this.query.trim().length === 0;
    const previous: RecentListWindow | undefined = this.recentWindow;
    if (!this.recentListPaged) {
      if (previous !== undefined) {
        this.recentWindow = undefined;
        this.recentSource.setItems([]);
      }
      return;
    }
    const records: MediaEntry[] = this.repo.rawItems();
    const generation: number = this.repo.metadataGeneration();
    if (previous !== undefined && previous.restoreGeneration === generation && previous.matches(this.visibleEntries)) {
      previous.entries = this.visibleEntries;
      previous.authority = records;
      previous.authorityCount = records.length;
      this.recentSource.setItems(previous.entries.slice(0, previous.limit));
      this.scheduleRecentIndex(previous);
      return;
    }
    const limit: number = previous === undefined ? RECENT_PAGE_SIZE :
      previous.limit + (previous.loading ? RECENT_PAGE_SIZE : 0);
    const next = new RecentListWindow(this.visibleEntries, records, generation, limit);
    this.recentWindow = next;
    this.recentSource.setItems(next.entries.slice(0, next.limit));
    this.scheduleRecentIndex(next);
  }

  private scheduleRecentIndex(window: RecentListWindow): void {
    if (window.indexRequested || window.entries.length <= RECENT_PAGE_SIZE || !this.recentAuthorityCurrent(window)) {
      return;
    }
    window.indexRequested = true;
    setTimeout((): void => {
      if (this.recentAuthorityCurrent(window)) {
        this.prepareRecentIndex(window);
      } else {
        window.indexRequested = false;
      }
    }, 0);
  }

  private recentAuthorityCurrent(window: RecentListWindow): boolean {
    return this.pageAlive && this.recentWindow === window && this.repo.metadataWorkReady() &&
      this.repo.metadataGeneration() === window.restoreGeneration &&
      this.repo.rawItems() === window.authority && window.authority.length === window.authorityCount;
  }

  private async prepareRecentIndex(window: RecentListWindow): Promise<void> {
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const current = (): boolean => this.recentAuthorityCurrent(window);
    const revision: number | undefined = await this.recentIndex.build(context, window.entries, current);
    if (!current()) {
      window.indexRequested = false;
      return;
    }
    if (revision === undefined) {
      return;
    }
    const keys: RecentKey[] | undefined = await this.recentIndex.page(revision);
    if (!current()) {
      window.indexRequested = false;
      return;
    }
    const first: MediaEntry[] | undefined = window.verify(keys, 0);
    if (first !== undefined) {
      window.revision = revision;
      this.recentSource.setItems(first.concat(window.entries.slice(first.length, window.limit)));
    }
  }

  private async loadRecentPage(last: number): Promise<void> {
    let window: RecentListWindow | undefined = this.recentWindow;
    if (window === undefined || window.loading || window.limit >= window.entries.length ||
      last + RECENT_PAGE_PREFETCH < window.limit - 1) {
      return;
    }
    if (!this.recentAuthorityCurrent(window)) {
      this.refresh();
      window = this.recentWindow;
      if (window === undefined || window.loading || window.limit >= window.entries.length) {
        return;
      }
      window.revision = undefined;
    }
    const offset: number = window.limit;
    const revision: number | undefined = window.revision;
    let page: MediaEntry[] | undefined;
    if (revision !== undefined) {
      window.loading = true;
      const lastRow: MediaEntry = window.entries[offset - 1];
      const keys: RecentKey[] | undefined = await this.recentIndex.page(revision,
        new RecentKey(lastRow.id, lastRow.dateAdded, 1 - offset));
      if (!this.pageAlive || this.recentWindow !== window) {
        window.loading = false;
        return;
      }
      if (this.recentAuthorityCurrent(window)) {
        page = window.verify(keys, offset);
      } else {
        this.refresh();
        if (this.recentWindow !== window) {
          window.loading = false;
          return;
        }
      }
      window.loading = false;
      if (page === undefined) {
        window.revision = undefined;
      }
    } else {
      this.scheduleRecentIndex(window);
    }
    const appended: MediaEntry[] = page ?? window.entries.slice(offset, offset + RECENT_PAGE_SIZE);
    window.limit += appended.length;
    this.recentSource.appendItems(appended);
  }

  private showThumbnailArea(visible: boolean): void {
    this.thumbnailAreaVisible = visible;
    this.metadata.setLibraryVisible(visible && this.mode !== FOLDERS_MODE);
    if (visible) {
      this.syncThumbnailViewport(false);
    }
  }

  private thumbnailViewportKind(): string {
    return this.viewMode;
  }

  private syncThumbnailViewport(moved: boolean): void {
    if (!this.pageAlive || !this.thumbnailAreaVisible || !this.libraryReady || this.mode === FOLDERS_MODE) {
      return;
    }
    const key: string = this.thumbnailViewportKind() + '|' + this.mode + '|' + this.sortMode + '|' + this.query;
    if (this.thumbnailViewportKey !== key) {
      this.thumbnailViewportKey = key;
      this.thumbnailFirst = 0;
      this.thumbnailLast = 11;
      moved = true;
    }
    this.metadata.setViewport(this.visibleEntries, this.thumbnailFirst, this.thumbnailLast, moved);
  }

  private onThumbnailScroll(kind: string, first: number, last: number): void {
    if (kind !== this.thumbnailViewportKind() || first < 0 || last < first ||
      (first === this.thumbnailFirst && last === this.thumbnailLast)) {
      return;
    }
    this.thumbnailFirst = first;
    this.thumbnailLast = last;
    this.syncThumbnailViewport(true);
    if (kind === ListViewMode.LIST && this.recentListPaged) {
      this.loadRecentPage(last);
    }
  }

  private cardKey(prefix: string, entry: MediaEntry): string {
    // Do not include positionMs: playback progress is written every 5 s and
    // would otherwise rebuild every card in the list. Progress is refreshed
    // once when the library page becomes visible again (visibilityEpoch).
    return prefix + entry.id + '|' + entry.thumbPath + '|' +
      entry.metadataState + '|' + entry.thumbnailState + '|' + entry.durationMs + '|' + entry.title + '|' + entry.size + '|' +
      entry.year + '|' + entry.rating + '|' + entry.genre + '|' + entry.plot + '|' +
      entry.completed + '|' + entry.missing + '|' + this.visibilityEpoch;
  }

  private toast(message: Resource | string): void {
    promptAction.showToast({ message: message, duration: 2000 });
  }

  private isSelected(id: string): boolean {
    return this.selectedIds.indexOf(id) >= 0;
  }

  private toggleSelection(entry: MediaEntry): void {
    this.selectionMode = true;
    const index: number = this.selectedIds.indexOf(entry.id);
    if (index >= 0) {
      this.selectedIds.splice(index, 1);
    } else {
      this.selectedIds.push(entry.id);
    }
    this.selectedIds = this.selectedIds.slice();
    this.syncPosterSource();
  }

  private exitSelection(): void {
    this.selectionMode = false;
    this.selectedIds = [];
    this.syncPosterSource();
  }

  private async playEntry(entry: MediaEntry, list: MediaEntry[]): Promise<void> {
    if (entry.mediaType === MediaType.SUBTITLE || entry.mediaType === MediaType.OTHER) {
      this.toast($r('app.string.subtitle_not_playable'));
      return;
    }
    if (entry.missing) {
      this.toast($r('app.string.toast_file_missing'));
      return;
    }
    let queue: MediaEntry[] = list;
    let found: boolean = false;
    for (let i = 0; i < queue.length; i++) {
      if (queue[i].id === entry.id) {
        found = true;
        break;
      }
    }
    if (!found) {
      queue = [entry];
    }
    try {
      const opened: boolean = await LibraryPlayback.launch(this.getUIContext(), queue, entry, '', (): boolean => this.pageAlive,
          entry.mediaType === MediaType.VIDEO && entry.playbackAlias.length === 0 ?
            this.presentRootPlayback : undefined);
      if (!opened) {
        this.toast($r('app.string.toast_playback_failed'));
      }
    } catch (err) {
      this.toast(err instanceof NetworkConsentError ? $r('app.string.privacy_network_off') :
        $r('app.string.toast_playback_failed'));
    }
  }

  private selectedEntries(): MediaEntry[] {
    const result: MediaEntry[] = [];
    for (let i = 0; i < this.selectedIds.length; i++) {
      const entry: MediaEntry | undefined = this.repo.findEntry(this.selectedIds[i]);
      if (entry !== undefined) {
        result.push(entry);
      }
    }
    return result;
  }

  private canMatchSelected(): boolean {
    if (this.selectedIds.length !== 1) {
      return false;
    }
    const entry: MediaEntry | undefined = this.entries.find((item: MediaEntry) => item.id === this.selectedIds[0]);
    return entry !== undefined && allowsTmdbMatch(entry);
  }

  private canBatchMatch(selection: boolean): boolean {
    if (!selection) {
      return this.entries.some((entry: MediaEntry): boolean => allowsTmdbMatch(entry));
    }
    const selected: Set<string> = new Set<string>(this.selectedIds);
    return this.entries.some((entry: MediaEntry): boolean => selected.has(entry.id) && allowsTmdbMatch(entry));
  }

  private openTmdbBatch(selection: boolean): void {
    const entries: MediaEntry[] = selection ? this.repo.entriesByIds(this.selectedIds) : this.entries;
    this.tmdbBatchIds = entries.filter((entry: MediaEntry): boolean => allowsTmdbMatch(entry))
      .map((entry: MediaEntry): string => entry.id);
  }

  private async importNfoSelected(): Promise<void> {
    if (this.nfoBusy || this.coverBusy) {
      return;
    }
    const entries: MediaEntry[] = this.selectedEntries();
    if (entries.length !== 1) {
      this.toast($r('app.string.nfo_single_only'));
      return;
    }
    this.nfoBusy = true;
    try {
      const result: NfoApplyResult = await this.nfoService.pickAndApply(entries[0].id);
      if (result.cancelled) {
        return;
      }
      if (!result.ok) {
        this.toast(this.nfoErrorText(result.errorKey));
        return;
      }
      const updated: MediaEntry | undefined = this.repo.findEntry(entries[0].id);
      const title: string = updated !== undefined ? updated.title : entries[0].title;
      this.toast($r('app.string.nfo_import_ok', this.shortToastTitle(title)));
    } finally {
      this.nfoBusy = false;
    }
  }

  private async pickCoverSelected(fromFiles: boolean): Promise<void> {
    if (this.nfoBusy || this.coverBusy) {
      return;
    }
    const entries: MediaEntry[] = this.selectedEntries();
    if (entries.length !== 1) {
      this.toast($r('app.string.nfo_single_only'));
      return;
    }
    this.coverBusy = true;
    try {
      const result: CoverApplyResult = await this.nfoService.pickCover(entries[0].id, fromFiles);
      if (result.cancelled) {
        return;
      }
      if (!result.ok) {
        this.toast(this.coverErrorText(result.errorKey));
        return;
      }
      this.toast($r('app.string.cover_import_ok'));
    } finally {
      this.coverBusy = false;
    }
  }

  /** Keep a 256-char NFO title from covering the action bar. */
  private shortToastTitle(title: string): string {
    if (title.length > 20) {
      return title.substring(0, 20) + '…';
    }
    return title;
  }

  private nfoErrorText(key: string): Resource {
    if (key === 'size') {
      return $r('app.string.nfo_error_size');
    }
    if (key === 'unsafe') {
      return $r('app.string.nfo_error_unsafe');
    }
    if (key === 'encoding') {
      return $r('app.string.nfo_error_encoding');
    }
    if (key === 'empty') {
      return $r('app.string.nfo_error_empty');
    }
    if (key === 'permission') {
      return $r('app.string.nfo_error_permission');
    }
    if (key === 'picker') {
      return $r('app.string.nfo_error_picker');
    }
    if (key === 'missing') {
      return $r('app.string.nfo_error_missing');
    }
    if (key === 'read') {
      return $r('app.string.nfo_error_read');
    }
    if (key === 'save') {
      return $r('app.string.library_save_failed');
    }
    return $r('app.string.nfo_error_parse');
  }

  private coverErrorText(key: string): Resource {
    if (key === 'size') {
      return $r('app.string.cover_error_size');
    }
    if (key === 'dimensions') {
      return $r('app.string.cover_error_dimensions');
    }
    if (key === 'permission') {
      return $r('app.string.cover_error_permission');
    }
    if (key === 'picker') {
      return $r('app.string.cover_error_picker');
    }
    if (key === 'missing') {
      return $r('app.string.nfo_error_missing');
    }
    if (key === 'save') {
      return $r('app.string.cover_error_save');
    }
    return $r('app.string.cover_error_read');
  }

  private async shareSelected(): Promise<void> {
    const entries: MediaEntry[] = this.selectedEntries();
    if (entries.length === 0) {
      this.toast($r('app.string.toast_selected_none'));
      return;
    }
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    const result: ShareResult = await ShareService.shareEntries(context, entries);
    if (!result.ok) {
      this.toast(this.shareErrorText(result.error));
      return;
    }
    if (result.skipped > 0) {
      this.toast($r('app.string.share_partial', result.shared, result.skipped));
    } else {
      this.toast($r('app.string.share_panel_opened'));
    }
    this.exitSelection();
  }

  private shareErrorText(error: string): Resource {
    if (error === ShareError.NO_FILE || error === ShareError.MISSING) {
      return $r('app.string.share_error_no_file');
    }
    if (error === ShareError.UNSUPPORTED) {
      return $r('app.string.share_error_unsupported');
    }
    if (error === ShareError.IPC) {
      return $r('app.string.share_error_ipc');
    }
    return $r('app.string.share_error_failed');
  }

  private selectMode(index: number): void {
    this.mode = index;
    this.folderOpen = false;
    this.exitSelection();
    this.rebuildVisible();
    this.showThumbnailArea(this.thumbnailAreaVisible);
  }

  private changeSort(mode: string): void {
    this.settings.setSortMode(mode);
    this.sortMode = mode;
    this.rebuildVisible();
  }

  private toggleView(): void {
    let next: string = ListViewMode.LIST;
    if (this.viewMode === ListViewMode.LIST) {
      next = ListViewMode.GRID;
    } else if (this.viewMode === ListViewMode.GRID) {
      next = ListViewMode.POSTER;
    }
    // setListView notifies applySettings(), which updates viewMode and starts
    // the first-screen entrance window when the poster view is selected.
    this.settings.setListView(next);
  }

  private viewGlyph(): string {
    if (this.viewMode === ListViewMode.GRID) {
      return '▦';
    }
    if (this.viewMode === ListViewMode.POSTER) {
      return '▥';
    }
    return '▤';
  }

  private viewToggleA11y(): Resource {
    if (this.viewMode === ListViewMode.GRID) {
      return $r('app.string.a11y_view_toggle_grid');
    }
    if (this.viewMode === ListViewMode.POSTER) {
      return $r('app.string.a11y_view_toggle_poster');
    }
    return $r('app.string.a11y_view_toggle_list');
  }

  private gridTemplate(): string {
    const columns: number = libraryGridColumns(this.windowWidthVp);
    let template: string = '';
    for (let i = 0; i < columns; i++) {
      template += i === 0 ? '1fr' : ' 1fr';
    }
    return template;
  }

  /** Content width excludes the shell side rail on tablet/2in1. */
  private contentWidthVp(): number {
    const width: number = this.windowWidthVp > 0 ? this.windowWidthVp : 360;
    if (useSideRail(width, this.foldable)) {
      return Math.max(320, width - LayoutTokens.RAIL_WIDTH);
    }
    return width;
  }

  private posterColumns(): number {
    return libraryPosterColumns(this.contentWidthVp(), this.deviceType);
  }

  private posterTemplate(): string {
    const columns: number = this.posterColumns();
    let template: string = '';
    for (let i = 0; i < columns; i++) {
      template += i === 0 ? '1fr' : ' 1fr';
    }
    return template;
  }

  /** Fixed 2:3 cell height derived from the column width (no measurement). */
  private posterCardHeight(): number {
    const columns: number = this.posterColumns();
    const available: number = this.contentWidthVp() - 32 - 12 * (columns - 1);
    const cardWidth: number = Math.max(120, available / columns);
    return cardWidth * 1.5;
  }

  private posterKey(entry: MediaEntry): string {
    // Stable id-based key; content-affecting fields force only the changed
    // card to rebuild. Progress itself is refreshed via visibilityEpoch when
    // the page becomes visible again (playback happens on another page).
    return 'poster-' + entry.id + '|' + entry.posterPath + '|' + entry.thumbPath + '|' +
      entry.thumbnailState + '|' + entry.missing + '|' + entry.durationMs + '|' + entry.size + '|' +
      entry.completed + '|' + entry.title + '|' + entry.fileName + '|' +
      entry.year + '|' + entry.rating + '|' + entry.genre + '|' + entry.plot + '|' +
      (this.selectionMode ? 's1' : 's0') + (this.isSelected(entry.id) ? 'x1' : 'x0') + '|' +
      this.visibilityEpoch;
  }

  private headerCountText(): Resource {
    return $r('app.string.library_count', this.visibleEntries.length);
  }

  private sortLabel(): Resource {
    if (this.sortMode === SortMode.NAME) {
      return $r('app.string.sort_name');
    }
    if (this.sortMode === SortMode.DURATION) {
      return $r('app.string.sort_duration');
    }
    if (this.sortMode === SortMode.SIZE) {
      return $r('app.string.sort_size');
    }
    if (this.sortMode === SortMode.LAST_PLAYED) {
      return $r('app.string.sort_last_played');
    }
    return $r('app.string.sort_recent_added');
  }

  private confirmDeleteSelected(): void {
    if (this.deletingEntries) {
      return;
    }
    const ids: string[] = this.selectedIds.slice();
    if (ids.length === 0) {
      this.toast($r('app.string.toast_selected_none'));
      return;
    }
    const owned: string[] = ids.filter((id: string): boolean => !isDirectMediaId(id));
    if (owned.length === 0) {
      this.toast($r('app.string.folders_delete_note'));
      return;
    }
    AlertDialog.show({
      title: $r('app.string.selection_delete_confirm_title'),
      message: $r('app.string.selection_delete_confirm_body'),
      primaryButton: {
        value: $r('app.string.action_cancel'),
        action: (): void => {}
      },
      secondaryButton: {
        value: $r('app.string.action_delete'),
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.deleteSelected(owned);
        }
      }
    });
  }

  private async deleteSelected(ids: string[]): Promise<void> {
    if (this.deletingEntries) {
      return;
    }
    this.deletingEntries = true;
    try {
      const result: MediaDeleteResult = await this.repo.deleteEntries(ids);
      if (!this.pageAlive) {
        return;
      }
      if (result.error.length > 0) {
        this.toast($r('app.string.library_save_failed'));
        return;
      }
      if (result.cleanupPending) {
        this.toast($r('app.string.library_delete_pending'));
      }
      if (this.selectedIds.length === 0) {
        this.exitSelection();
      }
    } finally {
      this.deletingEntries = false;
    }
  }

  private async regenerateSelectedThumb(): Promise<void> {
    if (this.selectedIds.length !== 1 || this.coverBusy || this.nfoBusy) {
      return;
    }
    const id: string = this.selectedIds[0];
    this.coverBusy = true;
    try {
      const ok: boolean = await this.metadata.regenerateThumb(id);
      this.toast(ok ? $r('app.string.cover_regenerate_done') :
        $r('app.string.cover_regenerate_failed'));
      this.refresh();
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'regenerate cover failed code=%{public}d', e.code);
      this.toast($r('app.string.cover_regenerate_failed'));
    } finally {
      this.coverBusy = false;
    }
  }

  @Builder
  private chip(label: Resource, index: number) {
    Text(label)
      .fontSize($r('app.float.caption_font_size'))
      .fontColor(this.mode === index ? $r('app.color.accent') : $r('app.color.text_secondary'))
      .backgroundColor(this.mode === index ? $r('app.color.chip_selected_background') : $r('app.color.chip_background'))
      .height(44)
      .padding({ left: 12, right: 12 })
      .borderRadius(22)
      .textAlign(TextAlign.Center)
      .margin({ right: 8, bottom: 8 })
      .onClick((): void => {
        this.selectMode(index);
      })
  }

  @Builder
  private header() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Row({ space: 8 }) {
            Text($r('app.string.library_title'))
              .fontSize($r('app.float.h1_font_size'))
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            if (this.mode !== FOLDERS_MODE) {
              Text(this.headerCountText())
                .fontSize($r('app.float.caption_font_size'))
                .fontColor($r('app.color.text_tertiary'))
            }
          }
          .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Button($r('app.string.folders_add'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .backgroundColor($r('app.color.accent'))
          .fontColor($r('app.color.surface'))
          .onClick((): void => {
            addFolder(this.getUIContext());
          })
      }
      .width('100%')
      if (this.mode !== FOLDERS_MODE) {
      Row({ space: 8 }) {
        Search({ value: this.searchText, placeholder: $r('app.string.search_placeholder') })
          .layoutWeight(1)
          .height(44)
          .backgroundColor($r('app.color.input_background'))
          .placeholderColor($r('app.color.text_tertiary'))
          .fontColor($r('app.color.text_primary'))
          .onChange((value: string): void => {
            this.searchText = value;
            if (this.searchTimer >= 0) {
              clearTimeout(this.searchTimer);
            }
            this.searchTimer = setTimeout((): void => {
              this.query = this.searchText;
              this.rebuildVisible();
              this.searchTimer = -1;
            }, 180);
          })
          .accessibilityText($r('app.string.a11y_search'))
        if (this.mode !== 1) {
        Text(this.sortLabel())
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .height(44)
          .padding({ left: 10, right: 10 })
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.chip_background'))
          .borderRadius($r('app.float.radius_s'))
          .bindMenu(this.sortMenu())
        }
        Text(this.viewGlyph())
          .fontSize(20)
          .fontColor($r('app.color.text_secondary'))
          .width(44)
          .height(44)
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.chip_background'))
          .borderRadius($r('app.float.radius_s'))
          .accessibilityText(this.viewToggleA11y())
          .onClick((): void => {
            this.toggleView();
          })
        if (!this.selectionMode && this.entries.length > 0) {
          Text($r('app.string.action_select'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .height(44)
            .padding({ left: 8, right: 8 })
            .textAlign(TextAlign.Center)
            .backgroundColor($r('app.color.chip_background'))
            .borderRadius($r('app.float.radius_s'))
            .accessibilityText($r('app.string.action_select'))
            .onClick((): void => {
              this.selectionMode = true;
              this.selectedIds = [];
              this.syncPosterSource();
            })
        }
      }
      .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 8 })
  }

  @Builder
  private sortMenu() {
    Menu() {
      MenuItem({ content: $r('app.string.sort_recent_added') })
        .onClick((): void => this.changeSort(SortMode.RECENT_ADDED))
      MenuItem({ content: $r('app.string.sort_name') })
        .onClick((): void => this.changeSort(SortMode.NAME))
      MenuItem({ content: $r('app.string.sort_duration') })
        .onClick((): void => this.changeSort(SortMode.DURATION))
      MenuItem({ content: $r('app.string.sort_size') })
        .onClick((): void => this.changeSort(SortMode.SIZE))
      MenuItem({ content: $r('app.string.sort_last_played') })
        .onClick((): void => this.changeSort(SortMode.LAST_PLAYED))
    }
  }

  @Builder
  private filterChips() {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
      this.chip($r('app.string.nav_folders'), FOLDERS_MODE)
      this.chip($r('app.string.filter_all'), 0)
      this.chip($r('app.string.filter_recent'), 1)
      if (this.mode === 0 && !this.selectionMode && this.canBatchMatch(false)) {
        Button($r('app.string.tmdb_batch_library'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
          .fontColor($r('app.color.text_primary'))
          .margin({ right: 8, bottom: 8 })
          .enabled(!this.nfoBusy && !this.coverBusy)
          .onClick((): void => this.openTmdbBatch(false))
      }
    }
    .width('100%')
    .padding({ left: 16, right: 8 })
    .margin({ bottom: 2 })
  }

  @Builder
  private emptyState(title: Resource, body: Resource, action: EmptyAction = EmptyAction.ADD_FOLDER) {
    Column({ space: 8 }) {
      Text(title)
        .fontSize($r('app.float.h2_font_size'))
        .fontColor($r('app.color.text_primary'))
        .fontWeight(FontWeight.Medium)
        .textAlign(TextAlign.Center)
      Text(body)
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
        .maxLines(4)
      if (action === EmptyAction.ADD_FOLDER) {
        Button($r('app.string.folders_add'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .margin({ top: 8 })
          .onClick((): void => {
            addFolder(this.getUIContext());
          })
      }
    }
    .width('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .layoutWeight(1)
  }

  @Builder
  private mediaCard(entry: MediaEntry, grid: boolean) {
    MediaCard({
      entry: entry,
      grid: grid,
      selected: this.isSelected(entry.id),
      selectionMode: this.selectionMode,
      onOpen: (item: MediaEntry): void => {
        this.playEntry(item, this.visibleEntries);
      },
      onLongPress: (item: MediaEntry): void => {
        this.toggleSelection(item);
      }
    })
  }

  @Builder
  private posterCard(entry: MediaEntry, row: number) {
    PosterCard({
      entry: entry,
      selected: this.isSelected(entry.id),
      selectionMode: this.selectionMode,
      animateEntrance: this.posterEnterWindow,
      entranceRow: row,
      reduceMotion: this.reduceMotion || this.performanceTier === PerformanceTier.LOW,
      onOpen: (item: MediaEntry): void => {
        this.playEntry(item, this.visibleEntries);
      },
      onLongPress: (item: MediaEntry): void => {
        this.toggleSelection(item);
      }
    })
  }

  @Builder
  private posterGrid() {
    Grid() {
      LazyForEach(this.posterSource, (entry: MediaEntry, index: number) => {
        GridItem() {
          this.posterCard(entry, Math.floor(index / this.posterColumns()))
        }
        .height(this.posterCardHeight())
      }, (entry: MediaEntry): string => this.posterKey(entry))
    }
    .columnsTemplate(this.posterTemplate())
    .columnsGap(12)
    .rowsGap(12)
    .cachedCount(this.posterColumns() * 2)
    .onScrollIndex((first: number, last: number): void => this.onThumbnailScroll(ListViewMode.POSTER, first, last))
    .scrollBar(BarState.Off)
    .layoutWeight(1)
    .padding({ left: 16, right: 16, bottom: 16 })
  }

  @Builder
  private posterSkeletonCell() {
    Row()
      .width('100%')
      .height('100%')
      .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
      .borderRadius($r('app.float.radius_m'))
      .opacity(0.7)
  }

  /** Loading/empty backdrop keeps the real column template and card size. */
  @Builder
  private posterSkeletonGrid() {
    Grid() {
      ForEach(POSTER_SKELETON_CELLS, (index: number) => {
        GridItem() {
          this.posterSkeletonCell()
        }
        .height(this.posterCardHeight())
      }, (index: number): string => 'poster-skeleton-' + index)
    }
    .columnsTemplate(this.posterTemplate())
    .columnsGap(12)
    .rowsGap(12)
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16, bottom: 16 })
    .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private posterEmptyState(title: Resource, body: Resource, action: EmptyAction = EmptyAction.ADD_FOLDER) {
    Stack({ alignContent: Alignment.Center }) {
      this.posterSkeletonGrid()
      Column({ space: 8 }) {
        Text(title)
          .fontSize($r('app.float.h2_font_size'))
          .fontColor($r('app.color.text_primary'))
          .fontWeight(FontWeight.Medium)
          .textAlign(TextAlign.Center)
        Text(body)
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
          .maxLines(4)
        if (action === EmptyAction.ADD_FOLDER) {
          Button($r('app.string.folders_add'))
            .height(44)
            .fontSize($r('app.float.caption_font_size'))
            .margin({ top: 8 })
            .onClick((): void => {
              addFolder(this.getUIContext());
            })
        }
      }
      .width('86%')
      .constraintSize({ maxWidth: 420 })
      .padding(20)
      .backgroundColor(this.amoled ? $r('app.color.amoled_overlay_card') : $r('app.color.overlay_card'))
      .borderRadius($r('app.float.radius_l'))
      .border({ width: 1, color: $r('app.color.divider') })
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .layoutWeight(1)
  }

  private emptySpec(): number {
    if (this.query.trim().length > 0) {
      return 0;
    }
    if (this.entries.length === 0) {
      return 1;
    }
    if (this.mode === 1) {
      return 2;
    }
    return 0;
  }

  @Builder
  private emptyForSpec(spec: number, poster: boolean) {
    if (spec === 1) {
      if (poster) {
        this.posterEmptyState($r('app.string.library_empty_title'), $r('app.string.library_empty_body'))
      } else {
        this.emptyState($r('app.string.library_empty_title'), $r('app.string.library_empty_body'))
      }
    } else if (spec === 2) {
      if (poster) {
        this.posterEmptyState($r('app.string.empty_recent_title'), $r('app.string.empty_recent_body'), EmptyAction.NONE)
      } else {
        this.emptyState($r('app.string.empty_recent_title'), $r('app.string.empty_recent_body'), EmptyAction.NONE)
      }
    } else if (poster) {
      this.posterEmptyState($r('app.string.search_empty_title'), $r('app.string.search_empty_body'), EmptyAction.NONE)
    } else {
      this.emptyState($r('app.string.search_empty_title'), $r('app.string.search_empty_body'), EmptyAction.NONE)
    }
  }

  @Builder
  private mediaArea() {
    Column() {
      if (!this.libraryReady && this.viewMode === ListViewMode.POSTER && this.visibleEntries.length === 0) {
        Column() {
          this.posterSkeletonGrid()
        }
        .width('100%')
        .layoutWeight(1)
      } else if (this.visibleEntries.length === 0) {
        this.emptyForSpec(this.emptySpec(), this.viewMode === ListViewMode.POSTER)
      } else if (this.viewMode === ListViewMode.POSTER) {
        this.posterGrid()
      } else if (this.viewMode === ListViewMode.GRID) {
        Grid() {
          LazyForEach(this.posterSource, (entry: MediaEntry) => {
            GridItem() {
              this.mediaCard(entry, true)
            }
          }, (entry: MediaEntry): string => this.cardKey('grid-', entry))
        }
        .columnsTemplate(this.gridTemplate())
        .columnsGap(12)
        .rowsGap(12)
        .cachedCount(8)
        .onScrollIndex((first: number, last: number): void => this.onThumbnailScroll(ListViewMode.GRID, first, last))
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 16 })
      } else {
        List({ space: 8 }) {
          if (this.recentListPaged) {
            LazyForEach(this.recentSource, (entry: MediaEntry) => {
              ListItem() {
                this.mediaCard(entry, false)
              }
            }, (entry: MediaEntry): string => this.cardKey('list-', entry))
          } else {
            LazyForEach(this.posterSource, (entry: MediaEntry) => {
              ListItem() {
                this.mediaCard(entry, false)
              }
            }, (entry: MediaEntry): string => this.cardKey('list-', entry))
          }
        }
        .cachedCount(8)
        .onScrollIndex((first: number, last: number): void => this.onThumbnailScroll(ListViewMode.LIST, first, last))
        .scrollBar(BarState.Off)
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 16 })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private selectionBar() {
    Column({ space: 4 }) {
      if (this.selectedIds.length === 1) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(4) } }) {
          Button($r('app.string.nfo_import'))
            .height(44)
            .fontSize($r('app.float.micro_font_size'))
            .padding({ left: 10, right: 10 })
            .enabled(!this.nfoBusy && !this.coverBusy)
            .onClick((): void => {
              this.importNfoSelected();
            })
          Button($r('app.string.cover_pick'))
            .height(44)
            .fontSize($r('app.float.micro_font_size'))
            .padding({ left: 10, right: 10 })
            .enabled(!this.nfoBusy && !this.coverBusy)
            .onClick((): void => {
              this.showCoverPicker = true;
            })
          Button($r('app.string.cover_regenerate'))
            .height(44)
            .fontSize($r('app.float.micro_font_size'))
            .padding({ left: 10, right: 10 })
            .enabled(!this.nfoBusy && !this.coverBusy)
            .onClick((): void => {
              this.regenerateSelectedThumb();
            })
          if (this.canMatchSelected()) {
            Button('TMDB')
              .height(44)
              .fontSize($r('app.float.micro_font_size'))
              .padding({ left: 10, right: 10 })
              .enabled(!this.nfoBusy && !this.coverBusy)
              .accessibilityText($r('app.string.tmdb_match'))
              .onClick((): void => {
                if (this.canMatchSelected()) {
                  this.tmdbEntryId = this.selectedIds[0];
                }
              })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
      } else if (this.selectedIds.length > 1 && this.canBatchMatch(true)) {
        Row() {
          Button($r('app.string.tmdb_batch_selected'))
            .height(44)
            .fontSize($r('app.float.caption_font_size'))
            .enabled(!this.nfoBusy && !this.coverBusy)
            .onClick((): void => this.openTmdbBatch(true))
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
      }
      Row({ space: 8 }) {
        Text($r('app.string.selected_count', this.selectedIds.length))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_primary'))
          .maxLines(1)
        Scroll() {
          Row({ space: 6 }) {
            Button($r('app.string.action_share'))
            .height(44)
            .fontSize($r('app.float.micro_font_size'))
            .padding({ left: 10, right: 10 })
            .onClick((): void => {
              this.shareSelected();
            })
          Button($r('app.string.action_delete'))
            .height(44)
            .fontSize($r('app.float.micro_font_size'))
            .backgroundColor($r('app.color.danger'))
            .fontColor($r('app.color.surface'))
            .enabled(!this.deletingEntries)
            .onClick((): void => {
              this.confirmDeleteSelected();
            })
          Button($r('app.string.selection_cancel'))
            .height(44)
            .fontSize($r('app.float.micro_font_size'))
            .padding({ left: 10, right: 10 })
            .onClick((): void => {
              this.exitSelection();
            })
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .layoutWeight(1)
      }
      .width('100%')
      .height(60)
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .height(this.selectedIds.length === 1 || (this.selectedIds.length > 1 && this.canBatchMatch(true)) ? 112 : 64)
    .padding({ top: 2, bottom: 2 })
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_elevated') : $r('app.color.surface_elevated'))
    .border({ width: { top: 1 }, color: $r('app.color.divider') })
  }

  @Builder
  private coverSourceOverlay() {
    Column() {
      Column({ space: 12 }) {
        Text($r('app.string.cover_source_title'))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        Button($r('app.string.cover_source_photos'))
          .height(44)
          .width('100%')
          .enabled(!this.coverBusy)
          .onClick((): void => {
            this.showCoverPicker = false;
            this.pickCoverSelected(false);
          })
        Button($r('app.string.cover_source_files'))
          .height(44)
          .width('100%')
          .backgroundColor($r('app.color.chip_background'))
          .fontColor($r('app.color.text_primary'))
          .enabled(!this.coverBusy)
          .onClick((): void => {
            this.showCoverPicker = false;
            this.pickCoverSelected(true);
          })
        Button($r('app.string.action_cancel'))
          .height(44)
          .width('100%')
          .backgroundColor($r('app.color.chip_background'))
          .fontColor($r('app.color.text_primary'))
          .onClick((): void => {
            this.showCoverPicker = false;
          })
      }
      .width('100%')
      .constraintSize({ maxWidth: 420 })
      .padding(20)
      .backgroundColor(this.amoled ? $r('app.color.amoled_overlay_card') : $r('app.color.overlay_card'))
      .borderRadius($r('app.float.radius_l'))
      .border({ width: this.amoled ? 1 : 0, color: $r('app.color.amoled_edge') })
      .shadow({ radius: this.amoled ? 0 : 20, color: '#33000000', offsetY: this.amoled ? 0 : 6 })
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .backgroundColor($r('app.color.scrim'))
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private libraryContent() {
    Stack() {
      Column() {
        if (this.mode !== FOLDERS_MODE || !this.folderOpen) {
          this.header()
        }
        if (this.mode !== FOLDERS_MODE || !this.folderOpen) {
          this.filterChips()
        }
        if (this.mode === FOLDERS_MODE) {
          FoldersView({
            active: this.tabActive,
            onDetail: (open: boolean): void => {
              this.folderOpen = open;
            }
          })
            .layoutWeight(1)
        } else {
          this.mediaArea()
        }
        if (this.selectionMode) {
          this.selectionBar()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
      .opacity(this.contentOpacity)
      if (this.showCoverPicker) {
        this.coverSourceOverlay()
      }
      if (this.tmdbEntryId.length > 0) {
        TmdbMatchPanel({
          entryId: this.tmdbEntryId,
          onClose: (): void => {
            this.tmdbEntryId = '';
          },
          onApplied: (posterUnavailable: boolean): void => {
            this.tmdbEntryId = '';
            this.toast(posterUnavailable ? $r('app.string.tmdb_saved_without_poster') :
              $r('app.string.tmdb_saved'));
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .onAppear((): void => this.showThumbnailArea(true))
    .onDisAppear((): void => this.showThumbnailArea(false))
  }

  build() {
    Stack() {
      if (this.tmdbBatchIds.length > 0) {
        TmdbBatchPanel({
          entryIds: this.tmdbBatchIds,
          onClose: (): void => { this.tmdbBatchIds = []; }
        })
      } else {
        this.libraryContent()
      }
    }
    .width('100%')
    .height('100%')
    .onVisibleAreaChange([0.0, 0.9], (isVisible: boolean, currentRatio: number): void => {
      if (!isVisible) {
        this.showThumbnailArea(false);
        this.tmdbEntryId = '';
        this.tmdbBatchIds = [];
      }
      if (isVisible && currentRatio > 0.5) {
        if (this.tmdbBatchIds.length === 0) {
          this.showThumbnailArea(true);
        }
        // Refresh resume progress once when returning from the player; while
        // hidden, repo notifications no longer rebuild the card list.
        this.visibilityEpoch = Date.now();
        this.syncPosterSource();
      }
    })
  }
}
