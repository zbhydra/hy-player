import { allowsTmdbMatch, LibraryRepository, MediaEntry } from '../../data/LibraryRepository';
import {
  runTmdbBatch, TmdbBatchItem, tmdbBatchItems, TmdbBatchProgress, TmdbBatchStage, TmdbBatchStatus
} from './TmdbBatch';
import { movieBaseName, TmdbMovie } from './TmdbMovie';
import { tmdbErrorText, TmdbMatchPanel } from './TmdbPanels';
import { TmdbOperation, TmdbService } from './TmdbService';

class TmdbBatchRows implements IDataSource {
  private items: TmdbBatchItem[] = [];
  private listeners: Set<DataChangeListener> = new Set<DataChangeListener>();

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): TmdbBatchItem {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    this.listeners.add(listener);
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    this.listeners.delete(listener);
  }

  setItems(items: TmdbBatchItem[]): void {
    this.items = items;
    this.listeners.forEach((listener: DataChangeListener): void => listener.onDataReloaded());
  }

  changed(item: TmdbBatchItem): void {
    item.revision++;
    this.listeners.forEach((listener: DataChangeListener): void => listener.onDataChange(item.index));
  }
}

@Component
export struct TmdbBatchPanel {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @Prop entryIds: string[] = [];
  onClose: () => void = (): void => {};
  @State private pendingCount: number = 0;
  @State private matchCount: number = 0;
  @State private checkedCount: number = 0;
  @State private stage: TmdbBatchStage | undefined = undefined;
  @State private stopping: boolean = false;
  @State private processed: number = 0;
  @State private total: number = 0;
  @State private feedback: Resource | string = '';
  @State private saveResult: Resource | string = '';
  @State private editing: number = -1;
  private rows: TmdbBatchRows = new TmdbBatchRows();
  private items: TmdbBatchItem[] = [];
  private ids: string[] = [];
  private active: boolean = false;
  private operation: TmdbOperation | undefined = undefined;
  private repo: LibraryRepository = LibraryRepository.instance();
  private libraryListener: () => void = (): void => this.checkAvailability();

  aboutToAppear(): void {
    this.active = true;
    this.items = tmdbBatchItems(this.repo.entriesByIds(this.entryIds));
    this.ids = this.items.map((item: TmdbBatchItem): string => item.id);
    this.updateCounts();
    this.rows.setItems(this.items);
    this.repo.addListener(this.libraryListener);
  }

  aboutToDisappear(): void {
    this.active = false;
    this.operation?.cancel();
    this.repo.removeListener(this.libraryListener);
  }

  private checkAvailability(): void {
    const current: Map<string, string> = new Map<string, string>();
    for (const entry of this.repo.entriesByIds(this.ids)) {
      if (allowsTmdbMatch(entry)) {
        current.set(entry.id, movieBaseName(entry.fileName));
      }
    }
    let changed: boolean = false;
    for (const item of this.items) {
      if (item.status !== TmdbBatchStatus.UNAVAILABLE && current.get(item.id) !== item.fileName) {
        if (this.editing === item.index) {
          this.editing = -1;
        }
        item.withdraw();
        this.rows.changed(item);
        changed = true;
      }
    }
    if (changed) {
      this.updateCounts();
    }
  }

  private updateCounts(): void {
    this.pendingCount = this.items.filter((item: TmdbBatchItem): boolean =>
      item.status === TmdbBatchStatus.PENDING).length;
    this.matchCount = this.items.filter((item: TmdbBatchItem): boolean =>
      item.status === TmdbBatchStatus.READY).length;
    this.checkedCount = this.items.filter((item: TmdbBatchItem): boolean => item.checked).length;
  }

  private isBusy(): boolean {
    return this.stage !== undefined;
  }

  private setChecked(item: TmdbBatchItem, checked: boolean): void {
    if (!this.isBusy() && item.status === TmdbBatchStatus.READY && item.checked !== checked) {
      item.checked = checked;
      this.checkedCount += checked ? 1 : -1;
      this.rows.changed(item);
    }
  }

  private toggleAll(): void {
    const checked: boolean = this.checkedCount < this.matchCount;
    for (const item of this.items) {
      this.setChecked(item, checked);
    }
  }

  private choose(item: TmdbBatchItem): void {
    if (!this.isBusy() && item.status !== TmdbBatchStatus.UNAVAILABLE) {
      this.editing = item.index;
    }
  }

