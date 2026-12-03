const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const { readFileSync } = require('node:fs');
const { registerHooks, stripTypeScriptTypes } = require('node:module');
const path = require('node:path');
const { performance } = require('node:perf_hooks');
const { fileURLToPath, pathToFileURL } = require('node:url');

const repoRoot = path.resolve(__dirname, '../../../..');
const root = path.join(repoRoot, 'entry/src/main/ets');
const documentRoot = 'file://docs/storage/Users/currentUser/Download/L13Scale/';
const mediaDir = '/l13-scale-fixture/media';
const sizeResource = 'app.string.playlist_import_size';
const sizeMessages = {
  base: '播放列表过大或条目过多',
  zh_Hant: '播放清單檔案過大，或項目數量超過上限。',
  en_US: 'Playlist is too large'
};
const sha = bytes => createHash('sha256').update(bytes).digest('hex');
const sourceHashes = new Map();
const kit = new Map();
const file = name => path.join(root, name + '.ets');

let input;
let open = false;
let reads = 0;
let closes = 0;
let opens = 0;
let picks = 0;

const fileIo = {
  OpenMode: { READ_ONLY: 0 },
  async open(uri, mode) {
    assert.equal(uri, input.uri);
    assert.equal(mode, this.OpenMode.READ_ONLY);
    assert.equal(open, false);
    open = true;
    opens++;
    return { fd: 1 };
  },
  async stat(fd) {
    assert.equal(fd, 1);
    assert.equal(open, true);
    return { size: input.bytes.length };
  },
  async read(fd, buffer, options) {
    assert.equal(fd, 1);
    assert.equal(open, true);
    reads++;
    return input.bytes.copy(Buffer.from(buffer), 0, options.offset, options.offset + options.length);
  },
  async close({ fd }) {
    assert.equal(fd, 1);
    assert.equal(open, true);
    open = false;
    closes++;
  }
};
const picker = {
  DocumentViewPicker: class {
    async select(options) {
      assert.equal(options.selectMode, 0);
      assert.equal(options.maxSelectNumber, 1);
      assert.deepEqual(options.fileSuffixFilters, ['播放列表|.m3u,.m3u8,.pls']);
      picks++;
      return [input.uri];
    }
  },
  DocumentSelectOptions: class {},
  DocumentSelectMode: { FILE: 0 }
};

kit.set('@kit.AbilityKit', { common: {}, ConfigurationConstant: {} });
kit.set('@kit.BasicServicesKit', { BusinessError: Error, deviceInfo: { sdkApiVersion: 26, deviceType: 'phone' } });
kit.set('@kit.CoreFileKit', { fileIo, picker, fileUri: { FileUri: class {
  constructor(uri) { assert.ok(uri.startsWith(documentRoot)); }
  isRemoteUri() { return false; }
} } });
kit.set('@kit.PerformanceAnalysisKit', { hilog: { warn() {}, info() {}, error() {} } });
kit.set('@kit.ArkTS', { url: { URL }, util: { TextDecoder: { create: (encoding, options) =>
  ({ decodeToString: bytes => new TextDecoder(encoding, options).decode(bytes) }) } } });
kit.set('@kit.CryptoArchitectureKit', { cryptoFramework: {} });
kit.set('@kit.ArkData', { preferences: {} });
kit.set('@kit.LocalizationKit', { i18n: {} });
kit.set(file('features/network/CredentialStore'), { CredentialStore: class {} });
kit.set(file('features/library/ImportService'), { ImportService: class {} });
globalThis.l13ScaleKit = kit;
globalThis.canIUse = () => true;
globalThis.getContext = () => ({ filesDir: '/l13-scale-fixture' });
globalThis.$r = id => id;

function previewSource(source) {
  const builder = source.indexOf('\n  @Builder\n');
  assert.ok(builder > 0 && source.includes('export struct PlaylistImportPreview {'));
  return source.slice(0, builder).replace('@Component\nexport struct', 'export class')
    .replace(/@(?:Prop|State) /g, '') + '\n}';
}

