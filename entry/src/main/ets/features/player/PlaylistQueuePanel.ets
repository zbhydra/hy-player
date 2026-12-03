import { LibraryRepository, MediaEntry, MediaType, Playlist } from '../../data/LibraryRepository';
import { PlaylistOrder } from '../../core/player/PlaylistShuffle';
import { PlaylistQueueSnapshot } from '../../engine/PlayerController';
import { isPlayable, matchesQuery } from '../library/Formatters';
import { PlayerColors, PlayerSizes } from './PlayerUiTokens';

class QueueRow {
  id: string = '';
  title: string = '';
  subtitle: string = '';
  missing: boolean = false;
  current: boolean = false;
  previousId: string = '';
  nextId: string = '';
  renderVersion: number = 0;

  sameContent(other: QueueRow): boolean {
    return this.id === other.id && this.title === other.title && this.subtitle === other.subtitle &&
      this.missing === other.missing && this.current === other.current && this.previousId === other.previousId &&
      this.nextId === other.nextId;
  }
}

class QueueView {
  currentTitle: string = '';
  nextTitle: string = '';
  rows: QueueRow[] = [];
}

function buildQueueView(snapshot: PlaylistQueueSnapshot, entries: MediaEntry[], query: string,
  videoLabel: string, audioLabel: string): QueueView {
  const visible: Map<string, MediaEntry> = new Map<string, MediaEntry>();
  for (const entry of entries) {
    if (!entry.privateItem && isPlayable(entry)) {
      visible.set(entry.id, entry);
    }
  }
  const view: QueueView = new QueueView();
  const clean: string = query.trim().toLowerCase();
  const currentIndex: number = snapshot.ids.indexOf(snapshot.currentId);
  const shuffleNext: string | undefined = snapshot.shuffleNextIds.find((id: string): boolean => {
    const entry: MediaEntry | undefined = visible.get(id);
    return entry !== undefined && !entry.missing;
  });
  for (let index: number = 0; index < snapshot.ids.length; index++) {
    const entry: MediaEntry | undefined = visible.get(snapshot.ids[index]);
    if (entry === undefined) {
      continue;
    }
    const title: string = entry.title.length > 0 ? entry.title : entry.fileName;
    if (index === currentIndex) {
      view.currentTitle = title;
    } else if (snapshot.order === PlaylistOrder.SHUFFLE ? entry.id === shuffleNext :
      index > currentIndex && view.nextTitle.length === 0 && !entry.missing) {
      view.nextTitle = title;
    }
    const label: string = entry.mediaType === MediaType.VIDEO ? videoLabel : audioLabel;
    const tags: string = entry.genre.length > 0 ? label + ' · ' + entry.genre : label;
    if (!matchesQuery(entry, clean) && !tags.toLowerCase().includes(clean)) {
      continue;
    }
    const row: QueueRow = new QueueRow();
    row.id = entry.id;
    row.title = title;
    row.subtitle = entry.fileName.length > 0 && entry.fileName !== title ? entry.fileName + ' · ' + tags : tags;
    row.missing = entry.missing;
    row.current = index === currentIndex;
    if (view.rows.length > 0) {
      const previous: QueueRow = view.rows[view.rows.length - 1];
      previous.nextId = row.id;
      row.previousId = previous.id;
    }
    view.rows.push(row);
  }
  return view;
}

class QueueRows implements IDataSource {
  private items: QueueRow[] = [];
  private listeners: Set<DataChangeListener> = new Set<DataChangeListener>();
  private version: number = 0;

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): QueueRow {
    return this.items[index];
  }

  get generation(): number {
    return this.version;
  }

  ids(): string[] {
    return this.items.map((row: QueueRow): string => row.id);
  }

  moveWithoutNotify(from: number, to: number): void {
    const moved: QueueRow = this.items.splice(from, 1)[0];
    this.items.splice(to, 0, moved);
    this.version++;
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.add(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners.delete(listener);
  }

  setItems(items: QueueRow[], reload: boolean = false): void {
    const previousById: Map<string, QueueRow> = new Map<string, QueueRow>();
    for (const row of this.items) {
      previousById.set(row.id, row);
    }
    const nextVersion: number = this.version + 1;
    let changed: boolean = items.length !== this.items.length;
    for (let index: number = 0; index < items.length; index++) {
      const previous: QueueRow | undefined = previousById.get(items[index].id);
      changed = changed || this.items[index]?.id !== items[index].id;
      if (previous !== undefined && items[index].sameContent(previous)) {
        items[index] = previous;
      } else {
        items[index].renderVersion = nextVersion;
        changed = true;
      }
    }
    if (changed || reload) {
      this.version = nextVersion;
      this.items = items;
      this.listeners.forEach((listener: DataChangeListener): void => listener.onDataReloaded());
    }
  }
}

