import { MediaEntry } from '../../../data/LibraryRepository';

/**
 * LazyForEach data source for library media cards.
 *
 * The source owns a copy of the visible entries. Replacing the list sends a
 * reload and appending a page notifies the added rows. Cards use media IDs as
 * their keys so scrolling can reuse existing children.
 */
export class PosterDataSource implements IDataSource {
  private listeners: DataChangeListener[] = [];
  private items: MediaEntry[] = [];

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): MediaEntry {
    return this.items[index];
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index: number = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  setItems(items: MediaEntry[]): void {
    this.items = items.slice();
    const listeners: DataChangeListener[] = this.listeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      listeners[i].onDataReloaded();
    }
  }

  appendItems(items: MediaEntry[]): void {
    const listeners: DataChangeListener[] = this.listeners.slice();
    for (const item of items) {
      const index: number = this.items.length;
      this.items.push(item);
      for (const listener of listeners) {
        listener.onDataAdd(index);
      }
    }
  }
}