function libraryPageSource(source) {
  const start = source.indexOf('\n  private playlistFileError(');
  const end = source.indexOf('\n  private finishPlaylistImport(');
  assert.ok(start > 0 && end > start);
  return [
    "import { hilog } from '@kit.PerformanceAnalysisKit';",
    "import { PlaylistFailure, PlaylistFileService } from '../features/library/PlaylistFileService';",
    'const DOMAIN = 0;',
    "const TAG = 'LibraryPage';",
    'export class LibraryPage {',
    '  playlistFiles = PlaylistFileService.instance();',
    '  pageAlive = true;',
    '  playlistPreview = undefined;',
    '  playlistFileBusy = false;',
    '  toasts = [];',
    '  toast(resource) { this.toasts.push(resource); }',
    source.slice(start, end),
    '}'
  ].join('\n');
}

registerHooks({
  resolve(specifier, context, next) {
    if (kit.has(specifier)) {
      return { url: 'l13-shim:' + encodeURIComponent(specifier), shortCircuit: true };
    }
    if (context.parentURL?.endsWith('.ets') && specifier.startsWith('.')) {
      const target = new URL(specifier + '.ets', context.parentURL);
      const filename = fileURLToPath(target);
      assert.ok(filename.startsWith(root + path.sep));
      const url = kit.has(filename) ? 'l13-shim:' + encodeURIComponent(filename) : target.href;
      return { url, shortCircuit: true };
    }
    if (specifier.startsWith('file:') && specifier.endsWith('.ets')) {
      return { url: specifier, shortCircuit: true };
    }
    return next(specifier, context);
  },
  load(url, context, next) {
    if (url.startsWith('l13-shim:')) {
      const key = decodeURIComponent(url.slice('l13-shim:'.length));
      const source = 'export const {' + Object.keys(kit.get(key)).join(',') +
        '} = globalThis.l13ScaleKit.get(' + JSON.stringify(key) + ');';
      return { format: 'module', source, shortCircuit: true };
    }
    if (!url.endsWith('.ets')) {
      return next(url, context);
    }
    const filename = fileURLToPath(url);
    assert.ok(filename.startsWith(root + path.sep));
    const bytes = readFileSync(filename);
    sourceHashes.set(path.relative(repoRoot, filename).replaceAll('\\', '/'), sha(bytes));
    let source = bytes.toString('utf8').replaceAll('\r\n', '\n');
    if (filename.endsWith('PlaylistImportPreview.ets')) {
      source = previewSource(source);
    } else if (filename.endsWith('LibraryPage.ets')) {
      source = libraryPageSource(source);
    }
    source = source.replace(/(import \{[^\n]*\b)PlaylistLocalFile(?=,| \})/g, '$1type PlaylistLocalFile');
    return { format: 'module', source: stripTypeScriptTypes(source, { mode: 'transform' }), shortCircuit: true };
  }
});

const importFile = name => import(pathToFileURL(file(name)).href);
const relativePath = index => '卷' + (Math.floor((index - 1) / 2500) + 1) + '/曲-' +
  String(index).padStart(5, '0') + '.mp4';
const id = index => 'l13-scale-' + index;
const indices = count => Array.from({ length: count }, (_, index) => index + 1);

function fixture(format, count, bom) {
  const descending = indices(count).reverse();
  const lines = format === 'm3u'
    ? ['#EXTM3U', ...descending.map(relativePath)]
    : ['[playlist]', 'NumberOfEntries=' + count,
      ...descending.map(index => 'File' + index + '=' + relativePath(index)), 'Version=2'];
  const bytes = Buffer.from((bom ? '\uFEFF' : '') + lines.join('\r\n') + '\r\n', 'utf8');
  assert.ok(bytes.length < 2 * 1024 * 1024);
  return { uri: documentRoot + 'fixture.' + format, bytes };
}

function verifyPreview(result, panel, rowOrder, matched) {
  assert.equal(result.total, rowOrder.length);
  assert.equal(result.relativeDuplicates, 0);
  assert.equal(result.duplicates, 0);
  assert.equal(result.network, 0);
  assert.equal(result.rejected, 0);
  assert.equal(result.missing, matched ? 0 : rowOrder.length);
  assert.equal(result.relativePaths.length, rowOrder.length);
  assert.equal(result.entries.length, matched ? rowOrder.length : 0);
  assert.equal(result.libraryIdsByPath.size, matched ? rowOrder.length : 0);
  assert.equal(panel.rows.totalCount(), matched ? rowOrder.length : 0);
  assert.equal(panel.available, matched ? rowOrder.length : 0);
  assert.equal(panel.selected.size, matched ? rowOrder.length : 0);
  for (let position = 0; position < rowOrder.length; position++) {
    const index = rowOrder[position];
    const expected = relativePath(index);
    assert.equal(result.relativePaths[position], expected);
    if (matched) {
      assert.equal(result.entries[position].id, id(index));
      assert.equal(result.libraryIdsByPath.get(expected), id(index));
      assert.equal(panel.rows.getData(position).id, id(index));
      assert.ok(panel.selected.has(id(index)));
    }
  }
}