  private useMatch(movie: TmdbMovie): void {
    const item: TmdbBatchItem | undefined = this.items[this.editing];
    this.editing = -1;
    if (item !== undefined && item.status !== TmdbBatchStatus.UNAVAILABLE) {
      item.setMatch(movie, true);
      this.updateCounts();
      this.rows.changed(item);
    }
  }

  private stop(): void {
    this.stopping = true;
    this.operation?.cancel();
  }

  private async run(stage: TmdbBatchStage): Promise<void> {
    if (!this.active || this.isBusy()) {
      return;
    }
    this.checkAvailability();
    const items: TmdbBatchItem[] = this.items.filter((item: TmdbBatchItem): boolean =>
      stage === TmdbBatchStage.SEARCH ? item.status === TmdbBatchStatus.PENDING :
        (item.status === TmdbBatchStatus.READY && item.checked));
    if (items.length === 0) {
      return;
    }
    const operation: TmdbOperation = TmdbService.instance().startOperation();
    this.stage = stage;
    this.operation = operation;
    this.processed = 0;
    this.total = items.length;
    this.feedback = '';
    if (stage === TmdbBatchStage.APPLY) {
      this.saveResult = '';
    }
    const isOpen = (): boolean => this.active && this.operation === operation;
    try {
      const progress: TmdbBatchProgress = await runTmdbBatch(stage, items, operation, isOpen,
        (item: TmdbBatchItem, current: TmdbBatchProgress): void => {
          this.processed = current.processed;
          this.rows.changed(item);
        });
      if (isOpen()) {
        if (stage === TmdbBatchStage.APPLY) {
          this.saveResult = $r('app.string.tmdb_batch_result', progress.saved, progress.failed);
        }
        if (operation.isCancelled()) {
          this.feedback = $r('app.string.tmdb_batch_stopped');
        } else if (progress.blockedBy !== undefined) {
          this.feedback = tmdbErrorText(progress.blockedBy);
        }
      }
    } finally {
      if (isOpen()) {
        this.operation = undefined;
        this.stage = undefined;
        this.stopping = false;
        this.updateCounts();
      }
    }
  }

  private itemStatus(item: TmdbBatchItem): Resource | string {
    if (item.error !== undefined) {
      return tmdbErrorText(item.error);
    }
    switch (item.status) {
      case TmdbBatchStatus.PENDING:
        return $r('app.string.tmdb_batch_pending');
      case TmdbBatchStatus.CHOOSE:
        return $r('app.string.tmdb_batch_needs_review');
      case TmdbBatchStatus.NO_MATCH:
        return $r('app.string.tmdb_no_matches');
      case TmdbBatchStatus.SAVED:
        return $r('app.string.tmdb_saved');
      case TmdbBatchStatus.SAVED_WITHOUT_POSTER:
        return $r('app.string.tmdb_saved_without_poster');
      default:
        return '';
    }
  }

  @Builder
  private progressSummary() {
    if (this.stage !== undefined) {
      Text(this.stage === TmdbBatchStage.SEARCH ?
        $r('app.string.tmdb_batch_search_progress', this.processed, this.total) :
        $r('app.string.tmdb_batch_apply_progress', this.processed, this.total))
        .width('100%')
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_primary'))
      Progress({ value: this.processed, total: this.total, type: ProgressType.Linear })
        .width('100%')
        .color($r('app.color.accent'))
    } else if (this.pendingCount > 0) {
      Text($r('app.string.tmdb_batch_search_note'))
        .width('100%')
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
    }
    if (!this.isBusy() && this.matchCount > 0) {
      Text($r('app.string.tmdb_batch_review'))
        .width('100%')
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
      Button(this.checkedCount === this.matchCount ? $r('app.string.tmdb_batch_clear_all') :
        $r('app.string.tmdb_batch_check_all'))
        .constraintSize({ minHeight: 44 })
        .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
        .fontColor($r('app.color.text_primary'))
        .onClick((): void => this.toggleAll())
    }
    if (this.saveResult !== '') {
      Text(this.saveResult)
        .width('100%')
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_primary'))
    }
    if (this.feedback !== '') {
      Text(this.feedback)
        .width('100%')
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .accessibilityLevel('yes')
    }
  }

