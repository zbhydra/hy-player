import { MediaItem, PlaybackSnapshot, PlayerEvent, PlayerEventKind, PlayerState } from '../../core/player/PlayerTypes';
import { CompletionBehavior } from '../../data/SettingsRepository';

export const COMPLETION_COUNTDOWN_MS: number = 5000;

export class CompletionPolicy {
  private playedItemId: string = '';

  static resolve(item: CompletionBehavior | undefined, playlist: CompletionBehavior | undefined,
    global: CompletionBehavior): CompletionBehavior {
    return item ?? playlist ?? global;
  }

  completedItem(event: PlayerEvent, item: MediaItem | undefined): MediaItem | undefined {
    const snapshot: PlaybackSnapshot = event.snapshot;
    if (event.kind === PlayerEventKind.STATE &&
      (snapshot.state === PlayerState.ERROR || snapshot.state === PlayerState.IDLE)) {
      this.playedItemId = '';
      return undefined;
    }
    if (item === undefined || snapshot.itemId !== item.id) {
      return undefined;
    }
    if (event.kind === PlayerEventKind.STATE && snapshot.state === PlayerState.PLAYING) {
      this.playedItemId = item.id;
    } else if (event.kind === PlayerEventKind.ENDED && snapshot.state === PlayerState.ENDED &&
      this.playedItemId === item.id) {
      this.playedItemId = '';
      return item;
    }
    return undefined;
  }

  static nextIndex(behavior: CompletionBehavior, index: number, length: number): number {
    if (!Number.isInteger(index) || !Number.isInteger(length) || index < 0 || index >= length) {
      return -1;
    }
    if (behavior === CompletionBehavior.ASK || behavior === CompletionBehavior.NEXT ||
      behavior === CompletionBehavior.REPEAT_PLAYLIST) {
      if (index + 1 < length) {
        return index + 1;
      }
      if (behavior === CompletionBehavior.REPEAT_PLAYLIST) {
        return 0;
      }
    }
    return -1;
  }
}
