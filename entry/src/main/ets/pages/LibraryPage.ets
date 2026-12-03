import { common } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { display, LengthMetrics, promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { PerformanceTier, thumbnailPrefetchLimit } from '../core/performance/AdaptivePolicy';
import {
  allowsTmdbMatch,
  canUseInPlaylistFile,
  Collection,
  CollectionOpResult,
  LibraryRepository,
  MediaDeleteResult,
  MediaEntry,
  MediaType,
  Playlist,
  PlaylistCreateResult,
  PlaylistImportCommit,
  PrivateMediaChange
} from '../data/LibraryRepository';
import { ListViewMode, SettingsRepository, SortMode } from '../data/SettingsRepository';
import { QueueRetentionStore, RetainedQueue, RetainedQueueAvailability } from '../data/QueueRetentionStore';
import { ImportService } from '../features/library/ImportService';
import { MetadataService } from '../features/library/MetadataService';
import { CoverApplyResult, NfoApplyResult, NfoService } from '../features/library/NfoService';
import { TmdbBatchPanel } from '../features/library/TmdbBatchPanel';
import { TmdbMatchPanel } from '../features/library/TmdbPanels';
import {
  PlaylistFailure,
  PlaylistFileService,
  PlaylistImportResult
} from '../features/library/PlaylistFileService';
import { PlaylistImportPreview } from '../features/library/PlaylistImportPreview';
import { LibraryPlayback, PlaybackPresentation } from '../features/library/PlaybackHandoff';
import { COMPLETION_BEHAVIORS, completionOverrideIndex, completionOverrideLabel, completionOverrideOptions } from
  '../features/settings/SettingsCatalog';
import { MediaCard } from '../features/library/components/MediaCard';
import { PosterCard } from '../features/library/components/PosterCard';
import { PosterDataSource } from '../features/library/components/PosterDataSource';
import { RECENT_PAGE_SIZE, RecentKey, RecentLibraryIndex, RecentListWindow } from '../features/library/RecentLibraryIndex';
import { PrivateMediaService } from '../features/privacy/PrivateMediaService';
import { PrivacyLockService } from '../features/privacy/PrivacyLockService';
import { PlaylistLockPanel } from '../features/privacy/PlaylistLockPanel';
import { PLAYLIST_PROTECTION_CONTROLS, PlaylistLockWindow } from '../features/privacy/PlaylistLockWindow';
import { NetworkConsentError } from '../features/privacy/NetworkConsentHttp';
import { ShareError, ShareResult, ShareService } from '../features/share/ShareService';
import {
  filterByMode,
  formatDate,
  isContinueWatching,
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
const TAG: string = 'LibraryPage';
const POSTER_ENTER_WINDOW_MS: number = 600;
const POSTER_SKELETON_CELLS: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
const RECENT_PAGE_PREFETCH: number = 10;

/** Empty-state action slot: import CTA, playlist CTA, or no button. */
enum EmptyAction {
  IMPORT = 0,
  NEW_PLAYLIST = 1,
  NEW_COLLECTION = 2,
  NONE = 3
}

@Component
export struct LibraryPage {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @StorageProp('windowWidthVp') windowWidthVp: number = 360;
  @State private entries: MediaEntry[] = [];
  @State private visibleEntries: MediaEntry[] = [];
  @State private recentListPaged: boolean = false;
  @State private playlistsValue: Playlist[] = [];
  @State private lockedPlaylistIds: string[] = [];
  @State private playlistProtectionId: string = '';
  @State private playlistProtectionEnroll: boolean = false;
  private playlistProtectionWindow: PlaylistLockWindow | undefined = undefined;
  private readonly dismissPlaylistProtection: () => void = (): void => { this.playlistProtectionId = ''; };
  private playlistProtectionRead: number = 0;
  private playlistProtectionVisible: boolean = false;
  @State private collectionsValue: Collection[] = [];
  @State private mode: number = 0;
  @State private searchText: string = '';
  @State private query: string = '';
  @State private sortMode: string = SortMode.RECENT_ADDED;
  @State private viewMode: string = ListViewMode.LIST;
  @State private reduceMotion: boolean = false;
  @StorageProp('performance.tier') @Watch('onPerformanceTierChanged')
  private performanceTier: PerformanceTier = PerformanceTier.MEDIUM;
  @State private libraryReady: boolean = false;
  @StorageProp('queue.retention.revision') @Watch('refreshRetainedQueue') retainedQueueRevision: number = 0;
  @StorageProp('privacy.locked') @Watch('refreshRetainedQueue') retainedQueueLocked: boolean = false;
  @StorageProp('privacy.background.seq') @Watch('refreshRetainedQueue') retainedQueueBackground: number = 0;
  @State private retainedQueueCount: number = 0;
  @State private retainedQueueSkipped: number = 0;
  @State private retainedQueueCorrupt: boolean = false;
  @State private retainedQueueBusy: boolean = false;
  @State private posterEnterWindow: boolean = false;
  @State private selectionMode: boolean = false;
  @State private selectedIds: string[] = [];
  @State private deletingEntries: boolean = false;
  @State private privateBusy: boolean = false;
  @State private activePlaylistId: string = '';
  @State private activePlaylistName: string = '';
  @State private playlistCompletionIndex: number = 0;
  @State private playlistCompletionSaving: boolean = false;
  @State private activeCollectionId: string = '';
  @State private activeCollectionName: string = '';
  @State private nfoBusy: boolean = false;
  @State private coverBusy: boolean = false;
  @State private showCoverPicker: boolean = false;
  @State private tmdbEntryId: string = '';
  @State private tmdbBatchIds: string[] = [];
  @State private showCreate: boolean = false;
  @State private showAddTo: boolean = false;
  @State private showAddToCollection: boolean = false;
  @State private collectionBusy: boolean = false;
  @State private createRename: boolean = false;
  @State private createThenAdd: boolean = false;
  @State private createCollection: boolean = false;
  /** Shared name field for the playlist/collection create-or-rename dialog. */
  @State private playlistName: string = '';
  @State private playlistFileBusy: boolean = false;
  @State private playlistPreview: PlaylistImportResult | undefined = undefined;
  private visibleLibraryIds: Set<string> = new Set<string>();
  @State private contentOpacity: number = 0;
  /**
   * Bumped when this page becomes visible again (e.g. returning from the
   * player). Cards are keyed by id only, so a visibility change is the one
   * cheap moment to rebuild them with the latest resume progress.
   */
  @State private visibilityEpoch: number = 0;
  onOpenFiles: () => void = (): void => {};
  presentRootPlayback: PlaybackPresentation | undefined = undefined;

  private repo: LibraryRepository = LibraryRepository.instance();
  private settings: SettingsRepository = SettingsRepository.instance();
  private importService: ImportService = ImportService.instance();
  private playlistFiles: PlaylistFileService = PlaylistFileService.instance();
  private metadata: MetadataService = MetadataService.instance();
  private nfoService: NfoService = NfoService.instance();
  private privateMedia: PrivateMediaService = PrivateMediaService.instance();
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
  /** Invalidates an in-flight create/rename when the dialog is
   * reopened or cancelled, so a late write cannot close a newer dialog. */
  private createToken: number = 0;
  private playlistCreateToken: number = -1;
  private playlistCreateName: string = '';
  private playlistCreateMembers: string[] = [];
  /** Identifies the current add panel and its selection. */
  private addToken: number = 0;
  private playlistWriteBusy: boolean = false;
  /** False after aboutToDisappear; async callbacks must not touch UI state. */
  private pageAlive: boolean = true;
  private retentionVisible: boolean = false;
  private retentionRead: number = 0;
  private retainedAvailability: RetainedQueueAvailability | undefined = undefined;
  private verifiedRetainedIds: string[] = [];
  private foldable: boolean = false;
  private deviceType: string = '';

  aboutToAppear(): void {
    this.pageAlive = true;
    if (PLAYLIST_PROTECTION_CONTROLS) {
      this.playlistProtectionWindow = PlaylistLockWindow.fromContext(this.getUIContext());
      this.playlistProtectionWindow?.track(this.dismissPlaylistProtection);
    }
    this.collectionBusy = false;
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
    this.dismissPlaylistProtection();
    this.playlistProtectionWindow?.remove(this.dismissPlaylistProtection);
    this.playlistProtectionWindow = undefined;
    this.playlistProtectionVisible = false;
    this.playlistProtectionRead++;
    this.recentWindow = undefined;
    this.recentSource.setItems([]);
    this.retentionVisible = false;
    this.retentionRead++;
    this.showThumbnailArea(false);
    this.tmdbEntryId = '';
    this.tmdbBatchIds = [];
    this.playlistPreview = undefined;
    this.createToken++;
    this.addToken++;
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

  private refreshRetainedQueue(): void {
    this.readRetainedQueue(false);
  }

  private readRetainedQueue(onlyIfChanged: boolean): void {
    if (!this.pageAlive || !this.libraryReady || !this.retentionVisible ||
      PrivacyLockService.instance().foregroundSession() < 0) {
      this.retentionRead++;
      this.retainedAvailability = undefined;
      this.verifiedRetainedIds = [];
      this.retainedQueueCount = 0;
      this.retainedQueueSkipped = 0;
      this.retainedQueueCorrupt = false;
      return;
    }
    const store: QueueRetentionStore = QueueRetentionStore.instance();
    const availability: RetainedQueueAvailability = store.availability();
    const previous: RetainedQueueAvailability | undefined = this.retainedAvailability;
    if (onlyIfChanged && availability.matches(previous)) {
      return;
    }
    const read: number = ++this.retentionRead;
    this.retainedAvailability = availability;
    this.verifiedRetainedIds = this.verifiedRetainedIds.filter((id: string): boolean =>
      availability.sameSource(id, previous));
    this.retainedQueueCount = this.verifiedRetainedIds.length;
    this.retainedQueueSkipped = availability.skipped;
    this.retainedQueueCorrupt = availability.corrupt;
    if (availability.count === 0) {
      return;
    }
    const active = (): boolean => this.pageAlive && this.retentionVisible && read === this.retentionRead;
    store.restore(active).then((queue: RetainedQueue | undefined): void => {
      if (active() && queue !== undefined) {
        this.applyRetainedQueueSummary(queue);
      }
    });
  }

  private applyRetainedQueueSummary(queue: RetainedQueue): void {
    this.verifiedRetainedIds = queue.ids;
    this.retainedQueueCount = queue.ids.length;
    this.retainedQueueSkipped = queue.skipped;
    this.retainedQueueCorrupt = queue.corrupt;
  }

  private async playRetainedQueue(): Promise<void> {
    if (this.retainedQueueBusy || !this.pageAlive || !this.retentionVisible) {
      return;
    }
    this.retainedQueueBusy = true;
    const read: number = this.retentionRead;
    const active = (): boolean => this.pageAlive && this.retentionVisible;
    try {
      const queue: RetainedQueue | undefined = await QueueRetentionStore.instance().restore(active);
      if (!active() || queue === undefined) {
        return;
      }
      if (read === this.retentionRead) {
        this.retentionRead++;
        this.applyRetainedQueueSummary(queue);
      }
      if (queue.ids.length > 0 && !await LibraryPlayback.resumeQueue(this.getUIContext(), queue) && active()) {
        this.toast($r('app.string.queue_retention_restore_failed'));
      }
    } catch (err) {
      if (active()) {
        this.toast($r('app.string.queue_retention_restore_failed'));
      }
    } finally {
      if (this.pageAlive) {
        this.retainedQueueBusy = false;
      }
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

  private refresh(): void {
    // Private items are hidden at the data boundary of this page: list, search,
    // recent, continue-watching, favorites and playlist details all derive from
    // this filtered array (or skip private ids in playlistEntries()).
    const hadVisible: boolean = this.visibleEntries.length > 0;
    this.entries = this.privateMedia.visible(this.repo.items());
    this.readRetainedQueue(true);
    this.visibleLibraryIds = new Set<string>();
    for (let i = 0; i < this.entries.length; i++) {
      this.visibleLibraryIds.add(this.entries[i].id);
    }
    this.playlistsValue = this.repo.playlists();
    this.refreshLockedPlaylists();
    this.collectionsValue = this.repo.collections();
    if (this.activePlaylistId.length > 0) {
      const playlist: Playlist | undefined = this.repo.findPlaylist(this.activePlaylistId);
      if (playlist === undefined) {
        this.activePlaylistId = '';
        this.activePlaylistName = '';
      } else {
        this.activePlaylistName = playlist.name;
        this.playlistCompletionIndex = completionOverrideIndex(playlist.completionBehavior);
      }
    }
    if (this.activeCollectionId.length > 0) {
      const collection: Collection | undefined = this.repo.findCollection(this.activeCollectionId);
      if (collection === undefined) {
        this.activeCollectionId = '';
        this.activeCollectionName = '';
      } else {
        this.activeCollectionName = collection.name;
      }
    }
    const keptSelection: string[] = [];
    for (let i = 0; i < this.selectedIds.length; i++) {
      const selected: MediaEntry | undefined = this.repo.findEntry(this.selectedIds[i]);
      // A hidden/private item must not keep an actionable selection behind
      // the filtered library view.
      if (selected !== undefined && !selected.privateItem) {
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
    if (this.mode === 5) {
      this.visibleEntries = this.activeCollectionId.length > 0 ?
        this.collectionEntries(this.activeCollectionId) : [];
      this.syncPosterSource();
      return;
    }
    if (this.mode === 4) {
      if (this.activePlaylistId.length > 0) {
        let list: MediaEntry[] = this.playlistEntries();
        if (this.query.trim().length > 0) {
          const filtered: MediaEntry[] = [];
          for (let i = 0; i < list.length; i++) {
            if (matchesQuery(list[i], this.query)) {
              filtered.push(list[i]);
            }
          }
          list = filtered;
        }
        this.visibleEntries = list;
      } else {
        this.visibleEntries = [];
      }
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
    this.visibleEntries = sortEntries(list, this.sortMode);
    this.syncPosterSource();
  }

  /**
   * LazyForEach only re-diffs keys when its data source notifies. The poster
   * key includes the fields that change card content (favorite, missing,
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
    this.metadata.setLibraryVisible(visible);
    if (visible) {
      this.syncThumbnailViewport(false);
    }
  }

  private thumbnailViewportKind(): string {
    return this.mode === 4 ? 'playlist' : (this.mode === 5 ? 'collection' : this.viewMode);
  }

  private syncThumbnailViewport(moved: boolean): void {
    if (!this.pageAlive || !this.thumbnailAreaVisible || !this.libraryReady) {
      return;
    }
    const key: string = this.thumbnailViewportKind() + '|' + this.mode + '|' + this.activePlaylistId + '|' +
      this.activeCollectionId + '|' + this.sortMode + '|' + this.query;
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

  /** Count only entries that are visible (not private) for playlist cards. */
  private visiblePlaylistCount(playlist: Playlist): number {
    let count: number = 0;
    for (let i = 0; i < playlist.itemIds.length; i++) {
      if (this.visibleLibraryIds.has(playlist.itemIds[i])) {
        count++;
      }
    }
    return count;
  }

  /** Count only entries that are visible (not private) for collection cards. */
  private visibleCollectionCount(collection: Collection): number {
    let count: number = 0;
    for (let i = 0; i < collection.itemIds.length; i++) {
      if (this.visibleLibraryIds.has(collection.itemIds[i])) {
        count++;
      }
    }
    return count;
  }

  /**
   * L-10 privacy: collection detail resolves ids against the visible library,
   * so private entries never render (and private-only collections look empty).
   */
  private collectionEntries(collectionId: string): MediaEntry[] {
    const collection: Collection | undefined = this.repo.findCollection(collectionId);
    if (collection === undefined) {
      return [];
    }
    const resolved: MediaEntry[] = this.repo.entriesByIds(collection.itemIds);
    const result: MediaEntry[] = [];
    for (let i = 0; i < resolved.length; i++) {
      if (!resolved[i].privateItem && this.visibleLibraryIds.has(resolved[i].id)) {
        result.push(resolved[i]);
      }
    }
    return result;
  }

  private playlistEntries(): MediaEntry[] {
    const playlist: Playlist | undefined = this.repo.findPlaylist(this.activePlaylistId);
    if (playlist === undefined) {
      return [];
    }
    const resolved: MediaEntry[] = this.repo.entriesByIds(playlist.itemIds);
    const result: MediaEntry[] = [];
    for (let i = 0; i < resolved.length; i++) {
      if (!resolved[i].privateItem) {
        result.push(resolved[i]);
      }
    }
    return result;
  }

  private continueEntries(): MediaEntry[] {
    if (!this.settings.settings.continueWatching || this.mode !== 0 || this.activePlaylistId.length > 0) {
      return [];
    }
    const list: MediaEntry[] = [];
    for (let i = 0; i < this.entries.length; i++) {
      if (isContinueWatching(this.entries[i])) {
        list.push(this.entries[i]);
      }
    }
    const sorted: MediaEntry[] = sortEntries(list, SortMode.LAST_PLAYED);
    return sorted.slice(0, 6);
  }

  private cardKey(prefix: string, entry: MediaEntry): string {
    // Do not include positionMs: playback progress is written every 5 s and
    // would otherwise rebuild every card in the list. Progress is refreshed
    // once when the library page becomes visible again (visibilityEpoch).
    return prefix + entry.id + '|' + entry.thumbPath + '|' + entry.favorite + '|' +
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

  private inListDetail(): boolean {
    return this.activePlaylistId.length > 0 || this.activeCollectionId.length > 0;
  }

  private toggleSelection(entry: MediaEntry): void {
    if (this.inListDetail()) {
      return;
    }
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

  private async playEntry(entry: MediaEntry, list: MediaEntry[], persistentPlaylistId: string = ''): Promise<void> {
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
      const opened: boolean = persistentPlaylistId.length > 0 ?
        found && this.activePlaylistId === persistentPlaylistId &&
          await LibraryPlayback.launchPlaylist(this.getUIContext(), queue, entry, persistentPlaylistId) :
        await LibraryPlayback.launch(this.getUIContext(), queue, entry, '', (): boolean => this.pageAlive,
          entry.mediaType === MediaType.VIDEO && entry.playbackAlias.length === 0 && !entry.privateItem ?
            this.presentRootPlayback : undefined);
      if (!opened) {
        this.toast($r('app.string.toast_playback_failed'));
      }
    } catch (err) {
      this.toast(err instanceof NetworkConsentError ? $r('app.string.privacy_network_off') :
        $r('app.string.toast_playback_failed'));
    }
  }

  private toggleFavorite(entry: MediaEntry): void {
    this.repo.toggleFavorite(entry.id);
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
    if (error === ShareError.PRIVATE) {
      return $r('app.string.share_error_private');
    }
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

  private async markPrivateSelected(): Promise<void> {
    if (this.privateBusy) {
      return;
    }
    const ids: string[] = this.selectedIds.slice();
    if (ids.length === 0) {
      this.toast($r('app.string.toast_selected_none'));
      return;
    }
    this.privateBusy = true;
    try {
      const result: PrivateMediaChange = await this.privateMedia.setPrivate(ids, true);
      if (!this.pageAlive) {
        return;
      }
      if (!result.ok) {
        this.toast($r('app.string.library_save_failed'));
        return;
      }
      if (result.changed === 0) {
        this.toast($r('app.string.private_unchanged'));
      } else {
        this.toast($r('app.string.private_marked', result.changed));
      }
      if (this.selectedIds.length === 0) {
        this.exitSelection();
      }
    } finally {
      this.privateBusy = false;
    }
  }

  private refreshLockedPlaylists(): void {
    if (!PLAYLIST_PROTECTION_CONTROLS || this.playlistProtectionWindow === undefined) {
      return;
    }
    const request: number = ++this.playlistProtectionRead;
    this.repo.lockedPlaylistIds().then((ids: string[]): void => {
      if (this.pageAlive && request === this.playlistProtectionRead) {
        this.lockedPlaylistIds = ids;
      }
    }).catch((): void => {
      if (this.pageAlive && request === this.playlistProtectionRead) {
        this.lockedPlaylistIds = [];
      }
    });
  }

  private canUsePlaylistProtection(): boolean {
    return PLAYLIST_PROTECTION_CONTROLS && this.pageAlive && this.playlistProtectionVisible && this.mode === 4 &&
      this.playlistProtectionWindow?.isActive() === true && this.repo.playlistAuthorityReady() &&
      PrivacyLockService.instance().foregroundSession() >= 0;
  }

  private startPlaylistProtection(id: string, enroll: boolean): void {
    if (id.length === 0 || !this.canUsePlaylistProtection()) {
      return;
    }
    this.playlistProtectionEnroll = enroll;
    this.playlistProtectionId = id;
  }

  private openPlaylist(id: string): void {
    const playlist: Playlist | undefined = this.repo.findPlaylist(id);
    if (playlist === undefined) {
      return;
    }
    this.activePlaylistId = id;
    this.activePlaylistName = playlist.name;
    this.playlistCompletionIndex = completionOverrideIndex(playlist.completionBehavior);
    this.activeCollectionId = '';
    this.activeCollectionName = '';
    this.mode = 4;
    this.rebuildVisible();
  }

  private closePlaylist(): void {
    this.activePlaylistId = '';
    this.activePlaylistName = '';
    this.rebuildVisible();
  }

  private async setPlaylistCompletion(index: number): Promise<void> {
    const id: string = this.activePlaylistId;
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const active = (): boolean => this.pageAlive && this.mode === 4 && this.activePlaylistId === id &&
      id.length > 0 && session >= 0 && lock.foregroundSession() === session;
    if (this.playlistCompletionSaving || index < 0 || index > COMPLETION_BEHAVIORS.length || !active()) {
      return;
    }
    this.playlistCompletionSaving = true;
    try {
      const saved: boolean = await this.repo.setPlaylistCompletionBehavior(id,
        index === 0 ? undefined : COMPLETION_BEHAVIORS[index - 1], active);
      if (active()) {
        this.playlistCompletionIndex = completionOverrideIndex(this.repo.findPlaylist(id)?.completionBehavior);
        if (!saved) {
          this.toast($r('app.string.library_save_failed'));
        }
      }
    } finally {
      this.playlistCompletionSaving = false;
    }
  }

  private openCollection(id: string): void {
    const collection: Collection | undefined = this.repo.findCollection(id);
    if (collection === undefined) {
      return;
    }
    this.activeCollectionId = id;
    this.activeCollectionName = collection.name;
    this.activePlaylistId = '';
    this.activePlaylistName = '';
    this.mode = 5;
    this.rebuildVisible();
  }

  private closeCollection(): void {
    this.activeCollectionId = '';
    this.activeCollectionName = '';
    this.rebuildVisible();
  }

  private selectMode(index: number): void {
    this.mode = index;
    this.activePlaylistId = '';
    this.activePlaylistName = '';
    this.activeCollectionId = '';
    this.activeCollectionName = '';
    this.exitSelection();
    this.rebuildVisible();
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
      entry.thumbnailState + '|' + entry.favorite + '|' + entry.missing + '|' + entry.durationMs + '|' + entry.size + '|' +
      entry.completed + '|' + entry.title + '|' + entry.fileName + '|' +
      entry.year + '|' + entry.rating + '|' + entry.genre + '|' + entry.plot + '|' +
      (this.selectionMode ? 's1' : 's0') + (this.isSelected(entry.id) ? 'x1' : 'x0') + '|' +
      this.visibilityEpoch;
  }

  private headerCountText(): Resource {
    if (this.mode === 4 && this.activePlaylistId.length === 0) {
      return $r('app.string.playlist_count', this.playlistsValue.length);
    }
    if (this.mode === 5 && this.activeCollectionId.length === 0) {
      return $r('app.string.playlist_count', this.collectionsValue.length);
    }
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
          this.deleteSelected(ids);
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

  private confirmDeletePlaylist(): void {
    const id: string = this.activePlaylistId;
    AlertDialog.show({
      title: $r('app.string.playlist_delete_confirm_title'),
      message: $r('app.string.playlist_delete_confirm_body'),
      primaryButton: {
        value: $r('app.string.action_cancel'),
        action: (): void => {}
      },
      secondaryButton: {
        value: $r('app.string.action_delete'),
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.deleteSavedPlaylist(id);
        }
      }
    });
  }

  private async deleteSavedPlaylist(id: string): Promise<void> {
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const active = (): boolean => this.pageAlive && this.mode === 4 && this.activePlaylistId === id &&
      id.length > 0 && session >= 0 && lock.foregroundSession() === session;
    if (this.playlistWriteBusy || !active()) {
      return;
    }
    this.playlistWriteBusy = true;
    try {
      const deleted: boolean = await this.repo.deletePlaylist(id, active);
      if (active()) {
        if (deleted) {
          this.closePlaylist();
        } else {
          this.toast($r('app.string.library_save_failed'));
        }
      }
    } finally {
      this.playlistWriteBusy = false;
    }
  }

  private confirmDeleteCollection(): void {
    const id: string = this.activeCollectionId;
    AlertDialog.show({
      title: $r('app.string.collection_delete_confirm_title'),
      message: $r('app.string.collection_delete_confirm_body'),
      primaryButton: {
        value: $r('app.string.action_cancel'),
        action: (): void => {}
      },
      secondaryButton: {
        value: $r('app.string.action_delete'),
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.deleteCollection(id);
        }
      }
    });
  }

  private async deleteCollection(id: string): Promise<void> {
    if (this.collectionBusy) {
      return;
    }
    this.collectionBusy = true;
    try {
      const result: CollectionOpResult = await this.repo.deleteCollection(id);
      if (!this.pageAlive) {
        return;
      }
      if (!result.ok) {
        this.toast(this.collectionOpErrorText(result.error));
        return;
      }
      if (this.activeCollectionId === id) {
        this.activeCollectionId = '';
        this.activeCollectionName = '';
        this.mode = 5;
        this.rebuildVisible();
      }
    } finally {
      if (this.pageAlive) {
        this.collectionBusy = false;
      }
    }
  }

  private confirmRemoveFromActiveList(entry: MediaEntry): void {
    const playlistId: string = this.activePlaylistId;
    const collectionId: string = this.activeCollectionId;
    const fromCollection: boolean = collectionId.length > 0;
    AlertDialog.show({
      title: fromCollection ? $r('app.string.collection_remove') : $r('app.string.playlist_remove'),
      message: fromCollection ? $r('app.string.collection_remove_confirm_body') :
        $r('app.string.playlist_remove_confirm_body'),
      primaryButton: {
        value: $r('app.string.action_cancel'),
        action: (): void => {}
      },
      secondaryButton: {
        value: $r('app.string.action_delete'),
        fontColor: $r('app.color.danger'),
        action: (): void => {
          if (fromCollection) {
            this.removeFromCollection(collectionId, entry.id);
          } else {
            this.removeFromSavedPlaylist(playlistId, entry.id);
          }
        }
      }
    });
  }

  private async removeFromSavedPlaylist(playlistId: string, mediaId: string): Promise<void> {
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const active = (): boolean => this.pageAlive && this.mode === 4 && this.activePlaylistId === playlistId &&
      playlistId.length > 0 && session >= 0 && lock.foregroundSession() === session;
    if (this.playlistWriteBusy || !active()) {
      return;
    }
    this.playlistWriteBusy = true;
    try {
      const removed: boolean = await this.repo.removeFromPlaylist(playlistId, mediaId, active);
      if (!removed && active()) {
        this.toast($r('app.string.library_save_failed'));
      }
    } finally {
      this.playlistWriteBusy = false;
    }
  }

  private async removeFromCollection(collectionId: string, mediaId: string): Promise<void> {
    if (this.collectionBusy) {
      return;
    }
    this.collectionBusy = true;
    try {
      const result: CollectionOpResult = await this.repo.removeFromCollection(collectionId, mediaId);
      if (!this.pageAlive) {
        return;
      }
      if (!result.ok) {
        this.toast(this.collectionOpErrorText(result.error));
      }
    } finally {
      if (this.pageAlive) {
        this.collectionBusy = false;
      }
    }
  }

  private async moveCollectionItem(entry: MediaEntry, delta: number): Promise<void> {
    // ForEach may keep callbacks holding an older MediaEntry clone after a
    // refresh, so locate the current row by id rather than object identity.
    let index: number = -1;
    for (let i = 0; i < this.visibleEntries.length; i++) {
      if (this.visibleEntries[i].id === entry.id) {
        index = i;
        break;
      }
    }
    const target: number = index + delta;
    if (index < 0 || target < 0 || target >= this.visibleEntries.length) {
      return;
    }
    if (this.collectionBusy) {
      return;
    }
    this.collectionBusy = true;
    try {
      const result: CollectionOpResult = await this.repo.swapCollectionItems(this.activeCollectionId,
        entry.id, this.visibleEntries[target].id);
      if (!this.pageAlive) {
        return;
      }
      if (!result.ok) {
        this.toast(this.collectionOpErrorText(result.error));
      }
    } finally {
      if (this.pageAlive) {
        this.collectionBusy = false;
      }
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

  private resourceText(resource: Resource): string {
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      return context.resourceManager.getStringSync(resource.id);
    } catch (err) {
      return '';
    }
  }

  private playlistFileError(err: BusinessError): Resource {
    const key: string = err instanceof PlaylistFailure ? (err as PlaylistFailure).key : 'read';
    if (key === 'size') {
      return $r('app.string.playlist_import_size');
    }
    if (key === 'encoding') {
      return $r('app.string.playlist_import_encoding');
    }
    if (key === 'write') {
      return $r('app.string.playlist_export_write');
    }
    if (key === 'emptyExport') {
      return $r('app.string.export_empty');
    }
    if (key === 'picker') {
      return $r('app.string.playlist_export_picker');
    }
    return $r('app.string.playlist_import_failed');
  }

  private async importPlaylistFile(): Promise<void> {
    if (this.playlistFileBusy || this.playlistPreview !== undefined) {
      return;
    }
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.playlistFileBusy = true;
    try {
      const result: PlaylistImportResult | undefined = await this.playlistFiles.pickAndParse(context);
      if (result === undefined || !this.pageAlive) {
        return;
      }
      if (result.total === 0) {
        this.toast($r('app.string.playlist_import_empty'));
        return;
      }
      this.playlistPreview = result;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'playlist import failed code=%{public}d', e.code);
      if (this.pageAlive) {
        this.toast(this.playlistFileError(e));
      }
    } finally {
      this.playlistFileBusy = false;
    }
  }

  private finishPlaylistImport(result: PlaylistImportCommit): void {
    this.playlistPreview = undefined;
    this.mode = 4;
    this.closePlaylist();
    const unavailable: number = result.unavailableIds.length + result.copyFailures;
    this.toast(unavailable === 0 ? $r('app.string.playlist_import_added', result.added) :
      $r('app.string.playlist_import_partial', result.added, unavailable));
  }

  private playlistFileEntries(): MediaEntry[] {
    const result: MediaEntry[] = [];
    const playlist: Playlist | undefined = this.repo.findPlaylist(this.activePlaylistId);
    if (playlist === undefined) {
      return result;
    }
    const resolved: MediaEntry[] = this.repo.entriesByIds(playlist.itemIds);
    for (let i = 0; i < resolved.length; i++) {
      if (!resolved[i].privateItem) {
        result.push(resolved[i]);
      }
    }
    return result;
  }

  private showPlaylistExportDialog(): void {
    const id: string = this.activePlaylistId;
    this.showExportDialog($r('app.string.playlist_export_title'), this.activePlaylistName,
      this.playlistFileEntries(), $r('app.string.toast_playlist_exported'),
      (): string[] => this.repo.findPlaylist(id)?.itemIds ?? []);
  }

  private showCollectionExportDialog(): void {
    const id: string = this.activeCollectionId;
    this.showExportDialog($r('app.string.collection_export_title'), this.activeCollectionName,
      this.visibleEntries, $r('app.string.collection_exported'),
      (): string[] => this.repo.findCollection(id)?.itemIds ?? []);
  }

  private showFavoritesExportDialog(): void {
    this.showExportDialog($r('app.string.favorites_export_title'), this.resourceText($r('app.string.favorites')),
      this.favoriteEntries(), $r('app.string.favorites_exported'), (): string[] =>
        this.repo.rawItems().filter((entry: MediaEntry): boolean => entry.favorite)
          .map((entry: MediaEntry): string => entry.id));
  }

  private favoriteEntries(): MediaEntry[] {
    const result: MediaEntry[] = [];
    for (let i = 0; i < this.entries.length; i++) {
      if (this.entries[i].favorite) {
        result.push(this.entries[i]);
      }
    }
    return result;
  }

  /** L-13 export writer reused by playlists, collections and favorites. */
  private showExportDialog(title: Resource, name: string, entries: MediaEntry[],
    done: Resource, getMemberIds: () => string[]): void {
    if (this.playlistFileBusy) {
      return;
    }
    const available: MediaEntry[] = entries.filter(canUseInPlaylistFile);
    const hasLinks: boolean = entries.some((entry: MediaEntry): boolean =>
      !entry.privateItem && entry.playbackAlias.length > 0);
    if (available.length === 0) {
      this.toast(hasLinks ? $r('app.string.playlist_export_links_only') : $r('app.string.export_empty'));
      return;
    }
    AlertDialog.show({
      title: title,
      message: hasLinks ? $r('app.string.playlist_export_local_scope') : $r('app.string.playlist_export_body'),
      buttons: [
        {
          value: $r('app.string.action_cancel'),
          action: (): void => {}
        },
        {
          value: $r('app.string.playlist_export_pls'),
          action: (): void => {
            this.exportNamed(name, available, 'pls', done, getMemberIds);
          }
        },
        {
          value: $r('app.string.playlist_export_m3u8'),
          action: (): void => {
            this.exportNamed(name, available, 'm3u8', done, getMemberIds);
          }
        }
      ]
    });
  }

  private async exportNamed(name: string, entries: MediaEntry[], format: string,
    done: Resource, getMemberIds: () => string[]): Promise<void> {
    if (this.playlistFileBusy) {
      return;
    }
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.playlistFileBusy = true;
    try {
      const fileName: string | undefined = await this.playlistFiles.exportPlaylist(context,
        name, entries, format, getMemberIds);
      if (fileName !== undefined) {
        this.toast(done);
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'playlist export failed code=%{public}d', e.code);
      this.toast(this.playlistFileError(e));
    } finally {
      this.playlistFileBusy = false;
    }
  }

  private openCreateDialog(rename: boolean, thenAdd: boolean, forCollection: boolean = false): void {
    this.createToken++;
    this.playlistCreateMembers = [];
    this.addToken++;
    this.createRename = rename;
    this.createThenAdd = thenAdd;
    this.createCollection = forCollection;
    this.playlistName = rename ? (forCollection ? this.activeCollectionName : this.activePlaylistName) : '';
    this.showCreate = true;
    this.showAddTo = false;
    this.showAddToCollection = false;
  }

  private submitCreate(): void {
    const name: string = this.playlistName.trim();
    if (name.length === 0) {
      return;
    }
    if (this.createCollection) {
      this.submitCollectionCreate(name);
      return;
    }
    this.submitSavedPlaylist(name);
  }

  private async submitSavedPlaylist(name: string): Promise<void> {
    const token: number = this.createToken;
    const renaming: boolean = this.createRename;
    const id: string = this.activePlaylistId;
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const active = (): boolean => this.pageAlive && this.showCreate && this.createToken === token &&
      session >= 0 && lock.foregroundSession() === session &&
      (!renaming || (this.activePlaylistId === id && id.length > 0));
    if (this.playlistWriteBusy || !active()) {
      return;
    }
    this.playlistWriteBusy = true;
    try {
      if (renaming) {
        const updated: Playlist | undefined = await this.repo.renamePlaylist(id, name, active);
        if (!active()) {
          return;
        }
        if (updated === undefined) {
          this.toast($r('app.string.library_save_failed'));
          return;
        }
        this.activePlaylistName = updated.name;
      } else {
        if (this.playlistCreateToken !== token || this.playlistCreateName !== name) {
          this.playlistCreateToken = token;
          this.playlistCreateName = name;
          this.playlistCreateMembers = this.createThenAdd ? this.selectedIds.slice() : [];
        }
        const members: string[] = this.playlistCreateMembers;
        const created: PlaylistCreateResult | undefined = await this.repo.createPlaylist(name, members, active);
        if (!active()) {
          return;
        }
        if (created === undefined) {
          this.toast($r('app.string.library_save_failed'));
          return;
        }
        this.toast($r('app.string.toast_playlist_created'));
        if (members.length > 0) {
          this.toast($r('app.string.toast_added_count', created.added));
          this.exitSelection();
        }
      }
      this.showCreate = false;
      this.playlistName = '';
      this.createThenAdd = false;
      this.playlistCreateMembers = [];
    } finally {
      this.playlistWriteBusy = false;
    }
  }

  private async submitCollectionCreate(name: string): Promise<void> {
    if (this.collectionBusy) {
      return;
    }
    // Capture everything the request needs. The dialog can be cancelled and
    // reopened while the write is in flight; a late result must not mutate a
    // newer dialog's state or auto-open a collection behind another page.
    const token: number = this.createToken;
    const renaming: boolean = this.createRename;
    const thenAdd: boolean = this.createThenAdd;
    const collectionId: string = this.activeCollectionId;
    const selected: string[] = this.selectedIds.slice();
    this.collectionBusy = true;
    try {
      if (renaming) {
        const renamed: CollectionOpResult = await this.repo.renameCollection(collectionId, name);
        if (token !== this.createToken) {
          return;
        }
        if (!renamed.ok) {
          this.toast(this.collectionOpErrorText(renamed.error));
          return;
        }
        this.activeCollectionName = renamed.collection !== undefined ? renamed.collection.name : name;
        this.showCreate = false;
        this.playlistName = '';
        this.createCollection = false;
        return;
      }
      const result: CollectionOpResult = await this.repo.createCollection(name);
      if (!result.ok || result.collection === undefined) {
        if (token === this.createToken) {
          this.toast(this.collectionOpErrorText(result.error));
        }
        return;
      }
      const created: Collection = result.collection;
      if (thenAdd && selected.length > 0) {
        // "Create and add" is one submitted operation: finish the add even if
        // the dialog was cancelled/reopened while the create was writing. The
        // token only guards UI updates, never the business step.
        const added: CollectionOpResult = await this.repo.addToCollection(created.id, selected);
        if (token !== this.createToken) {
          return;
        }
        this.toast($r('app.string.collection_created'));
        this.toast(added.ok ? $r('app.string.toast_added_count', added.added) :
          this.collectionOpErrorText(added.error));
        if (added.ok) {
          this.exitSelection();
        }
      } else {
        if (token !== this.createToken) {
          return;
        }
        this.toast($r('app.string.collection_created'));
        if (this.mode === 5) {
          // Only auto-open if the user is still on the collections tab; an
          // async write must not yank them back from another tab.
          this.openCollection(created.id);
        }
      }
      if (token !== this.createToken) {
        return;
      }
      this.showCreate = false;
      this.playlistName = '';
      this.createThenAdd = false;
      this.createCollection = false;
    } finally {
      if (this.pageAlive) {
        this.collectionBusy = false;
      }
    }
  }

  private collectionOpErrorText(key: string): Resource {
    if (key === 'save') {
      return $r('app.string.collection_save_failed');
    }
    if (key === 'missing') {
      return $r('app.string.collection_action_failed');
    }
    if (key === 'busy') {
      return $r('app.string.collection_busy');
    }
    return this.collectionErrorText(key);
  }

  private collectionErrorText(key: string): Resource {
    if (key === 'duplicate') {
      return $r('app.string.collection_name_duplicate');
    }
    if (key === 'limit') {
      return $r('app.string.collection_limit');
    }
    if (key === 'missing') {
      return $r('app.string.collection_rename_failed');
    }
    return $r('app.string.collection_name_empty');
  }

  private async addSelectedToPlaylist(playlist: Playlist): Promise<void> {
    if (this.selectedIds.length === 0) {
      this.toast($r('app.string.toast_selected_none'));
      return;
    }
    const token: number = this.addToken;
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const active = (): boolean => this.pageAlive && this.showAddTo && this.addToken === token &&
      session >= 0 && lock.foregroundSession() === session;
    if (this.playlistWriteBusy || !active()) {
      return;
    }
    this.playlistWriteBusy = true;
    try {
      const added: number | undefined = await this.repo.addToPlaylist(playlist.id, this.selectedIds, active);
      if (!active()) {
        return;
      }
      if (added === undefined) {
        this.toast($r('app.string.library_save_failed'));
        return;
      }
      this.toast($r('app.string.toast_added_count', added));
      this.showAddTo = false;
      this.exitSelection();
    } finally {
      this.playlistWriteBusy = false;
    }
  }

  private async addSelectedToCollection(collection: Collection): Promise<void> {
    if (this.selectedIds.length === 0) {
      this.toast($r('app.string.toast_selected_none'));
      return;
    }
    if (this.collectionBusy) {
      return;
    }
    const token: number = this.addToken;
    const selected: string[] = this.selectedIds.slice();
    this.collectionBusy = true;
    try {
      const added: CollectionOpResult = await this.repo.addToCollection(collection.id, selected);
      if (token !== this.addToken) {
        return;
      }
      this.toast(added.ok ? $r('app.string.toast_added_count', added.added) :
        this.collectionOpErrorText(added.error));
      if (added.ok && this.showAddToCollection) {
        this.showAddToCollection = false;
        this.exitSelection();
      }
    } finally {
      if (this.pageAlive) {
        this.collectionBusy = false;
      }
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
            Text(this.headerCountText())
              .fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')
          Text($r('app.string.library_subtitle'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Button($r('app.string.action_import'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .backgroundColor($r('app.color.accent'))
          .fontColor($r('app.color.surface'))
          .onClick((): void => {
            this.onOpenFiles();
          })
      }
      .width('100%')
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
        Text(this.sortLabel())
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .height(44)
          .padding({ left: 10, right: 10 })
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.chip_background'))
          .borderRadius($r('app.float.radius_s'))
          .bindMenu(this.sortMenu())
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
        if (!this.selectionMode && this.mode !== 4 && this.mode !== 5 && this.entries.length > 0) {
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
      this.chip($r('app.string.filter_all'), 0)
      this.chip($r('app.string.filter_recent'), 1)
      this.chip($r('app.string.filter_continue'), 2)
      this.chip($r('app.string.filter_favorites'), 3)
      this.chip($r('app.string.filter_playlists'), 4)
      this.chip($r('app.string.filter_collections'), 5)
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
  private emptyState(title: Resource, body: Resource, action: EmptyAction = EmptyAction.IMPORT) {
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
      if (action === EmptyAction.IMPORT) {
        Button($r('app.string.action_import'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .margin({ top: 8 })
          .onClick((): void => {
            this.onOpenFiles();
          })
      } else if (action === EmptyAction.NEW_PLAYLIST) {
        Button($r('app.string.playlist_new'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .margin({ top: 8 })
          .onClick((): void => {
            this.openCreateDialog(false, false);
          })
      } else if (action === EmptyAction.NEW_COLLECTION) {
        Button($r('app.string.collection_new'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .margin({ top: 8 })
          .onClick((): void => {
            this.openCreateDialog(false, false, true);
          })
      }
    }
    .width('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .layoutWeight(1)
  }

  @Builder
  private mediaCard(entry: MediaEntry, grid: boolean, showRemove: boolean, persistentPlaylistId: string = '') {
    MediaCard({
      entry: entry,
      grid: grid,
      selected: this.isSelected(entry.id),
      selectionMode: this.selectionMode && !this.inListDetail(),
      showRemove: showRemove,
      removeCollection: this.activeCollectionId.length > 0,
      onOpen: (item: MediaEntry): void => {
        this.playEntry(item, this.visibleEntries, persistentPlaylistId);
      },
      onLongPress: (item: MediaEntry): void => {
        this.toggleSelection(item);
      },
      onToggleFavorite: (item: MediaEntry): void => {
        this.toggleFavorite(item);
      },
      onRemove: (item: MediaEntry): void => {
        this.confirmRemoveFromActiveList(item);
      }
    })
  }

  @Builder
  private continueSection() {
    if (this.continueEntries().length > 0) {
      Column({ space: 6 }) {
        Text($r('app.string.continue_watching'))
          .fontSize($r('app.float.body_font_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
          .padding({ left: 16 })
        Scroll() {
          Row({ space: 12 }) {
            ForEach(this.continueEntries(), (entry: MediaEntry) => {
              Column() {
                this.mediaCard(entry, true, false)
              }
              .width(180)
            }, (entry: MediaEntry): string => this.cardKey('continue-', entry))
          }
          .width('100%')
          .justifyContent(FlexAlign.Start)
          .padding({ left: 16, right: 16 })
        }
        .width('100%')
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .margin({ bottom: 10 })
    }
  }

  @Builder
  private posterCard(entry: MediaEntry, row: number) {
    PosterCard({
      entry: entry,
      selected: this.isSelected(entry.id),
      selectionMode: this.selectionMode && !this.inListDetail(),
      animateEntrance: this.posterEnterWindow,
      entranceRow: row,
      reduceMotion: this.reduceMotion || this.performanceTier === PerformanceTier.LOW,
      onOpen: (item: MediaEntry): void => {
        this.playEntry(item, this.visibleEntries);
      },
      onLongPress: (item: MediaEntry): void => {
        this.toggleSelection(item);
      },
      onToggleFavorite: (item: MediaEntry): void => {
        this.toggleFavorite(item);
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
  private posterEmptyState(title: Resource, body: Resource, action: EmptyAction = EmptyAction.IMPORT) {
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
        if (action === EmptyAction.IMPORT) {
          Button($r('app.string.action_import'))
            .height(44)
            .fontSize($r('app.float.caption_font_size'))
            .margin({ top: 8 })
            .onClick((): void => {
              this.onOpenFiles();
            })
        } else if (action === EmptyAction.NEW_PLAYLIST) {
          Button($r('app.string.playlist_new'))
            .height(44)
            .fontSize($r('app.float.caption_font_size'))
            .margin({ top: 8 })
            .onClick((): void => {
              this.openCreateDialog(false, false);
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
    if (this.mode === 2) {
      return 3;
    }
    if (this.mode === 3) {
      return 4;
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
        this.posterEmptyState($r('app.string.empty_recent_title'), $r('app.string.empty_recent_body'))
      } else {
        this.emptyState($r('app.string.empty_recent_title'), $r('app.string.empty_recent_body'))
      }
    } else if (spec === 3) {
      if (poster) {
        this.posterEmptyState($r('app.string.empty_continue_title'), $r('app.string.empty_continue_body'))
      } else {
        this.emptyState($r('app.string.empty_continue_title'), $r('app.string.empty_continue_body'))
      }
    } else if (spec === 4) {
      if (poster) {
        this.posterEmptyState($r('app.string.empty_favorites_title'), $r('app.string.empty_favorites_body'))
      } else {
        this.emptyState($r('app.string.empty_favorites_title'), $r('app.string.empty_favorites_body'))
      }
    } else if (poster) {
      this.posterEmptyState($r('app.string.search_empty_title'), $r('app.string.search_empty_body'))
    } else {
      this.emptyState($r('app.string.search_empty_title'), $r('app.string.search_empty_body'))
    }
  }

  @Builder
  private mediaArea() {
    Column() {
      if (this.mode === 3 && !this.selectionMode && this.visibleEntries.length > 0) {
        Row() {
          Text($r('app.string.playlist_export'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.accent'))
            .height(44)
            .padding({ left: 8, right: 8 })
            .textAlign(TextAlign.Center)
            .enabled(!this.playlistFileBusy)
            .onClick((): void => {
              this.showFavoritesExportDialog();
            })
        }
        .width('100%')
        .padding({ left: 8, right: 16 })
        .justifyContent(FlexAlign.End)
      }
      this.continueSection()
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
          ForEach(this.visibleEntries, (entry: MediaEntry) => {
            GridItem() {
              this.mediaCard(entry, true, false)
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
                this.mediaCard(entry, false, false)
              }
            }, (entry: MediaEntry): string => this.cardKey('list-', entry))
          } else {
            ForEach(this.visibleEntries, (entry: MediaEntry) => {
              ListItem() {
                this.mediaCard(entry, false, false)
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
  private playlistCard(playlist: Playlist) {
    Column({ space: 6 }) {
      Row()
        .width(30)
        .height(4)
        .borderRadius(2)
        .backgroundColor($r('app.color.accent'))
      Text(playlist.name)
        .fontSize($r('app.float.body_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text($r('app.string.playlist_count', this.visiblePlaylistCount(playlist)))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
      Text(formatDate(playlist.updatedAt))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
    .alignItems(HorizontalAlign.Start)
    .onClick((): void => {
      this.openPlaylist(playlist.id);
    })
  }

  @Builder
  private playlistsArea() {
    Column() {
      Row({ space: 8 }) {
        Text($r('app.string.playlists'))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Button($r('app.string.playlist_import'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .enabled(!this.playlistFileBusy)
          .onClick((): void => {
            this.importPlaylistFile();
          })
        if (this.playlistsValue.length > 0 || this.lockedPlaylistIds.length > 0) {
          Button($r('app.string.playlist_new'))
            .height(44)
            .fontSize($r('app.float.caption_font_size'))
            .onClick((): void => {
              this.openCreateDialog(false, false);
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 8 })
      if (this.playlistsValue.length === 0 && this.lockedPlaylistIds.length === 0) {
        this.emptyState($r('app.string.playlist_empty_title'), $r('app.string.playlist_empty_body'),
          EmptyAction.NEW_PLAYLIST)
      } else {
        Grid() {
          ForEach(this.playlistsValue, (playlist: Playlist) => {
            GridItem() {
              this.playlistCard(playlist)
            }
          }, (playlist: Playlist): string => 'playlist-' + playlist.id)
          ForEach(this.lockedPlaylistIds, (id: string) => {
            GridItem() {
              Button($r('app.string.playlist_lock_card'))
                .width('100%')
                .height(68)
                .onClick((): void => this.startPlaylistProtection(id, false))
            }
          }, (id: string): string => 'locked-' + id)
        }
        .columnsTemplate(this.gridTemplate())
        .columnsGap(12)
        .rowsGap(12)
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 16 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private collectionCard(collection: Collection) {
    Column({ space: 6 }) {
      Row()
        .width(30)
        .height(4)
        .borderRadius(2)
        .backgroundColor($r('app.color.accent'))
      Text(collection.name)
        .fontSize($r('app.float.body_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text($r('app.string.playlist_count', this.visibleCollectionCount(collection)))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
      Text(formatDate(collection.updatedAt))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
    .alignItems(HorizontalAlign.Start)
    .onClick((): void => {
      this.openCollection(collection.id);
    })
  }

  @Builder
  private collectionsArea() {
    Column() {
      Row({ space: 8 }) {
        Text($r('app.string.collections'))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        if (this.collectionsValue.length > 0) {
          Button($r('app.string.collection_new'))
            .height(44)
            .fontSize($r('app.float.caption_font_size'))
            .onClick((): void => {
              this.openCreateDialog(false, false, true);
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 8 })
      if (this.collectionsValue.length === 0) {
        this.emptyState($r('app.string.collection_empty_title'), $r('app.string.collection_empty_body'),
          EmptyAction.NEW_COLLECTION)
      } else {
        Grid() {
          ForEach(this.collectionsValue, (collection: Collection) => {
            GridItem() {
              this.collectionCard(collection)
            }
          }, (collection: Collection): string => 'collection-' + collection.id + '|' + collection.name +
            '|' + this.visibleCollectionCount(collection).toString() + '|' + collection.updatedAt.toString())
        }
        .columnsTemplate(this.gridTemplate())
        .columnsGap(12)
        .rowsGap(12)
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 16 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private collectionItem(entry: MediaEntry, index: number) {
    Row({ space: 6 }) {
      Column() {
        this.mediaCard(entry, false, true)
      }
      .layoutWeight(1)
      Column({ space: 4 }) {
        Text('↑')
          .fontSize(20)
          .fontColor($r('app.color.text_secondary'))
          .width(36)
          .height(44)
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.chip_background'))
          .borderRadius($r('app.float.radius_s'))
          .opacity(index > 0 ? 1 : 0.3)
          .enabled(index > 0)
          .accessibilityText($r('app.string.collection_move_up'))
          .onClick((): void => {
            this.moveCollectionItem(entry, -1);
          })
        Text('↓')
          .fontSize(20)
          .fontColor($r('app.color.text_secondary'))
          .width(36)
          .height(44)
          .textAlign(TextAlign.Center)
          .backgroundColor($r('app.color.chip_background'))
          .borderRadius($r('app.float.radius_s'))
          .opacity(index + 1 < this.visibleEntries.length ? 1 : 0.3)
          .enabled(index + 1 < this.visibleEntries.length)
          .accessibilityText($r('app.string.collection_move_down'))
          .onClick((): void => {
            this.moveCollectionItem(entry, 1);
          })
      }
      .width(36)
    }
    .width('100%')
  }

  @Builder
  private collectionDetail() {
    Column() {
      Row({ space: 8 }) {
        Text('‹')
          .fontSize(28)
          .fontColor($r('app.color.text_primary'))
          .width(44)
          .height(44)
          .textAlign(TextAlign.Center)
          .accessibilityText($r('app.string.action_back'))
          .onClick((): void => {
            this.closeCollection();
          })
        Column({ space: 2 }) {
          Text(this.activeCollectionName)
            .fontSize($r('app.float.h2_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text($r('app.string.library_count', this.visibleEntries.length))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text($r('app.string.playlist_export'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.accent'))
          .height(44)
          .padding({ left: 8, right: 8 })
          .textAlign(TextAlign.Center)
          .enabled(!this.playlistFileBusy)
          .onClick((): void => {
            this.showCollectionExportDialog();
          })
        Text($r('app.string.action_rename'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.accent'))
          .height(44)
          .padding({ left: 8, right: 8 })
          .textAlign(TextAlign.Center)
          .onClick((): void => {
            this.openCreateDialog(true, false, true);
          })
        Text($r('app.string.action_delete'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.danger'))
          .height(44)
          .padding({ left: 8, right: 8 })
          .textAlign(TextAlign.Center)
          .onClick((): void => {
            this.confirmDeleteCollection();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: 4 })
      if (this.visibleEntries.length > 0) {
        Button($r('app.string.action_play'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .margin({ left: 16, right: 16, bottom: 8 })
          .onClick((): void => {
            const first: MediaEntry = this.visibleEntries[0];
            this.playEntry(first, this.visibleEntries);
          })
      }
      if (this.visibleEntries.length === 0) {
        // Do not distinguish "truly empty" from "all members are private":
        // doing so would reveal that hidden items belong to this collection.
        this.emptyState($r('app.string.collection_empty_title'), $r('app.string.collection_detail_empty'),
          EmptyAction.NONE)
      } else {
        List({ space: 8 }) {
          ForEach(this.visibleEntries, (entry: MediaEntry, index: number) => {
            ListItem() {
              this.collectionItem(entry, index)
            }
          }, (entry: MediaEntry): string => this.cardKey('col-', entry))
        }
        .onScrollIndex((first: number, last: number): void => this.onThumbnailScroll('collection', first, last))
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 16 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  private playlistDetail() {
    Column() {
      Row({ space: 8 }) {
        Text('‹')
          .fontSize(28)
          .fontColor($r('app.color.text_primary'))
          .width(44)
          .height(44)
          .textAlign(TextAlign.Center)
          .accessibilityText($r('app.string.action_back'))
          .onClick((): void => {
            this.closePlaylist();
          })
        Column({ space: 2 }) {
          Text(this.activePlaylistName)
            .fontSize($r('app.float.h2_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text($r('app.string.library_count', this.visibleEntries.length))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text($r('app.string.playlist_export'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.accent'))
          .height(44)
          .padding({ left: 8, right: 8 })
          .textAlign(TextAlign.Center)
          .enabled(!this.playlistFileBusy)
          .onClick((): void => {
            this.showPlaylistExportDialog();
          })
        Text($r('app.string.action_rename'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.accent'))
          .height(44)
          .padding({ left: 8, right: 8 })
          .textAlign(TextAlign.Center)
          .onClick((): void => {
            this.openCreateDialog(true, false);
          })
        Text($r('app.string.action_delete'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.danger'))
          .height(44)
          .padding({ left: 8, right: 8 })
          .textAlign(TextAlign.Center)
          .onClick((): void => {
            this.confirmDeletePlaylist();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: 4 })
      Row({ space: 8 }) {
        if (PLAYLIST_PROTECTION_CONTROLS && this.playlistProtectionWindow !== undefined &&
          this.repo.playlistAuthorityReady()) {
          Button($r('app.string.playlist_lock_enable'))
            .height(44)
            .onClick((): void => this.startPlaylistProtection(this.activePlaylistId, true))
        }
        Text($r('app.string.playback_completion_playlist'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Select(completionOverrideOptions($r('app.string.playback_completion_playlist_inherit')))
          .selected(this.playlistCompletionIndex)
          .value(completionOverrideLabel(this.playlistCompletionIndex,
            $r('app.string.playback_completion_playlist_inherit')))
          .height(44)
          .enabled(!this.playlistCompletionSaving)
          .accessibilityText($r('app.string.playback_completion_playlist'))
          .onSelect((index: number): void => { this.setPlaylistCompletion(index); })
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 8 })
      if (this.visibleEntries.length > 0) {
        Button($r('app.string.action_play'))
          .height(44)
          .fontSize($r('app.float.caption_font_size'))
          .margin({ left: 16, right: 16, bottom: 8 })
          .onClick((): void => {
            const first: MediaEntry = this.visibleEntries[0];
            this.playEntry(first, this.visibleEntries, this.activePlaylistId);
          })
      }
      if (this.visibleEntries.length === 0) {
        this.emptyState($r('app.string.playlist_empty_title'), $r('app.string.playlist_detail_empty'),
          EmptyAction.NONE)
      } else {
        List({ space: 8 }) {
          ForEach(this.visibleEntries, (entry: MediaEntry) => {
            ListItem() {
              this.mediaCard(entry, false, true, this.activePlaylistId)
            }
          }, (entry: MediaEntry): string => this.cardKey('pl-' + this.activePlaylistId + '-', entry))
        }
        .onScrollIndex((first: number, last: number): void => this.onThumbnailScroll('playlist', first, last))
        .layoutWeight(1)
        .padding({ left: 16, right: 16, bottom: 16 })
        .scrollBar(BarState.Off)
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
          Button($r('app.string.action_private'))
            .height(44)
            .fontSize($r('app.float.micro_font_size'))
            .padding({ left: 10, right: 10 })
            .enabled(!this.privateBusy)
            .onClick((): void => {
              this.markPrivateSelected();
            })
          Button($r('app.string.selection_add_playlist'))
            .height(44)
            .fontSize($r('app.float.micro_font_size'))
            .padding({ left: 10, right: 10 })
            .onClick((): void => {
              this.showAddTo = true;
            })
          Button($r('app.string.selection_add_collection'))
            .height(44)
            .fontSize($r('app.float.micro_font_size'))
            .padding({ left: 10, right: 10 })
            .onClick((): void => {
              this.addToken++;
              this.showAddToCollection = true;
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
  private createOverlay() {
    Column() {
      Column({ space: 12 }) {
        Text(this.createCollection ?
          (this.createRename ? $r('app.string.collection_rename') : $r('app.string.collection_new')) :
          (this.createRename ? $r('app.string.action_rename') : $r('app.string.playlist_new')))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        TextInput({ text: this.playlistName,
          placeholder: this.createCollection ? $r('app.string.collection_name_hint') :
            $r('app.string.playlist_name_hint') })
          .height(44)
          .backgroundColor($r('app.color.input_background'))
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_tertiary'))
          .onChange((value: string): void => {
            this.playlistName = value;
          })
        Row({ space: 8 }) {
          Button($r('app.string.action_cancel'))
            .height(44)
            .layoutWeight(1)
            .backgroundColor($r('app.color.chip_background'))
            .fontColor($r('app.color.text_primary'))
            .onClick((): void => {
              this.createToken++;
              this.showCreate = false;
              this.playlistName = '';
              this.createThenAdd = false;
              this.createCollection = false;
            })
          Button(this.createRename ? $r('app.string.action_confirm') : $r('app.string.action_create'))
            .height(44)
            .layoutWeight(1)
            .onClick((): void => {
              this.submitCreate();
            })
        }
        .width('100%')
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
  private addOverlay() {
    Column() {
      Column({ space: 10 }) {
        Text($r('app.string.add_to_playlist_title'))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        if (this.playlistsValue.length === 0) {
          Text($r('app.string.add_to_playlist_empty'))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
          Button($r('app.string.playlist_new'))
            .height(44)
            .onClick((): void => {
              this.openCreateDialog(false, true);
            })
        } else {
          List({ space: 4 }) {
            ForEach(this.playlistsValue, (playlist: Playlist) => {
              ListItem() {
                Row() {
                  Column({ space: 2 }) {
                    Text(playlist.name)
                      .fontSize($r('app.float.body_font_size'))
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text($r('app.string.playlist_count', this.visiblePlaylistCount(playlist)))
                      .fontSize($r('app.float.micro_font_size'))
                      .fontColor($r('app.color.text_secondary'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Text($r('app.string.add_to_playlist_confirm'))
                    .fontSize($r('app.float.caption_font_size'))
                    .fontColor($r('app.color.accent'))
                    .height(44)
                    .padding({ left: 10, right: 10 })
                    .textAlign(TextAlign.Center)
                }
                .width('100%')
                .padding({ left: 12, right: 8 })
                .borderRadius($r('app.float.radius_s'))
                .onClick((): void => {
                  this.addSelectedToPlaylist(playlist);
                })
              }
            }, (playlist: Playlist): string => 'add-' + playlist.id)
          }
          .width('100%')
          .height(220)
          .scrollBar(BarState.Off)
          Button($r('app.string.action_cancel'))
            .height(44)
            .width('100%')
            .backgroundColor($r('app.color.chip_background'))
            .fontColor($r('app.color.text_primary'))
            .onClick((): void => {
              this.showAddTo = false;
            })
        }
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
  private addCollectionOverlay() {
    Column() {
      Column({ space: 10 }) {
        Text($r('app.string.add_to_collection_title'))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        if (this.collectionsValue.length === 0) {
          Text($r('app.string.add_to_collection_empty'))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
          Button($r('app.string.collection_new'))
            .height(44)
            .onClick((): void => {
              this.openCreateDialog(false, true, true);
            })
        } else {
          List({ space: 4 }) {
            ForEach(this.collectionsValue, (collection: Collection) => {
              ListItem() {
                Row() {
                  Column({ space: 2 }) {
                    Text(collection.name)
                      .fontSize($r('app.float.body_font_size'))
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text($r('app.string.playlist_count', this.visibleCollectionCount(collection)))
                      .fontSize($r('app.float.micro_font_size'))
                      .fontColor($r('app.color.text_secondary'))
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Text($r('app.string.add_to_collection_confirm'))
                    .fontSize($r('app.float.caption_font_size'))
                    .fontColor($r('app.color.accent'))
                    .height(44)
                    .padding({ left: 10, right: 10 })
                    .textAlign(TextAlign.Center)
                }
                .width('100%')
                .padding({ left: 12, right: 8 })
                .borderRadius($r('app.float.radius_s'))
                .onClick((): void => {
                  this.addSelectedToCollection(collection);
                })
              }
            }, (collection: Collection): string => 'add-col-' + collection.id + '|' + collection.name +
              '|' + this.visibleCollectionCount(collection).toString() + '|' + collection.updatedAt.toString())
          }
          .width('100%')
          .height(220)
          .scrollBar(BarState.Off)
          Button($r('app.string.action_cancel'))
            .height(44)
            .width('100%')
            .backgroundColor($r('app.color.chip_background'))
            .fontColor($r('app.color.text_primary'))
            .onClick((): void => {
              this.addToken++;
              this.showAddToCollection = false;
            })
        }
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
  private retainedQueueSection() {
    Column({ space: 4 }) {
      if (this.retainedQueueCorrupt) {
        Text($r('app.string.queue_retention_corrupt'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
      if (this.retainedQueueCount > 0) {
        Row({ space: 8 }) {
          Text($r('app.string.queue_retention_saved_count', this.retainedQueueCount))
            .layoutWeight(1)
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
          Button($r('app.string.queue_retention_play_saved'), { type: ButtonType.Capsule })
            .height(44)
            .enabled(!this.retainedQueueBusy)
            .onClick((): void => { this.playRetainedQueue(); })
        }
        .width('100%')
      }
      if (this.retainedQueueSkipped > 0) {
        Text($r('app.string.queue_retention_skipped', this.retainedQueueSkipped))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
    }
    .width('100%')
    .padding({ top: 6, bottom: 6, left: 16, right: 16 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private libraryContent() {
    Stack() {
      Column() {
        this.header()
        if (!this.selectionMode && !this.inListDetail() &&
          (this.retainedQueueCount > 0 || this.retainedQueueSkipped > 0 || this.retainedQueueCorrupt)) {
          this.retainedQueueSection()
        }
        this.filterChips()
        if (this.mode === 5) {
          if (this.activeCollectionId.length > 0) {
            this.collectionDetail()
          } else {
            this.collectionsArea()
          }
        } else if (this.mode === 4) {
          if (this.activePlaylistId.length > 0) {
            this.playlistDetail()
          } else {
            this.playlistsArea()
          }
        } else {
          this.mediaArea()
        }
        if (this.selectionMode && !this.inListDetail() && this.mode !== 4 && this.mode !== 5) {
          this.selectionBar()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
      .opacity(this.contentOpacity)
      if (this.showCreate) {
        this.createOverlay()
      }
      if (this.showAddTo) {
        this.addOverlay()
      }
      if (this.showAddToCollection) {
        this.addCollectionOverlay()
      }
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
      if (this.playlistProtectionId.length > 0) {
        PlaylistLockPanel({
          playlistId: this.playlistProtectionId,
          enroll: this.playlistProtectionEnroll,
          windowCurrent: (): boolean => this.playlistProtectionId.length > 0 && this.canUsePlaylistProtection(),
          onClose: this.dismissPlaylistProtection
        })
      } else if (this.playlistPreview !== undefined) {
        PlaylistImportPreview({
          preview: this.playlistPreview,
          onCancel: (): void => { this.playlistPreview = undefined; },
          onImported: (result: PlaylistImportCommit): void => this.finishPlaylistImport(result)
        })
      } else if (this.tmdbBatchIds.length > 0) {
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
      this.playlistProtectionVisible = isVisible && currentRatio > 0.5;
      if (!this.playlistProtectionVisible && this.playlistProtectionId.length > 0) {
        this.dismissPlaylistProtection();
      }
      if (!isVisible) {
        this.retentionVisible = false;
        this.retentionRead++;
        this.showThumbnailArea(false);
        this.tmdbEntryId = '';
        this.tmdbBatchIds = [];
        this.playlistPreview = undefined;
      }
      if (isVisible && currentRatio > 0.5) {
        this.retentionVisible = true;
        this.refreshRetainedQueue();
        if (this.playlistPreview === undefined && this.tmdbBatchIds.length === 0) {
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
