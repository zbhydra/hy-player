import { common } from '@kit.AbilityKit';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { SubtitleLimits } from './SubtitleTypes';

export class SubtitlePickedFile {
  name: string = '';
  bytes: Uint8Array = new Uint8Array(0);
  ref: string = '';
  pgsUri: string = '';
  vobSubIndexUri: string = '';
}

/** File IO and the system document picker for external subtitle files. */
export class SubtitleFileLoader {
  static async pick(context: common.UIAbilityContext, allowBitmap: boolean = false): Promise<SubtitlePickedFile | undefined> {
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.selectMode = picker.DocumentSelectMode.FILE;
    options.fileSuffixFilters = ['字幕文件|.srt,.vtt,.ass,.ssa,.smi,.sub,.ttml' + (allowBitmap ? ',.sup,.idx' : '')];
    const uris: string[] = await documentPicker.select(options);
    if (uris.length === 0) {
      return undefined;
    }
    const name: string = SubtitleFileLoader.fileNameFromUri(uris[0]);
    const nameLower: string = name.toLowerCase();
    if (allowBitmap && (nameLower.endsWith('.sup') || nameLower.endsWith('.idx'))) {
      const picked: SubtitlePickedFile = new SubtitlePickedFile();
      picked.name = name;
      if (nameLower.endsWith('.sup')) {
        picked.pgsUri = uris[0];
      } else {
        picked.vobSubIndexUri = uris[0];
      }
      return picked;
    }
    const picked: SubtitlePickedFile = await SubtitleFileLoader.readUri(uris[0]);
    return picked;
  }

  static async pickVobSubPartner(context: common.UIAbilityContext, label: string): Promise<string | undefined> {
    const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
    const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.selectMode = picker.DocumentSelectMode.FILE;
    options.fileSuffixFilters = [label + '|.sub'];
    const uris: string[] = await documentPicker.select(options);
    if (uris.length === 0) {
      return undefined;
    }
    if (!SubtitleFileLoader.fileNameFromUri(uris[0]).toLowerCase().endsWith('.sub')) {
      throw new Error('Expected a SUB file');
    }
    return uris[0];
  }

  static async readUri(uri: string): Promise<SubtitlePickedFile> {
    const name: string = SubtitleFileLoader.fileNameFromUri(uri);
    const file: fs.File = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const stat: fs.Stat = fs.statSync(file.fd);
      if (stat.size <= 0) {
        throw new Error('字幕文件为空');
      }
      if (stat.size > SubtitleLimits.MAX_FILE_BYTES) {
        throw new Error('字幕文件超过 10MB，无法加载');
      }
      const bytes: Uint8Array = SubtitleFileLoader.readAll(file.fd, stat.size);
      const picked: SubtitlePickedFile = new SubtitlePickedFile();
      picked.name = name;
      picked.bytes = bytes;
      picked.ref = 'uri:' + uri;
      return picked;
    } finally {
      try {
        fs.closeSync(file);
      } catch (err) {
        // The descriptor is already gone; the caller still gets the bytes.
      }
    }
  }

  static async readRawfile(context: common.UIAbilityContext,
    name: string): Promise<SubtitlePickedFile> {
    const content: Uint8Array = await context.resourceManager.getRawFileContent(name);
    if (content.length > SubtitleLimits.MAX_FILE_BYTES) {
      throw new Error('字幕文件超过 10MB，无法加载');
    }
    const picked: SubtitlePickedFile = new SubtitlePickedFile();
    picked.name = name;
    picked.bytes = content;
    picked.ref = 'raw:' + name;
    return picked;
  }

  static fileNameFromUri(uri: string): string {
    let name: string = uri;
    const query: number = name.indexOf('?');
    if (query >= 0) {
      name = name.substring(0, query);
    }
    const slash: number = name.lastIndexOf('/');
    if (slash >= 0) {
      name = name.substring(slash + 1);
    }
    try {
      name = decodeURIComponent(name);
    } catch (err) {
      // Keep the raw path segment if it is not valid percent-encoding.
    }
    return name.length > 0 ? name : '字幕文件';
  }

  private static readAll(fd: number, size: number): Uint8Array {
    const output: ArrayBuffer = new ArrayBuffer(size);
    const outputBytes: Uint8Array = new Uint8Array(output);
    let written: number = 0;
    while (written < size) {
      const chunk: ArrayBuffer = new ArrayBuffer(size - written);
      const read: number = fs.readSync(fd, chunk);
      if (read <= 0) {
        break;
      }
      outputBytes.set(new Uint8Array(chunk, 0, read), written);
      written += read;
    }
    if (written === size) {
      return outputBytes;
    }
    return outputBytes.subarray(0, written);
  }
}
