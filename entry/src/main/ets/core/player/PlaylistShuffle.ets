export enum PlaylistOrder {
  SEQUENTIAL = 'sequential',
  SHUFFLE = 'shuffle'
}

export class ShuffleTarget {
  readonly id: string;
  readonly historyIndex: number;
  readonly round: string[] | undefined;
  readonly direction: number;

  constructor(id: string, historyIndex: number = -1, round?: string[], direction: number = 1) {
    this.id = id;
    this.historyIndex = historyIndex;
    this.round = round;
    this.direction = direction;
  }
}

/** One attempt at moving through the queue, including skips from unavailable sources. */
export class ShuffleNavigation {
  private readonly history: string[];
  private readonly direction: number;
  private readonly upcoming: string[];
  private readonly nextRound: (() => string[]) | undefined;
  private historyIndex: number;
  private upcomingIndex: number = 0;
  private roundIndex: number = 0;
  private round: string[] | undefined;
  private pending: ShuffleTarget | undefined;
  private seen: Set<string> = new Set<string>();

  constructor(history: string[], current: number, direction: number, upcoming: string[],
    origin: string, nextRound?: () => string[]) {
    this.history = history;
    this.direction = direction;
    this.upcoming = upcoming;
    this.nextRound = nextRound;
    this.historyIndex = current + direction;
    this.seen.add(origin);
  }

  peek(): ShuffleTarget | undefined {
    if (this.pending === undefined) {
      this.pending = this.findNext();
    }
    return this.pending;
  }

  take(): ShuffleTarget | undefined {
    const target: ShuffleTarget | undefined = this.peek();
    this.pending = undefined;
    return target;
  }

  private findNext(): ShuffleTarget | undefined {
    while (this.historyIndex >= 0 && this.historyIndex < this.history.length) {
      const index: number = this.historyIndex;
      this.historyIndex += this.direction;
      const id: string = this.history[index];
      if (this.takeOnce(id)) {
        return new ShuffleTarget(id, index, undefined, this.direction);
      }
    }
    if (this.direction < 0) {
      return undefined;
    }
    while (this.upcomingIndex < this.upcoming.length) {
      const id: string = this.upcoming[this.upcomingIndex++];
      if (this.takeOnce(id)) {
        return new ShuffleTarget(id);
      }
    }
    if (this.nextRound === undefined) {
      return undefined;
    }
    const round: string[] = this.round ?? this.nextRound();
    this.round = round;
    while (this.roundIndex < round.length) {
      const id: string = round[this.roundIndex++];
      if (this.takeOnce(id)) {
        return new ShuffleTarget(id, -1, round);
      }
    }
    return undefined;
  }

  private takeOnce(id: string): boolean {
    if (this.seen.has(id)) {
      return false;
    }
    this.seen.add(id);
    return true;
  }
}

export class PlaylistShuffle {
  private readonly random: () => number;
  private ids: string[] = [];
  private history: string[] = [];
  private historyIndex: number = -1;
  private upcoming: string[] = [];
  private preparedRound: string[] = [];
  private preparedAfter: string = '';
  private orderValue: PlaylistOrder = PlaylistOrder.SEQUENTIAL;

  constructor(random: () => number = Math.random) {
    this.random = random;
  }

  get order(): PlaylistOrder {
    return this.orderValue;
  }

  reset(ids: string[]): void {
    this.ids = ids;
    this.history = [];
    this.historyIndex = -1;
    this.setOrder(PlaylistOrder.SEQUENTIAL, '');
  }

  setOrder(order: PlaylistOrder, selected: string): void {
    this.orderValue = order;
    this.history.splice(this.historyIndex + 1);
    const current: string = this.history[this.historyIndex] ?? selected;
    this.upcoming = order === PlaylistOrder.SHUFFLE ? this.permutation(current) : [];
    this.preparedRound = [];
    this.preparedAfter = '';
  }

  navigation(direction: number, wrap: boolean, selected: string, removedCurrent?: string): ShuffleNavigation {
    const current: string = removedCurrent ?? this.history[this.historyIndex] ?? selected;
    return new ShuffleNavigation(this.history, this.historyIndex, direction, this.upcoming, current,
      wrap ? (): string[] => this.roundAfter(current) : undefined);
  }

  started(id: string, target?: ShuffleTarget): void {
    const historyIndex: number = target?.historyIndex ?? -1;
    if (this.history[historyIndex] === id) {
      this.historyIndex = historyIndex;
      return;
    }
    if (this.orderValue === PlaylistOrder.SHUFFLE) {
      if (target?.round !== undefined) {
        this.upcoming = target.round.slice();
      }
      const index: number = this.upcoming.indexOf(id);
      if (index >= 0) {
        this.upcoming.splice(index, 1);
      }
    }
    if (this.history[this.historyIndex] !== id) {
      this.history.splice(this.historyIndex + 1);
      this.history.push(id);
      this.historyIndex = this.history.length - 1;
      this.trimHistory();
      this.preparedRound = [];
      this.preparedAfter = '';
    }
  }

  remove(id: string): void {
    this.removeItems(new Set<string>([id]));
  }

  removeItems(removed: Set<string>): void {
    this.ids = this.ids.filter((item: string): boolean => !removed.has(item));
    this.upcoming = this.upcoming.filter((item: string): boolean => !removed.has(item));
    const previous: string[] = [];
    let lastPlayed: number = -1;
    for (let index: number = 0; index < this.history.length; index++) {
      if (!removed.has(this.history[index])) {
        if (index <= this.historyIndex) {
          lastPlayed = previous.length;
        }
        previous.push(this.history[index]);
      }
    }
    this.history = previous;
    this.historyIndex = lastPlayed;
    this.trimHistory();
    this.preparedRound = [];
    this.preparedAfter = '';
  }

  private trimHistory(): void {
    // Keep enough actual starts to navigate across a round boundary.
    const overflow: number = this.history.length - Math.max(2, this.ids.length * 2);
    if (overflow > 0) {
      const before: number = Math.min(overflow, Math.max(0, this.historyIndex));
      this.history.splice(0, before);
      this.historyIndex -= before;
      this.history.length -= overflow - before;
    }
  }

  private roundAfter(id: string): string[] {
    if (this.preparedRound.length === 0 || this.preparedAfter !== id) {
      const round: string[] = this.permutation('');
      if (round.length > 1 && round[0] === id) {
        const index: number = 1 + Math.floor(this.random() * (round.length - 1));
        round[0] = round[index];
        round[index] = id;
      }
      this.preparedRound = round;
      this.preparedAfter = id;
    }
    return this.preparedRound;
  }

  private permutation(excluded: string): string[] {
    const ids: string[] = this.ids.filter((id: string): boolean => id !== excluded);
    for (let index: number = ids.length - 1; index > 0; index--) {
      const other: number = Math.floor(this.random() * (index + 1));
      const value: string = ids[index];
      ids[index] = ids[other];
      ids[other] = value;
    }
    return ids;
  }
}
