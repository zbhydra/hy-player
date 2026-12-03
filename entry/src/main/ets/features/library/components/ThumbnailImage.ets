import { fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { LibraryRepository } from '../../../data/LibraryRepository';
import { MetadataService } from '../MetadataService';
import { ThumbnailLease, ThumbnailLoad, ThumbnailMemoryCache, ThumbnailWait } from '../ThumbnailMemoryCache';

@Component
export struct ThumbnailImage {
  @Prop entryId: string = '';
  @Prop @Watch('onPathChanged') path: string = '';
  @Prop imageOpacity: number = 1;
  onComplete: () => void = (): void => {};
  onError: () => void = (): void => {};
  @State private pixels: image.PixelMap | undefined = undefined;
  @State private fileVisible: boolean = false;
  private lease: ThumbnailLease | undefined = undefined;
  private cancelRetry: (() => void) | undefined = undefined;
  private visible: boolean = false;
  private request: number = 0;

  aboutToDisappear(): void {
    this.setVisible(false);
  }

  private onPathChanged(): void {
    this.reset();
    if (this.visible) {
      this.load();
    }
  }

  private setVisible(visible: boolean): void {
    if (visible === this.visible) {
      return;
    }
    this.visible = visible;
    if (visible) {
      this.load();
    } else {
      this.reset();
    }
  }

  private reset(): void {
    this.request++;
    this.cancelRetry?.();
    this.cancelRetry = undefined;
    this.fileVisible = false;
    this.pixels = undefined;
    this.lease?.release();
    this.lease = undefined;
  }

  private load(): void {
    const path: string = this.path;
    if (path.length === 0) {
      return;
    }
    if (!LibraryRepository.instance().isGeneratedThumbnail(path, this.entryId)) {
      this.fileVisible = true;
      return;
    }
    const request: number = ++this.request;
    MetadataService.instance().touchThumbnail(path);
    this.acquireThumbnail(this.entryId, path, request);
  }

  private async acquireThumbnail(entryId: string, path: string, request: number): Promise<void> {
    const isVisible = (): boolean => this.visible && request === this.request &&
      this.path === path && this.entryId === entryId;
    const cache: ThumbnailMemoryCache = ThumbnailMemoryCache.instance();
    const result: ThumbnailLoad = await cache.acquire(entryId, path, isVisible);
    if (!isVisible()) {
      result.lease?.release();
      return;
    }
    if (result.lease !== undefined) {
      this.lease = result.lease;
      this.pixels = result.lease.pixels;
    } else if (result.failed) {
      MetadataService.instance().reportBrokenThumbnail(entryId, path);
      this.onError();
    } else if (result.wait !== ThumbnailWait.NONE) {
      this.cancelRetry = cache.onRetry(result, (): void => {
        if (isVisible()) {
          this.cancelRetry = undefined;
          this.acquireThumbnail(entryId, path, request);
        }
      });
    }
  }

  build() {
    Stack() {
      if (this.pixels !== undefined || this.fileVisible) {
        Image(this.pixels !== undefined ? this.pixels : fileUri.getUriFromPath(this.path))
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .syncLoad(false)
          .opacity(this.imageOpacity)
          .onComplete((): void => { if (this.visible) { this.onComplete(); } })
          .onError((): void => { if (this.visible) { this.onError(); } })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
    .onVisibleAreaChange([0.0], (visible: boolean, ratio: number): void => this.setVisible(visible && ratio > 0))
  }
}

@Component
export struct ThumbnailFailureBadge {
  build() {
    Text('!')
      .fontSize($r('app.float.caption_font_size'))
      .fontWeight(FontWeight.Bold)
      .fontColor($r('app.color.danger'))
      .backgroundColor($r('app.color.danger_soft'))
      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
      .borderRadius(4)
      .accessibilityText($r('app.string.thumbnail_unavailable'))
  }
}
