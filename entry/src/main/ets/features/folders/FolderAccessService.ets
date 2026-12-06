import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LibraryRepository, MediaEntry, MediaType } from '../../data/LibraryRepository';
import { mediaTypeFromName, stripExtension } from '../library/Formatters';
import { DirectMediaFile, DirectMediaFolder, directMediaId } from './DirectMedia';

const DOMAIN: number = 0x0000;
const TAG: string = 'FolderAccess';
const STORE_NAME: string = 'folder-roots.json';
const MAX_DEPTH: number = 20;
const MAX_ENTRIES: number = 200000;
const NOT_FOUND: number = 13900002;

export enum FolderRootState {
  PENDING,
  READY,
  /** The grant is no longer usable; the user must pick the folder again. */
  DENIED,
  MISSING
}

export enum FolderAddResult {
  ADDED,
  CANCELLED,
  /** Usable until the app exits because the grant or the record could not be saved. */
  TEMPORARY,
  /** Reauthorization returned a different folder; nothing was changed. */
  DIFFERENT,
  FAILED
}

export class FolderRoot {
  uri: string = '';
  path: string = '';
  state: FolderRootState = FolderRootState.PENDING;
  persisted: boolean = true;
  /** Activation lasts for the process; a freshly picked folder is already accessible. */
  activated: boolean = false;
}

interface StoredRoots {
  version: number;
  uris: string[];
}

class ScanNode {
  path: string;
  depth: number;

  constructor(path: string, depth: number) {
    this.path = path;
    this.depth = depth;
  }
}

/** Owns user-granted folders and an in-memory index of the media inside them. Read-only. */
export class FolderAccessService {
  private static value: FolderAccessService = new FolderAccessService();

  static instance(): FolderAccessService {
    return FolderAccessService.value;
  }

  private storePath: string = '';
  private rootList: FolderRoot[] = [];
  private folderList: DirectMediaFolder[] = [];
  private listeners: Set<() => void> = new Set<() => void>();
  private repo: LibraryRepository = LibraryRepository.instance();
  private scan: Promise<void> | undefined = undefined;
  /** A single-folder rescan started from an open folder. */
  private folderScan: Promise<void> | undefined = undefined;
  private rescan: boolean = false;
  /** Scans wait while a grant is being withdrawn. */
  private revoking: number = 0;
  private truncatedValue: boolean = false;
  /** The saved record could not be read, so it must not be replaced. */
  private recordUnread: boolean = false;
  /** Set while a folder is open so the page can consume the system back gesture. */
  backHandler: (() => void) | undefined = undefined;

  initSync(context: common.UIAbilityContext): void {
    if (this.storePath.length > 0) {
      return;
    }
    this.storePath = context.filesDir + '/' + STORE_NAME;
    let text: string = '';
    try {
      if (!fs.accessSync(this.storePath)) {
        return;
      }
      text = fs.readTextSync(this.storePath);
    } catch (err) {
      this.recordUnread = true;
      hilog.warn(DOMAIN, TAG, 'folder record read failed code=%{public}d', (err as BusinessError).code);
      return;
    }
    try {
      const stored: StoredRoots = JSON.parse(text) as StoredRoots;
      if (!Array.isArray(stored?.uris)) {
        throw new Error('folder list expected');
      }
      for (const uri of stored.uris) {
        if (typeof uri === 'string' && uri.length > 0) {
          try {
            const root: FolderRoot = this.createRoot(uri);
            if (!this.rootList.some((item: FolderRoot): boolean => item.path === root.path)) {
              this.rootList.push(root);
            }
          } catch (err) {
            hilog.warn(DOMAIN, TAG, 'one folder record is invalid');
          }
        }
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'folder record is damaged');
      try {
        fs.copyFileSync(this.storePath, this.storePath + '.damaged');
      } catch (copyErr) {
        this.recordUnread = true;
      }
    }
  }

  addListener(listener: () => void): void {
    this.listeners.add(listener);
  }

  removeListener(listener: () => void): void {
    this.listeners.delete(listener);
  }

  roots(): FolderRoot[] {
    return this.rootList.slice();
  }

  get scanning(): boolean {
    return this.scan !== undefined;
  }

  get truncated(): boolean {
    return this.truncatedValue;
  }

  /** Folders that contain media. */
  folders(): DirectMediaFolder[] {
    return this.folderList.slice();
  }

