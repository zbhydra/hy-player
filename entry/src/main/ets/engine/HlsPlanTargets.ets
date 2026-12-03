import { url } from '@kit.ArkTS';
import { PlaylistUrl, parsePlaylistUrl } from '../core/player/PlaylistUrl';
import type { HlsTarget } from './HlsVodResourcePlan';

class PlaylistTarget implements HlsTarget {
  readonly url: string;
  readonly origin: string;
  readonly extension: string;

  constructor(target: string, origin: string, extension: string) {
    this.url = target;
    this.origin = origin;
    this.extension = extension;
  }
}

export function resolveHlsTarget(reference: string, parent?: string): HlsTarget | undefined {
  if (reference.length > 8192 || /[\x00-\x20\x7f\\#]/.test(reference)) {
    return undefined;
  }
  try {
    let target: string = reference;
    if (parent !== undefined && !/^https?:\/\//i.test(reference)) {
      if (/^[a-z][a-z0-9+.-]*:/i.test(reference)) {
        return undefined;
      }
      target = new url.URL(reference, parent).href;
      const query: number = reference.indexOf('?');
      if (query >= 0) {
        target = target.split('?', 1)[0] + reference.slice(query);
      }
    }
    const validated: PlaylistUrl | undefined = parsePlaylistUrl(target);
    if (validated === undefined || !validated.secure) {
      return undefined;
    }
    return new PlaylistTarget(target, new url.URL(target).origin, validated.extension);
  } catch (err) {
    return undefined;
  }
}
