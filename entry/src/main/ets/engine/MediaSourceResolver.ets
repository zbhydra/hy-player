import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { resourceManager } from '@kit.LocalizationKit';
import { media } from '@kit.MediaKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  classifyPlaybackError,
  MediaKind,
  MediaSpec,
  PlaybackError,
  PlayerErrorStage
} from '../core/player/PlayerTypes';
import { ByteReadError, ByteReadFailure, SeekableByteSource } from '../core/player/SeekableByteSource';
import { CheckedHlsSession } from './CheckedHlsSession';
import { HlsPlanError } from './HlsVodResourcePlan';
import { SeekableMediaLoader } from './SeekableMediaLoader';

const DOMAIN: number = 0x0000;
const TAG: string = 'MediaSourceResolver';

/** Resolve failure carrying the already-classified PlaybackError. */
export class MediaResolveError extends Error {
  code: number;
  playerError: PlaybackError;

  constructor(code: number, stage: PlayerErrorStage, message: string) {
    super(message);
    this.name = 'MediaResolveError';
    this.code = code;
    this.playerError = classifyPlaybackError(code, stage, message);
  }
}

export function mediaReadErrorCode(failure: ByteReadFailure): number {
  switch (failure) {
    case ByteReadFailure.NOT_FOUND: return 5411007;
    case ByteReadFailure.ACCESS_DENIED:
    case ByteReadFailure.AUTHENTICATION: return 5411006;
    case ByteReadFailure.TIMEOUT: return 5400104;
    case ByteReadFailure.CERTIFICATE: return 5411010;
    case ByteReadFailure.RANGE_UNSUPPORTED: return 5411011;
    case ByteReadFailure.LOADER_REJECTED: return 801;
    default: return 5400103;
  }
}

/**
 * AVPlayer owns the descriptor until reset or release. The loader can cancel
 * its producer as soon as the current source is retired.
 */
export class ResolvedMedia {
  spec: MediaSpec;
  kind: MediaKind;
  fd: number = -1;
  offset: number = 0;
  length: number = 0;
  url: string = '';
  headers: Record<string, string> | undefined = undefined;
  useMediaSource: boolean = false;
  byteSource: SeekableByteSource | undefined = undefined;
  loader: SeekableMediaLoader | undefined = undefined;
  checkedHls: CheckedHlsSession | undefined = undefined;
  private releaseHook: (() => Promise<void>) | undefined = undefined;
  private released: boolean = false;

  constructor(spec: MediaSpec) {
    this.spec = spec;
    this.kind = spec.kind;
  }

  setReleaseHook(hook: () => Promise<void>): void {
    this.releaseHook = hook;
  }

  async release(): Promise<void> {
    if (this.released) {
      return;
    }
    this.released = true;
    this.loader?.dispose();
    const hook: (() => Promise<void>) | undefined = this.releaseHook;
    this.releaseHook = undefined;
    if (hook === undefined) {
      return;
    }
    try {
      await hook();
      hilog.info(DOMAIN, TAG, 'source released kind=%{public}s', this.spec.logLabel());
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'source release failed code=%{public}d', e.code);
    }
  }
}

export class MediaSourceResolver {
  private context: common.UIAbilityContext | undefined = undefined;
  private readonly seekableFor: ((url: string) => SeekableByteSource | undefined) | undefined;

  constructor(context?: common.UIAbilityContext, seekableFor?: (url: string) => SeekableByteSource | undefined) {
    this.context = context;
    this.seekableFor = seekableFor;
  }

  setContext(context: common.UIAbilityContext): void {
    this.context = context;
  }

  async resolve(spec: MediaSpec, allowSeekable: boolean = true, checkedHls?: CheckedHlsSession): Promise<ResolvedMedia> {
    if (spec.checkedHls !== undefined) {
      return this.resolveCheckedHls(spec, checkedHls);
    }
    if (spec.kind === MediaKind.RAWFILE) {
      return this.resolveRawfile(spec);
    }
    if (spec.kind === MediaKind.FD) {
      return this.resolveFd(spec);
    }
    return this.resolveUrl(spec, allowSeekable);
  }

  createMediaSource(resolved: ResolvedMedia, onReadFailure: (failure: ByteReadFailure) => void): media.MediaSource {
    if (!resolved.useMediaSource) {
      throw new MediaResolveError(5400102, PlayerErrorStage.OPEN,
        'createMediaSource requested for a non-MediaSource resolved source');
    }
    if (resolved.checkedHls !== undefined) {
      return resolved.checkedHls.createMediaSource(onReadFailure);
    }
    const byteSource: SeekableByteSource | undefined = resolved.byteSource;
    if (byteSource === undefined) {
      return media.createMediaSourceWithUrl(resolved.url, resolved.headers);
    }
    const loader: SeekableMediaLoader = new SeekableMediaLoader(resolved.url, byteSource, onReadFailure);
    resolved.loader = loader;
    const source: media.MediaSource = media.createMediaSourceWithUrl(resolved.url);
    source.setMediaResourceLoaderDelegate(loader);
    return source;
  }

