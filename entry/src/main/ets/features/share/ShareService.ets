import { common, Want, wantConstant } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { systemShare } from '@kit.ShareKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LibraryRepository, MediaEntry, MediaType } from '../../data/LibraryRepository';
import { PrivacyLockService } from '../privacy/PrivacyLockService';

const DOMAIN: number = 0x0000;
const TAG: string = 'ShareService';
const SYSTEM_SHARE_CAP: string = 'SystemCapability.Collaboration.SystemShare';
const ACTION_SEND_DATA: string = 'ohos.want.action.sendData';

export enum ShareError {
  NONE = '',
  UNSUPPORTED = 'share_error_unsupported',
  PRIVATE = 'share_error_private',
  NO_FILE = 'share_error_no_file',
  MISSING = 'share_error_missing',
  IPC = 'share_error_ipc',
  FAILED = 'share_error_failed'
}

export class ShareResult {
  ok: boolean = false;
  error: string = ShareError.NONE;
  shared: number = 0;
  skipped: number = 0;
}

/**
 * Share out through Share Kit (system share panel). Only sandbox file URIs are
 * passed; sourceUri (which may be a WebDAV/SMB/HTTP URL or carry a token) is
 * never shared. Private entries are rejected, and the caller must filter them
 * out of the library UI as well.
 */
export class ShareService {
  static canUseSystemShare(): boolean {
    try {
      return canIUse(SYSTEM_SHARE_CAP);
    } catch (err) {
      return false;
    }
  }

  static async shareEntries(context: common.UIAbilityContext,
    entries: MediaEntry[]): Promise<ShareResult> {
    const result: ShareResult = new ShareResult();
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    if (session < 0) {
      result.error = ShareError.FAILED;
      return result;
    }
    const available: MediaEntry[] = [];
    let privateCount: number = 0;
    for (let i = 0; i < entries.length; i++) {
      const entry: MediaEntry = entries[i];
      if (entry.privateItem) {
        result.skipped++;
        privateCount++;
        continue;
      }
      if (entry.mediaType !== MediaType.VIDEO && entry.mediaType !== MediaType.AUDIO) {
        result.skipped++;
        continue;
      }
      if (entry.missing || entry.sandboxPath.length === 0) {
        result.skipped++;
        continue;
      }
      let exists: boolean = false;
      try {
        exists = await fs.access(entry.sandboxPath);
      } catch (err) {
        exists = false;
      }
      if (!exists) {
        result.skipped++;
        continue;
      }
      available.push(entry);
    }
    if (session !== lock.foregroundSession()) {
      result.error = ShareError.FAILED;
      return result;
    }
    const records: systemShare.SharedRecord[] = [];
    const repo: LibraryRepository = LibraryRepository.instance();
    for (let i = 0; i < available.length; i++) {
      const entry: MediaEntry = available[i];
      const current: MediaEntry | undefined = repo.findEntry(entry.id);
      if (current === undefined || current.missing || current.sandboxPath !== entry.sandboxPath) {
        result.skipped++;
        continue;
      }
      if (current.privateItem) {
        result.skipped++;
        privateCount++;
        continue;
      }
      try {
        const record: systemShare.SharedRecord = {
          utd: current.mediaType === MediaType.VIDEO ?
            uniformTypeDescriptor.UniformDataType.VIDEO :
            uniformTypeDescriptor.UniformDataType.AUDIO,
          uri: fileUri.getUriFromPath(current.sandboxPath),
          title: current.title
        };
        records.push(record);
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'share file URI failed code=%{public}d', e.code);
        result.skipped++;
      }
    }

    if (records.length === 0) {
      result.error = privateCount > 0 ? ShareError.PRIVATE : ShareError.NO_FILE;
      return result;
    }
    if (!ShareService.canUseSystemShare()) {
      await ShareService.shareViaWant(context, records[0], result);
      if (result.ok) {
        result.shared = 1;
        result.skipped += records.length - 1;
      }
      return result;
    }

    try {
      const data: systemShare.SharedData = new systemShare.SharedData(records[0]);
      for (let i = 1; i < records.length; i++) {
        data.addRecord(records[i]);
      }
      const options: systemShare.ShareControllerOptions = {
        selectionMode: records.length > 1 ? systemShare.SelectionMode.BATCH :
          systemShare.SelectionMode.SINGLE
      };
      await new systemShare.ShareController(data).show(context, options);
      result.ok = true;
      result.shared = records.length;
      hilog.info(DOMAIN, TAG, 'system share panel closed records=%{public}d', records.length);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'system share failed code=%{public}d', e.code);
      result.ok = false;
      result.error = ShareService.mapError(e.code);
    }
    return result;
  }

  /**
   * Fallback for images without Share Kit: ask the system for an ACTION_SEND
   * target. Only the sandbox file URI is granted; no source URL or credential
   * is ever attached.
   */
  private static async shareViaWant(context: common.UIAbilityContext,
    record: systemShare.SharedRecord, result: ShareResult): Promise<void> {
    try {
      const want: Want = {
        action: ACTION_SEND_DATA,
        type: record.utd === uniformTypeDescriptor.UniformDataType.VIDEO ? 'video/*' : 'audio/*',
        uri: record.uri,
        flags: wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION
      };
      await context.startAbility(want);
      result.ok = true;
      hilog.info(DOMAIN, TAG, 'fallback ACTION_SEND started');
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'fallback ACTION_SEND failed code=%{public}d', e.code);
      result.ok = false;
      result.error = ShareService.mapError(e.code);
    }
  }

  private static mapError(code: number): string {
    if (code === 1003702001) {
      return ShareError.UNSUPPORTED;
    }
    if (code === 1003702002) {
      return ShareError.IPC;
    }
    return ShareError.FAILED;
  }
}
