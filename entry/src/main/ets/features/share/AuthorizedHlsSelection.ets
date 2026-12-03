import { util } from '@kit.ArkTS';
import { CheckedHlsAuthorization, MediaItem, MediaSpec } from '../../core/player/PlayerTypes';
import { parsePlaylistUrl, PlaylistUrl } from '../../core/player/PlaylistUrl';
import { supportsCheckedHlsPlayback } from '../../engine/CheckedHlsSession';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { PrivacyLockService } from '../privacy/PrivacyLockService';

/** A confirmed Open With selection until its single PlayerPage takes ownership. */
export class AuthorizedHlsSelection implements CheckedHlsAuthorization {
  readonly rootUrl: string;
  readonly networkEpoch: number;
  private readonly foregroundSession: number;
  private readonly title: string;
  private readonly startMs: number;
  private readonly listeners: Set<() => void> = new Set<() => void>();
  private receiverCurrent: (() => boolean) | undefined = undefined;
  private offConsent: (() => void) | undefined = undefined;
  private retired: boolean = false;

  private constructor(target: string, title: string, startMs: number, epoch: number, session: number) {
    this.rootUrl = target;
    this.title = title;
    this.startMs = startMs;
    this.networkEpoch = epoch;
    this.foregroundSession = session;
    this.offConsent = PrivacyConsentService.instance().onRevoked((): void => this.retire());
  }

  static canOffer(target: string): boolean {
    const link: PlaylistUrl | undefined = parsePlaylistUrl(target);
    return link?.secure === true && link.extension === 'm3u8' && supportsCheckedHlsPlayback();
  }

  static confirm(target: string, title: string, startMs: number, epoch: number): AuthorizedHlsSelection | undefined {
    const session: number = PrivacyLockService.instance().foregroundSession();
    if (session < 0 || !PrivacyConsentService.instance().isCurrent(epoch) ||
      !AuthorizedHlsSelection.canOffer(target)) {
      return undefined;
    }
    return new AuthorizedHlsSelection(target, title, startMs, epoch, session);
  }

  /** The route identifier carries the selection in process. */
  canHandoff(): boolean {
    return this.receiverCurrent === undefined && this.contextCurrent();
  }

  take(receiverCurrent: () => boolean): MediaItem | undefined {
    if (!this.canHandoff() || !receiverCurrent()) {
      return undefined;
    }
    this.receiverCurrent = receiverCurrent;
    const spec: MediaSpec = MediaSpec.checkedHlsVod(this, this.title);
    spec.stableKey = 'hls-open:' + util.generateRandomUUID(false);
    return new MediaItem(spec.stableKey, this.title, spec, this.startMs);
  }

  contextCurrent(): boolean {
    if (!this.retired && (!PrivacyConsentService.instance().isCurrent(this.networkEpoch) ||
      PrivacyLockService.instance().foregroundSession() !== this.foregroundSession)) {
      this.retire();
    }
    return !this.retired;
  }

  isCurrent(): boolean {
    if (!this.contextCurrent() || this.receiverCurrent === undefined) {
      return false;
    }
    if (!this.receiverCurrent()) {
      this.retire();
      return false;
    }
    return true;
  }

  onRetired(listener: () => void): () => void {
    if (!this.contextCurrent()) {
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
    this.receiverCurrent = undefined;
    this.offConsent?.();
    this.offConsent = undefined;
    const listeners: Array<() => void> = Array.from(this.listeners);
    this.listeners.clear();
    for (const listener of listeners) {
      try {
        listener();
      } catch (err) {
        // Remaining subscribers still need to close their reads.
      }
    }
  }
}
