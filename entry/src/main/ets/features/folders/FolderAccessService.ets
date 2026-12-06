import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs, fileShare, fileUri, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { writeTextAtomic, writeTextAtomicSync } from '../../data/AtomicFile';
import { LibraryRepository, MediaEntry, MediaType } from '../../data/LibraryRepository';
import { mediaTypeFromName, stripExtension } from '../library/Formatters';
import { DirectMediaFile, DirectMediaFolder, directMediaId } from './DirectMedia';

const DOMAIN: number = 0x0000;
const TAG: string = 'FolderAccess';
const STORE_NAME: string = 'folder-roots.json';
const INDEX_CACHE_NAME: string = 'folder-index-cache.json';
const MAX_DEPTH: number = 20;
const MAX_ENTRIES: number = 200000;
const NOT_FOUND: number = 13900002;
const STAT_CONCURRENCY: number = 64;
const DIR_CONCURRENCY: number = 32;

function compareNames(a: string, b: string): number {
  const la: string = a.toLowerCase();
  const lb: string = b.toLowerCase();
  return la !== lb ? (la < lb ? -1 : 1) : (a < b ? -1 : (a > b ? 1 : 0));
}

export enum FolderRootState { PENDING, READY, DENIED, MISSING }
export enum FolderAddResult { ADDED, CANCELLED, TEMPORARY, DIFFERENT, FAILED }

export class FolderRoot {
  uri: string = '';
  path: string = '';
  state: FolderRootState = FolderRootState.PENDING;
  persisted: boolean = true;
  activated: boolean = false;
}

interface StoredRoots { version: number; uris: string[]; }
interface CachedFileRecord { n: string; t: string; s: number; m: number; }
interface CachedDirRecord { p: string; m: number; c: number; d: string[]; f: CachedFileRecord[]; }
interface StoredIndexCache { version: number; dirs: CachedDirRecord[]; }

class CachedDir {
  mtime: number;
  entryCount: number;
  childDirs: string[];
  files: DirectMediaFile[];
  constructor(mtime: number, entryCount: number, childDirs: string[], files: DirectMediaFile[]) {
    this.mtime = mtime; this.entryCount = entryCount; this.childDirs = childDirs; this.files = files;
  }
}

class ScanNode {
  path: string;
  depth: number;
  constructor(path: string, depth: number) { this.path = path; this.depth = depth; }
}

/** Owns user-granted folders and an in-memory + persisted incremental index of the media inside them. */
export class FolderAccessService {
  private static value: FolderAccessService = new FolderAccessService();
  static instance(): FolderAccessService { return FolderAccessService.value; }

  private storePath: string = '';
  private indexCachePath: string = '';
  private rootList: FolderRoot[] = [];
  private folderList: DirectMediaFolder[] = [];
  private dirCache: Map<string, CachedDir> = new Map<string, CachedDir>();
  private listeners: Set<() => void> = new Set<() => void>();
  private repo: LibraryRepository = LibraryRepository.instance();
  private scan: Promise<void> | undefined = undefined;
  private folderScan: Promise<void> | undefined = undefined;
  private rescan: boolean = false;
  private revoking: number = 0;
  private truncatedValue: boolean = false;
  private recordUnread: boolean = false;
  private lastScanCompletedAt: number = 0;
  backHandler: (() => void) | undefined = undefined;

  initSync(context: common.UIAbilityContext): void {
    if (this.storePath.length > 0) { return; }
    this.storePath = context.filesDir + '/' + STORE_NAME;
    this.indexCachePath = context.filesDir + '/' + INDEX_CACHE_NAME;
    let text: string = '';
    try {
      if (!fs.accessSync(this.storePath)) { return; }
      text = fs.readTextSync(this.storePath);
    } catch (err) {
      this.recordUnread = true;
      hilog.warn(DOMAIN, TAG, 'folder record read failed code=%{public}d', (err as BusinessError).code);
      return;
    }
    try {
      const stored: StoredRoots = JSON.parse(text) as StoredRoots;
      if (!Array.isArray(stored?.uris)) { throw new Error('folder list expected'); }
      for (const uri of stored.uris) {
        if (typeof uri === 'string' && uri.length > 0) {
          try {
            const root: FolderRoot = this.createRoot(uri);
            if (!this.rootList.some((item: FolderRoot): boolean => item.path === root.path)) { this.rootList.push(root); }
          } catch (_err) { hilog.warn(DOMAIN, TAG, 'one folder record is invalid'); }
        }
      }
    } catch (_err) {
      hilog.warn(DOMAIN, TAG, 'folder record is damaged');
      try { fs.copyFileSync(this.storePath, this.storePath + '.damaged'); } catch (_copyErr) { this.recordUnread = true; }
      return;
    }
    this.hydrateIndexCacheSync();
  }

