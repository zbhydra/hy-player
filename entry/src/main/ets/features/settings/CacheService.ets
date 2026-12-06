import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { DirectThumbnailService } from '../folders/DirectThumbnailService';

const DOMAIN: number = 0x0000;
const TAG: string = 'CacheService';
const HISTORY_DIR_NAME: string = 'history';

export class CacheClearResult {
  bytes: number = 0;
  removed: number = 0;
  historyEntries: number = 0;
}

export class CacheService {
  static async clearHistoryCache(context: common.UIAbilityContext): Promise<CacheClearResult> {
    const result: CacheClearResult = new CacheClearResult();
    await CacheService.clearDirectory(context.cacheDir, result);
    DirectThumbnailService.instance().onCacheCleared();
    await CacheService.clearDirectory(context.tempDir, result);
    await CacheService.clearDirectory(context.filesDir + '/' + HISTORY_DIR_NAME, result);
    hilog.info(DOMAIN, TAG, 'cache cleared bytes=%{public}d entries=%{public}d',
      result.bytes, result.removed);
    return result;
  }

  private static async clearDirectory(path: string, result: CacheClearResult): Promise<void> {
    try {
      if (!await fs.access(path)) {
        return;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'access failed code=%{public}d', (err as BusinessError).code);
      return;
    }
    let names: string[] = [];
    try {
      names = await fs.listFile(path);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'list failed code=%{public}d', (err as BusinessError).code);
      return;
    }
    for (let i = 0; i < names.length; i++) {
      const child: string = path + '/' + names[i];
      try {
        // lstat: never traverse symlinks when measuring or removing cache entries.
        const info: fs.Stat = await fs.lstat(child);
        if (info.isDirectory()) {
          result.bytes += await CacheService.directorySize(child);
          await fs.rmdir(child);
        } else {
          result.bytes += info.size;
          await fs.unlink(child);
        }
        result.removed++;
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'remove failed code=%{public}d', (err as BusinessError).code);
      }
    }
  }

  private static async directorySize(path: string, depth: number = 0): Promise<number> {
    if (depth > 16) {
      return 0;
    }
    let total: number = 0;
    let names: string[] = [];
    try {
      names = await fs.listFile(path);
    } catch (_err) {
      return total;
    }
    for (let i = 0; i < names.length; i++) {
      const child: string = path + '/' + names[i];
      try {
        const info: fs.Stat = await fs.lstat(child);
        total += info.isDirectory() ? await CacheService.directorySize(child, depth + 1) : info.size;
      } catch (_err) {
        // Skip vanished files.
      }
    }
    return total;
  }
}
