import { common } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { display, LengthMetrics, promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PerformanceTier, thumbnailPrefetchLimit } from '../core/performance/AdaptivePolicy';
import { allowsTmdbMatch, LibraryRepository, MediaDeleteResult, MediaEntry, MediaType } from '../data/LibraryRepository';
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
import { NetworkConsentError } from '../features/privacy/NetworkConsentHttp';
import { ShareError, ShareResult, ShareService } from '../features/share/ShareService';
import { filterByMode, matchesQuery, sortEntries } from '../features/library/Formatters';
import { LayoutTokens, libraryGridColumns, libraryPosterColumns, useSideRail } from '../theme/Tokens';

const DOMAIN: number = 0x0000;
const TAG: string = 'LibraryPage';
const FOLDERS_MODE: number = 6;
const POSTER_ENTER_WINDOW_MS: number = 600;
const POSTER_SKELETON_CELLS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
const RECENT_PAGE_SIZE: number = 50;
const RECENT_PAGE_PREFETCH: number = 10;

const NFO_ERR_RES: Map<string, Resource> = new Map<string, Resource>([
  ['size', $r('app.string.nfo_error_size')], ['unsafe', $r('app.string.nfo_error_unsafe')],
  ['encoding', $r('app.string.nfo_error_encoding')], ['empty', $r('app.string.nfo_error_empty')],
  ['permission', $r('app.string.nfo_error_permission')], ['picker', $r('app.string.nfo_error_picker')],
  ['missing', $r('app.string.nfo_error_missing')], ['read', $r('app.string.nfo_error_read')],
  ['save', $r('app.string.library_save_failed')]
]);
const COVER_ERR_RES: Map<string, Resource> = new Map<string, Resource>([
  ['size', $r('app.string.cover_error_size')], ['dimensions', $r('app.string.cover_error_dimensions')],
  ['permission', $r('app.string.cover_error_permission')], ['picker', $r('app.string.cover_error_picker')],
  ['missing', $r('app.string.nfo_error_missing')], ['save', $r('app.string.cover_error_save')]
]);
const SORT_RES: Map<string, Resource> = new Map<string, Resource>([
  [SortMode.NAME, $r('app.string.sort_name')], [SortMode.DURATION, $r('app.string.sort_duration')],
  [SortMode.SIZE, $r('app.string.sort_size')], [SortMode.LAST_PLAYED, $r('app.string.sort_last_played')]
]);

@Component
export struct LibraryPage {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @StorageProp('windowWidthVp') windowWidthVp: number = 360;
  @State private entries: MediaEntry[] = [];
  @State private visibleEntries: MediaEntry[] = [];
  @State private recentListPaged: boolean = false;
  @State private mode: number = FOLDERS_MODE;
  @State private folderOpen: boolean = false;
  @Prop @Watch('onTabActiveChanged') tabActive: boolean = false;
  @State private searchText: string = '';
  @State private query: string = '';
  @State private sortMode: string = SortMode.RECENT_ADDED;
  @State private viewMode: string = ListViewMode.LIST;
  @State private reduceMotion: boolean = false;
  @StorageProp('performance.tier') @Watch('onPerformanceTierChanged') private performanceTier: PerformanceTier = PerformanceTier.MEDIUM;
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
  @State private visibilityEpoch: number = 0;
  presentRootPlayback: PlaybackPresentation | undefined = undefined;

  private repo: LibraryRepository = LibraryRepository.instance();
  private settings: SettingsRepository = SettingsRepository.instance();
  private importService: ImportService = ImportService.instance();
  private metadata: MetadataService = MetadataService.instance();
  private nfoService: NfoService = NfoService.instance();
  private posterSource: PosterDataSource = new PosterDataSource();
  private recentSource: PosterDataSource = new PosterDataSource();
  private recentLimit: number = RECENT_PAGE_SIZE;
  private libraryDirty: boolean = false;
  private libraryListener: () => void = (): void => {};
  private settingsListener: () => void = (): void => {};
  private searchTimer: number = -1;
  private posterEnterTimer: number = -1;
  private thumbnailAreaVisible: boolean = false;
  private thumbnailViewportKey: string = '';
  private thumbnailFirst: number = 0;
  private thumbnailLast: number = 11;
  private pageAlive: boolean = true;
  private foldable: boolean = false;
  private deviceType: string = '';

