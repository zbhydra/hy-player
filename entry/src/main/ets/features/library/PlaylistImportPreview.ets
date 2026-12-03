import { common } from '@kit.AbilityKit';
import { LibraryRepository, MediaEntry, MediaType, PlaylistImportCommit } from '../../data/LibraryRepository';
import { formatDuration, mediaTypeFromName } from './Formatters';
import { ImportService } from './ImportService';
import { PlaylistImportResult } from './PlaylistFileService';
import { PlaylistFolderEntry, PlaylistFolderPreview, PlaylistLocalFile, PlaylistMediaFolder } from './PlaylistMediaFolder';
import { pickPlaylistMediaFiles, playlistDocumentRelativePath, PlaylistPickedFile } from './PlaylistMediaFiles';
import { PosterDataSource } from './components/PosterDataSource';

@Component
export struct PlaylistImportPreview {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @Prop preview: PlaylistImportResult = new PlaylistImportResult();
  @State private selected: Set<string> = new Set<string>();
  @State private available: number = 0;
  @State private saving: boolean = false;
  @State private choosingFolder: boolean = false;
  @State private choosingFiles: boolean = false;
  @State private copying: boolean = false;
  @State private stopping: boolean = false;
  @State private folderName: string = '';
  @State private folderMissing: number = 0;
  @State private folderRejected: number = 0;
  @State private fileMode: boolean = false;
  @State private fileReady: Set<string> = new Set<string>();
  @State private fileNames: Map<string, string> = new Map<string, string>();
  @State private copyProgress: number = 0;
  @State private copyTotal: number = 0;
  @State private feedback: Resource | string = '';
  onCancel: () => void = (): void => {};
  onImported: (result: PlaylistImportCommit) => void = (): void => {};

  private repo: LibraryRepository = LibraryRepository.instance();
  private rows: PosterDataSource = new PosterDataSource();
  private entries: MediaEntry[] = [];
  private initialIds: string[] = [];
  private links: Map<string, MediaEntry> = new Map<string, MediaEntry>();
  private unavailable: Set<string> = new Set<string>();
  private folderEntries: PlaylistFolderEntry[] = [];
  private pickedFiles: Map<string, PlaylistPickedFile> = new Map<string, PlaylistPickedFile>();
  private fileLibraryIds: Map<string, string> = new Map<string, string>();
  private supportsFolder: boolean = PlaylistMediaFolder.supported();
  private active: boolean = false;
  private libraryListener: () => void = (): void => this.refreshRows();

  aboutToAppear(): void {
    this.active = true;
    this.initialIds = this.preview.entries.map((entry: MediaEntry) => entry.id);
    for (const entry of this.preview.entries) {
      if (entry.playbackAlias.length > 0) {
        this.links.set(entry.id, entry);
      }
    }
    this.refreshRows();
    this.selectLibraryMatches();
    this.repo.addListener(this.libraryListener);
  }

  aboutToDisappear(): void {
    this.active = false;
    this.repo.removeListener(this.libraryListener);
  }

  private refreshRows(): void {
    if (this.fileMode) {
      this.refreshFileRows();
      return;
    }
    if (this.folderName.length > 0) {
      return;
    }
    const library: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    for (const entry of this.repo.entriesByIds(this.initialIds)) {
      if (this.repo.canImportPlaylistEntry(entry)) {
        library.set(entry.id, entry);
      }
    }
    const entries: MediaEntry[] = [];
    for (const id of this.initialIds) {
      const entry: MediaEntry | undefined = library.get(id) ?? this.links.get(id);
      if (entry !== undefined && !this.unavailable.has(id)) {
        entries.push(entry);
      }
    }
    this.entries = entries;
    const visible: Set<string> = new Set<string>(this.entries.map((entry: MediaEntry) => entry.id));
    this.selected = new Set<string>(Array.from(this.selected).filter((id: string) => visible.has(id)));
    this.available = this.entries.length;
    this.rows.setItems(this.entries);
  }

  private selectAll(): void {
    if (this.fileMode) {
      this.selected = new Set<string>(this.fileReady);
      return;
    }
    this.selected = new Set<string>(this.entries.map((entry: MediaEntry) => entry.id));
  }

  private selectLibraryMatches(): void {
    this.selected = new Set<string>(this.entries.filter((entry: MediaEntry): boolean => entry.playbackAlias.length === 0)
      .map((entry: MediaEntry): string => entry.id));
  }

