import { MediaEntry, MediaType, ThumbnailState } from '../../../data/LibraryRepository';
import { formatDuration, formatSize, progressRatio } from '../Formatters';
import { ThumbnailFailureBadge, ThumbnailImage } from './ThumbnailImage';

@Component
export struct MediaCard {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @Prop entry: MediaEntry = new MediaEntry();
  @Prop grid: boolean = false;
  @Prop selected: boolean = false;
  @Prop selectionMode: boolean = false;
  @Prop showRemove: boolean = false;
  /** Collection detail reuses the remove action with collection wording. */
  @Prop removeCollection: boolean = false;
  @State private thumbFailed: boolean = false;
  onOpen: (entry: MediaEntry) => void = (entry: MediaEntry): void => {};
  onLongPress: (entry: MediaEntry) => void = (entry: MediaEntry): void => {};
  onToggleFavorite: (entry: MediaEntry) => void = (entry: MediaEntry): void => {};
  onRemove: (entry: MediaEntry) => void = (entry: MediaEntry): void => {};

  private typeLabel(): Resource {
    if (this.entry.mediaType === MediaType.VIDEO) {
      return $r('app.string.type_video');
    }
    if (this.entry.mediaType === MediaType.AUDIO) {
      return $r('app.string.type_audio');
    }
    if (this.entry.mediaType === MediaType.SUBTITLE) {
      return $r('app.string.type_subtitle');
    }
    return $r('app.string.type_other');
  }

  private placeholderColor(): Resource {
    if (this.entry.mediaType === MediaType.AUDIO) {
      return $r('app.color.placeholder_audio');
    }
    if (this.entry.mediaType === MediaType.SUBTITLE) {
      return $r('app.color.placeholder_subtitle');
    }
    return $r('app.color.placeholder_video');
  }

  private metaText(): string {
    const parts: string[] = [];
    if (this.entry.year > 0) {
      parts.push('' + this.entry.year);
    }
    if (this.entry.durationMs > 0) {
      parts.push(formatDuration(this.entry.durationMs));
    }
    if (this.entry.size > 0) {
      parts.push(formatSize(this.entry.size));
    }
    return parts.join('  ·  ');
  }

  /** NFO genre/plot line; only the list layout has vertical room for it. */
  private detailText(): string {
    const parts: string[] = [];
    if (this.entry.genre.length > 0) {
      parts.push(this.entry.genre);
    }
    if (this.entry.plot.length > 0) {
      parts.push(this.entry.plot);
    }
    return parts.join('  ·  ');
  }

  private progressWidth(): string {
    const ratio: number = progressRatio(this.entry);
    return (ratio * 100).toFixed(1) + '%';
  }

  @Builder
  private selectionBox() {
    Row() {
      if (this.selected) {
        Text('✓')
          .fontSize(14)
          .fontColor($r('app.color.surface'))
      }
    }
    .width(22)
    .height(22)
    .borderRadius(6)
    .justifyContent(FlexAlign.Center)
    .backgroundColor(this.selected ? $r('app.color.accent') : Color.Transparent)
    .border({ width: 1.5, color: this.selected ? $r('app.color.accent') : $r('app.color.text_tertiary') })
  }