  /** True once the folder that contains this path can be read in this process. */
  isAccessible(path: string): boolean {
    return this.rootList.some((root: FolderRoot): boolean => root.activated && this.contains(root, path));
  }

  /** Saved grants must be activated before a file is opened; playback may start before the first scan. */
  async ensureAccess(path: string): Promise<void> {
    if (this.isAccessible(path)) {
      return;
    }
    for (const root of this.rootList.slice()) {
      if (this.contains(root, path) && await this.openRoot(root)) {
        return;
      }
    }
  }

  private contains(root: FolderRoot, path: string): boolean {
    return path.startsWith(root.path + '/');
  }

  /** With expectedUri, only that folder is accepted. */
  async pickRoot(context: common.UIAbilityContext, expectedUri: string = ''): Promise<FolderAddResult> {
    let uri: string = '';
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      options.maxSelectNumber = 1;
      if (expectedUri.length > 0) {
        options.defaultFilePathUri = expectedUri;
      }
      const selected: string[] = await new picker.DocumentViewPicker(context).select(options);
      if (selected.length === 0) {
        return FolderAddResult.CANCELLED;
      }
      uri = selected[0];
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'folder picker failed code=%{public}d', (err as BusinessError).code);
      return FolderAddResult.FAILED;
    }
    let root: FolderRoot;
    try {
      root = this.createRoot(uri);
    } catch (err) {
      return FolderAddResult.FAILED;
    }
    if (expectedUri.length > 0 && root.path !== this.createRoot(expectedUri).path) {
      return FolderAddResult.DIFFERENT;
    }
    root.activated = true;
    try {
      await fileShare.persistPermission(this.policy(uri));
    } catch (err) {
      root.persisted = false;
      hilog.warn(DOMAIN, TAG, 'folder grant not persisted code=%{public}d', (err as BusinessError).code);
    }
    this.rootList = this.rootList.filter((item: FolderRoot): boolean => item.path !== root.path).concat([root]);
    if (root.persisted && !this.save()) {
      // Without a record the app could never use or release the saved grant.
      root.persisted = false;
      await fileShare.revokePermission(this.policy(uri)).catch((): void => {});
    }
    this.refresh();
    return root.persisted ? FolderAddResult.ADDED : FolderAddResult.TEMPORARY;
  }

  /** Forgets a folder. Its files are not touched. */
  async removeRoot(uri: string): Promise<boolean> {
    const previous: FolderRoot[] = this.rootList;
    this.rootList = previous.filter((item: FolderRoot): boolean => item.uri !== uri);
    if (!this.save()) {
      this.rootList = previous;
      return false;
    }
    this.revoking++;
    try {
      this.rescan = this.scan !== undefined;
      this.folderList = this.folderList.filter((folder: DirectMediaFolder): boolean =>
        this.rootList.some((root: FolderRoot): boolean =>
          folder.path === root.path || folder.path.startsWith(root.path + '/')));
      this.notify();
      await this.scan;
      await fileShare.revokePermission(this.policy(uri));
    } catch (err) {
      hilog.info(DOMAIN, TAG, 'folder grant not revoked code=%{public}d', (err as BusinessError).code ?? 0);
    } finally {
      // Revoking may affect an overlapping folder, so the remaining grants are activated again.
      for (const root of this.rootList) {
        root.activated = !root.persisted;
      }
      this.revoking--;
      this.refresh();
    }
    return true;
  }

  /** Activates saved grants and rebuilds the index. Calls during a scan are merged into one more pass. */
  refresh(): void {
    this.rescan = true;
    if (this.scan !== undefined || this.revoking > 0) {
      return;
    }
    this.scan = this.runScans().catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'folder scan failed code=%{public}d', err.code ?? 0);
    }).then((): void => {
      this.scan = undefined;
      this.notify();
      if (this.rescan && this.revoking === 0) {
        this.refresh();
      }
    });
    this.notify();
  }

  get folderScanning(): boolean {
    return this.folderScan !== undefined;
  }

  /**
   * Re-reads one media folder (its direct files only) without walking every root.
   * Falls back to a full refresh when a full scan is running or the folder cannot be listed.
   */
  refreshFolder(path: string): Promise<void> {
    if (this.folderScan !== undefined) {
      return this.folderScan;
    }
    if (this.scan !== undefined || this.revoking > 0) {
      this.refresh();
      return Promise.resolve();
    }
    this.folderScan = this.scanOneFolder(path).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'folder rescan failed code=%{public}d', err.code ?? 0);
    }).then((): void => {
      this.folderScan = undefined;
      this.notify();
    });
    this.notify();
    return this.folderScan;
  }

  private async scanOneFolder(path: string): Promise<void> {
    const root: FolderRoot | undefined = this.rootList.find((item: FolderRoot): boolean =>
      path === item.path || this.contains(item, path));
    if (root === undefined || !await this.openRoot(root)) {
      this.refresh();
      return;
    }
    const found: DirectMediaFolder[] = [];
    const unreadable: string[] = [];
    await this.scanDirectory(new ScanNode(path, 0), MAX_ENTRIES, [], found, unreadable);
    if (unreadable.indexOf(path) >= 0) {
      // The folder itself is gone or unreadable: let a full scan settle the tree.
      this.refresh();
      return;
    }
    if (this.scan !== undefined || this.rescan || this.revoking > 0) {
      // A full scan started meanwhile and will publish a complete index.
      return;
    }
    const rest: DirectMediaFolder[] = this.folderList.filter((folder: DirectMediaFolder): boolean =>
      folder.path !== path);
    this.folderList = rest.concat(found);
    this.folderList.sort((a: DirectMediaFolder, b: DirectMediaFolder): number => a.name.localeCompare(b.name));
    const entries: MediaEntry[] = [];
    for (const folder of found) {
      for (const file of folder.files) {
        entries.push(this.entryOf(file));
      }
    }
    this.repo.syncReferences(entries, (item: string): boolean => !this.recordUnread &&
      item.substring(0, item.lastIndexOf('/')) === path && unreadable.indexOf(item) < 0);
  }

  private async runScans(): Promise<void> {
    while (this.rescan && this.revoking === 0) {
      this.rescan = false;
      const found: DirectMediaFolder[] = [];
      const visited: Set<string> = new Set<string>();
      const unreadable: string[] = [];
      let remaining: number = MAX_ENTRIES;
      let truncated: boolean = false;
      for (const root of this.rootList.slice()) {
        if (this.rescan) {
          break;
        }
        if (!await this.openRoot(root)) {
          // Only a folder that is confirmed gone makes its files missing.
          if (root.state !== FolderRootState.MISSING) {
            unreadable.push(root.path);
          }
          continue;
        }
        const queue: ScanNode[] = [new ScanNode(root.path, 0)];
        for (let head = 0; head < queue.length && !this.rescan; head++) {
          const node: ScanNode = queue[head];
          if (visited.has(node.path)) {
            continue;
          }
          visited.add(node.path);
          if (remaining <= 0) {
            truncated = true;
            break;
          }
          const children: ScanNode[] = [];
          const used: number = await this.scanDirectory(node, remaining, children, found, unreadable);
          truncated = truncated || used > remaining;
          remaining -= used;
          for (const child of children) {
            if (child.depth > MAX_DEPTH) {
              truncated = true;
            } else {
              queue.push(child);
            }
          }
        }
      }
      if (!this.rescan) {
        found.sort((a: DirectMediaFolder, b: DirectMediaFolder): number => a.name.localeCompare(b.name));
        this.folderList = found;
        this.truncatedValue = truncated;
        this.register(found, unreadable, truncated);
      }
    }
  }

  /** Gives every file a library record that points at the original, for history, favorites and playlists. */
  private register(folders: DirectMediaFolder[], unreadable: string[], truncated: boolean): void {
    const entries: MediaEntry[] = [];
    for (const folder of folders) {
      for (const file of folder.files) {
        entries.push(this.entryOf(file));
      }
    }
    this.repo.syncReferences(entries, (path: string): boolean => !this.recordUnread &&
      (!this.rootList.some((root: FolderRoot): boolean => this.contains(root, path)) ||
      (!truncated && !unreadable.some((item: string): boolean => path === item || path.startsWith(item + '/')))));
  }

  private entryOf(file: DirectMediaFile): MediaEntry {
    const entry: MediaEntry = new MediaEntry();
    entry.id = directMediaId(file.location);
    entry.fileName = file.name;
    entry.title = stripExtension(file.name);
    entry.sandboxPath = file.location;
    entry.mediaType = file.mediaType;
    entry.size = file.size;
    entry.mtime = file.mtime;
    entry.dateAdded = file.mtime * 1000;
    entry.fingerprint = entry.id + '-' + file.size + '-' + file.mtime;
    return entry;
  }

  private async openRoot(root: FolderRoot): Promise<boolean> {
    if (!root.activated) {
      try {
        await fileShare.activatePermission(this.policy(root.uri));
        root.activated = true;
      } catch (err) {
        // Listing below decides whether the folder is still readable.
        hilog.warn(DOMAIN, TAG, 'folder activation failed code=%{public}d', (err as BusinessError).code);
      }
    }
    try {
      await fs.listFile(root.path, { listNum: 1 });
      root.state = FolderRootState.READY;
      return true;
    } catch (err) {
      root.activated = false;
      root.state = (err as BusinessError).code === NOT_FOUND ? FolderRootState.MISSING : FolderRootState.DENIED;
      return false;
    }
  }

  private async scanDirectory(node: ScanNode, limit: number, children: ScanNode[],
    found: DirectMediaFolder[], unreadable: string[]): Promise<number> {
    let names: string[] = [];
    try {
      names = await fs.listFile(node.path);
    } catch (err) {
      // An unreadable subfolder must not hide the rest of the tree.
      unreadable.push(node.path);
      return 1;
    }
    const folder: DirectMediaFolder = new DirectMediaFolder();
    folder.path = node.path;
    folder.name = node.path.substring(node.path.lastIndexOf('/') + 1);
    const count: number = Math.min(names.length, limit);
    for (let i = 0; i < count && !this.rescan; i++) {
      const name: string = names[i];
      if (name.startsWith('.')) {
        continue;
      }
      const path: string = node.path + '/' + name;
      try {
        // lstat: links are not followed, so the walk stays inside the granted tree.
        const info: fs.Stat = await fs.lstat(path);
        if (info.isDirectory()) {
          children.push(new ScanNode(path, node.depth + 1));
          continue;
        }
        const type: string = mediaTypeFromName(name);
        if (!info.isFile() || info.size <= 0 || (type !== MediaType.VIDEO && type !== MediaType.AUDIO)) {
          continue;
        }
        const file: DirectMediaFile = new DirectMediaFile();
        file.location = path;
        file.name = name;
        file.mediaType = type;
        file.size = info.size;
        file.mtime = info.mtime;
        folder.files.push(file);
      } catch (err) {
        if ((err as BusinessError).code !== NOT_FOUND) {
          unreadable.push(path);
        }
      }
    }
    if (folder.files.length > 0) {
      folder.files.sort((a: DirectMediaFile, b: DirectMediaFile): number => a.name.localeCompare(b.name));
      found.push(folder);
    }
    // A value above the limit tells the caller that entries were left out.
    return Math.max(1, names.length);
  }

  private createRoot(uri: string): FolderRoot {
    const root: FolderRoot = new FolderRoot();
    root.uri = uri;
    const path: string = new fileUri.FileUri(uri).path;
    root.path = path.length > 1 && path.endsWith('/') ? path.substring(0, path.length - 1) : path;
    return root;
  }

  private policy(uri: string): fileShare.PolicyInfo[] {
    return [{ uri: uri, operationMode: fileShare.OperationMode.READ_MODE }];
  }

  private save(): boolean {
    if (this.recordUnread) {
      return false;
    }
    const record: StoredRoots = {
      version: 1,
      uris: this.rootList.filter((root: FolderRoot): boolean => root.persisted)
        .map((root: FolderRoot): string => root.uri)
    };
    const temp: string = this.storePath + '.tmp';
    try {
      const file: fs.File = fs.openSync(temp, fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
      try {
        fs.writeSync(file.fd, JSON.stringify(record));
        fs.fsyncSync(file.fd);
      } finally {
        fs.closeSync(file);
      }
      fs.renameSync(temp, this.storePath);
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'folder record not saved code=%{public}d', (err as BusinessError).code);
      return false;
    }
  }

  private notify(): void {
    for (const listener of Array.from(this.listeners)) {
      try {
        listener();
      } catch (err) {
        hilog.warn(DOMAIN, TAG, 'folder listener failed');
      }
    }
  }
}