async function main() {
  const { LibraryRepository, MediaEntry, MediaType } = await importFile('data/LibraryRepository');
  const { LibraryPage } = await importFile('pages/LibraryPage');
  const { PlaylistImportPreview } = await importFile('features/library/PlaylistImportPreview');
  const repo = LibraryRepository.instance();
  repo.mediaDir = mediaDir;
  const readers = count => indices(count).map(index => {
    const relative = relativePath(index);
    const fileName = relative.split('/').at(-1);
    return Object.assign(new MediaEntry(), { id: id(index), fileName, title: fileName, mediaType: MediaType.VIDEO,
      sandboxPath: mediaDir + '/' + fileName, sourceUri: documentRoot + relative.split('/').map(encodeURIComponent).join('/') });
  });

  async function measure(order, matched) {
    global.gc();
    const before = process.memoryUsage().heapUsed;
    const page = new LibraryPage();
    const panel = new PlaylistImportPreview();
    const start = performance.now();
    await page.importPlaylistFile();
    const parsed = performance.now();
    assert.ok(page.playlistPreview);
    panel.preview = page.playlistPreview;
    try {
      panel.aboutToAppear();
      const done = performance.now();
      const sampleHeap = process.memoryUsage().heapUsed;
      global.gc();
      const retainedHeap = process.memoryUsage().heapUsed;
      assert.equal(page.playlistFileBusy, false);
      assert.deepEqual(page.toasts, []);
      verifyPreview(page.playlistPreview, panel, order, matched);
      return { parseMatchMs: +(parsed - start).toFixed(2), previewMs: +(done - parsed).toFixed(2),
        heapDeltaMiB: +((sampleHeap - before) / 1048576).toFixed(2),
        retainedDeltaMiB: +((retainedHeap - before) / 1048576).toFixed(2) };
    } finally {
      panel.aboutToDisappear();
      assert.equal(repo.listeners.length, 0);
    }
  }

  async function accept(format, count, bom, matched = true, rounds = 5) {
    const order = indices(count);
    if (format === 'm3u') {
      order.reverse();
    }
    repo.data.items = matched ? readers(count) : [];
    input = fixture(format, count, bom);
    const measurements = [];
    await measure(order, matched);
    for (let round = 0; round < rounds; round++) {
      measurements.push(await measure(order, matched));
    }
    console.log(JSON.stringify({ format, count, bom, matched, bytes: input.bytes.length, sha256: sha(input.bytes),
      measurements }));
  }

  for (const format of ['m3u', 'pls']) {
    await accept(format, 1000, false);
    await accept(format, 10000, false);
    await accept(format, 10000, true);
    input = fixture(format, 10001, true);
    const page = new LibraryPage();
    await page.importPlaylistFile();
    assert.equal(page.playlistPreview, undefined);
    assert.equal(page.playlistFileBusy, false);
    assert.deepEqual(page.toasts, [sizeResource]);
    console.log(JSON.stringify({ format, count: 10001, bytes: input.bytes.length, sha256: sha(input.bytes),
      preview: false, resource: sizeResource }));
  }
  await accept('m3u', 10000, true, false, 1);
  assert.equal(open, false);
  assert.equal(opens, picks);
  assert.equal(closes, opens);
  assert.equal(reads, opens);
  console.log(JSON.stringify({ node: process.version, picks, opens, reads, closes, maxRssKiB: process.resourceUsage().maxRSS }));
  for (const locale of ['base', 'zh_Hant', 'en_US']) {
    const name = 'entry/src/main/resources/' + locale + '/element/string.json';
    const bytes = readFileSync(path.join(repoRoot, name));
    sourceHashes.set(name, sha(bytes));
    const entry = JSON.parse(bytes).string.find(value => value.name === 'playlist_import_size');
    assert.equal(entry.value, sizeMessages[locale]);
    console.log(JSON.stringify({ locale, sizeMessage: entry.value }));
  }
  console.log('Verified current source hashes');
  for (const [name, digest] of [...sourceHashes].sort((a, b) => a[0].localeCompare(b[0]))) {
    console.log(digest + '  ' + name);
  }
  console.log('PASS playlist host scale cases');
}

main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
