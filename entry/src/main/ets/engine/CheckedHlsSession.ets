import { util } from '@kit.ArkTS';
import { media } from '@kit.MediaKit';
import { CheckedHlsAuthorization } from '../core/player/PlayerTypes';
import { ByteReadError, ByteReadFailure } from '../core/player/SeekableByteSource';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { supportsCheckedHlsTransport } from './CheckedHlsTransport';
import { HlsAcquisitionOwner, HlsPlaylistAcquisition } from './HlsPlaylistAcquisition';
import { HlsPlanError, HlsVodResourcePlan } from './HlsVodResourcePlan';
import { LazyHlsMediaLoader } from './LazyHlsMediaLoader';

// G-T1 gates the checked HLS route in normal builds.
const CHECKED_HLS_PLAYBACK_ENABLED: boolean = false;

export function supportsCheckedHlsPlayback(): boolean {
  return CHECKED_HLS_PLAYBACK_ENABLED && supportsCheckedHlsTransport() &&
    canIUse('SystemCapability.Multimedia.Media.Core');
}

/** One Engine A open owns the acquisition, rewritten plan and native delegate. */
export class CheckedHlsSession implements HlsAcquisitionOwner {
  readonly authorization: CheckedHlsAuthorization;
  readonly sessionId: string = util.generateRandomUUID(false).replace(/-/g, '').toLowerCase();
  readonly rootUrl: string;
  readonly stopped: Promise<void>;
  private readonly epoch: number;
  private readonly engineCurrent: () => boolean;
  private readonly authorizationLost: () => void;
  private readonly listeners: Set<() => void> = new Set<() => void>();
  private offOwner: (() => void) | undefined = undefined;
  private offConsent: (() => void) | undefined = undefined;
  private wake: () => void = (): void => {};
  private retired: boolean = false;
  private plan: HlsVodResourcePlan | undefined = undefined;

  constructor(authorization: CheckedHlsAuthorization, epoch: number, engineCurrent: () => boolean,
    authorizationLost: () => void) {
    this.authorization = authorization;
    this.rootUrl = authorization.rootUrl;
    this.epoch = epoch;
    this.engineCurrent = engineCurrent;
    this.authorizationLost = authorizationLost;
    this.stopped = new Promise<void>((resolve: () => void): void => { this.wake = resolve; });
  }

  isCurrent(): boolean {
    return !this.retired && this.engineCurrent() && this.authorization.isCurrent() &&
      this.authorization.rootUrl === this.rootUrl && this.authorization.networkEpoch === this.epoch &&
      PrivacyConsentService.instance().isCurrent(this.epoch);
  }

  isRetired(): boolean {
    return this.retired;
  }

  onRetired(listener: () => void): () => void {
    if (this.retired) {
      listener();
      return (): void => {};
    }
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  retire(): void {
    if (this.retired) {
      return;
    }
    this.retired = true;
    this.wake();
    this.plan?.cancel();
    this.plan = undefined;
    const listeners: Array<() => void> = Array.from(this.listeners);
    this.listeners.clear();
    for (const listener of listeners) {
      try {
        listener();
      } catch (err) {
        // Run the remaining retirement callbacks if cleanup has already raced.
      }
    }
    const offOwner: (() => void) | undefined = this.offOwner;
    const offConsent: (() => void) | undefined = this.offConsent;
    this.offOwner = undefined;
    this.offConsent = undefined;
    offConsent?.();
    try {
      offOwner?.();
    } catch (err) {
      // The source owner can have been disposed before playback teardown.
    }
  }

  async acquire(): Promise<string> {
    if (!supportsCheckedHlsPlayback()) {
      throw new HlsPlanError('unsupported');
    }
    this.requireCurrent();
    this.offConsent = PrivacyConsentService.instance().onRevoked((): void => this.retire());
    const detach: () => void = this.authorization.onRetired((): void => {
      this.retire();
      this.authorizationLost();
    });
    if (this.retired) {
      detach();
    } else {
      this.offOwner = detach;
    }
    this.requireCurrent();
    const plan: HlsVodResourcePlan = await new HlsPlaylistAcquisition(this, this.epoch).start();
    if (!this.isCurrent()) {
      plan.cancel();
      this.requireCurrent();
    }
    this.plan = plan;
    return plan.rootId;
  }

  createMediaSource(onFailure: (failure: ByteReadFailure) => void): media.MediaSource {
    const plan: HlsVodResourcePlan | undefined = this.plan;
    this.requireCurrent();
    if (plan === undefined) {
      throw new ByteReadError(ByteReadFailure.LOADER_REJECTED);
    }
    const source: media.MediaSource = media.createMediaSourceWithUrl(plan.rootId);
    source.setMediaResourceLoaderDelegate(new LazyHlsMediaLoader(plan, this.epoch, onFailure));
    return source;
  }

  private requireCurrent(): void {
    if (!this.isCurrent()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
  }
}
