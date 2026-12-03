import { util } from '@kit.ArkTS';
import { ByteReadError, ByteReadFailure } from '../core/player/SeekableByteSource';
import { PrivacyConsentService } from '../features/privacy/PrivacyConsentService';
import { CheckedHlsRead, supportsCheckedHlsTransport } from './CheckedHlsTransport';
import { resolveHlsTarget } from './HlsPlanTargets';
import {
  admitHlsRendition, admitHlsRoot, HlsPlaylistInput, HlsSessionGrant, HlsTarget, HlsVodResourcePlan
} from './HlsVodResourcePlan';

export interface HlsAcquisitionOwner extends HlsSessionGrant {
  onRetired(listener: () => void): () => void;
}

class ScopedHlsGrant implements HlsSessionGrant {
  readonly sessionId: string;
  readonly rootUrl: string;
  private readonly owner: HlsAcquisitionOwner;
  private readonly consent: PrivacyConsentService;
  private readonly epoch: number;
  private retired: boolean = false;

  constructor(owner: HlsAcquisitionOwner, consent: PrivacyConsentService, epoch: number) {
    this.sessionId = owner.sessionId;
    this.rootUrl = owner.rootUrl;
    this.owner = owner;
    this.consent = consent;
    this.epoch = epoch;
  }

  isCurrent(): boolean {
    return !this.retired && this.owner.isCurrent() && this.owner.sessionId === this.sessionId &&
      this.owner.rootUrl === this.rootUrl && this.consent.isCurrent(this.epoch);
  }

  retire(): void {
    this.retired = true;
  }
}

class PlaylistSnapshot implements HlsPlaylistInput {
  readonly url: string;
  readonly text: string;

  constructor(url: string, text: string) {
    this.url = url;
    this.text = text;
  }
}

function playlistText(body: ArrayBuffer): string {
  const bytes: Uint8Array = new Uint8Array(body);
  if (bytes.length >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) {
    throw new ByteReadError(ByteReadFailure.IO);
  }
  try {
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true });
    return decoder.decodeToString(bytes);
  } catch (err) {
    throw new ByteReadError(ByteReadFailure.IO);
  }
}

/** One explicitly started acquisition for a source owner and its captured network consent. */
export class HlsPlaylistAcquisition {
  private readonly owner: HlsAcquisitionOwner;
  private readonly epoch: number;
  private readonly grant: ScopedHlsGrant;
  private started: boolean = false;

  constructor(owner: HlsAcquisitionOwner, epoch: number) {
    this.owner = owner;
    this.epoch = epoch;
    this.grant = new ScopedHlsGrant(owner, PrivacyConsentService.instance(), epoch);
  }

  async start(): Promise<HlsVodResourcePlan> {
    const current = (): boolean => this.grant.isCurrent();
    if (this.started || !current() || !supportsCheckedHlsTransport()) {
      throw new ByteReadError(ByteReadFailure.UNAVAILABLE);
    }
    this.started = true;
    const root: HlsTarget = admitHlsRoot(this.grant, resolveHlsTarget);
    const read: CheckedHlsRead = new CheckedHlsRead();
    let plan: HlsVodResourcePlan | undefined = undefined;
    let published: boolean = false;
    let timer: number = -1;
    const retire = (): void => {
      this.grant.retire();
      read.cancel(ByteReadFailure.UNAVAILABLE);
      plan?.cancel();
    };
    const offOwner: () => void = this.owner.onRetired(retire);
    const offConsent: () => void = PrivacyConsentService.instance().onRevoked(retire);
    const unsubscribe = (): void => {
      offConsent();
      offOwner();
    };
    try {
      timer = read.startTimer(current);
      const rootBytes: ArrayBuffer = await read.fetch(root.url, 'playlist', this.epoch, current);
      read.remainingTime(current);
      const rootText: string = playlistText(rootBytes);
      const rendition: HlsTarget | undefined = admitHlsRendition(this.grant, rootText, resolveHlsTarget);
      let snapshot: PlaylistSnapshot | undefined = undefined;
      if (rendition !== undefined) {
        const bytes: ArrayBuffer = await read.fetch(rendition.url, 'playlist', this.epoch, current);
        read.remainingTime(current);
        snapshot = new PlaylistSnapshot(rendition.url, playlistText(bytes));
      }
      read.remainingTime(current);
      plan = HlsVodResourcePlan.create(this.grant, rootText, snapshot, resolveHlsTarget);
      read.remainingTime(current);
      plan.onCancel(unsubscribe);
      published = true;
      return plan;
    } finally {
      if (timer >= 0) {
        clearTimeout(timer);
      }
      if (!published) {
        retire();
        unsubscribe();
      }
    }
  }
}