  @Builder
  private itemRow(item: TmdbBatchItem) {
    Row({ space: 8 }) {
      if (item.status === TmdbBatchStatus.READY) {
        Checkbox({ name: item.id })
          .select(item.checked)
          .selectedColor($r('app.color.accent'))
          .width(32)
          .height(44)
          .enabled(!this.isBusy())
          .accessibilityText(item.fileName)
          .onChange((checked: boolean): void => this.setChecked(item, checked))
      }
      Column({ space: 4 }) {
        if (item.status !== TmdbBatchStatus.UNAVAILABLE) {
          Text(item.fileName)
            .width('100%')
            .fontSize($r('app.float.body_font_size'))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (item.status === TmdbBatchStatus.PENDING) {
          Text(item.terms.year.length > 0 ?
            $r('app.string.tmdb_result_title', item.terms.title, Number(item.terms.year)) : item.terms.title)
            .width('100%')
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_primary'))
        }
        if (item.match !== undefined) {
          Text(item.match.year > 0 ?
            $r('app.string.tmdb_result_title', item.match.title, item.match.year) : item.match.title)
            .width('100%')
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_primary'))
        }
        if (this.itemStatus(item) !== '') {
          Text(this.itemStatus(item))
            .width('100%')
            .fontSize($r('app.float.caption_font_size'))
            .fontColor(item.error !== undefined ? $r('app.color.danger') : $r('app.color.text_secondary'))
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (item.status === TmdbBatchStatus.READY || item.status === TmdbBatchStatus.CHOOSE ||
        item.status === TmdbBatchStatus.NO_MATCH || (item.status === TmdbBatchStatus.PENDING && item.error !== undefined)) {
        Button(item.status === TmdbBatchStatus.READY ? $r('app.string.tmdb_batch_change') :
          $r('app.string.tmdb_batch_choose'))
          .constraintSize({ minHeight: 44 })
          .fontSize($r('app.float.caption_font_size'))
          .backgroundColor(this.amoled ? $r('app.color.amoled_overlay_card') : $r('app.color.overlay_card'))
          .fontColor($r('app.color.text_primary'))
          .enabled(!this.isBusy())
          .onClick((): void => this.choose(item))
      }
    }
    .width('100%')
    .padding(10)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private actionRow() {
    if (this.isBusy()) {
      Button(this.stopping ? $r('app.string.tmdb_batch_stopping') : $r('app.string.tmdb_batch_stop'))
        .width('100%')
        .constraintSize({ minHeight: 44 })
        .enabled(!this.stopping)
        .onClick((): void => this.stop())
    } else {
      Row({ space: 8 }) {
        Button($r('app.string.action_close'))
          .layoutWeight(1)
          .constraintSize({ minHeight: 44 })
          .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
          .fontColor($r('app.color.text_primary'))
          .defaultFocus(true)
          .onClick(this.onClose)
        if (this.pendingCount > 0) {
          Button($r('app.string.tmdb_batch_search_count', this.pendingCount))
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .onClick((): void => { this.run(TmdbBatchStage.SEARCH); })
        }
        if (this.matchCount > 0) {
          Button($r('app.string.tmdb_batch_apply_count', this.checkedCount))
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .enabled(this.checkedCount > 0)
            .onClick((): void => { this.run(TmdbBatchStage.APPLY); })
        }
      }
      .width('100%')
    }
  }

  build() {
    Stack() {
      Column({ space: 8 }) {
        Text($r('app.string.tmdb_batch_title'))
          .width('100%')
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        this.progressSummary()
        if (this.rows.totalCount() > 0) {
          List({ space: 6 }) {
            LazyForEach(this.rows, (item: TmdbBatchItem): void => {
              ListItem() {
                this.itemRow(item)
              }
            }, (item: TmdbBatchItem): string => item.id + ':' + item.revision.toString())
          }
          .width('100%')
          .layoutWeight(1)
          .cachedCount(4)
          .scrollBar(BarState.Auto)
        } else {
          Text($r('app.string.tmdb_batch_none'))
            .width('100%')
            .layoutWeight(1)
            .fontSize($r('app.float.body_font_size'))
            .fontColor($r('app.color.text_secondary'))
        }
        this.actionRow()
      }
      .width('100%')
      .height('100%')
      .constraintSize({ maxWidth: 720 })
      .padding(16)
      .enabled(this.editing < 0)
      .accessibilityLevel(this.editing < 0 ? 'auto' : 'no-hide-descendants')
      if (this.editing >= 0) {
        TmdbMatchPanel({
          entryId: this.items[this.editing].id,
          chooseOnly: true,
          initialMatch: this.items[this.editing].match,
          onClose: (): void => { this.editing = -1; },
          onChosen: (movie: TmdbMovie): void => this.useMatch(movie)
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