  @Builder
  private thumbnail(width: Length, height: Length) {
    Stack({ alignContent: Alignment.Center }) {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor(this.placeholderColor())
      if (this.thumbFailed || this.entry.thumbnailState === ThumbnailState.FAILED) {
        ThumbnailFailureBadge()
      } else {
        Text(this.typeLabel())
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
      if (this.entry.thumbPath.length > 0 && !this.thumbFailed) {
        ThumbnailImage({
          entryId: this.entry.id,
          path: this.entry.thumbPath,
          onError: (): void => {
            this.thumbFailed = true;
          }
        })
      }
      if (this.entry.missing) {
        Text($r('app.string.missing_file'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.danger'))
          .backgroundColor($r('app.color.danger_soft'))
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(4)
      }
    }
    .width(width)
    .height(height)
    .borderRadius($r('app.float.radius_s'))
    .clip(true)
  }

  private openOrSelect(): void {
    if (this.selectionMode) {
      this.onLongPress(this.entry);
    } else {
      this.onOpen(this.entry);
    }
  }

  @Builder
  private listBody() {
    Row({ space: $r('app.float.spacing_m') }) {
      if (this.selectionMode) {
        this.selectionBox()
      }
      this.thumbnail(112, 64)
      Column({ space: 3 }) {
        Text(this.entry.title)
          .fontSize($r('app.float.body_font_size'))
          .fontColor($r('app.color.text_primary'))
          .fontWeight(FontWeight.Medium)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.metaText())
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.detailText().length > 0) {
          Text(this.detailText())
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_tertiary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        if (this.entry.positionMs > 0 && this.entry.durationMs > 0) {
          Stack({ alignContent: Alignment.Start }) {
            Row().width('100%').height(3).backgroundColor($r('app.color.progress_track'))
            Row().width(this.progressWidth()).height(3).backgroundColor($r('app.color.progress_fill'))
          }
          .width('100%')
          .height(3)
          .borderRadius(2)
          .clip(true)
          .margin({ top: 2 })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.showRemove) {
        Text(this.removeCollection ? $r('app.string.collection_remove') : $r('app.string.playlist_remove'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.danger'))
          .height(44)
          .padding({ left: 8, right: 8 })
          .textAlign(TextAlign.Center)
          .onClick(() => {
            this.onRemove(this.entry);
          })
      } else {
        this.favoriteButton()
      }
    }
    .width('100%')
    .padding({ left: $r('app.float.spacing_m'), right: $r('app.float.spacing_s'), top: 8, bottom: 8 })
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
    .border({ width: this.selected ? 1.5 : 0, color: $r('app.color.accent') })
  }

  @Builder
  private gridBody() {
    Column({ space: 6 }) {
      Stack({ alignContent: Alignment.TopEnd }) {
        this.thumbnail('100%', 112)
        if (this.selectionMode) {
          Row() {
            this.selectionBox()
          }
          .margin({ top: 6, right: 6 })
        }
      }
      .width('100%')
      Text(this.entry.title)
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Row() {
        Text(this.metaText())
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        this.favoriteButton()
      }
      .width('100%')
      if (this.entry.positionMs > 0 && this.entry.durationMs > 0) {
        Stack({ alignContent: Alignment.Start }) {
          Row().width('100%').height(3).backgroundColor($r('app.color.progress_track'))
          Row().width(this.progressWidth()).height(3).backgroundColor($r('app.color.progress_fill'))
        }
        .width('100%')
        .height(3)
        .borderRadius(2)
        .clip(true)
      }
    }
    .width('100%')
    .padding(8)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
    .border({ width: this.selected ? 1.5 : 0, color: $r('app.color.accent') })
  }

  @Builder
  private favoriteButton() {
    Text(this.entry.favorite ? '★' : '☆')
      .fontSize(20)
      .fontColor(this.entry.favorite ? $r('app.color.favorite') : $r('app.color.text_tertiary'))
      .width(44)
      .height(44)
      .textAlign(TextAlign.Center)
      .accessibilityText(this.entry.favorite ? $r('app.string.favorite_remove') : $r('app.string.favorite_add'))
      .onClick(() => {
        this.onToggleFavorite(this.entry);
      })
  }

  build() {
    Column() {
      if (this.grid) {
        this.gridBody()
      } else {
        this.listBody()
      }
    }
    .width('100%')
    .accessibilityGroup(true)
    .accessibilityText(this.entry.title + ', ' + this.metaText())
    .accessibilityLevel('yes')
    .onClick(() => {
      this.openOrSelect();
    })
    .gesture(LongPressGesture({ repeat: false, duration: 450 })
      .onAction(() => {
        this.onLongPress(this.entry);
      }))
  }
}
