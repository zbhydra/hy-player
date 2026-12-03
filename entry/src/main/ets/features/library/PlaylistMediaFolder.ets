import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { mediaTypeFromName } from './Formatters';
import { MediaType } from '../../data/LibraryRepository';

const FOLDER_CAPABILITY: string = 'SystemCapability.FileManagement.UserFileService.FolderSelection';
const MAX_RELATIVE_LENGTH: number = 4096;
const MAX_PATH_DEPTH: number = 32;
const PROBE_BATCH: number = 8;

export class PlaylistFolderError extends Error {
  readonly key: string;

  constructor(key: string) {
    super(key);
    this.key = key;
  }
}

export function playlistRelativePath(source: string): string {
  if (source.length === 0 || source.length > MAX_RELATIVE_LENGTH ||
    /^[\\/]|[\u0000-\u001f\u007f:]/.test(source) || /[\\/]$/.test(source)) {
    return '';
  }
  const segments: string[] = [];
  for (const raw of source.split(/[\\/]+/)) {
    if (raw === '.') {
      continue;
    }
    let segment: string = raw;
    try {
      segment = decodeURIComponent(raw);
    } catch (err) {
      if (/%[a-f0-9]{2}/i.test(raw)) {
        return '';
      }
    }
    if (segment === '' || segment.trim() === '.' || segment.trim() === '..' || segment.length > 255 ||
      /[\\/:\u0000-\u001f\u007f]|%[a-f0-9]{2}/i.test(segment)) {
      return '';
    }
    segments.push(segment);
  }
  if (segments.length === 0 || segments.length > MAX_PATH_DEPTH) {
    return '';
  }
  const mediaType: string = mediaTypeFromName(segments[segments.length - 1]);
  return mediaType === MediaType.VIDEO || mediaType === MediaType.AUDIO ? segments.join('/') : '';
}

