import { image } from '@kit.ImageKit';
import { allowsTmdbMatch, LibraryRepository, MediaEntry } from '../../data/LibraryRepository';
import { MovieSearchTerms, movieSearchTerms, TmdbMovie } from './TmdbMovie';
import { tmdbErrorCode, TmdbErrorCode, TmdbOperation, TmdbService } from './TmdbService';

export function tmdbErrorText(kind: TmdbErrorCode): Resource {
  switch (kind) {
    case TmdbErrorCode.TOKEN_REQUIRED:
      return $r('app.string.tmdb_need_token');
    case TmdbErrorCode.TOKEN_FORMAT:
      return $r('app.string.tmdb_token_format');
    case TmdbErrorCode.STORE:
      return $r('app.string.tmdb_store_failed');
    case TmdbErrorCode.QUERY:
      return $r('app.string.tmdb_query_invalid');
    case TmdbErrorCode.ENTRY:
      return $r('app.string.tmdb_entry_unavailable');
    case TmdbErrorCode.AUTH:
      return $r('app.string.tmdb_auth_failed');
    case TmdbErrorCode.RATE_LIMIT:
      return $r('app.string.tmdb_rate_limited');
    case TmdbErrorCode.TIMEOUT:
      return $r('app.string.tmdb_timeout');
    case TmdbErrorCode.NETWORK_DISABLED:
      return $r('app.string.privacy_network_off');
    case TmdbErrorCode.SAVE:
      return $r('app.string.tmdb_save_failed');
    case TmdbErrorCode.CANCELLED:
      return $r('app.string.tmdb_cancelled');
    default:
      return $r('app.string.tmdb_network_failed');
  }
}

@Component
export struct TmdbSettingsPanel {
  onClose: () => void = (): void => {};
  @State private tokenInput: string = '';
  @State private hasToken: boolean = false;
  @State private busy: boolean = true;
  @State private feedback: Resource | string = '';
  private active: boolean = false;
  private service: TmdbService = TmdbService.instance();

  aboutToAppear(): void {
    this.active = true;
    this.readStatus();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.tokenInput = '';
  }

  private async readStatus(): Promise<void> {
    try {
      const enabled: boolean = await this.service.isEnabled();
      if (this.active) {
        this.hasToken = enabled;
      }
    } catch (err) {
      if (this.active) {
        this.feedback = tmdbErrorText(tmdbErrorCode(err as Error));
      }
    } finally {
      if (this.active) {
        this.busy = false;
      }
    }
  }

