import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'CacheService';
const HISTORY_DIR_NAME: string = 'history';

export class CacheClearResult {
  bytes: number = 0;
  removed: number = 0;
  /** Library history rows cleared by the caller (playback progress reset). */
  historyEntries: number = 0;
}

/**
 * Shell-owned cache maintenance.
 *
 * Clears the app cache/temp directories and the reserved `filesDir/history`
 * cache directory when present. Playback history is cleared by SettingsPage
 * through LibraryRepository.clearHistory(); this service never touches the
 * library JSON, imported media, favorites or playlists.
 */
export class CacheService {
  static async clearHistoryCache(context: common.UIAbilityContext): Promise<CacheClearResult> {
    const result: CacheClearResult = new CacheClearResult();
    await CacheService.clearDirectory(context.cacheDir, result);
    await CacheService.clearDirectory(context.tempDir, result);
    await CacheService.clearDirectory(context.filesDir + '/' + HISTORY_DIR_NAME, result);
    hilog.info(DOMAIN, TAG, 'cache cleared bytes=%{public}d entries=%{public}d',
      result.bytes, result.removed);
    return result;
  }

  private static async clearDirectory(path: string, result: CacheClearResult): Promise<void> {
    let exists: boolean = false;
    try {
      exists = await fs.access(path);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'access failed code=%{public}d', e.code);
      return;
    }
    if (!exists) {
      return;
    }

    let names: string[] = [];
    try {
      names = await fs.listFile(path);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'list failed code=%{public}d', e.code);
      return;
    }

    for (let i = 0; i < names.length; i++) {
      const child: string = path + '/' + names[i];
      try {
        const info: fs.Stat = await fs.stat(child);
        if (info.isDirectory()) {
          result.bytes += await CacheService.directorySize(child);
          await fs.rmdir(child);
        } else {
          result.bytes += info.size;
          await fs.unlink(child);
        }
        result.removed++;
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'remove failed code=%{public}d', e.code);
      }
    }
  }

  private static async directorySize(path: string): Promise<number> {
    let total: number = 0;
    let names: string[] = [];
    try {
      names = await fs.listFile(path);
    } catch (err) {
      return total;
    }
    for (let i = 0; i < names.length; i++) {
      const child: string = path + '/' + names[i];
      try {
        const info: fs.Stat = await fs.stat(child);
        if (info.isDirectory()) {
          total += await CacheService.directorySize(child);
        } else {
          total += info.size;
        }
      } catch (err) {
        // A file may disappear while the cache is being measured; skip it.
      }
    }
    return total;
  }
}