  private hydrateIndexCacheSync(): void {
    if (this.rootList.length === 0 || this.indexCachePath.length === 0) { return; }
    try {
      if (!fs.accessSync(this.indexCachePath)) { return; }
      const parsed: StoredIndexCache = JSON.parse(fs.readTextSync(this.indexCachePath)) as StoredIndexCache;
      if (parsed?.version !== 1 || !Array.isArray(parsed.dirs)) { return; }
      const folders: DirectMediaFolder[] = [];
      for (const rec of parsed.dirs) {
        if (typeof rec?.p !== 'string' || rec.p.length === 0 || !this.insideAnyRoot(rec.p)) { continue; }
        const mtime: number = typeof rec.m === 'number' && Number.isFinite(rec.m) ? rec.m : 0;
        const count: number = typeof rec.c === 'number' && Number.isFinite(rec.c) && rec.c > 0 ? rec.c : 1;
        const childDirs: string[] = Array.isArray(rec.d) ? rec.d.filter((d: string): boolean => typeof d === 'string') : [];
        const files: DirectMediaFile[] = [];
        if (Array.isArray(rec.f)) {
          for (const rf of rec.f) {
            if (typeof rf?.n !== 'string' || rf.n.length === 0) { continue; }
            const file: DirectMediaFile = new DirectMediaFile();
            file.location = this.joinChild(rec.p, rf.n);
            file.name = rf.n;
            file.mediaType = typeof rf.t === 'string' ? rf.t : mediaTypeFromName(rf.n);
            file.size = typeof rf.s === 'number' ? rf.s : 0;
            file.mtime = typeof rf.m === 'number' ? rf.m : 0;
            files.push(file);
          }
        }
        this.dirCache.set(rec.p, new CachedDir(mtime, count, childDirs, files));
        if (files.length > 0) { folders.push(this.makeFolder(rec.p, files)); }
      }
      folders.sort((a: DirectMediaFolder, b: DirectMediaFolder): number => compareNames(a.name, b.name));
      this.folderList = folders;
    } catch (_err) {}
  }

  private persistIndexCache(): void {
    if (this.indexCachePath.length === 0) { return; }
    const dirs: CachedDirRecord[] = [];
    this.dirCache.forEach((entry: CachedDir, path: string): void => {
      if (!this.insideAnyRoot(path)) { return; }
      dirs.push({
        p: path, m: entry.mtime, c: entry.entryCount, d: entry.childDirs,
        f: entry.files.map((f: DirectMediaFile): CachedFileRecord => ({ n: f.name, t: f.mediaType, s: f.size, m: f.mtime }))
      });
    });
    const payload: StoredIndexCache = { version: 1, dirs: dirs };
    writeTextAtomic(this.indexCachePath, JSON.stringify(payload), false).catch((): void => {});
  }

  addListener(listener: () => void): void { this.listeners.add(listener); }
  removeListener(listener: () => void): void { this.listeners.delete(listener); }
  roots(): FolderRoot[] { return this.rootList.slice(); }
  folders(): DirectMediaFolder[] { return this.folderList.slice(); }
  get scanning(): boolean { return this.scan !== undefined; }
  get folderScanning(): boolean { return this.folderScan !== undefined; }
  get truncated(): boolean { return this.truncatedValue; }
  get lastScannedAt(): number { return this.lastScanCompletedAt; }

  isAccessible(path: string): boolean {
    return this.rootList.some((root: FolderRoot): boolean => root.activated && this.contains(root, path));
  }

  async ensureAccess(path: string): Promise<void> {
    if (this.isAccessible(path)) { return; }
    for (const root of this.rootList.slice()) {
      if (this.contains(root, path) && await this.openRoot(root)) { return; }
    }
  }

