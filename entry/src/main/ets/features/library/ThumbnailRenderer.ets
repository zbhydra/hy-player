import { image } from '@kit.ImageKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { media } from '@kit.MediaKit';
import { MediaEntry, MetadataUpdate } from '../../data/LibraryRepository';
import { MAX_THUMBNAIL_FILE_BYTES } from './ThumbnailDiskCache';

const FRAME_TIMEOUT_MS: number = 8000;

function metadataNumber(value: string | undefined): number {
  if (value === undefined) {
    return 0;
  }
  const parsed: number = Number.parseInt(value, 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : 0;
}

export async function readMediaDetails(extractor: media.AVMetadataExtractor, update: MetadataUpdate): Promise<void> {
  try {
    const info: media.AVMetadata = await extractor.fetchMetadata();
    update.durationMs = metadataNumber(info.duration);
    update.width = metadataNumber(info.videoWidth);
    update.height = metadataNumber(info.videoHeight);
    update.metadataState = 1;
  } catch (err) {
    update.metadataState = 2;
  }
}

function videoOutput(width: number, height: number, large: boolean): media.OutputSize {
  const maxWidth: number = large ? 512 : 320;
  const maxHeight: number = large ? 288 : 180;
  if (width <= 0 || height <= 0) {
    return { width: maxWidth, height: maxHeight };
  }
  const scale: number = Math.min(1, maxWidth / width, maxHeight / height);
  return { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) };
}

async function saveFrame(pixelMap: image.PixelMap, target: string, canContinue: () => boolean): Promise<string> {
  const staging: string = target + '.part';
  const packer: image.ImagePacker = image.createImagePacker();
  try {
    if (!canContinue()) {
      return '';
    }
    const destination: fs.File = await fs.open(staging, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      const setting: image.PackingOption = { format: 'image/webp', quality: 75 };
      await packer.packToFile(pixelMap, destination.fd, setting);
      await fs.fsync(destination.fd);
    } finally {
      await fs.close(destination);
    }
    if (!canContinue()) {
      return '';
    }
    const packed: fs.Stat = await fs.stat(staging);
    if (packed.size <= 0 || packed.size > MAX_THUMBNAIL_FILE_BYTES) {
      throw new Error('Invalid thumbnail size');
    }
    if (!canContinue()) {
      return '';
    }
    await fs.rename(staging, target);
    return target;
  } finally {
    await packer.release().catch((): void => {});
    await fs.unlink(staging).catch((): void => {});
  }
}

async function fetchVideoFrame(generator: media.AVImageGenerator, timeUs: number,
  output: media.OutputSize): Promise<image.PixelMap> {
  let expired: boolean = false;
  let timer: number = -1;
  const capture: Promise<image.PixelMap> = generator.fetchScaledFrameByTime(timeUs,
    media.AVImageQueryOptions.AV_IMAGE_QUERY_CLOSEST_SYNC, output).then(async (pixels: image.PixelMap) => {
    if (expired) {
      await pixels.release().catch((): void => {});
      throw new Error('Thumbnail capture timed out');
    }
    return pixels;
  });
  const timeout: Promise<image.PixelMap> = new Promise<image.PixelMap>((resolve, reject): void => {
    timer = setTimeout((): void => {
      expired = true;
      reject(new Error('Thumbnail capture timed out'));
    }, FRAME_TIMEOUT_MS);
  });
  try {
    return await Promise.race([capture, timeout]);
  } finally {
    clearTimeout(timer);
  }
}

export async function writeVideoFrame(source: fs.File, size: number, entry: MediaEntry, update: MetadataUpdate,
  large: boolean, target: string, canContinue: () => boolean): Promise<string> {
  const dup: fs.File = fs.dup(source.fd);
  try {
    const generator: media.AVImageGenerator = await media.createAVImageGenerator();
    try {
      if (!canContinue()) {
        return '';
      }
      const descriptor: media.AVFileDescriptor = { fd: dup.fd, offset: 0, length: size };
      generator.fdSrc = descriptor;
      const duration: number = update.durationMs ?? entry.durationMs;
      const timeUs: number = duration > 0 ? Math.min(1000000, Math.floor(duration * 100)) : 1000000;
      const output: media.OutputSize = videoOutput(update.width ?? entry.width, update.height ?? entry.height, large);
      const pixels: image.PixelMap = await fetchVideoFrame(generator, timeUs, output);
      try {
        return await saveFrame(pixels, target, canContinue);
      } finally {
        await pixels.release().catch((): void => {});
      }
    } finally {
      await generator.release().catch((): void => {});
    }
  } finally {
    await fs.close(dup).catch((): void => {});
  }
}

export async function writeAlbumCover(extractor: media.AVMetadataExtractor, large: boolean,
  target: string, canContinue: () => boolean): Promise<string> {
  let cover: image.PixelMap;
  try {
    cover = await extractor.fetchAlbumCover();
  } catch (err) {
    const code: number = (err as BusinessError).code;
    if (code === 5400102 || code === 5400106) {
      return '';
    }
    throw err as Error;
  }
  try {
    const info: image.ImageInfo = await cover.getImageInfo();
    const dimension: number = large ? 512 : 320;
    const scale: number = Math.min(1, dimension / Math.max(info.size.width, info.size.height));
    if (scale < 1) {
      await cover.scale(scale, scale);
    }
    return await saveFrame(cover, target, canContinue);
  } finally {
    await cover.release().catch((): void => {});
  }
}