@Component
export struct PlaylistQueuePanel {
  @Prop @Watch('refresh') snapshot: PlaylistQueueSnapshot = new PlaylistQueueSnapshot();
  @Prop switching: boolean = false;
  onSelect: (id: string, revision: number) => void = (id: string, revision: number): void => {};
  onEdit: (id: string, neighborId: string, revision: number, byDrag?: boolean) => boolean =
    (id: string, neighborId: string, revision: number, byDrag?: boolean): boolean => false;
  onRemove: (ids: string[], revision: number) => void = (ids: string[], revision: number): void => {};
  onClear: (revision: number) => void = (revision: number): void => {};
  onDeduplicate: (revision: number) => void = (revision: number): void => {};
  onAddToPlaylist: (id: string, ids: string[], revision: number) => void =
    (id: string, ids: string[], revision: number): void => {};
  onOrder: (order: PlaylistOrder, revision: number) => void = (order: PlaylistOrder, revision: number): void => {};
  onSearchFocus: (focused: boolean) => void = (focused: boolean): void => {};
  @State private searchText: string = '';
  @State private rowCount: number = 0;
  @State private currentTitle: string = '';
  @State private nextTitle: string = '';
  @State private query: string = '';
  @State private selecting: boolean = false;
  @State private selectedIds: Set<string> = new Set<string>();
  @State private choosingPlaylist: boolean = false;
  @State private playlists: Playlist[] = [];
  private draggedId: string = '';
  private dragRevision: number = -1;
  private dragGeneration: number = -1;
  private searchTimer: number = -1;
  private videoLabel: string = '';
  private audioLabel: string = '';
  private readonly repo: LibraryRepository = LibraryRepository.instance();
  private readonly rows: QueueRows = new QueueRows();
  private readonly libraryListener: () => void = (): void => this.refresh();

  aboutToAppear(): void {
    try {
      const resources = this.getUIContext().getHostContext()?.resourceManager;
      this.videoLabel = resources?.getStringSync($r('app.string.type_video').id) ?? '';
      this.audioLabel = resources?.getStringSync($r('app.string.type_audio').id) ?? '';
    } catch (_) {
      this.videoLabel = '';
      this.audioLabel = '';
    }
    this.repo.addListener(this.libraryListener);
    this.refresh();
  }

  aboutToDisappear(): void {
    this.repo.removeListener(this.libraryListener);
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    this.onSearchFocus(false);
  }

  private refresh(): void {
    this.updateRows(false);
  }

  private updateRows(reload: boolean): void {
    const view: QueueView = buildQueueView(this.snapshot, this.repo.rawItems(), this.query,
      this.videoLabel, this.audioLabel);
    this.currentTitle = view.currentTitle;
    this.nextTitle = view.nextTitle;
    this.rowCount = view.rows.length;
    this.rows.setItems(view.rows, reload);
    if (this.selectedIds.size > 0) {
      const kept: string[] = this.rows.ids().filter((id: string): boolean => this.selectedIds.has(id));
      if (kept.length !== this.selectedIds.size) {
        this.selectedIds = new Set<string>(kept);
      }
    }
    if (this.selectedIds.size === 0) {
      this.choosingPlaylist = false;
    }
  }

  private canDrag(): boolean {
    return this.rowCount > 1 && !this.selecting && !this.switching && this.query === this.searchText;
  }

  private startDrag(index: number): void {
    const row: QueueRow | undefined = this.rows.getData(index);
    this.draggedId = this.canDrag() ? row?.id ?? '' : '';
    this.dragRevision = this.snapshot.revision;
    this.dragGeneration = this.rows.generation;
  }

  private moveRows(from: number, to: number): void {
    const draggedId: string = this.draggedId;
    this.draggedId = '';
    if (draggedId.length === 0 || !this.canDrag() ||
      this.dragRevision !== this.snapshot.revision || this.dragGeneration !== this.rows.generation ||
      from === to || this.rows.getData(from)?.id !== draggedId) {
      this.updateRows(true);
      return;
    }
    const neighbor: QueueRow | undefined = this.rows.getData(to);
    if (neighbor === undefined) {
      this.updateRows(true);
      return;
    }
    this.rows.moveWithoutNotify(from, to);
    if (!this.onEdit(draggedId, neighbor.id, this.dragRevision, true)) {
      this.updateRows(true);
    }
  }

  private toggleSelection(): void {
    this.selecting = !this.selecting;
    this.selectedIds = new Set<string>();
    this.choosingPlaylist = false;
  }