  private contains(root: FolderRoot, path: string): boolean {
    return root.path === '/' ? (path.startsWith('/') && path.length > 1) : path.startsWith(root.path + '/');
  }
  private insideAnyRoot(path: string): boolean {
    return this.rootList.some((root: FolderRoot): boolean => path === root.path || this.contains(root, path));
  }
  private joinChild(dir: string, name: string): string { return dir === '/' ? '/' + name : dir + '/' + name; }
  private baseName(path: string): string { return path === '/' ? '/' : path.substring(path.lastIndexOf('/') + 1); }

  private makeFolder(path: string, files: DirectMediaFile[]): DirectMediaFolder {
    const folder: DirectMediaFolder = new DirectMediaFolder();
    folder.path = path; folder.name = this.baseName(path); folder.files = files;
    return folder;
  }

  async pickRoot(context: common.UIAbilityContext, expectedUri: string = ''): Promise<FolderAddResult> {
    let uri: string = '';
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.selectMode = picker.DocumentSelectMode.FOLDER;
      options.maxSelectNumber = 1;
      if (expectedUri.length > 0) { options.defaultFilePathUri = expectedUri; }
      const selected: string[] = await new picker.DocumentViewPicker(context).select(options);
      if (selected.length === 0) { return FolderAddResult.CANCELLED; }
      uri = selected[0];
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'folder picker failed code=%{public}d', (err as BusinessError).code);
      return FolderAddResult.FAILED;
    }
    let root: FolderRoot;
    try { root = this.createRoot(uri); } catch (_err) { return FolderAddResult.FAILED; }
    if (expectedUri.length > 0 && root.path !== this.createRoot(expectedUri).path) { return FolderAddResult.DIFFERENT; }
    root.activated = true;
    try {
      await fileShare.persistPermission(this.policy(uri));
    } catch (err) {
      root.persisted = false;
      hilog.warn(DOMAIN, TAG, 'folder grant not persisted code=%{public}d', (err as BusinessError).code);
    }
    this.rootList = this.rootList.filter((item: FolderRoot): boolean => item.path !== root.path).concat([root]);
    if (root.persisted && !this.save()) {
      root.persisted = false;
      await fileShare.revokePermission(this.policy(uri)).catch((): void => {});
    }
    this.refresh();
    return root.persisted ? FolderAddResult.ADDED : FolderAddResult.TEMPORARY;
  }

  async removeRoot(uri: string): Promise<boolean> {
    const previous: FolderRoot[] = this.rootList;
    this.rootList = previous.filter((item: FolderRoot): boolean => item.uri !== uri);
    if (!this.save()) { this.rootList = previous; return false; }
    this.revoking++;
    try {
      this.rescan = this.scan !== undefined;
      this.folderList = this.folderList.filter((folder: DirectMediaFolder): boolean => this.insideAnyRoot(folder.path));
      for (const path of Array.from(this.dirCache.keys())) {
        if (!this.insideAnyRoot(path)) { this.dirCache.delete(path); }
      }
      this.notify();
      await this.scan;
      await fileShare.revokePermission(this.policy(uri));
    } catch (err) {
      hilog.info(DOMAIN, TAG, 'folder grant not revoked code=%{public}d', (err as BusinessError).code ?? 0);
    } finally {
      for (const root of this.rootList) { root.activated = !root.persisted; }
      this.revoking--;
      this.refresh();
    }
    return true;
  }

  refreshIfStale(maxAgeMs: number = 30000): void {
    if (this.lastScanCompletedAt > 0 && Date.now() - this.lastScanCompletedAt < maxAgeMs) { return; }
    this.refresh();
  }

  refresh(): void {
    this.rescan = true;
    if (this.scan !== undefined || this.revoking > 0) { return; }
    this.scan = this.runScans().catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'folder scan failed code=%{public}d', err.code ?? 0);
    }).then((): void => {
      this.scan = undefined;
      this.notify();
      if (this.rescan && this.revoking === 0) { this.refresh(); }
    });
    this.notify();
  }

  refreshFolder(path: string): Promise<void> {
    if (this.folderScan !== undefined) { return this.folderScan; }
    if (this.scan !== undefined || this.revoking > 0) { this.refresh(); return Promise.resolve(); }
    this.folderScan = this.scanOneFolder(path).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'folder rescan failed code=%{public}d', err.code ?? 0);
    }).then((): void => { this.folderScan = undefined; this.notify(); });
    this.notify();
    return this.folderScan;
  }

  private async scanOneFolder(path: string): Promise<void> {
    const root: FolderRoot | undefined = this.rootList.find((item: FolderRoot): boolean =>
      path === item.path || this.contains(item, path));
    if (root === undefined || !await this.openRoot(root)) { this.refresh(); return; }
    const found: DirectMediaFolder[] = [];
    const unreadable: Set<string> = new Set<string>();
    const used: number = await this.scanDirectory(new ScanNode(path, 0), MAX_ENTRIES, [], found, unreadable, true);
    if (unreadable.has(path)) { this.dirCache.delete(path); this.refresh(); return; }
    if (this.scan !== undefined || this.rescan || this.revoking > 0) { return; }
    const truncated: boolean = used > MAX_ENTRIES;
    this.folderList = this.folderList.filter((f: DirectMediaFolder): boolean => f.path !== path).concat(found);
    this.folderList.sort((a: DirectMediaFolder, b: DirectMediaFolder): number => compareNames(a.name, b.name));
    const entries: MediaEntry[] = [];
    for (const folder of found) { for (const file of folder.files) { entries.push(this.entryOf(file)); } }
    this.repo.syncReferences(entries, (item: string): boolean => !this.recordUnread && !truncated &&
      item.substring(0, item.lastIndexOf('/')) === path && !unreadable.has(item));
    this.persistIndexCache();
  }

  private async runScans(): Promise<void> {
    while (this.rescan && this.revoking === 0) {
      this.rescan = false;
      const found: DirectMediaFolder[] = [];
      const visited: Set<string> = new Set<string>();
      const unreadable: Set<string> = new Set<string>();
      let remaining: number = MAX_ENTRIES;
      let truncated: boolean = false;
      for (const root of this.rootList.slice()) {
        if (this.rescan) { break; }
        if (!await this.openRoot(root)) {
          if (root.state !== FolderRootState.MISSING) { unreadable.add(root.path); }
          continue;
        }
        let frontier: ScanNode[] = [new ScanNode(root.path, 0)];
        while (frontier.length > 0 && !this.rescan) {
          const batch: ScanNode[] = [];
          for (const node of frontier) {
            if (!visited.has(node.path)) { visited.add(node.path); batch.push(node); }
          }
          if (batch.length === 0) { break; }
          const nextFrontier: ScanNode[] = [];
          let cursor: number = 0;
          const workers: Promise<void>[] = [];
          for (let w = 0; w < Math.min(DIR_CONCURRENCY, batch.length); w++) {
            workers.push((async (): Promise<void> => {
              while (!this.rescan) {
                const idx: number = cursor++;
                if (idx >= batch.length) { return; }
                if (remaining <= 0) { truncated = true; return; }
                const budget: number = remaining;
                const children: ScanNode[] = [];
                const used: number = await this.scanDirectory(batch[idx], budget, children, found, unreadable, false);
                if (used > budget) { truncated = true; }
                remaining -= used;
                for (const c of children) {
                  if (c.depth > MAX_DEPTH) { truncated = true; } else { nextFrontier.push(c); }
                }
              }
            })());
          }
          await Promise.all(workers);
          frontier = nextFrontier;
        }
      }
      if (!this.rescan) {
        for (const path of Array.from(this.dirCache.keys())) {
          if (!visited.has(path)) { this.dirCache.delete(path); }
        }
        found.sort((a: DirectMediaFolder, b: DirectMediaFolder): number => compareNames(a.name, b.name));
        this.folderList = found;
        this.truncatedValue = truncated;
        this.lastScanCompletedAt = Date.now();
        this.register(found, unreadable, truncated);
        this.persistIndexCache();
      }
    }
  }

  private register(folders: DirectMediaFolder[], unreadable: Set<string>, truncated: boolean): void {
    const entries: MediaEntry[] = [];
    for (const folder of folders) { for (const file of folder.files) { entries.push(this.entryOf(file)); } }
    const unreadableList: string[] = Array.from(unreadable);
    this.repo.syncReferences(entries, (path: string): boolean => !this.recordUnread &&
      (!this.rootList.some((root: FolderRoot): boolean => this.contains(root, path)) ||
      (!truncated && !unreadable.has(path) && !unreadableList.some((item: string): boolean => path.startsWith(item + '/')))));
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
      try { await fileShare.activatePermission(this.policy(root.uri)); root.activated = true; }
      catch (err) { hilog.warn(DOMAIN, TAG, 'folder activation failed code=%{public}d', (err as BusinessError).code); }
    }
    try {
      if (root.activated && this.dirCache.has(root.path)) { await fs.lstat(root.path); }
      else { await fs.listFile(root.path, { listNum: 1 }); }
      root.state = FolderRootState.READY;
      return true;
    } catch (err) {
      root.activated = false;
      root.state = (err as BusinessError).code === NOT_FOUND ? FolderRootState.MISSING : FolderRootState.DENIED;
      return false;
    }
  }

  private async scanDirectory(node: ScanNode, limit: number, children: ScanNode[],
    found: DirectMediaFolder[], unreadable: Set<string>, force: boolean): Promise<number> {
    let dirMtime: number = 0;
    try { dirMtime = (await fs.lstat(node.path)).mtime; } catch (_err) {}
    const cached: CachedDir | undefined = !force && dirMtime > 0 ? this.dirCache.get(node.path) : undefined;
    if (cached !== undefined && cached.mtime === dirMtime && cached.entryCount <= limit) {
      for (const d of cached.childDirs) { children.push(new ScanNode(d, node.depth + 1)); }
      if (cached.files.length > 0) { found.push(this.makeFolder(node.path, cached.files.slice())); }
      return cached.entryCount;
    }
    let names: string[] = [];
    try { names = await fs.listFile(node.path); } catch (_err) { unreadable.add(node.path); return 1; }
    const files: DirectMediaFile[] = [];
    const childDirPaths: string[] = [];
    const count: number = Math.min(names.length, limit);
    let idx: number = 0;
    let hadUnreadable: boolean = false;
    const workers: Promise<void>[] = [];
    for (let w = 0; w < Math.min(STAT_CONCURRENCY, count); w++) {
      workers.push((async (): Promise<void> => {
        while (!this.rescan) {
          const i: number = idx++;
          if (i >= count) { return; }
          const name: string = names[i];
          if (name.startsWith('.')) { continue; }
          const path: string = this.joinChild(node.path, name);
          try {
            const info: fs.Stat = await fs.lstat(path);
            if (info.isDirectory()) {
              childDirPaths.push(path); children.push(new ScanNode(path, node.depth + 1)); continue;
            }
            const type: string = mediaTypeFromName(name);
            if (!info.isFile() || info.size <= 0 || (type !== MediaType.VIDEO && type !== MediaType.AUDIO)) { continue; }
            const file: DirectMediaFile = new DirectMediaFile();
            file.location = path; file.name = name; file.mediaType = type; file.size = info.size; file.mtime = info.mtime;
            files.push(file);
          } catch (err) {
            if ((err as BusinessError).code !== NOT_FOUND) { hadUnreadable = true; unreadable.add(path); }
          }
        }
      })());
    }
    await Promise.all(workers);
    if (files.length > 0) {
      files.sort((a: DirectMediaFile, b: DirectMediaFile): number => compareNames(a.name, b.name));
      found.push(this.makeFolder(node.path, files));
    }
    const used: number = Math.max(1, names.length);
    if (!this.rescan && dirMtime > 0 && !hadUnreadable && names.length <= limit) {
      this.dirCache.set(node.path, new CachedDir(dirMtime, used, childDirPaths, files.slice()));
    }
    return used;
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
    if (this.recordUnread) { return false; }
    const record: StoredRoots = {
      version: 1,
      uris: this.rootList.filter((r: FolderRoot): boolean => r.persisted).map((r: FolderRoot): string => r.uri)
    };
    try { return writeTextAtomicSync(this.storePath, JSON.stringify(record), true); }
    catch (err) { hilog.warn(DOMAIN, TAG, 'folder record not saved code=%{public}d', (err as BusinessError).code); return false; }
  }

  private notify(): void {
    for (const listener of Array.from(this.listeners)) {
      try { listener(); } catch (_err) { hilog.warn(DOMAIN, TAG, 'folder listener failed'); }
    }
  }
}
