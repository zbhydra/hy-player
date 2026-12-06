import { fileUri } from '@kit.CoreFileKit';
import { MediaEntry, MediaType, ThumbnailState } from '../../../data/LibraryRepository';
import { MotionTokens } from '../../../theme/Tokens';
import { formatDuration, progressRatio } from '../Formatters';
import { ThumbnailFailureBadge, ThumbnailImage } from './ThumbnailImage';

@Component
export struct PosterCard {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @Prop entry: MediaEntry = new MediaEntry();
  @Prop selected: boolean = false;
  @Prop selectionMode: boolean = false;
  @Prop animateEntrance: boolean = false;
  @Prop entranceRow: number = -1;
  @Prop @Watch('onReduceMotionChanged') reduceMotion: boolean = false;
  @State private entranceOpacity: number = 1;
  @State private entranceOffset: number = 0;
  @State private pressScale: number = 1;
  @State private posterFailed: boolean = false;
  @State private thumbFailed: boolean = false;
  @State private coverLoaded: boolean = false;
  @State private coverOpacity: number = 0;
  private pressed: boolean = false;
  private entered: boolean = false;
  onOpen: (entry: MediaEntry) => void = (): void => {};
  onLongPress: (entry: MediaEntry) => void = (): void => {};

  aboutToAppear(): void {
    if (this.shouldAnimateEntrance()) { this.entranceOpacity = 0; this.entranceOffset = 4; }
    else { this.entranceOpacity = 1; this.entranceOffset = 0; }
    if (this.reduceMotion) { this.coverOpacity = 1; }
  }

  private shouldAnimateEntrance(): boolean {
    return this.animateEntrance && !this.reduceMotion && this.entranceRow >= 0 && this.entranceRow < 6;
  }

  private onReduceMotionChanged(): void {
    if (!this.reduceMotion) { return; }
    this.entranceOpacity = 1; this.entranceOffset = 0; this.pressScale = 1; this.pressed = false;
    if ((this.entry.posterPath.length > 0 && !this.posterFailed) || (this.entry.thumbPath.length > 0 && !this.thumbFailed)) {
      this.coverOpacity = 1;
    }
  }

  private playEntrance(): void {
    if (this.entered) { return; }
    this.entered = true;
    if (!this.shouldAnimateEntrance()) { this.entranceOpacity = 1; this.entranceOffset = 0; return; }
    animateTo({ duration: MotionTokens.CARD_ENTER, delay: this.entranceRow * MotionTokens.CARD_STAGGER, curve: Curve.EaseOut },
      (): void => { this.entranceOpacity = 1; this.entranceOffset = 0; });
  }

  private onCoverComplete(): void {
    if (this.coverLoaded) { return; }
    this.coverLoaded = true;
    if (this.reduceMotion) { this.coverOpacity = 1; return; }
    animateTo({ duration: MotionTokens.CARD_ENTER, curve: Curve.EaseOut }, (): void => { this.coverOpacity = 1; });
  }

  private onCoverError(): void {
    if (this.entry.posterPath.length > 0 && !this.posterFailed) { this.posterFailed = true; } else { this.thumbFailed = true; }
    this.coverLoaded = false; this.coverOpacity = this.reduceMotion ? 1 : 0;
  }

  private titleText(): string { return this.entry.title.length > 0 ? this.entry.title : this.entry.fileName; }
  private placeholderColor(): Resource {
    return this.entry.mediaType === MediaType.AUDIO ? $r('app.color.placeholder_audio') :
      (this.entry.mediaType === MediaType.SUBTITLE ? $r('app.color.placeholder_subtitle') : $r('app.color.placeholder_video'));
  }

  private metaText(): string {
    const parts: string[] = [];
    if (this.entry.year > 0) { parts.push('' + this.entry.year); }
    if (this.entry.rating > 0) { parts.push('★ ' + this.entry.rating.toFixed(1)); }
    parts.push(formatDuration(this.entry.durationMs));
    const ratio: number = progressRatio(this.entry);
    if (ratio > 0 && ratio < 1 && this.entry.year === 0 && this.entry.rating === 0) { parts.push(Math.round(ratio * 100) + '%'); }
    return parts.join('  ·  ');
  }

  private setPressed(pressed: boolean): void {
    if (this.reduceMotion || this.pressed === pressed) { return; }
    this.pressed = pressed;
    animateTo({ duration: MotionTokens.PRESS, curve: Curve.EaseOut }, (): void => { this.pressScale = pressed ? 0.97 : 1; });
  }