  private selectRow(id: string, checked: boolean): void {
    if (!this.selecting || this.switching || this.selectedIds.has(id) === checked) {
      return;
    }
    const selection: Set<string> = new Set<string>(this.selectedIds);
    if (checked) {
      selection.add(id);
    } else {
      selection.delete(id);
    }
    this.selectedIds = selection;
    if (selection.size === 0) {
      this.choosingPlaylist = false;
    }
  }

  private selectedRows(): string[] {
    return this.rows.ids().filter((id: string): boolean => this.selectedIds.has(id));
  }

  private choosePlaylist(): void {
    this.playlists = this.repo.playlists();
    this.choosingPlaylist = true;
  }

  private addSelection(index: number): void {
    const target: Playlist | undefined = this.playlists[index];
    if (target !== undefined && this.selecting && !this.switching) {
      this.onAddToPlaylist(target.id, this.selectedRows(), this.snapshot.revision);
      this.choosingPlaylist = false;
    }
  }

  private search(value: string): void {
    this.searchText = value;
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
    }
    this.searchTimer = setTimeout((): void => {
      this.searchTimer = -1;
      this.query = this.searchText;
      this.refresh();
    }, 180);
  }

  @Builder
  private orderButton(label: Resource, order: PlaylistOrder) {
    Button(label, { type: ButtonType.Normal })
      .height(PlayerSizes.TOUCH_TARGET)
      .layoutWeight(1)
      .fontSize(13)
      .fontColor(PlayerColors.TEXT_PRIMARY)
      .borderRadius(12)
      .backgroundColor(this.snapshot.order === order ? PlayerColors.SURFACE_CHIP_ACTIVE : PlayerColors.SURFACE_CHIP)
      .accessibilitySelected(this.snapshot.order === order)
      .onClick((): void => this.onOrder(order, this.snapshot.revision))
  }

  @Builder
  private editButton(symbol: string, label: Resource, enabled: boolean, action: () => void) {
    Button(symbol, { type: ButtonType.Normal })
      .width(PlayerSizes.TOUCH_TARGET)
      .height(PlayerSizes.TOUCH_TARGET)
      .fontSize(18)
      .fontColor(enabled ? PlayerColors.TEXT_PRIMARY : PlayerColors.TEXT_DISABLED)
      .backgroundColor(Color.Transparent)
      .enabled(enabled)
      .accessibilityText(label)
      .onClick(action)
  }

  @Builder
  private rowBody(row: QueueRow) {
    Row() {
      if (this.selecting) {
        Checkbox({ name: row.id })
          .select(this.selectedIds.has(row.id))
          .enabled(!this.switching)
          .accessibilityText($r('app.string.player_queue_select_item', row.title))
          .onChange((checked: boolean): void => this.selectRow(row.id, checked))
      }
      Button({ type: ButtonType.Normal }) {
        Column({ space: 2 }) {
          Text(row.title)
            .fontSize(15)
            .fontColor(row.current ? PlayerColors.ACCENT : PlayerColors.TEXT_PRIMARY)
            .fontWeight(row.current ? FontWeight.Medium : FontWeight.Regular)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(row.missing ? $r('app.string.player_queue_missing', row.subtitle) : row.subtitle)
            .fontSize(11)
            .fontColor(PlayerColors.TEXT_SECONDARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
      .padding({ left: 10, right: 8, top: 8, bottom: 8 })
      .height(56)
      .layoutWeight(1)
      .backgroundColor(Color.Transparent)
      .enabled(!this.switching && (this.selecting || (!row.current && !row.missing)))
      .onClick((): void => {
        if (this.selecting) {
          this.selectRow(row.id, !this.selectedIds.has(row.id));
        } else {
          this.onSelect(row.id, this.snapshot.revision);
        }
      })
      if (!this.selecting) {
        if (!row.current) {
          this.editButton('↑', $r('app.string.player_queue_up', row.title), row.previousId.length > 0,
            (): void => { this.onEdit(row.id, row.previousId, this.snapshot.revision); })
          this.editButton('↓', $r('app.string.player_queue_down', row.title), row.nextId.length > 0,
            (): void => { this.onEdit(row.id, row.nextId, this.snapshot.revision); })
        }
        this.editButton('×', $r('app.string.player_queue_remove', row.title), !row.current || !this.switching,
          (): void => { this.onEdit(row.id, '', this.snapshot.revision); })
      }
    }
    .width('100%')
    .backgroundColor(row.current ? PlayerColors.SURFACE_CHIP_ACTIVE : PlayerColors.SURFACE_CHIP)
    .borderRadius(12)
  }

  @Builder
  private queueActions() {
    Scroll() {
      Row({ space: 8 }) {
        Button(this.selecting ? $r('app.string.action_done') :
          $r('app.string.player_queue_select'))
          .height(PlayerSizes.TOUCH_TARGET)
          .fontSize(13)
          .enabled(this.selecting || (this.rowCount > 0 && !this.switching))
          .onClick((): void => this.toggleSelection())
        if (this.selecting) {
          Text($r('app.string.player_queue_selected', this.selectedIds.size))
            .fontSize(13)
            .fontColor(PlayerColors.TEXT_SECONDARY)
          Button($r('app.string.player_queue_select_results'))
            .height(PlayerSizes.TOUCH_TARGET)
            .fontSize(13)
            .enabled(this.rowCount > 0 && !this.switching)
            .onClick((): void => { this.selectedIds = new Set<string>(this.rows.ids()); })
          Button($r('app.string.player_queue_remove_selected'))
            .height(PlayerSizes.TOUCH_TARGET)
            .fontSize(13)
            .enabled(this.selectedIds.size > 0 && !this.switching)
            .onClick((): void => this.onRemove(this.selectedRows(), this.snapshot.revision))
          Button($r('app.string.selection_add_playlist'))
            .height(PlayerSizes.TOUCH_TARGET)
            .fontSize(13)
            .enabled(this.selectedIds.size > 0 && !this.switching)
            .onClick((): void => this.choosePlaylist())
        } else {
          Button($r('app.string.player_queue_remove_duplicates'))
            .height(PlayerSizes.TOUCH_TARGET)
            .fontSize(13)
            .enabled(this.snapshot.ids.length > 1 && !this.switching)
            .onClick((): void => this.onDeduplicate(this.snapshot.revision))
          Button($r('app.string.player_queue_clear'))
            .height(PlayerSizes.TOUCH_TARGET)
            .fontSize(13)
            .enabled(this.snapshot.ids.length > 0 && !this.switching)
            .onClick((): void => this.onClear(this.snapshot.revision))
        }
      }
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
    .height(PlayerSizes.TOUCH_TARGET)
  }

  build() {
    Column({ space: 6 }) {
      if (this.currentTitle.length > 0) {
        Text($r('app.string.player_queue_current', this.currentTitle))
          .fontSize(14)
          .fontColor(PlayerColors.ACCENT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      if (this.nextTitle.length > 0) {
        Text($r('app.string.player_queue_next', this.nextTitle))
          .fontSize(13)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      Row({ space: 8 }) {
        this.orderButton($r('app.string.player_queue_sequential'), PlaylistOrder.SEQUENTIAL)
        this.orderButton($r('app.string.player_queue_shuffle'), PlaylistOrder.SHUFFLE)
      }
      .width('100%')
      this.queueActions()
      if (this.choosingPlaylist) {
        if (this.playlists.length > 0) {
          Select(this.playlists.map((playlist: Playlist): SelectOption => ({ value: playlist.name })))
            .value($r('app.string.add_to_playlist_title'))
            .height(PlayerSizes.TOUCH_TARGET)
            .onSelect((index: number): void => this.addSelection(index))
        } else {
          Text($r('app.string.add_to_playlist_empty'))
            .fontColor(PlayerColors.TEXT_SECONDARY)
        }
      }
      Search({ value: this.searchText, placeholder: $r('app.string.player_queue_search') })
        .height(PlayerSizes.TOUCH_TARGET)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .placeholderColor(PlayerColors.TEXT_TERTIARY)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .onChange((value: string): void => this.search(value))
        .onFocus((): void => this.onSearchFocus(true))
        .onBlur((): void => this.onSearchFocus(false))
        .accessibilityText($r('app.string.player_queue_search'))
      if (this.rowCount === 0) {
        Text(this.query.length > 0 ? $r('app.string.search_empty_title') : $r('app.string.player_queue_empty'))
          .fontSize(14)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .layoutWeight(1)
          .width('100%')
          .textAlign(TextAlign.Center)
      } else {
        List({ space: 4 }) {
          LazyForEach(this.rows, (row: QueueRow): void => {
            ListItem() {
              this.rowBody(row)
            }
          }, (row: QueueRow): string => row.id + ':' + row.renderVersion)
            .onMove(this.canDrag() ? (from: number, to: number): void => this.moveRows(from, to) : undefined, {
              onDragStart: (index: number): void => this.startDrag(index)
            })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.None)
      }
    }
    .height('100%')
    .width('100%')
    .padding({ top: 4, bottom: 8 })
  }
}
