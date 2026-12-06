import { MediaType } from '../../data/LibraryRepository';
import { DirectMediaFile } from './DirectMedia';
import { DirectThumbnailService } from './DirectThumbnailService';

/** Shows an icon until the cover is ready. Leaving the screen cancels the request. */
@Component
export struct DirectThumbnail {
  file: DirectMediaFile = new DirectMediaFile();
  folder: boolean = false;
  @State private uri: string = '';
  private cancel: () => void = (): void => {};

  aboutToAppear(): void {
    this.cancel = DirectThumbnailService.instance().request(this.file, (uri: string): void => {
      this.uri = uri;
    });
  }

  aboutToDisappear(): void {
    this.cancel();
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph(this.folder ? $r('sys.symbol.folder_fill') :
        (this.file.mediaType === MediaType.AUDIO ? $r('sys.symbol.music') : $r('sys.symbol.film')))
        .fontSize(26)
        .fontColor([$r('app.color.accent')])
      if (this.uri.length > 0) {
        Image(this.uri)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .onError((): void => {
            this.uri = '';
          })
      }
      if (this.folder && this.uri.length > 0) {
        SymbolGlyph($r('sys.symbol.folder_fill'))
          .fontSize(18)
          .fontColor([Color.White])
          .position({ right: 4, bottom: 4 })
      }
    }
    .width(112)
    .height(63)
    .clip(true)
    .borderRadius($r('app.float.radius_s'))
    .backgroundColor($r('app.color.chip_background'))
    .accessibilityLevel('no')
  }
}