  private async updateToken(enable: boolean): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.feedback = '';
    const input: string = this.tokenInput;
    this.tokenInput = '';
    try {
      if (enable) {
        await this.service.enable(input);
      } else {
        await this.service.disable();
      }
      if (this.active) {
        this.hasToken = enable;
      }
    } catch (err) {
      if (this.active) {
        this.feedback = tmdbErrorText(tmdbErrorCode(err as Error));
      }
    } finally {
      if (this.active) {
        this.busy = false;
      }
    }
  }

  build() {
    Column() {
      Scroll() {
        Column({ space: 12 }) {
          Text($r('app.string.tmdb_settings'))
            .width('100%')
            .fontSize($r('app.float.h2_font_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
          Text($r('app.string.tmdb_settings_desc'))
            .width('100%')
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
          if (this.hasToken) {
            Text($r('app.string.tmdb_enabled'))
              .width('100%')
              .fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.text_primary'))
          }
          TextInput({ text: this.tokenInput, placeholder: $r('app.string.tmdb_token') })
            .width('100%')
            .height(48)
            .type(InputType.Password)
            .enableAutoFill(false)
            .maxLength(1024)
            .enabled(!this.busy)
            .accessibilityText($r('app.string.tmdb_token'))
            .onChange((value: string): void => {
              this.tokenInput = value;
              this.feedback = '';
            })
          if (this.feedback !== '') {
            Text(this.feedback)
              .width('100%')
              .fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.danger'))
              .accessibilityLevel('yes')
          }
          Button(this.hasToken ? $r('app.string.tmdb_replace_token') : $r('app.string.tmdb_enable'))
            .width('100%')
            .constraintSize({ minHeight: 44 })
            .enabled(!this.busy && this.tokenInput.trim().length > 0)
            .onClick((): void => {
              this.updateToken(true);
            })
          if (this.hasToken) {
            Button($r('app.string.tmdb_disable'))
              .width('100%')
              .constraintSize({ minHeight: 44 })
              .backgroundColor($r('app.color.surface_secondary'))
              .fontColor($r('app.color.text_primary'))
              .enabled(!this.busy)
              .onClick((): void => {
                this.updateToken(false);
              })
          }
          Button($r('app.string.action_close'))
            .width('100%')
            .constraintSize({ minHeight: 44 })
            .backgroundColor($r('app.color.surface_secondary'))
            .fontColor($r('app.color.text_primary'))
            .onClick(this.onClose)
        }
        .width('100%')
        .padding(20)
      }
      .width('92%')
      .constraintSize({ maxWidth: 480, maxHeight: '90%' })
      .backgroundColor($r('app.color.overlay_card'))
      .borderRadius($r('app.float.radius_l'))
      .scrollBar(BarState.Auto)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.scrim'))
    .justifyContent(FlexAlign.Center)
  }
}

@Component
export struct TmdbMatchPanel {
  @Prop entryId: string = '';
  @Prop chooseOnly: boolean = false;
  initialMatch: TmdbMovie | undefined = undefined;
  onClose: () => void = (): void => {};
  onChosen: (movie: TmdbMovie) => void = (_movie: TmdbMovie): void => {};
  onApplied: (posterUnavailable: boolean) => void = (_posterUnavailable: boolean): void => {};
  @State private title: string = '';
  @State private year: string = '';
  @State private matches: TmdbMovie[] = [];
  @State private selectedId: number = 0;
  @State private feedback: Resource | string = '';
  @State private busy: string = '';
  @State private poster: image.PixelMap | undefined = undefined;
  @State private posterFeedback: Resource | string = '';
  private active: boolean = false;
  private operation: TmdbOperation | undefined = undefined;
  private posterOperation: TmdbOperation | undefined = undefined;
  private service: TmdbService = TmdbService.instance();
  private repo: LibraryRepository = LibraryRepository.instance();
  private libraryListener: () => void = (): void => {
    const entry: MediaEntry | undefined = this.repo.findEntry(this.entryId);
    if (entry === undefined || !allowsTmdbMatch(entry)) {
      this.closePanel();
    }
  };

  aboutToAppear(): void {
    this.active = true;
    const entry: MediaEntry | undefined = this.repo.findEntry(this.entryId);
    this.repo.addListener(this.libraryListener);
    if (entry !== undefined && allowsTmdbMatch(entry)) {
      const terms: MovieSearchTerms = movieSearchTerms(entry.fileName);
      this.title = terms.title;
      this.year = terms.year;
      if (this.initialMatch !== undefined) {
        this.matches = [this.initialMatch];
        this.selectMovie(this.initialMatch);
      }
    } else {
      this.feedback = tmdbErrorText(TmdbErrorCode.ENTRY);
    }
  }

  aboutToDisappear(): void {
    this.deactivate();
    this.repo.removeListener(this.libraryListener);
  }

  private closePanel(): void {
    if (this.active) {
      this.deactivate();
      this.onClose();
    }
  }

  private deactivate(): void {
    this.active = false;
    this.operation?.cancel();
    this.clearPoster();
  }

  private clearPoster(): void {
    this.posterOperation?.cancel();
    this.posterOperation = undefined;
    const previous: image.PixelMap | undefined = this.poster;
    this.poster = undefined;
    if (previous !== undefined) {
      previous.release().catch((): void => {});
    }
    this.posterFeedback = '';
  }

  private async selectMovie(movie: TmdbMovie): Promise<void> {
    if (!this.active || this.busy.length > 0) {
      return;
    }
    if (this.selectedId === movie.id && (this.poster !== undefined || this.posterOperation !== undefined)) {
      return;
    }
    this.selectedId = movie.id;
    this.feedback = '';
    this.clearPoster();
    if (movie.posterPath.length === 0) {
      return;
    }
    const operation: TmdbOperation = this.service.startOperation();
    this.posterOperation = operation;
    this.posterFeedback = $r('app.string.tmdb_poster_loading');
    try {
      const poster: image.PixelMap = await this.service.previewPoster(this.entryId, movie.posterPath,
        (): boolean => this.active && this.posterOperation === operation, operation);
      if (this.active && this.posterOperation === operation) {
        this.poster = poster;
        this.posterFeedback = '';
      } else {
        await poster.release().catch((): void => {});
      }
    } catch (err) {
      if (this.active && this.posterOperation === operation) {
        this.posterFeedback = $r('app.string.tmdb_poster_unavailable');
      }
    } finally {
      if (this.posterOperation === operation) {
        this.posterOperation = undefined;
      }
    }
  }

  private clearMatches(): void {
    this.clearPoster();
    this.matches = [];
    this.selectedId = 0;
    this.feedback = '';
  }

  private async search(): Promise<void> {
    if (this.busy.length > 0) {
      return;
    }
    this.clearMatches();
    this.busy = 'search';
    const operation: TmdbOperation = this.service.startOperation();
    this.operation = operation;
    try {
      const matches: TmdbMovie[] = await this.service.search(this.entryId, this.title, this.year,
        (): boolean => this.active, operation);
      if (this.active) {
        this.matches = matches;
        if (matches.length === 0) {
          this.feedback = $r('app.string.tmdb_no_matches');
        }
      }
    } catch (err) {
      if (this.active) {
        this.feedback = tmdbErrorText(tmdbErrorCode(err as Error));
      }
    } finally {
      if (this.active) {
        this.busy = '';
      }
      this.operation = undefined;
    }
  }

  private async apply(): Promise<void> {
    if (!this.active || this.busy.length > 0 || this.selectedId === 0) {
      return;
    }
    if (this.chooseOnly) {
      const chosen: TmdbMovie | undefined = this.matches.find((movie: TmdbMovie): boolean =>
        movie.id === this.selectedId);
      if (chosen !== undefined) {
        this.deactivate();
        this.onChosen(chosen);
      }
      return;
    }
    this.busy = 'apply';
    this.posterOperation?.cancel();
    this.feedback = '';
    const operation: TmdbOperation = this.service.startOperation();
    this.operation = operation;
    try {
      const posterUnavailable: boolean = await this.service.apply(this.entryId, this.selectedId,
        (): boolean => this.active, operation);
      if (this.active) {
        this.onApplied(posterUnavailable);
      }
    } catch (err) {
      if (this.active) {
        this.feedback = tmdbErrorText(tmdbErrorCode(err as Error));
      }
    } finally {
      if (this.active) {
        this.busy = '';
      }
      this.operation = undefined;
    }
  }

  @Builder
  private movieRow(movie: TmdbMovie) {
    Row({ space: 10 }) {
      if (this.selectedId === movie.id && this.poster !== undefined) {
        Image(this.poster)
          .width(76)
          .height(114)
          .objectFit(ImageFit.Contain)
          .borderRadius($r('app.float.radius_s'))
          .accessibilityText($r('app.string.tmdb_poster_a11y', movie.title))
      }
      this.movieSummary(movie)
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding(10)
    .alignItems(VerticalAlign.Top)
    .borderRadius($r('app.float.radius_m'))
    .backgroundColor(this.selectedId === movie.id ? $r('app.color.accent_soft') : $r('app.color.surface_secondary'))
    .focusable(true)
    .accessibilityGroup(true)
    .accessibilitySelected(this.selectedId === movie.id)
    .onClick((): void => { this.selectMovie(movie); })
  }

  @Builder
  private movieSummary(movie: TmdbMovie) {
    Column({ space: 4 }) {
      Text(movie.year > 0 ? $r('app.string.tmdb_result_title', movie.title, movie.year) : movie.title)
        .fontSize($r('app.float.body_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (movie.originalTitle.length > 0 && movie.originalTitle !== movie.title) {
        Text(movie.originalTitle)
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (movie.plot.length > 0) {
        Text(movie.plot)
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .maxLines(this.selectedId === movie.id ? 4 : 2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.selectedId === movie.id && this.posterFeedback !== '') {
        Text(this.posterFeedback)
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
      } else if (this.selectedId !== movie.id && movie.posterPath.length > 0) {
        Text($r('app.string.tmdb_poster_preview'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.accent'))
      }
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Column({ space: 12 }) {
        Text($r('app.string.tmdb_match'))
          .width('100%')
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Scroll() {
          Column({ space: 10 }) {
            TextInput({ text: this.title, placeholder: $r('app.string.tmdb_title') })
              .width('100%')
              .height(48)
              .maxLength(160)
              .enabled(this.busy.length === 0)
              .accessibilityText($r('app.string.tmdb_title'))
              .onChange((value: string): void => {
                this.title = value;
                this.clearMatches();
              })
            Row({ space: 8 }) {
              TextInput({ text: this.year, placeholder: $r('app.string.tmdb_year') })
                .height(44)
                .layoutWeight(1)
                .maxLength(4)
                .type(InputType.Number)
                .enabled(this.busy.length === 0)
                .accessibilityText($r('app.string.tmdb_year'))
                .onChange((value: string): void => {
                  this.year = value;
                  this.clearMatches();
                })
              Button(this.busy === 'search' ? $r('app.string.tmdb_searching') : $r('app.string.tmdb_search'))
                .constraintSize({ minHeight: 44 })
                .enabled(this.busy.length === 0 && this.title.trim().length > 0)
                .onClick((): void => {
                  this.search();
                })
            }
            .width('100%')
            if (this.feedback !== '') {
              Text(this.feedback)
                .width('100%')
                .fontSize($r('app.float.caption_font_size'))
                .fontColor($r('app.color.text_secondary'))
                .accessibilityLevel('yes')
            }
            ForEach(this.matches, (movie: TmdbMovie) => {
              this.movieRow(movie)
            }, (movie: TmdbMovie): string => movie.id.toString())
          }
          .width('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
        Row({ space: 8 }) {
          Button($r('app.string.action_close'))
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .backgroundColor($r('app.color.surface_secondary'))
            .fontColor($r('app.color.text_primary'))
            .enabled(this.busy !== 'apply')
            .onClick((): void => this.closePanel())
          Button(this.chooseOnly ? $r('app.string.tmdb_batch_use_match') :
            (this.busy === 'apply' ? $r('app.string.tmdb_applying') : $r('app.string.tmdb_apply')))
            .layoutWeight(1)
            .constraintSize({ minHeight: 44 })
            .enabled(this.selectedId > 0 && this.busy.length === 0)
            .onClick((): void => {
              this.apply();
            })
        }
        .width('100%')
      }
      .width('92%')
      .height('82%')
      .constraintSize({ maxWidth: 560, maxHeight: 620 })
      .padding(16)
      .backgroundColor($r('app.color.overlay_card'))
      .borderRadius($r('app.float.radius_l'))
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.scrim'))
    .justifyContent(FlexAlign.Center)
  }
}