  aboutToAppear(): void {
    this.pageAlive = true;
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.settings.initSync(ctx); this.importService.setContext(ctx);
    this.libraryReady = this.repo.isReady(); this.deviceType = deviceInfo.deviceType;
    try { this.foldable = display.isFoldable(); } catch (_err) { this.foldable = false; }
    const listener = (): void => { if (!this.tabActive) { this.libraryDirty = true; return; } this.refresh(); };
    this.libraryListener = listener;
    const active = (): boolean => this.pageAlive && this.libraryListener === listener;
    this.settingsListener = (): void => { this.applySettings(); };
    this.repo.addListener(this.libraryListener); this.settings.addListener(this.settingsListener);
    this.applySettings(this.libraryReady);
    this.metadata.setBackgroundThumbnailLimit(thumbnailPrefetchLimit(this.performanceTier));
    this.contentOpacity = 0;
    this.repo.init(ctx).then((): void => {
      if (!active()) { return; }
      if (!this.libraryReady) { this.libraryReady = true; this.refresh(); }
      if (this.reduceMotion || this.performanceTier === PerformanceTier.LOW) { this.contentOpacity = 1; }
      else {
        animateTo({ duration: this.performanceTier === PerformanceTier.MEDIUM ? 100 : 220, curve: Curve.EaseOut },
          (): void => { this.contentOpacity = 1; });
      }
      setTimeout((): void => { if (active()) { this.repo.validateSandboxFiles().catch((): void => {}); } }, 0);
    }).catch((err: BusinessError): void => {
      if (!active()) { return; }
      hilog.error(DOMAIN, TAG, 'library init failed code=%{public}d', err.code);
      this.libraryReady = true; this.contentOpacity = 1;
    });
  }

  aboutToDisappear(): void {
    this.pageAlive = false; this.recentLimit = RECENT_PAGE_SIZE; this.recentSource.setItems([]);
    this.showThumbnailArea(false); this.tmdbEntryId = ''; this.tmdbBatchIds = [];
    this.repo.removeListener(this.libraryListener); this.settings.removeListener(this.settingsListener);
    if (this.searchTimer >= 0) { clearTimeout(this.searchTimer); this.searchTimer = -1; }
    if (this.posterEnterTimer >= 0) { clearTimeout(this.posterEnterTimer); this.posterEnterTimer = -1; }
  }

  private applySettings(refreshEntries: boolean = false): void {
    const nextView: string = this.settings.settings.listView;
    const viewChanged: boolean = nextView !== this.viewMode;
    this.viewMode = nextView; this.sortMode = this.settings.settings.sortMode; this.reduceMotion = this.settings.settings.reduceMotion;
    if (this.reduceMotion || this.performanceTier === PerformanceTier.LOW) { this.contentOpacity = 1; }
    if (this.reduceMotion || this.performanceTier !== PerformanceTier.HIGH) { this.stopPosterEnterWindow(); }
    if (refreshEntries) { this.refresh(); } else { this.rebuildVisible(); }
    if (viewChanged && this.viewMode === ListViewMode.POSTER) { this.startPosterEnterWindow(); }
  }

  private onPerformanceTierChanged(): void {
    if (this.performanceTier !== PerformanceTier.HIGH) { this.stopPosterEnterWindow(); }
    if (this.performanceTier === PerformanceTier.LOW) { this.contentOpacity = 1; }
    this.metadata.setBackgroundThumbnailLimit(thumbnailPrefetchLimit(this.performanceTier));
    this.syncThumbnailViewport(false);
  }

  private startPosterEnterWindow(): void {
    if (this.reduceMotion || this.performanceTier !== PerformanceTier.HIGH) { this.stopPosterEnterWindow(); return; }
    if (this.posterEnterTimer >= 0) { clearTimeout(this.posterEnterTimer); }
    this.posterEnterWindow = true;
    this.posterEnterTimer = setTimeout((): void => { this.posterEnterWindow = false; this.posterEnterTimer = -1; }, POSTER_ENTER_WINDOW_MS);
  }
  private stopPosterEnterWindow(): void {
    if (this.posterEnterTimer >= 0) { clearTimeout(this.posterEnterTimer); this.posterEnterTimer = -1; }
    this.posterEnterWindow = false;
  }
  private onTabActiveChanged(): void { if (this.tabActive && this.libraryDirty) { this.libraryDirty = false; this.refresh(); } }
  private listed(e: MediaEntry): boolean { return !e.missing || !isDirectMediaId(e.id); }

  private refresh(): void {
    const hadVisible: boolean = this.visibleEntries.length > 0;
    this.entries = this.repo.items().filter((e: MediaEntry): boolean => this.listed(e));
    this.selectedIds = this.selectedIds.filter((id: string): boolean => {
      const e: MediaEntry | undefined = this.repo.findEntry(id);
      return e !== undefined && this.listed(e);
    });
    this.rebuildVisible();
    if (this.viewMode === ListViewMode.POSTER && !hadVisible && this.visibleEntries.length > 0) { this.startPosterEnterWindow(); }
  }