  private toggleAll(): void {
    if (this.busy()) {
      return;
    }
    this.feedback = '';
    if (this.selected.size === this.available) {
      this.selected = new Set<string>();
    } else {
      this.selectAll();
    }
  }

  private setSelected(id: string, checked: boolean): void {
    if (this.busy() || this.selected.has(id) === checked || (this.fileMode && !this.fileReady.has(id))) {
      return;
    }
    const updated: Set<string> = new Set<string>(this.selected);
    if (checked) {
      updated.add(id);
    } else {
      updated.delete(id);
    }
    this.selected = updated;
    this.feedback = '';
  }

  private busy(): boolean {
    return this.saving || this.copying || this.choosingFolder || this.choosingFiles;
  }

  private cancel(): void {
    if (this.choosingFolder || this.choosingFiles || this.copying) {
      this.stopping = true;
    } else {
      this.onCancel();
    }
  }

  private async chooseFolder(): Promise<void> {
    if (this.busy()) {
      return;
    }
    this.choosingFolder = true;
    this.stopping = false;
    this.feedback = '';
    const isActive = (): boolean => this.active && !this.stopping;
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const folder: PlaylistMediaFolder | undefined = await PlaylistMediaFolder.pick(context, isActive);
      if (folder === undefined || !isActive()) {
        return;
      }
      const result: PlaylistFolderPreview = await folder.preview(this.preview.relativePaths, isActive);
      if (!isActive()) {
        return;
      }
      this.clearFileLinks();
      this.folderEntries = result.entries;
      this.folderName = result.rootName;
      this.folderMissing = result.unavailable;
      this.folderRejected = this.preview.total - this.preview.relativePaths.length -
        this.preview.relativeDuplicates - this.preview.network + result.rejected;
      this.entries = result.entries.map((source: PlaylistFolderEntry): MediaEntry => {
        const display: MediaEntry = new MediaEntry();
        display.id = source.relativePath;
        display.title = source.relativePath;
        display.fileName = source.name;
        display.mediaType = mediaTypeFromName(source.name);
        return display;
      });
      this.selected = new Set<string>();
      this.available = this.entries.length;
      this.rows.setItems(this.entries);
    } catch (err) {
      if (isActive()) {
        this.feedback = $r('app.string.playlist_import_folder_unavailable');
      }
    } finally {
      if (this.active) {
        this.choosingFolder = false;
        this.stopping = false;
      }
    }
  }

  private useLibraryMatches(): void {
    this.clearFileLinks();
    this.folderEntries = [];
    this.folderName = '';
    this.feedback = '';
    this.refreshRows();
    this.selectLibraryMatches();
  }

  private clearFileLinks(): void {
    this.fileMode = false;
    this.pickedFiles.clear();
    this.fileLibraryIds.clear();
    this.fileReady = new Set<string>();
    this.fileNames = new Map<string, string>();
  }

  private usePickedFiles(): void {
    const selectedIds: Set<string> = this.folderName.length > 0 ? new Set<string>() : this.selected;
    this.folderName = '';
    this.folderEntries = [];
    this.feedback = '';
    this.fileMode = true;
    this.selected = new Set<string>(this.preview.relativePaths.filter((path: string): boolean =>
      selectedIds.has(this.preview.libraryIdsByPath.get(path) ?? '')));
    this.refreshFileRows();
    this.rows.setItems(this.preview.relativePaths.map((path: string): MediaEntry => {
      const row: MediaEntry = new MediaEntry();
      row.id = path;
      row.title = path;
      row.fileName = path.substring(path.lastIndexOf('/') + 1);
      row.mediaType = mediaTypeFromName(row.fileName);
      return row;
    }));
  }

  private refreshFileRows(): void {
    const ready: Set<string> = new Set<string>();
    const names: Map<string, string> = new Map<string, string>();
    const libraryIds: Map<string, string> = new Map<string, string>();
    const libraryEntries: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    for (const entry of this.repo.entriesByIds(Array.from(this.preview.libraryIdsByPath.values()))) {
      if (this.repo.canImportPlaylistEntry(entry) && !this.unavailable.has(entry.id)) {
        libraryEntries.set(entry.id, entry);
      }
    }
    for (const path of this.preview.relativePaths) {
      const picked: PlaylistPickedFile | undefined = this.pickedFiles.get(path);
      const libraryId: string | undefined = this.preview.libraryIdsByPath.get(path);
      if (picked !== undefined) {
        ready.add(path);
        names.set(path, picked.name);
      } else if (libraryId !== undefined && libraryEntries.has(libraryId)) {
        ready.add(path);
        libraryIds.set(path, libraryId);
      }
    }
    this.fileReady = ready;
    this.fileNames = names;
    this.fileLibraryIds = libraryIds;
    this.available = ready.size;
    this.selected = new Set<string>(Array.from(this.selected).filter((path: string): boolean => ready.has(path)));
  }

  private async chooseFiles(target: string = ''): Promise<void> {
    if (this.busy() || !this.fileMode) {
      return;
    }
    this.choosingFiles = true;
    this.stopping = false;
    this.feedback = '';
    const isActive = (): boolean => this.active && !this.stopping;
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const picked: string[] = await pickPlaylistMediaFiles(context, target.length > 0);
      if (picked.length === 0 || !isActive()) {
        return;
      }
      const paths: Set<string> = new Set<string>(this.preview.relativePaths);
      const assigned: Map<string, string> = new Map<string, string>();
      this.pickedFiles.forEach((source: PlaylistPickedFile, path: string): void => {
        assigned.set(source.uri, path);
      });
      const matches: Map<string, PlaylistPickedFile> = new Map<string, PlaylistPickedFile>();
      let unavailable: number = 0;
      for (const uri of picked) {
        if (!isActive()) {
          return;
        }
        const path: string = target.length > 0 ? target : playlistDocumentRelativePath(this.preview.sourceUri, uri);
        const current: PlaylistPickedFile | undefined = this.pickedFiles.get(path);
        const usedBy: string | undefined = assigned.get(uri);
        if (!paths.has(path) || (usedBy !== undefined && usedBy !== path) || matches.has(path) ||
          (target.length === 0 && current !== undefined && current.uri !== uri)) {
          unavailable++;
          continue;
        }
        try {
          matches.set(path, await PlaylistPickedFile.inspect(uri, isActive));
          assigned.set(uri, path);
        } catch (err) {
          unavailable++;
        }
      }
      if (!isActive()) {
        return;
      }
      const stillSelected: Set<string> = new Set<string>(this.selected);
      matches.forEach((file: PlaylistPickedFile, path: string): void => {
        this.pickedFiles.set(path, file);
        stillSelected.delete(path);
      });
      this.selected = stillSelected;
      this.refreshFileRows();
      if (unavailable > 0) {
        this.feedback = target.length > 0 ? $r('app.string.playlist_import_link_unavailable') :
          $r('app.string.playlist_import_file_matches_incomplete', unavailable);
      }
    } catch (err) {
      if (isActive()) {
        this.feedback = $r('app.string.playlist_import_file_picker_failed');
      }
    } finally {
      if (this.active) {
        this.choosingFiles = false;
        this.stopping = false;
      }
    }
  }

  private async copySelected(selected: (PlaylistLocalFile | string)[]): Promise<void> {
    if (selected.length === 0) {
      return;
    }
    this.copying = true;
    this.stopping = false;
    this.copyTotal = selected.length;
    this.copyProgress = 0;
    const isActive = (): boolean => this.active && !this.stopping;
    try {
      const result: PlaylistImportCommit = await ImportService.instance().commitPlaylistFiles(this.preview.name, selected,
        isActive, (processed: number): void => {
          if (isActive()) {
            this.copyProgress = processed;
          }
        }, (): void => {
          this.copying = false;
          this.saving = true;
        });
      if (!this.active) {
        return;
      }
      if (result.error === 'cancelled') {
        this.feedback = $r('app.string.playlist_import_copy_cancelled');
      } else if (result.error === 'copyBusy') {
        this.feedback = $r('app.string.playlist_import_copy_busy');
      } else if (result.error === 'copy' || result.error === 'empty') {
        this.feedback = $r('app.string.playlist_import_copies_failed');
      } else if (result.error.length > 0) {
        this.feedback = $r('app.string.library_save_failed');
      } else {
        this.onImported(result);
      }
    } catch (err) {
      if (this.active) {
        this.feedback = $r('app.string.playlist_import_copies_failed');
      }
    } finally {
      if (this.active) {
        this.copying = false;
        this.saving = false;
        this.stopping = false;
      }
    }
  }

  private async submit(): Promise<void> {
    if (this.busy() || this.selected.size === 0) {
      return;
    }
    this.feedback = '';
    if (this.folderName.length > 0) {
      await this.copySelected(this.folderEntries.filter((entry: PlaylistFolderEntry): boolean =>
        this.selected.has(entry.relativePath)).map((entry: PlaylistFolderEntry): PlaylistLocalFile => entry));
      return;
    }
    let ids: string[] = this.initialIds.filter((id: string): boolean => this.selected.has(id));
    if (this.fileMode) {
      const sources: (PlaylistLocalFile | string)[] = [];
      ids = [];
      for (const path of this.preview.relativePaths) {
        if (!this.selected.has(path)) {
          continue;
        }
        const file: PlaylistPickedFile | undefined = this.pickedFiles.get(path);
        const libraryId: string | undefined = this.fileLibraryIds.get(path);
        if (file !== undefined) {
          sources.push(file);
        } else if (libraryId !== undefined) {
          sources.push(libraryId);
          ids.push(libraryId);
        }
      }
      if (sources.length > ids.length) {
        await this.copySelected(sources);
        return;
      }
    }
    this.saving = true;
    this.feedback = '';
    try {
      const result: PlaylistImportCommit = await this.repo.commitImportedPlaylist(this.preview.name, ids,
        (): boolean => this.active, this.preview.links);
      if (!this.active) {
        return;
      }
      if (result.error === 'empty' && result.credentialFailures > 0) {
        this.feedback = $r('app.string.playlist_import_link_storage_failed');
      } else if (result.error === 'empty') {
        for (let i = 0; i < result.unavailableIds.length; i++) {
          this.unavailable.add(result.unavailableIds[i]);
        }
        this.refreshRows();
        this.feedback = $r('app.string.playlist_import_empty');
      } else if (result.error.length > 0) {
        this.feedback = $r('app.string.library_save_failed');
      } else {
        this.onImported(result);
      }
    } finally {
      if (this.active) {
        this.saving = false;
      }
    }
  }

  private unavailableCount(): number {
    if (this.fileMode) {
      return this.preview.relativePaths.length - this.available;
    }
    return this.folderName.length > 0 ? this.folderMissing : this.preview.missing + this.initialIds.length - this.available;
  }

  private copiesFiles(): boolean {
    if (this.folderName.length > 0) {
      return true;
    }
    return this.fileMode && Array.from(this.selected).some((path: string): boolean => this.fileNames.has(path));
  }

  @Builder
  private previewHeader() {
    Column({ space: 8 }) {
      Text(this.preview.name)
        .fontSize($r('app.float.body_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text($r('app.string.playlist_import_summary', this.available, this.unavailableCount(),
        this.preview.network, this.folderName.length > 0 ? this.folderRejected : this.preview.rejected,
        this.folderName.length > 0 || this.fileMode ? this.preview.relativeDuplicates : this.preview.duplicates))
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
      if (this.preview.insecure > 0) {
        Text($r('app.string.playlist_import_http_blocked', this.preview.insecure))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
      if (this.preview.oversizedLinks > 0) {
        Text($r('app.string.playlist_import_links_too_long', this.preview.oversizedLinks))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
      if (this.folderName.length > 0 && this.links.size > 0) {
        Text($r('app.string.playlist_import_folder_links'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
      if (this.supportsFolder && this.preview.relativePaths.length > 0) {
        if (!this.fileMode) {
          Text(this.folderName.length > 0 ? $r('app.string.playlist_import_root_selected', this.folderName) :
            $r('app.string.playlist_import_folder_tip'))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
        Button(this.choosingFolder ? $r('app.string.playlist_import_checking_folder') :
          $r('app.string.playlist_import_choose_folder'))
          .constraintSize({ minHeight: 44 })
          .enabled(!this.busy())
          .onClick((): void => { this.chooseFolder(); })
      }
      if (this.preview.relativePaths.length > 0 && !this.fileMode) {
        Button($r('app.string.playlist_import_link_media'))
          .constraintSize({ minHeight: 44 })
          .enabled(!this.busy())
          .onClick((): void => this.usePickedFiles())
      }
      if (this.fileMode) {
        Text($r('app.string.playlist_import_link_tip'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        Button($r('app.string.playlist_import_choose_files'))
          .constraintSize({ minHeight: 44 })
          .enabled(!this.busy())
          .onClick((): void => { this.chooseFiles(); })
      }
      if (this.fileMode || this.folderName.length > 0) {
        Button($r('app.string.playlist_import_library_matches'))
          .constraintSize({ minHeight: 44 })
          .enabled(!this.busy())
          .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
          .fontColor($r('app.color.text_primary'))
          .onClick((): void => this.useLibraryMatches())
      }
      if (this.available > 0) {
        Row({ space: 8 }) {
          Text($r('app.string.selected_count', this.selected.size))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .layoutWeight(1)
          Button(this.selected.size === this.available ? $r('app.string.playlist_import_clear_selection') :
            $r('app.string.playlist_import_select_all'))
            .height(44)
            .enabled(!this.busy())
            .onClick((): void => this.toggleAll())
        }
        .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ bottom: 8 })
  }

  @Builder
  private entryRow(entry: MediaEntry) {
    Row({ space: 8 }) {
      Checkbox({ name: entry.id })
        .select(this.selected.has(entry.id))
        .selectedColor($r('app.color.accent'))
        .width(44)
        .height(44)
        .enabled(!this.busy() && (!this.fileMode || this.fileReady.has(entry.id)))
        .focusable(true)
        .accessibilityText(entry.title.length > 0 ? entry.title : entry.fileName)
        .onChange((checked: boolean): void => this.setSelected(entry.id, checked))
      Column({ space: 4 }) {
        Text(entry.title.length > 0 ? entry.title : entry.fileName)
          .fontSize($r('app.float.body_font_size'))
          .fontColor($r('app.color.text_primary'))
          .maxLines(this.folderName.length > 0 || this.fileMode ? 2 : 1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Row({ space: 8 }) {
          Text(entry.playbackAlias.length > 0 ? $r('app.string.playlist_item_https') :
            (entry.mediaType === MediaType.AUDIO ? $r('app.string.type_audio') : $r('app.string.type_video')))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
          if (entry.durationMs > 0) {
            Text(formatDuration(entry.durationMs))
              .fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.text_secondary'))
          }
        }
        if (this.fileMode && this.fileNames.has(entry.id)) {
          Text($r('app.string.playlist_import_linked_file', this.fileNames.get(entry.id) ?? ''))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .onClick((): void => this.setSelected(entry.id, !this.selected.has(entry.id)))
      if (this.fileMode) {
        Button(this.fileNames.has(entry.id) ? $r('app.string.playlist_import_change_file') :
          $r('app.string.playlist_import_link_file'))
          .constraintSize({ minHeight: 44 })
          .enabled(!this.busy())
          .accessibilityText($r('app.string.playlist_import_link_file_for', entry.title))
          .onClick((): void => { this.chooseFiles(entry.id); })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 4, right: 12 })
    .borderRadius($r('app.float.radius_s'))
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
  }

  build() {
    Column({ space: 8 }) {
      Text($r('app.string.playlist_import_title'))
        .fontSize($r('app.float.h2_font_size'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .accessibilityGroup(true)
        .width('100%')
      List({ space: 4 }) {
        ListItem() {
          this.previewHeader()
        }
        LazyForEach(this.rows, (entry: MediaEntry): void => {
          ListItem() {
            this.entryRow(entry)
          }
        }, (entry: MediaEntry): string => entry.id)
      }
      .width('100%')
      .layoutWeight(1)
      .cachedCount(4)
      .scrollBar(BarState.Auto)
      if (this.copying) {
        Text($r('app.string.playlist_import_copy_progress', this.copyProgress, this.copyTotal))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
      }
      if (this.feedback !== '') {
        Text(this.feedback)
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.danger'))
          .maxLines(2)
          .width('100%')
      }
      Row({ space: 8 }) {
        Button($r('app.string.action_cancel'))
          .height(44)
          .layoutWeight(1)
          .enabled(!this.saving && !this.stopping)
          .defaultFocus(true)
          .onClick((): void => this.cancel())
        Button(this.copiesFiles() ? $r('app.string.playlist_import_copy_action') :
          $r('app.string.playlist_import_action'))
          .height(44)
          .layoutWeight(1)
          .enabled(!this.busy() && this.selected.size > 0)
          .onClick((): void => { this.submit(); })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
