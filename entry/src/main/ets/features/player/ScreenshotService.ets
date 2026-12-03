import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'Screenshot';

export enum ScreenshotResult {
  SAVED = 0,
  CANCELLED = 1,
  NOT_READY = 2,
  FAILED = 3
}

/**
 * Captures the XComponent surface (video frame only, no OSD), encodes it to a
 * cache PNG immediately, then copies it to a user-chosen document URI. The
 * PixelMap is released before the picker opens, so a 4K frame is not held
 * while the user browses. No path/title/URI is ever logged.
 */
export class ScreenshotService {
  static async captureToFile(context: common.UIAbilityContext,
    surfaceId: string,
    isCancelled: () => boolean = (): boolean => false): Promise<ScreenshotResult> {
    if (surfaceId.length === 0) {
      return ScreenshotResult.NOT_READY;
    }
    const name: string = ScreenshotService.fileName();
    const tempPath: string = context.cacheDir + '/' + name;
    let pixelMap: image.PixelMap | undefined = undefined;
    let tempFile: fs.File | undefined = undefined;
    let destFile: fs.File | undefined = undefined;
    let packer: image.ImagePacker | undefined = undefined;
    try {
      pixelMap = await image.createPixelMapFromSurface(surfaceId);
      tempFile = await fs.open(tempPath,
        fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      packer = image.createImagePacker();
      await packer.packToFile(pixelMap, tempFile.fd, {
        format: 'image/png',
        quality: 100
      });
      await fs.close(tempFile);
      tempFile = undefined;
      await pixelMap.release();
      pixelMap = undefined;
      await packer.release();
      packer = undefined;
      if (isCancelled()) {
        return ScreenshotResult.CANCELLED;
      }

      const uriPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const uris: string[] = await uriPicker.save({ newFileNames: [name] });
      if (uris.length === 0) {
        return ScreenshotResult.CANCELLED;
      }
      destFile = await fs.open(uris[0],
        fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      await fs.copyFile(tempPath, destFile.fd);
      return ScreenshotResult.SAVED;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      const code: number = e.code !== undefined ? e.code : -1;
      hilog.warn(DOMAIN, TAG, 'screenshot failed code=%{public}d', code);
      // Surface/buffer no longer available (rotation, loss, page switch).
      if (code === 401 || code === 62980105 || code === 62980178) {
        return ScreenshotResult.NOT_READY;
      }
      return ScreenshotResult.FAILED;
    } finally {
      if (tempFile !== undefined) {
        await fs.close(tempFile).catch((): void => {});
      }
      if (destFile !== undefined) {
        await fs.close(destFile).catch((): void => {});
      }
      if (packer !== undefined) {
        await packer.release().catch((): void => {});
      }
      if (pixelMap !== undefined) {
        await pixelMap.release().catch((): void => {});
      }
      // fs.unlink does not accept a DocumentViewPicker URI; a target file
      // created by the picker before a failure is left as a known residual.
      await fs.unlink(tempPath).catch((): void => {});
    }
  }

  private static two(value: number): string {
    return value < 10 ? '0' + value : '' + value;
  }

  private static fileName(): string {
    const now: Date = new Date();
    return 'hyplayer-' + now.getFullYear() + ScreenshotService.two(now.getMonth() + 1) +
      ScreenshotService.two(now.getDate()) + '-' + ScreenshotService.two(now.getHours()) +
      ScreenshotService.two(now.getMinutes()) + ScreenshotService.two(now.getSeconds()) + '.png';
  }
}