  private rebuildVisible(): void {
    if (this.mode === FOLDERS_MODE) { this.visibleEntries = []; this.syncPosterSource(); return; }
    let list: MediaEntry[] = filterByMode(this.entries, this.mode);
    const clean: string = this.query.trim();
    if (clean.length > 0) { list = list.filter((e: MediaEntry): boolean => matchesQuery(e, clean)); }
    this.visibleEntries = sortEntries(list, this.mode === 1 ? SortMode.LAST_PLAYED : this.sortMode);
    this.syncPosterSource();
  }

  private syncPosterSource(): void {
    this.posterSource.setItems(this.visibleEntries);
    this.recentListPaged = this.pageAlive && this.libraryReady && this.mode === 0 &&
      this.viewMode === ListViewMode.LIST && this.sortMode === SortMode.RECENT_ADDED && this.query.trim().length === 0;
    if (!this.recentListPaged) { this.recentLimit = RECENT_PAGE_SIZE; this.recentSource.setItems([]); }
    else {
      this.recentLimit = Math.max(RECENT_PAGE_SIZE, Math.min(this.recentLimit, this.visibleEntries.length));
      this.recentSource.setItems(this.visibleEntries.slice(0, this.recentLimit));
    }
    this.syncThumbnailViewport(false);
  }

  private loadRecentPage(last: number): void {
    if (!this.recentListPaged || this.recentLimit >= this.visibleEntries.length || last + RECENT_PAGE_PREFETCH < this.recentLimit - 1) { return; }
    const nextLimit: number = Math.min(this.visibleEntries.length, this.recentLimit + RECENT_PAGE_SIZE);
    const appended: MediaEntry[] = this.visibleEntries.slice(this.recentLimit, nextLimit);
    this.recentLimit = nextLimit; this.recentSource.appendItems(appended);
  }

  private showThumbnailArea(visible: boolean): void {
    this.thumbnailAreaVisible = visible;
    this.metadata.setLibraryVisible(visible && this.mode !== FOLDERS_MODE);
    if (visible) { this.syncThumbnailViewport(false); }
  }

  private syncThumbnailViewport(moved: boolean): void {
    if (!this.pageAlive || !this.thumbnailAreaVisible || !this.libraryReady || this.mode === FOLDERS_MODE) { return; }
    const key: string = this.viewMode + '|' + this.mode + '|' + this.sortMode + '|' + this.query;
    if (this.thumbnailViewportKey !== key) { this.thumbnailViewportKey = key; this.thumbnailFirst = 0; this.thumbnailLast = 11; moved = true; }
    this.metadata.setViewport(this.visibleEntries, this.thumbnailFirst, this.thumbnailLast, moved);
  }

  private onThumbnailScroll(kind: string, first: number, last: number): void {
    if (kind !== this.viewMode || first < 0 || last < first || (first === this.thumbnailFirst && last === this.thumbnailLast)) { return; }
    this.thumbnailFirst = first; this.thumbnailLast = last; this.syncThumbnailViewport(true);
    if (kind === ListViewMode.LIST && this.recentListPaged) { this.loadRecentPage(last); }
  }

  private cardKey(prefix: string, e: MediaEntry): string {
    return prefix + e.id + '|' + e.thumbPath + '|' + e.metadataState + '|' + e.thumbnailState + '|' +
      e.durationMs + '|' + e.title + '|' + e.size + '|' + e.year + '|' + e.rating + '|' + e.genre + '|' +
      e.plot.length + '|' + e.completed + '|' + e.missing + '|' + this.visibilityEpoch;
  }
  private posterKey(e: MediaEntry): string {
    return 'poster-' + e.id + '|' + e.posterPath + '|' + e.thumbPath + '|' + e.thumbnailState + '|' +
      e.missing + '|' + e.durationMs + '|' + e.size + '|' + e.completed + '|' + e.title + '|' + e.fileName + '|' +
      e.year + '|' + e.rating + '|' + e.genre + '|' + e.plot.length + '|' +
      (this.selectionMode ? 's1' : 's0') + (this.isSelected(e.id) ? 'x1' : 'x0') + '|' + this.visibilityEpoch;
  }

  private toast(msg: Resource | string): void { promptAction.showToast({ message: msg, duration: 2000 }); }
  private isSelected(id: string): boolean { return this.selectedIds.indexOf(id) >= 0; }
  private toggleSelection(entry: MediaEntry): void {
    this.selectionMode = true;
    const i: number = this.selectedIds.indexOf(entry.id);
    if (i >= 0) { this.selectedIds.splice(i, 1); } else { this.selectedIds.push(entry.id); }
    this.selectedIds = this.selectedIds.slice(); this.syncPosterSource();
  }
  private exitSelection(): void { this.selectionMode = false; this.selectedIds = []; this.syncPosterSource(); }