  private async resolveRawfile(spec: MediaSpec): Promise<ResolvedMedia> {
    if (spec.rawfileName.length === 0) {
      throw new MediaResolveError(5400103, PlayerErrorStage.OPEN, 'rawfile name is empty');
    }
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) {
      throw new MediaResolveError(5400103, PlayerErrorStage.OPEN,
        'rawfile resolve requires UIAbilityContext');
    }
    const resolved: ResolvedMedia = new ResolvedMedia(spec);
    // engine input form is an fd even though the spec kind is rawfile
    resolved.kind = MediaKind.FD;
    try {
      const raw: resourceManager.RawFileDescriptor = await context.resourceManager.getRawFd(spec.rawfileName);
      resolved.fd = raw.fd;
      resolved.offset = raw.offset;
      resolved.length = raw.length;
      resolved.setReleaseHook(async (): Promise<void> => {
        await context.resourceManager.closeRawFd(spec.rawfileName);
      });
      hilog.info(DOMAIN, TAG, 'resolved rawfile off=%{public}d len=%{public}d', raw.offset, raw.length);
      return resolved;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.error(DOMAIN, TAG, 'getRawFd failed code=%{public}d', e.code);
      throw new MediaResolveError(5400103, PlayerErrorStage.OPEN, 'getRawFd failed code=' + e.code);
    }
  }

  private resolveFd(spec: MediaSpec): ResolvedMedia {
    if (spec.fd < 0) {
      throw new MediaResolveError(5400108, PlayerErrorStage.OPEN, 'invalid fd=' + spec.fd);
    }
    const resolved: ResolvedMedia = new ResolvedMedia(spec);
    resolved.fd = spec.fd;
    resolved.offset = spec.offset;
    resolved.length = spec.length;
    hilog.info(DOMAIN, TAG, 'resolved fd off=%{public}d len=%{public}d', spec.offset, spec.length);
    return resolved;
  }

  private async resolveCheckedHls(spec: MediaSpec, session?: CheckedHlsSession): Promise<ResolvedMedia> {
    if (session === undefined || spec.checkedHls !== session.authorization || spec.url !== session.rootUrl ||
      spec.kind !== MediaKind.URL || !spec.isHls() || spec.isLive() || spec.hasHeaders()) {
      throw new MediaResolveError(801, PlayerErrorStage.OPEN, 'Checked HLS requires an authorized HTTPS playlist');
    }
    try {
      const rootId: string = await session.acquire();
      const resolved: ResolvedMedia = new ResolvedMedia(spec);
      resolved.url = rootId;
      resolved.useMediaSource = true;
      resolved.checkedHls = session;
      resolved.setReleaseHook(async (): Promise<void> => { session.retire(); });
      return resolved;
    } catch (err) {
      const code: number = err instanceof HlsPlanError ? 801 :
        err instanceof ByteReadError ? mediaReadErrorCode(err.failure) : 5400103;
      throw new MediaResolveError(code, PlayerErrorStage.OPEN, 'Checked HLS playlist unavailable');
    }
  }

  private resolveUrl(spec: MediaSpec, allowSeekable: boolean): ResolvedMedia {
    if (spec.url.length === 0) {
      throw new MediaResolveError(401, PlayerErrorStage.OPEN, 'empty media URL');
    }
    const lower: string = spec.url.toLowerCase();
    if (lower.indexOf('http://') !== 0 && lower.indexOf('https://') !== 0) {
      // M1 only routes http/https; smb/rtsp/rtmp/WebDAV are F4/N1 or out of scope.
      throw new MediaResolveError(801, PlayerErrorStage.OPEN,
        'unsupported media URL scheme');
    }
    const live: boolean = spec.isLive();
    if (live && !lower.startsWith('https://')) {
      throw new MediaResolveError(5411012, PlayerErrorStage.OPEN, 'FLV live source requires HTTPS');
    }
    const resolved: ResolvedMedia = new ResolvedMedia(spec);
    resolved.url = spec.url;
    resolved.headers = spec.headers;
    const dash: boolean = spec.isDash();
    if (allowSeekable && !live && !spec.isHls() && !dash && !spec.hasHeaders()) {
      resolved.byteSource = this.seekableFor?.(spec.url);
    }
    resolved.useMediaSource = live || dash || resolved.byteSource !== undefined || spec.isHls() || spec.hasHeaders();
    hilog.info(DOMAIN, TAG, 'resolved kind=%{public}s headers=%{public}s mediaSource=%{public}s',
      spec.logLabel(),
      spec.hasHeaders() ? 'true' : 'false', resolved.useMediaSource ? 'true' : 'false');
    return resolved;
  }
}