function inspectRootUri(uri: string): string {
  const root: string = uri.replace(/\/+$/, '');
  const match: RegExpMatchArray | null = root.match(/^file:\/\/(?:[a-z0-9._-]+)?(\/.+)$/i);
  if (match === null || /[?#\\]/.test(root) || /[\u0000-\u001f\u007f]/.test(root) ||
    new fileUri.FileUri(root).isRemoteUri()) {
    throw new PlaylistFolderError('folder');
  }
  for (const raw of match[1].substring(1).split('/')) {
    const segment: string = decodeURIComponent(raw);
    if (segment === '' || segment.trim() === '.' || segment.trim() === '..' ||
      /[\\/\u0000-\u001f\u007f]|%[a-f0-9]{2}/i.test(segment)) {
      throw new PlaylistFolderError('folder');
    }
  }
  return root;
}

function sameFileTime(seconds: number, nanoseconds: bigint | undefined, otherSeconds: number,
  otherNanoseconds: bigint | undefined): boolean {
  if (nanoseconds !== undefined && otherNanoseconds !== undefined) {
    return nanoseconds === otherNanoseconds;
  }
  return seconds === otherSeconds;
}

export class PlaylistFileIdentity {
  private readonly ino: bigint;
  private readonly size: number;
  private readonly modified: number;
  private readonly changed: number;
  private readonly modifiedNs: bigint | undefined;
  private readonly changedNs: bigint | undefined;

  constructor(info: fs.Stat) {
    this.ino = info.ino;
    this.size = info.size;
    this.modified = info.mtime;
    this.changed = info.ctime;
    this.modifiedNs = info.mtimeNs;
    this.changedNs = info.ctimeNs;
  }

  matches(info: fs.Stat): boolean {
    return info.isFile() && !info.isSymbolicLink() && this.equals(new PlaylistFileIdentity(info));
  }

  equals(other: PlaylistFileIdentity): boolean {
    return this.ino === other.ino && this.size === other.size &&
      sameFileTime(this.modified, this.modifiedNs, other.modified, other.modifiedNs) &&
      sameFileTime(this.changed, this.changedNs, other.changed, other.changedNs);
  }
}

export interface PlaylistLocalFile {
  readonly name: string;
  readonly uri: string;
  open(isActive: () => boolean): Promise<fs.File>;
  matches(info: fs.Stat): boolean;
}

class FolderTarget {
  readonly uri: string;
  readonly identity: PlaylistFileIdentity;
  readonly parents: bigint[];

  constructor(uri: string, info: fs.Stat, parents: bigint[]) {
    this.uri = uri;
    this.identity = new PlaylistFileIdentity(info);
    this.parents = parents;
  }
}

export class PlaylistFolderEntry implements PlaylistLocalFile {
  readonly relativePath: string;
  readonly name: string;
  readonly uri: string;
  private readonly folder: PlaylistMediaFolder;
  private readonly target: FolderTarget;

  constructor(relativePath: string, folder: PlaylistMediaFolder, target: FolderTarget) {
    this.relativePath = relativePath;
    this.name = relativePath.substring(relativePath.lastIndexOf('/') + 1);
    this.folder = folder;
    this.target = target;
    this.uri = target.uri;
  }

  open(isActive: () => boolean): Promise<fs.File> {
    return this.folder.openEntry(this.relativePath, this.target, isActive);
  }

  matches(info: fs.Stat): boolean {
    return this.target.identity.matches(info);
  }
}

export class PlaylistFolderPreview {
  readonly rootName: string;
  entries: PlaylistFolderEntry[] = [];
  unavailable: number = 0;
  rejected: number = 0;

  constructor(rootName: string) {
    this.rootName = rootName;
  }
}

export class PlaylistMediaFolder {
  readonly name: string;
  private readonly uri: string;
  private readonly rootInode: bigint;

  private constructor(uri: string, rootInode: bigint) {
    this.uri = uri;
    this.rootInode = rootInode;
    this.name = decodeURIComponent(uri.substring(uri.lastIndexOf('/') + 1));
  }

  static supported(): boolean {
    const type: string = deviceInfo.deviceType;
    if (type !== 'phone' && type !== 'tablet' && type !== '2in1') {
      return false;
    }
    // URI-based lstat requires API 22. The folder picker is available on phones from API 26.
    const minimum: number = type === 'phone' ? 26 : 22;
    return deviceInfo.sdkApiVersion >= minimum && canIUse(FOLDER_CAPABILITY);
  }

  static async pick(context: common.UIAbilityContext, isActive: () => boolean): Promise<PlaylistMediaFolder | undefined> {
    if (!PlaylistMediaFolder.supported()) {
      throw new PlaylistFolderError('folder');
    }
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.selectMode = picker.DocumentSelectMode.FOLDER;
    try {
      const selected: string[] = await new picker.DocumentViewPicker(context).select(options);
      if (selected.length === 0 || !isActive()) {
        return undefined;
      }
      if (selected.length !== 1) {
        throw new PlaylistFolderError('folder');
      }
      const uri: string = inspectRootUri(selected[0]);
      const info: fs.Stat = await fs.lstat(uri);
      if (!info.isDirectory() || info.isSymbolicLink() || info.ino <= 0n) {
        throw new PlaylistFolderError('folder');
      }
      return new PlaylistMediaFolder(uri, info.ino);
    } catch (err) {
      throw new PlaylistFolderError('folder');
    }
  }

  async preview(paths: string[], isActive: () => boolean): Promise<PlaylistFolderPreview> {
    await this.checkRoot(isActive);
    const result: PlaylistFolderPreview = new PlaylistFolderPreview(this.name);
    for (let offset: number = 0; offset < paths.length && isActive(); offset += PROBE_BATCH) {
      const batch: string[] = paths.slice(offset, offset + PROBE_BATCH);
      const entries: (PlaylistFolderEntry | undefined)[] = await Promise.all(batch.map(async (path: string) => {
        try {
          return new PlaylistFolderEntry(path, this, await this.inspect(path, isActive));
        } catch (err) {
          if (err instanceof PlaylistFolderError && err.key === 'unsafe') {
            result.rejected++;
          }
          return undefined;
        }
      }));
      for (const entry of entries) {
        if (entry !== undefined) {
          result.entries.push(entry);
        }
      }
    }
    await this.checkRoot(isActive);
    result.unavailable = paths.length - result.entries.length - result.rejected;
    return result;
  }

  private async checkRoot(isActive: () => boolean): Promise<void> {
    if (!isActive()) {
      throw new PlaylistFolderError('cancelled');
    }
    const root: fs.Stat = await fs.lstat(this.uri);
    if (root.ino !== this.rootInode || !root.isDirectory() || root.isSymbolicLink()) {
      throw new PlaylistFolderError('folder');
    }
  }

  private async inspect(relative: string, isActive: () => boolean): Promise<FolderTarget> {
    // Since the parser normalizes encoded names, use decoded segments only here.
    if (playlistRelativePath(relative) !== relative) {
      throw new PlaylistFolderError('unsafe');
    }
    const segments: string[] = relative.split('/');
    let uri: string = this.uri;
    const parents: bigint[] = [];
    let file: fs.Stat | undefined = undefined;
    for (let index: number = 0; index < segments.length; index++) {
      if (!isActive()) {
        throw new PlaylistFolderError('cancelled');
      }
      uri += '/' + encodeURIComponent(segments[index]);
      const info: fs.Stat = await fs.lstat(uri);
      if (info.ino <= 0n || info.isSymbolicLink()) {
        throw new PlaylistFolderError('unsafe');
      }
      if (index === segments.length - 1) {
        if (!info.isFile() || info.size <= 0) {
          throw new PlaylistFolderError('unsafe');
        }
        file = info;
      } else {
        if (!info.isDirectory()) {
          throw new PlaylistFolderError('unsafe');
        }
        parents.push(info.ino);
      }
    }
    if (file === undefined) {
      throw new PlaylistFolderError('unsafe');
    }
    return new FolderTarget(uri, file, parents);
  }

  async openEntry(relativePath: string, expected: FolderTarget, isActive: () => boolean): Promise<fs.File> {
    await this.checkRoot(isActive);
    const before: FolderTarget = await this.inspect(relativePath, isActive);
    if (before.uri !== expected.uri || !this.sameParents(before, expected) ||
      !expected.identity.equals(before.identity)) {
      throw new PlaylistFolderError('changed');
    }
    if (!isActive()) {
      throw new PlaylistFolderError('cancelled');
    }
    const file: fs.File = await fs.open(before.uri, fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW | fs.OpenMode.NONBLOCK);
    try {
      const opened: fs.Stat = await fs.stat(file.fd);
      const after: FolderTarget = await this.inspect(relativePath, isActive);
      await this.checkRoot(isActive);
      if (!expected.identity.matches(opened) || !this.sameParents(after, before) ||
        !expected.identity.equals(after.identity) || !isActive()) {
        throw new PlaylistFolderError('changed');
      }
      return file;
    } catch (err) {
      await fs.close(file).catch((): void => {});
      throw err as Error;
    }
  }

  private sameParents(left: FolderTarget, right: FolderTarget): boolean {
    return left.parents.length === right.parents.length &&
      left.parents.every((ino: bigint, index: number): boolean => ino === right.parents[index]);
  }
}