  private async playEntry(entry: MediaEntry, list: MediaEntry[]): Promise<void> {
    if (entry.mediaType === MediaType.SUBTITLE || entry.mediaType === MediaType.OTHER) { this.toast($r('app.string.subtitle_not_playable')); return; }
    if (entry.missing) { this.toast($r('app.string.toast_file_missing')); return; }
    const queue: MediaEntry[] = list.some((e: MediaEntry): boolean => e.id === entry.id) ? list : [entry];
    try {
      const ok: boolean = await LibraryPlayback.launch(this.getUIContext(), queue, entry, '',
        (): boolean => this.pageAlive, entry.mediaType === MediaType.VIDEO ? this.presentRootPlayback : undefined);
      if (!ok) { this.toast($r('app.string.toast_playback_failed')); }
    } catch (err) {
      this.toast(err instanceof NetworkConsentError ? $r('app.string.privacy_network_off') : $r('app.string.toast_playback_failed'));
    }
  }

  private canMatchSelected(): boolean {
    if (this.selectedIds.length !== 1) { return false; }
    const e: MediaEntry | undefined = this.repo.findEntry(this.selectedIds[0]);
    return e !== undefined && allowsTmdbMatch(e);
  }
  private canBatchMatch(sel: boolean): boolean {
    return (sel ? this.repo.entriesByIds(this.selectedIds) : this.entries).some((e: MediaEntry): boolean => allowsTmdbMatch(e));
  }
  private openTmdbBatch(sel: boolean): void {
    this.tmdbBatchIds = (sel ? this.repo.entriesByIds(this.selectedIds) : this.entries)
      .filter((e: MediaEntry): boolean => allowsTmdbMatch(e)).map((e: MediaEntry): string => e.id);
  }

  private async importNfoSelected(): Promise<void> {
    if (this.nfoBusy || this.coverBusy) { return; }
    const entries: MediaEntry[] = this.repo.entriesByIds(this.selectedIds);
    if (entries.length !== 1) { this.toast($r('app.string.nfo_single_only')); return; }
    this.nfoBusy = true;
    try {
      const r: NfoApplyResult = await this.nfoService.pickAndApply(entries[0].id);
      if (r.cancelled) { return; }
      if (!r.ok) { this.toast(NFO_ERR_RES.get(r.errorKey) ?? $r('app.string.nfo_error_parse')); return; }
      const t: string = this.repo.findEntry(entries[0].id)?.title ?? entries[0].title;
      this.toast($r('app.string.nfo_import_ok', t.length > 20 ? t.substring(0, 20) + '…' : t));
    } finally { this.nfoBusy = false; }
  }

  private async pickCoverSelected(fromFiles: boolean): Promise<void> {
    if (this.nfoBusy || this.coverBusy) { return; }
    const entries: MediaEntry[] = this.repo.entriesByIds(this.selectedIds);
    if (entries.length !== 1) { this.toast($r('app.string.nfo_single_only')); return; }
    this.coverBusy = true;
    try {
      const r: CoverApplyResult = await this.nfoService.pickCover(entries[0].id, fromFiles);
      if (!r.cancelled) { this.toast(r.ok ? $r('app.string.cover_import_ok') : (COVER_ERR_RES.get(r.errorKey) ?? $r('app.string.cover_error_read'))); }
    } finally { this.coverBusy = false; }
  }

  private async shareSelected(): Promise<void> {
    const entries: MediaEntry[] = this.repo.entriesByIds(this.selectedIds);
    if (entries.length === 0) { this.toast($r('app.string.toast_selected_none')); return; }
    const r: ShareResult = await ShareService.shareEntries(getContext(this) as common.UIAbilityContext, entries);
    if (!r.ok) {
      this.toast((r.error === ShareError.NO_FILE || r.error === ShareError.MISSING) ? $r('app.string.share_error_no_file') :
        (r.error === ShareError.UNSUPPORTED ? $r('app.string.share_error_unsupported') :
          (r.error === ShareError.IPC ? $r('app.string.share_error_ipc') : $r('app.string.share_error_failed'))));
      return;
    }
    this.toast(r.skipped > 0 ? $r('app.string.share_partial', r.shared, r.skipped) : $r('app.string.share_panel_opened'));
    this.exitSelection();
  }