  build() {
    Stack({ alignContent: Alignment.BottomStart }) {
      Stack({ alignContent: Alignment.Center }) {
        Stack({ alignContent: Alignment.Center }) {
          Text(this.titleText().length > 0 ? this.titleText().substring(0, 1).toUpperCase() : '?')
            .fontSize(30).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
        }.width('100%').height('100%').linearGradient({ angle: 135, colors: [[this.placeholderColor(), 0.0], [$r('app.color.surface_secondary'), 1.0]] })
        if (this.entry.posterPath.length > 0 && !this.posterFailed) {
          Image(fileUri.getUriFromPath(this.entry.posterPath)).width('100%').height('100%').objectFit(ImageFit.Cover)
            .syncLoad(false).opacity(this.coverOpacity).onComplete((): void => this.onCoverComplete()).onError((): void => this.onCoverError())
        } else if (this.entry.thumbPath.length > 0 && !this.thumbFailed) {
          ThumbnailImage({
            entryId: this.entry.id, path: this.entry.thumbPath, imageOpacity: this.coverOpacity,
            onComplete: (): void => this.onCoverComplete(), onError: (): void => this.onCoverError()
          })
        } else if (this.thumbFailed || this.entry.thumbnailState === ThumbnailState.FAILED) {
          ThumbnailFailureBadge()
        }
      }.width('100%').height('100%')

      Column({ space: 2 }) {
        Text(this.titleText()).fontSize($r('app.float.caption_font_size')).fontWeight(FontWeight.Medium).fontColor(Color.White)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        Text(this.metaText()).fontSize($r('app.float.micro_font_size')).fontColor('#CCFFFFFF')
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }.width('100%').height(48).padding({ left: 8, right: 8, bottom: 8 }).justifyContent(FlexAlign.End)
        .linearGradient({ angle: 180, colors: [['#00000000', 0.0], ['#CC000000', 1.0]] })

      Stack({ alignContent: Alignment.TopStart }) {
        Column({ space: 6 }) {
          if (this.selectionMode) {
            Row() { if (this.selected) { Text('✓').fontSize(14).fontColor($r('app.color.surface')) } }
              .width(22).height(22).borderRadius(6).justifyContent(FlexAlign.Center)
              .backgroundColor(this.selected ? $r('app.color.accent') : Color.Transparent)
              .border({ width: 1.5, color: this.selected ? $r('app.color.accent') : $r('app.color.text_tertiary') })
          }
          if (this.entry.missing) {
            Text($r('app.string.missing_file')).fontSize($r('app.float.micro_font_size')).fontColor(Color.White)
              .backgroundColor($r('app.color.danger')).padding({ left: 6, right: 6, top: 2, bottom: 2 }).borderRadius(4).maxLines(1)
          }
        }.alignItems(HorizontalAlign.Start).padding({ left: 6, top: 6 })
      }.width('100%').height('100%').hitTestBehavior(HitTestMode.Transparent)

      if (this.entry.positionMs > 0 && this.entry.durationMs > 0) {
        Stack({ alignContent: Alignment.Start }) {
          Row().width('100%').height(3).backgroundColor('#66FFFFFF')
          Row().width((progressRatio(this.entry) * 100).toFixed(1) + '%').height(3).backgroundColor($r('app.color.accent'))
        }.width('100%').height(3).clip(true)
      }
    }
    .width('100%').height('100%').backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m')).border({ width: this.selected ? 2 : 0, color: $r('app.color.accent') }).clip(true)
    .scale({ x: this.pressScale, y: this.pressScale }).opacity(this.entranceOpacity).translate({ y: this.entranceOffset })
    .accessibilityGroup(true).accessibilityText(this.titleText() + ', ' + this.metaText()).accessibilityLevel('yes')
    .onClick((): void => { if (this.selectionMode) { this.onLongPress(this.entry); } else { this.onOpen(this.entry); } })
    .gesture(LongPressGesture({ repeat: false, duration: 450 }).onAction((): void => { this.onLongPress(this.entry); }))
    .onTouch((e: TouchEvent): void => {
      if (e.type === TouchType.Down) { this.setPressed(true); }
      else if (e.type === TouchType.Move || e.type === TouchType.Up || e.type === TouchType.Cancel) { this.setPressed(false); }
    })
    .onAppear((): void => this.playEntrance())
  }
}
