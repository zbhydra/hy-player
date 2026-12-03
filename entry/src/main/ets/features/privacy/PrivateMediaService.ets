import { MediaEntry, LibraryRepository, PrivateMediaChange } from '../../data/LibraryRepository';

/**
 * Single filter for private library entries. M1 hides private items from the
 * library list, search, recent, continue-watching, favorites and playlists.
 * It does not move/encrypt files (M1 scope); Settings owns the un-private
 * management UI.
 */
export class PrivateMediaService {
  private static instanceValue: PrivateMediaService | undefined = undefined;

  static instance(): PrivateMediaService {
    if (PrivateMediaService.instanceValue === undefined) {
      PrivateMediaService.instanceValue = new PrivateMediaService();
    }
    return PrivateMediaService.instanceValue;
  }

  private repo: LibraryRepository = LibraryRepository.instance();

  visible(entries: MediaEntry[]): MediaEntry[] {
    const result: MediaEntry[] = [];
    for (let i = 0; i < entries.length; i++) {
      if (!entries[i].privateItem) {
        result.push(entries[i]);
      }
    }
    return result;
  }

  isPrivate(id: string): boolean {
    const entry: MediaEntry | undefined = this.repo.findEntry(id);
    return entry !== undefined && entry.privateItem;
  }

  count(): number {
    return this.repo.privateItems().length;
  }

  setPrivate(ids: string[], privateItem: boolean): Promise<PrivateMediaChange> {
    return this.repo.setPrivateAndWait(ids, privateItem);
  }
}