  private selectMode(index: number): void {
    this.mode = index; this.folderOpen = false; this.exitSelection();
    this.rebuildVisible(); this.showThumbnailArea(this.thumbnailAreaVisible);
  }
  private changeSort(mode: string): void { this.settings.setSortMode(mode); this.sortMode = mode; this.rebuildVisible(); }
  private toggleView(): void {
    this.settings.setListView(this.viewMode === ListViewMode.LIST ? ListViewMode.GRID :
      (this.viewMode === ListViewMode.GRID ? ListViewMode.POSTER : ListViewMode.LIST));
  }
  private repeatFr(cols: number): string { return new Array<string>(cols).fill('1fr').join(' '); }
  private contentWidthVp(): number {
    const w: number = this.windowWidthVp > 0 ? this.windowWidthVp : 360;
    return useSideRail(w, this.foldable) ? Math.max(320, w - LayoutTokens.RAIL_WIDTH) : w;
  }
  private posterColumns(): number { return libraryPosterColumns(this.contentWidthVp(), this.deviceType); }
  private posterCardHeight(): number {
    const cols: number = this.posterColumns();
    return Math.max(120, (this.contentWidthVp() - 32 - 12 * (cols - 1)) / cols) * 1.5;
  }

  private confirmDeleteSelected(): void {
    if (this.deletingEntries) { return; }
    if (this.selectedIds.length === 0) { this.toast($r('app.string.toast_selected_none')); return; }
    const owned: string[] = this.selectedIds.filter((id: string): boolean => !isDirectMediaId(id));
    if (owned.length === 0) { this.toast($r('app.string.folders_delete_note')); return; }
    AlertDialog.show({
      title: $r('app.string.selection_delete_confirm_title'), message: $r('app.string.selection_delete_confirm_body'),
      primaryButton: { value: $r('app.string.action_cancel'), action: (): void => {} },
      secondaryButton: { value: $r('app.string.action_delete'), fontColor: $r('app.color.danger'), action: (): void => { this.deleteSelected(owned); } }
    });
  }

  private async deleteSelected(ids: string[]): Promise<void> {
    if (this.deletingEntries) { return; }
    this.deletingEntries = true;
    try {
      const r: MediaDeleteResult = await this.repo.deleteEntries(ids);
      if (!this.pageAlive) { return; }
      if (r.error.length > 0) { this.toast($r('app.string.library_save_failed')); return; }
      if (r.cleanupPending) { this.toast($r('app.string.library_delete_pending')); }
      if (this.selectedIds.length === 0) { this.exitSelection(); }
    } finally { this.deletingEntries = false; }
  }

  private async regenerateSelectedThumb(): Promise<void> {
    if (this.selectedIds.length !== 1 || this.coverBusy || this.nfoBusy) { return; }
    this.coverBusy = true;
    try {
      const ok: boolean = await this.metadata.regenerateThumb(this.selectedIds[0]);
      this.toast(ok ? $r('app.string.cover_regenerate_done') : $r('app.string.cover_regenerate_failed'));
      this.refresh();
    } catch (_err) { this.toast($r('app.string.cover_regenerate_failed')); }
    finally { this.coverBusy = false; }
  }

  @Builder private chip(label: Resource, index: number) {
    Text(label).fontSize($r('app.float.caption_font_size'))
      .fontColor(this.mode === index ? $r('app.color.accent') : $r('app.color.text_secondary'))
      .backgroundColor(this.mode === index ? $r('app.color.chip_selected_background') : $r('app.color.chip_background'))
      .height(44).padding({ left: 12, right: 12 }).borderRadius(22).textAlign(TextAlign.Center)
      .margin({ right: 8, bottom: 8 }).onClick((): void => { this.selectMode(index); })
  }

  @Builder private sortMenu() {
    Menu() {
      MenuItem({ content: $r('app.string.sort_recent_added') }).onClick((): void => this.changeSort(SortMode.RECENT_ADDED))
      MenuItem({ content: $r('app.string.sort_name') }).onClick((): void => this.changeSort(SortMode.NAME))
      MenuItem({ content: $r('app.string.sort_duration') }).onClick((): void => this.changeSort(SortMode.DURATION))
      MenuItem({ content: $r('app.string.sort_size') }).onClick((): void => this.changeSort(SortMode.SIZE))
      MenuItem({ content: $r('app.string.sort_last_played') }).onClick((): void => this.changeSort(SortMode.LAST_PLAYED))
    }
  }

