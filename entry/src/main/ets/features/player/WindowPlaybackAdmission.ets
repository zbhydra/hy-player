import type { UIContext } from '@kit.ArkUI';

export const WINDOW_PLAYBACK_STORAGE_KEY: string = 'window.playbackAdmission';
export const WINDOW_PLAYBACK_ROUTE_KEY: string = 'windowPlaybackId';

export class WindowPlaybackOwner {
  readonly id: number;
  readonly inline: boolean;
  readonly canStart: () => boolean;
  route: Object | undefined = undefined;
  discard: (() => void) | undefined = undefined;
  close: (() => Promise<void>) | undefined = undefined;
  retiring: boolean = false;
  closing: Promise<boolean> | undefined = undefined;

  constructor(id: number, inline: boolean, canStart: () => boolean) {
    this.id = id;
    this.inline = inline;
    this.canStart = canStart;
  }
}

export class WindowPlaybackAdmission {
  private current: WindowPlaybackOwner | undefined = undefined;
  // Only the most recent valid request can reserve the window after a release wait.
  private revision: number = 0;
  private running: boolean = true;

  static fromContext(context: UIContext): WindowPlaybackAdmission | undefined {
    return context.getSharedLocalStorage()?.get<WindowPlaybackAdmission>(WINDOW_PLAYBACK_STORAGE_KEY);
  }

  static routeOrigin(context: UIContext): () => boolean {
    const navigation = context.getRouter();
    const origin = navigation.getState();
    return (): boolean => {
      const current = navigation.getState();
      return origin !== undefined && current?.index === origin.index && current.name === origin.name;
    };
  }

  activate(): void {
    this.running = true;
  }

  suspend(): Promise<boolean> {
    this.running = false;
    this.revision++;
    return this.retire(this.current);
  }

  async reserve(canStart: () => boolean, inline: boolean = false,
    originActive: () => boolean = (): boolean => true): Promise<WindowPlaybackOwner | undefined> {
    if (!this.running || !originActive() || !canStart()) {
      return undefined;
    }
    const id: number = ++this.revision;
    const previous: WindowPlaybackOwner | undefined = this.current;
    if (previous !== undefined && !await this.retire(previous)) {
      return undefined;
    }
    if (!this.running || this.revision !== id || !originActive() || !canStart()) {
      return undefined;
    }
    const owner: WindowPlaybackOwner = new WindowPlaybackOwner(id, inline, canStart);
    this.current = owner;
    return owner;
  }

  isCurrent(owner: WindowPlaybackOwner): boolean {
    return this.running && this.current === owner && !owner.retiring;
  }

  bindRoute(owner: WindowPlaybackOwner, params: Record<string, Object>, discard?: () => void): boolean {
    const route: Object | undefined = params['handoffId'] ?? params['directPlaybackId'];
    if (!this.isCurrent(owner) || owner.route !== undefined || route === undefined || !owner.canStart()) {
      return false;
    }
    owner.route = route;
    owner.discard = discard;
    params[WINDOW_PLAYBACK_ROUTE_KEY] = owner.id;
    return true;
  }

  claim(params: Record<string, Object> | undefined, inline: boolean, canStart: () => boolean,
    close: () => Promise<void>): WindowPlaybackOwner | undefined {
    const id: Object | undefined = params?.[WINDOW_PLAYBACK_ROUTE_KEY];
    let owner: WindowPlaybackOwner | undefined = this.current;
    if (id === undefined) {
      if (!this.running || inline || owner !== undefined ||
        params?.['handoffId'] !== undefined || params?.['directPlaybackId'] !== undefined || !canStart()) {
        return undefined;
      }
      owner = new WindowPlaybackOwner(++this.revision, false, canStart);
      this.current = owner;
    } else {
      const route: Object | undefined = params?.['handoffId'] ?? params?.['directPlaybackId'];
      if (owner === undefined || !this.isCurrent(owner) || id !== owner.id || owner.inline !== inline ||
        owner.close !== undefined || route === undefined || route !== owner.route) {
        return undefined;
      }
      if (!canStart() || !owner.canStart()) {
        this.cancelReservation(owner);
        return undefined;
      }
    }
    owner.discard = undefined;
    owner.close = close;
    return owner;
  }

  cancelReservation(owner: WindowPlaybackOwner): void {
    if (this.current === owner && owner.close === undefined) {
      this.current = undefined;
      owner.discard?.();
      owner.discard = undefined;
    }
  }

  retireInline(): Promise<boolean> {
    return this.retire(this.current?.inline === true ? this.current : undefined);
  }

  retire(owner: WindowPlaybackOwner | undefined): Promise<boolean> {
    if (owner === undefined || this.current !== owner) {
      return Promise.resolve(true);
    }
    const close: (() => Promise<void>) | undefined = owner.close;
    if (close === undefined) {
      this.cancelReservation(owner);
      return Promise.resolve(true);
    }
    if (owner.closing !== undefined) {
      return owner.closing;
    }
    owner.retiring = true;
    // Keep the owner and its release callback reachable after the page disappears.
    owner.closing = Promise.resolve().then(close).then((): boolean => {
      this.current = undefined;
      return true;
    }, (): boolean => {
      owner.closing = undefined;
      return false;
    });
    return owner.closing;
  }
}
