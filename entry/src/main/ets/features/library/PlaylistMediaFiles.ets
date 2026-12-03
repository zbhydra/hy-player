import { common } from '@kit.AbilityKit';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { playlistRelativePath, PlaylistFileIdentity, PlaylistLocalFile } from './PlaylistMediaFolder';

const PICK_LIMIT: number = 100;
const DOCUMENT_PREFIX: string = 'file://docs/storage/Users/currentUser/';

function safeFilePath(uri: string): string[] {
  const match: RegExpMatchArray | null = uri.match(/^file:\/\/(?:[a-z0-9._-]+)?\/(.+)$/i);
  if (match === null || /[?#\\\u0000-\u001f\u007f]/.test(uri)) {
    return [];
  }
  try {
    if (new fileUri.FileUri(uri).isRemoteUri()) {
      return [];
    }
    const parts: string[] = match[1].split('/').map((part: string): string => decodeURIComponent(part));
    return parts.every((part: string): boolean => part.length > 0 && part.trim() !== '.' && part.trim() !== '..' &&
      !/[\\/\u0000-\u001f\u007f]|%[a-f0-9]{2}/i.test(part)) ? parts : [];
  } catch (err) {
    return [];
  }
}

export function playlistDocumentRelativePath(playlistUri: string, mediaUri: string): string {
  if (!playlistUri.startsWith(DOCUMENT_PREFIX) || !mediaUri.startsWith(DOCUMENT_PREFIX)) {
    return '';
  }
  const playlist: string[] = safeFilePath(playlistUri);
  const media: string[] = safeFilePath(mediaUri);
  if (playlist.length < 4 || media.length < playlist.length) {
    return '';
  }
  const directory: string[] = playlist.slice(0, -1);
  if (!directory.every((part: string, index: number): boolean => part === media[index])) {
    return '';
  }
  return playlistRelativePath(media.slice(directory.length).join('/'));
}

export async function pickPlaylistMediaFiles(context: common.UIAbilityContext, single: boolean): Promise<string[]> {
  const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
  const limit: number = single ? 1 : PICK_LIMIT;
  options.maxSelectNumber = limit;
  const selected: string[] = await new picker.DocumentViewPicker(context).select(options);
  if (selected.length > limit) {
    throw new Error('too many playlist media files');
  }
  return Array.from(new Set<string>(selected));
}

export class PlaylistPickedFile implements PlaylistLocalFile {
  readonly uri: string;
  readonly name: string;
  private readonly identity: PlaylistFileIdentity;

  private constructor(uri: string, name: string, info: fs.Stat) {
    this.uri = uri;
    this.name = name;
    this.identity = new PlaylistFileIdentity(info);
  }

  static async inspect(uri: string, isActive: () => boolean): Promise<PlaylistPickedFile> {
    const parts: string[] = safeFilePath(uri);
    const name: string = parts.length > 0 ? parts[parts.length - 1] : '';
    if (playlistRelativePath(name) !== name || name.length === 0 || !isActive()) {
      throw new Error('invalid playlist media file');
    }
    const file: fs.File = await fs.open(uri, fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW | fs.OpenMode.NONBLOCK);
    try {
      const info: fs.Stat = await fs.stat(file.fd);
      if (!info.isFile() || info.isSymbolicLink() || info.ino <= 0n || info.size <= 0 || !isActive()) {
        throw new Error('unavailable playlist media file');
      }
      return new PlaylistPickedFile(uri, name, info);
    } finally {
      await fs.close(file);
    }
  }

  async open(isActive: () => boolean): Promise<fs.File> {
    if (!isActive()) {
      throw new Error('playlist import stopped');
    }
    const file: fs.File = await fs.open(this.uri, fs.OpenMode.READ_ONLY | fs.OpenMode.NOFOLLOW | fs.OpenMode.NONBLOCK);
    try {
      if (!this.matches(await fs.stat(file.fd)) || !isActive()) {
        throw new Error('playlist media file changed');
      }
      return file;
    } catch (err) {
      await fs.close(file).catch((): void => {});
      throw err as Error;
    }
  }

  matches(info: fs.Stat): boolean {
    return this.identity.matches(info);
  }
}