  @Builder private header() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Row({ space: 8 }) {
          Text($r('app.string.library_title')).fontSize($r('app.float.h1_font_size')).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          if (this.mode !== FOLDERS_MODE) {
            Text($r('app.string.library_count', this.visibleEntries.length)).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_tertiary'))
          }
        }.layoutWeight(1)
        Button($r('app.string.folders_add')).height(44).fontSize($r('app.float.caption_font_size'))
          .backgroundColor($r('app.color.accent')).fontColor($r('app.color.surface')).onClick((): void => { addFolder(this.getUIContext()); })
      }.width('100%')
      if (this.mode !== FOLDERS_MODE) {
        Row({ space: 8 }) {
          Search({ value: this.searchText, placeholder: $r('app.string.search_placeholder') })
            .layoutWeight(1).height(44).backgroundColor($r('app.color.input_background'))
            .placeholderColor($r('app.color.text_tertiary')).fontColor($r('app.color.text_primary')).accessibilityText($r('app.string.a11y_search'))
            .onChange((value: string): void => {
              this.searchText = value;
              if (this.searchTimer >= 0) { clearTimeout(this.searchTimer); }
              this.searchTimer = setTimeout((): void => { this.query = this.searchText; this.rebuildVisible(); this.searchTimer = -1; }, 180);
            })
          if (this.mode !== 1) {
            Text(SORT_RES.get(this.sortMode) ?? $r('app.string.sort_recent_added')).fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.text_secondary')).height(44).padding({ left: 10, right: 10 }).textAlign(TextAlign.Center)
              .backgroundColor($r('app.color.chip_background')).borderRadius($r('app.float.radius_s')).bindMenu(this.sortMenu())
          }
          Text(this.viewMode === ListViewMode.GRID ? '▦' : (this.viewMode === ListViewMode.POSTER ? '▥' : '▤'))
            .fontSize(20).fontColor($r('app.color.text_secondary')).width(44).height(44).textAlign(TextAlign.Center)
            .backgroundColor($r('app.color.chip_background')).borderRadius($r('app.float.radius_s'))
            .accessibilityText(this.viewMode === ListViewMode.GRID ? $r('app.string.a11y_view_toggle_grid') :
              (this.viewMode === ListViewMode.POSTER ? $r('app.string.a11y_view_toggle_poster') : $r('app.string.a11y_view_toggle_list')))
            .onClick((): void => { this.toggleView(); })
          if (!this.selectionMode && this.entries.length > 0) {
            Text($r('app.string.action_select')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary'))
              .height(44).padding({ left: 8, right: 8 }).textAlign(TextAlign.Center).backgroundColor($r('app.color.chip_background'))
              .borderRadius($r('app.float.radius_s')).accessibilityText($r('app.string.action_select'))
              .onClick((): void => { this.selectionMode = true; this.selectedIds = []; this.syncPosterSource(); })
          }
        }.width('100%')
      }
    }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: 8 })
  }

  @Builder private emptyContent() {
    Column({ space: 8 }) {
      Text(this.query.trim().length > 0 ? $r('app.string.search_empty_title') :
        (this.entries.length === 0 ? $r('app.string.library_empty_title') :
          (this.mode === 1 ? $r('app.string.empty_recent_title') : $r('app.string.search_empty_title'))))
        .fontSize($r('app.float.h2_font_size')).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
      Text(this.query.trim().length > 0 ? $r('app.string.search_empty_body') :
        (this.entries.length === 0 ? $r('app.string.library_empty_body') :
          (this.mode === 1 ? $r('app.string.empty_recent_body') : $r('app.string.search_empty_body'))))
        .fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center).maxLines(4)
      if (this.query.trim().length === 0 && this.entries.length === 0) {
        Button($r('app.string.folders_add')).height(44).fontSize($r('app.float.caption_font_size')).margin({ top: 8 })
          .onClick((): void => { addFolder(this.getUIContext()); })
      }
    }.alignItems(HorizontalAlign.Center)
  }

  @Builder private posterSkeletonGrid() {
    Grid() {
      ForEach(POSTER_SKELETON_CELLS, (_i: number) => {
        GridItem() {
          Row().width('100%').height('100%').opacity(0.7).borderRadius($r('app.float.radius_m'))
            .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
        }.height(this.posterCardHeight())
      }, (i: number): string => 'poster-skeleton-' + i)
    }.columnsTemplate(this.repeatFr(this.posterColumns())).columnsGap(12).rowsGap(12)
      .scrollBar(BarState.Off).width('100%').height('100%').padding({ left: 16, right: 16, bottom: 16 }).hitTestBehavior(HitTestMode.None)
  }

  @Builder private mediaCard(entry: MediaEntry, grid: boolean) {
    MediaCard({
      entry: entry, grid: grid, selected: this.isSelected(entry.id), selectionMode: this.selectionMode,
      onOpen: (item: MediaEntry): void => { this.playEntry(item, this.visibleEntries); },
      onLongPress: (item: MediaEntry): void => { this.toggleSelection(item); }
    })
  }

  @Builder private mediaArea() {
    Column() {
      if (!this.libraryReady && this.viewMode === ListViewMode.POSTER && this.visibleEntries.length === 0) {
        Column() { this.posterSkeletonGrid() }.width('100%').layoutWeight(1)
      } else if (this.visibleEntries.length === 0) {
        if (this.viewMode === ListViewMode.POSTER) {
          Stack({ alignContent: Alignment.Center }) {
            this.posterSkeletonGrid()
            Column() { this.emptyContent() }.width('86%').constraintSize({ maxWidth: 420 }).padding(20)
              .backgroundColor(this.amoled ? $r('app.color.amoled_overlay_card') : $r('app.color.overlay_card'))
              .borderRadius($r('app.float.radius_l')).border({ width: 1, color: $r('app.color.divider') })
          }.width('100%').layoutWeight(1)
        } else {
          Column() { this.emptyContent() }.width('100%').padding(24).justifyContent(FlexAlign.Center).layoutWeight(1)
        }
      } else if (this.viewMode === ListViewMode.POSTER) {
        Grid() {
          LazyForEach(this.posterSource, (entry: MediaEntry, index: number) => {
            GridItem() {
              PosterCard({
                entry: entry, selected: this.isSelected(entry.id), selectionMode: this.selectionMode,
                animateEntrance: this.posterEnterWindow, entranceRow: Math.floor(index / this.posterColumns()),
                reduceMotion: this.reduceMotion || this.performanceTier === PerformanceTier.LOW,
                onOpen: (item: MediaEntry): void => { this.playEntry(item, this.visibleEntries); },
                onLongPress: (item: MediaEntry): void => { this.toggleSelection(item); }
              })
            }.height(this.posterCardHeight())
          }, (entry: MediaEntry): string => this.posterKey(entry))
        }.columnsTemplate(this.repeatFr(this.posterColumns())).columnsGap(12).rowsGap(12).cachedCount(this.posterColumns() * 2)
          .onScrollIndex((f: number, l: number): void => this.onThumbnailScroll(ListViewMode.POSTER, f, l))
          .scrollBar(BarState.Off).layoutWeight(1).padding({ left: 16, right: 16, bottom: 16 })
      } else if (this.viewMode === ListViewMode.GRID) {
        Grid() {
          LazyForEach(this.posterSource, (entry: MediaEntry) => { GridItem() { this.mediaCard(entry, true) } },
            (entry: MediaEntry): string => this.cardKey('grid-', entry))
        }.columnsTemplate(this.repeatFr(libraryGridColumns(this.windowWidthVp))).columnsGap(12).rowsGap(12).cachedCount(8)
          .onScrollIndex((f: number, l: number): void => this.onThumbnailScroll(ListViewMode.GRID, f, l))
          .scrollBar(BarState.Off).layoutWeight(1).padding({ left: 16, right: 16, bottom: 16 })
      } else {
        List({ space: 8 }) {
          LazyForEach(this.recentListPaged ? this.recentSource : this.posterSource, (entry: MediaEntry) => {
            ListItem() { this.mediaCard(entry, false) }
          }, (entry: MediaEntry): string => this.cardKey('list-', entry))
        }.cachedCount(8).onScrollIndex((f: number, l: number): void => this.onThumbnailScroll(ListViewMode.LIST, f, l))
          .scrollBar(BarState.Off).layoutWeight(1).padding({ left: 16, right: 16, bottom: 16 })
      }
    }.width('100%').layoutWeight(1)
  }

  @Builder private selectionActionBtn(label: Resource | string, enabled: boolean, action: () => void) {
    Button(label).height(44).fontSize($r('app.float.micro_font_size')).padding({ left: 10, right: 10 }).enabled(enabled).onClick(action)
  }

  @Builder private selectionBar() {
    Column({ space: 4 }) {
      if (this.selectedIds.length === 1) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(4) } }) {
          this.selectionActionBtn($r('app.string.nfo_import'), !this.nfoBusy && !this.coverBusy, (): void => { this.importNfoSelected(); })
          this.selectionActionBtn($r('app.string.cover_pick'), !this.nfoBusy && !this.coverBusy, (): void => { this.showCoverPicker = true; })
          this.selectionActionBtn($r('app.string.cover_regenerate'), !this.nfoBusy && !this.coverBusy, (): void => { this.regenerateSelectedThumb(); })
          if (this.canMatchSelected()) {
            this.selectionActionBtn('TMDB', !this.nfoBusy && !this.coverBusy, (): void => { if (this.canMatchSelected()) { this.tmdbEntryId = this.selectedIds[0]; } })
          }
        }.width('100%').padding({ left: 16, right: 16 })
      } else if (this.selectedIds.length > 1 && this.canBatchMatch(true)) {
        Row() {
          Button($r('app.string.tmdb_batch_selected')).height(44).fontSize($r('app.float.caption_font_size'))
            .enabled(!this.nfoBusy && !this.coverBusy).onClick((): void => this.openTmdbBatch(true))
        }.width('100%').padding({ left: 16, right: 16 })
      }
      Row({ space: 8 }) {
        Text($r('app.string.selected_count', this.selectedIds.length)).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_primary')).maxLines(1)
        Scroll() {
          Row({ space: 6 }) {
            this.selectionActionBtn($r('app.string.action_share'), true, (): void => { this.shareSelected(); })
            Button($r('app.string.action_delete')).height(44).fontSize($r('app.float.micro_font_size'))
              .backgroundColor($r('app.color.danger')).fontColor($r('app.color.surface'))
              .enabled(!this.deletingEntries).onClick((): void => { this.confirmDeleteSelected(); })
            this.selectionActionBtn($r('app.string.selection_cancel'), true, (): void => { this.exitSelection(); })
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).layoutWeight(1)
      }.width('100%').height(60).padding({ left: 16, right: 16 })
    }
    .width('100%').height(this.selectedIds.length === 1 || (this.selectedIds.length > 1 && this.canBatchMatch(true)) ? 112 : 64)
    .padding({ top: 2, bottom: 2 })
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_elevated') : $r('app.color.surface_elevated'))
    .border({ width: { top: 1 }, color: $r('app.color.divider') })
  }

  @Builder private coverSourceOverlay() {
    Column() {
      Column({ space: 12 }) {
        Text($r('app.string.cover_source_title')).fontSize($r('app.float.h2_font_size')).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).width('100%')
        Button($r('app.string.cover_source_photos')).height(44).width('100%').enabled(!this.coverBusy).onClick((): void => { this.showCoverPicker = false; this.pickCoverSelected(false); })
        Button($r('app.string.cover_source_files')).height(44).width('100%').backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary')).enabled(!this.coverBusy).onClick((): void => { this.showCoverPicker = false; this.pickCoverSelected(true); })
        Button($r('app.string.action_cancel')).height(44).width('100%').backgroundColor($r('app.color.chip_background')).fontColor($r('app.color.text_primary')).onClick((): void => { this.showCoverPicker = false; })
      }.width('100%').constraintSize({ maxWidth: 420 }).padding(20)
        .backgroundColor(this.amoled ? $r('app.color.amoled_overlay_card') : $r('app.color.overlay_card'))
        .borderRadius($r('app.float.radius_l')).border({ width: this.amoled ? 1 : 0, color: $r('app.color.amoled_edge') })
    }.width('100%').height('100%').padding(24).backgroundColor($r('app.color.scrim')).justifyContent(FlexAlign.Center)
  }

  build() {
    Stack() {
      if (this.tmdbBatchIds.length > 0) {
        TmdbBatchPanel({ entryIds: this.tmdbBatchIds, onClose: (): void => { this.tmdbBatchIds = []; } })
      } else {
        Stack() {
          Column() {
            if (this.mode !== FOLDERS_MODE || !this.folderOpen) {
              this.header()
              Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center }) {
                this.chip($r('app.string.nav_folders'), FOLDERS_MODE)
                this.chip($r('app.string.filter_all'), 0)
                this.chip($r('app.string.filter_recent'), 1)
                if (this.mode === 0 && !this.selectionMode && this.canBatchMatch(false)) {
                  Button($r('app.string.tmdb_batch_library')).height(44).fontSize($r('app.float.caption_font_size'))
                    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
                    .fontColor($r('app.color.text_primary')).margin({ right: 8, bottom: 8 })
                    .enabled(!this.nfoBusy && !this.coverBusy).onClick((): void => this.openTmdbBatch(false))
                }
              }.width('100%').padding({ left: 16, right: 8 }).margin({ bottom: 2 })
            }
            if (this.mode === FOLDERS_MODE) {
              FoldersView({ active: this.tabActive, onDetail: (open: boolean): void => { this.folderOpen = open; } }).layoutWeight(1)
            } else { this.mediaArea() }
            if (this.selectionMode) { this.selectionBar() }
          }.width('100%').height('100%').opacity(this.contentOpacity)
            .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
          if (this.showCoverPicker) { this.coverSourceOverlay() }
          if (this.tmdbEntryId.length > 0) {
            TmdbMatchPanel({
              entryId: this.tmdbEntryId, onClose: (): void => { this.tmdbEntryId = ''; },
              onApplied: (posterUnavailable: boolean): void => {
                this.tmdbEntryId = '';
                this.toast(posterUnavailable ? $r('app.string.tmdb_saved_without_poster') : $r('app.string.tmdb_saved'));
              }
            })
          }
        }.width('100%').height('100%').onAppear((): void => this.showThumbnailArea(true)).onDisAppear((): void => this.showThumbnailArea(false))
      }
    }.width('100%').height('100%').onVisibleAreaChange([0.0, 0.9], (isVisible: boolean, currentRatio: number): void => {
      if (!isVisible) { this.showThumbnailArea(false); this.tmdbEntryId = ''; this.tmdbBatchIds = []; }
      else if (currentRatio > 0.5) {
        if (this.tmdbBatchIds.length === 0) { this.showThumbnailArea(true); }
        this.visibilityEpoch = Date.now(); this.syncPosterSource();
      }
    })
  }
}
