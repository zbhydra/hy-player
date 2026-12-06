import { util } from '@kit.ArkTS';
import { BusinessError, deviceInfo, systemDateTime } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { i18n } from '@kit.LocalizationKit';
import { http } from '@kit.NetworkKit';
import { allowsTmdbMatch, LibraryRepository, MediaEntry, MovieMetadata, MovieMetadataSave } from '../../data/LibraryRepository';
import { CredentialStore } from '../network/CredentialStore';
import { NetworkConsentError, requestWithConsent } from '../privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { isMovieQuery, isTmdbPosterPath, readMovieDetails, readMovieSearchResult, TmdbMovie, TmdbSearchResult } from './TmdbMovie';

const TOKEN_ALIAS: string = 'cred.tmdb.read';
const API: string = 'https://api.themoviedb.org/3';
const POSTERS: string = 'https://image.tmdb.org/t/p/w342';
const JSON_LIMIT: number = 256 * 1024;
const POSTER_LIMIT: number = 1024 * 1024;
const REQUEST_INTERVAL_MS: number = 350;

function monoNow(): number {
  try { return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false); } catch (_err) { return Date.now(); }
}

export enum TmdbErrorCode {
  TOKEN_REQUIRED, TOKEN_FORMAT, STORE, QUERY, ENTRY, AUTH,
  RATE_LIMIT, TIMEOUT, NETWORK, NETWORK_DISABLED, SAVE, CANCELLED
}
export class TmdbError extends Error {
  readonly kind: TmdbErrorCode;
  constructor(kind: TmdbErrorCode) { super('TMDB request'); this.kind = kind; }
}
export function tmdbErrorCode(error: Error): TmdbErrorCode { return error instanceof TmdbError ? error.kind : TmdbErrorCode.NETWORK; }

export class TmdbOperation {
  private cancelled: boolean = false;
  private listeners: Set<() => void> = new Set<() => void>();
  readonly credentialVersion: number;
  readonly networkEpoch: number;

  constructor(credentialVersion: number, networkEpoch: number) {
    this.credentialVersion = credentialVersion; this.networkEpoch = networkEpoch;
  }
  isCancelled(): boolean { return this.cancelled; }
  onCancel(l: () => void): () => void {
    if (this.cancelled) { l(); return (): void => {}; }
    this.listeners.add(l);
    return (): void => { this.listeners.delete(l); };
  }
  cancel(): void { this.cancelled = true; this.listeners.forEach((l: () => void): void => l()); this.listeners.clear(); }
}

export class TmdbService {
  private static readonly shared: TmdbService = new TmdbService();
  static instance(): TmdbService { return TmdbService.shared; }

  private readonly credentials: CredentialStore = CredentialStore.instance();
  private readonly repo: LibraryRepository = LibraryRepository.instance();
  private readonly consent: PrivacyConsentService = PrivacyConsentService.instance();
  private credentialVersion: number = 0;
  private credentialTail: Promise<void> = Promise.resolve();
  private requestTail: Promise<void> = Promise.resolve();
  private nextRequestAt: number = 0;
  private rateLimitedUntil: number = 0;

  async isEnabled(): Promise<boolean> { return (await this.readToken()) !== undefined; }
  startOperation(): TmdbOperation { return new TmdbOperation(this.credentialVersion, this.consent.networkEpoch()); }

  async enable(input: string): Promise<void> {
    const token: string = input.trim();
    if (!/^[a-z\d._~+\/=-]{20,1024}$/i.test(token)) { throw new TmdbError(TmdbErrorCode.TOKEN_FORMAT); }
    await this.changeCredential((): Promise<void> => this.credentials.putPersistent(TOKEN_ALIAS, token));
  }
  async disable(): Promise<void> { await this.changeCredential((): Promise<void> => this.credentials.removePersistent(TOKEN_ALIAS)); }

  private changeCredential(change: () => Promise<void>): Promise<void> {
    this.credentialVersion++;
    const task: Promise<void> = this.credentialTail.then(change).catch((): void => { throw new TmdbError(TmdbErrorCode.STORE); });
    this.credentialTail = task.then((): void => {}, (): void => {});
    return task;
  }

  async search(entryId: string, query: string, releaseYear: string, isOpen: () => boolean, op?: TmdbOperation): Promise<TmdbMovie[]> {
    return (await this.searchResult(entryId, query, releaseYear, isOpen, op)).matches;
  }

  async searchResult(entryId: string, query: string, releaseYear: string, isOpen: () => boolean, op?: TmdbOperation): Promise<TmdbSearchResult> {
    const isActive: () => boolean = this.guard(isOpen, op);
    const title: string = query.trim(); const year: string = releaseYear.trim();
    if (!isMovieQuery(title, year)) { throw new TmdbError(TmdbErrorCode.QUERY); }
    this.checkEntry(entryId, isActive);
    const token: string = await this.requireToken();
    let encoded: string;
    try { encoded = encodeURIComponent(title); } catch (_err) { throw new TmdbError(TmdbErrorCode.QUERY); }
    const path: string = '/search/movie?include_adult=false&language=' + this.language() + '&query=' + encoded +
      (year.length > 0 ? '&primary_release_year=' + year : '');
    const body: string = await this.requestJson(path, token, (): void => { this.checkEntry(entryId, isActive); }, op);
    this.checkEntry(entryId, isActive);
    try { return readMovieSearchResult(body); } catch (_err) { throw new TmdbError(TmdbErrorCode.NETWORK); }
  }

  async apply(entryId: string, movieId: number, isOpen: () => boolean, op?: TmdbOperation): Promise<boolean> {
    const isActive: () => boolean = this.guard(isOpen, op);
    if (!Number.isInteger(movieId) || movieId <= 0 || movieId > 2147483647) { throw new TmdbError(TmdbErrorCode.ENTRY); }
    this.checkEntry(entryId, isActive);
    const token: string = await this.requireToken();
    const body: string = await this.requestJson('/movie/' + movieId + '?language=' + this.language(), token,
      (): void => { this.checkEntry(entryId, isActive); }, op);
    let movie: TmdbMovie;
    try { movie = readMovieDetails(body, movieId); } catch (_err) { throw new TmdbError(TmdbErrorCode.NETWORK); }
    const entry: MediaEntry = this.checkEntry(entryId, isActive);
    const meta: MovieMetadata = new MovieMetadata();
    meta.title = movie.title; meta.year = movie.year; meta.plot = movie.plot;
    meta.rating = movie.rating; meta.genre = movie.genre; meta.uniqueId = 'tmdb:' + movie.id;
    const fetchPoster: boolean = movie.posterPath.length > 0 && this.repo.canSetTmdbPoster(entry.posterPath);
    if (fetchPoster) {
      try { meta.posterPath = await this.downloadPoster(movie.posterPath, (): void => { this.checkEntry(entryId, isActive); }, op); }
      catch (_err) { this.checkEntry(entryId, isActive); }
    }
    let posterUsed: boolean = false;
    try {
      this.checkEntry(entryId, isActive);
      const saved: MovieMetadataSave = await this.repo.applyTmdbMetadata(entryId, meta, isActive);
      if (!saved.ok) { this.checkEntry(entryId, isActive); throw new TmdbError(TmdbErrorCode.SAVE); }
      posterUsed = saved.posterUsed;
      await this.removeFile(saved.replacedPoster);
      return fetchPoster && meta.posterPath.length === 0;
    } finally { if (!posterUsed) { await this.removeFile(meta.posterPath); } }
  }

  async previewPoster(entryId: string, path: string, isOpen: () => boolean, op?: TmdbOperation): Promise<image.PixelMap> {
    const isActive: () => boolean = this.guard(isOpen, op);
    const check = (): void => { this.checkEntry(entryId, isActive); };
    check(); await this.requireToken();
    const bytes: ArrayBuffer = await this.requestPoster(path, check, op);
    check();
    const src: image.ImageSource = image.createImageSource(bytes);
    let poster: image.PixelMap | undefined = undefined;
    try {
      try {
        const sz: image.Size = (await this.checkPoster(src)).size;
        check();
        const scale: number = Math.min(1, 216 / sz.width, 324 / sz.height);
        poster = await src.createPixelMap({ desiredSize: { width: Math.max(1, Math.round(sz.width * scale)), height: Math.max(1, Math.round(sz.height * scale)) } });
      } finally { await src.release().catch((): void => {}); }
      check(); return poster;
    } catch (err) { if (poster !== undefined) { await poster.release().catch((): void => {}); } throw err as Error; }
  }

  private guard(isOpen: () => boolean, op?: TmdbOperation): () => boolean {
    const epoch: number = this.consent.networkEpoch();
    if (epoch < 0) { throw new TmdbError(TmdbErrorCode.NETWORK_DISABLED); }
    const v: number = this.credentialVersion;
    return (): boolean => isOpen() && v === this.credentialVersion && this.consent.isCurrent(epoch) &&
      (op === undefined || (!op.isCancelled() && op.credentialVersion === v && op.networkEpoch === epoch));
  }

  private checkEntry(entryId: string, isActive: () => boolean): MediaEntry {
    if (!isActive()) { throw new TmdbError(TmdbErrorCode.CANCELLED); }
    const e: MediaEntry | undefined = this.repo.findEntry(entryId);
    if (e === undefined || !allowsTmdbMatch(e)) { throw new TmdbError(TmdbErrorCode.ENTRY); }
    return e;
  }

  private async requireToken(): Promise<string> {
    const token: string | undefined = await this.readToken();
    if (token === undefined) { throw new TmdbError(TmdbErrorCode.TOKEN_REQUIRED); }
    return token;
  }

  private async readToken(): Promise<string | undefined> {
    try { await this.credentialTail; return await this.credentials.getPersistent(TOKEN_ALIAS); }
    catch (_err) { throw new TmdbError(TmdbErrorCode.STORE); }
  }

  private language(): string { return i18n.System.getAppPreferredLanguage().toLowerCase().startsWith('zh') ? 'zh-CN' : 'en-US'; }

  private async requestJson(path: string, token: string, check: () => void, op?: TmdbOperation): Promise<string> {
    check();
    if (monoNow() < this.rateLimitedUntil) { throw new TmdbError(TmdbErrorCode.RATE_LIMIT); }
    const res: http.HttpResponse = await this.request(API + path, { 'Accept': 'application/json', 'Authorization': 'Bearer ' + token },
      http.HttpDataType.STRING, JSON_LIMIT, (): void => { check(); if (monoNow() < this.rateLimitedUntil) { throw new TmdbError(TmdbErrorCode.RATE_LIMIT); } }, op);
    const code: number = res.responseCode as number;
    if (code === 429) { this.rateLimitedUntil = monoNow() + 60000; throw new TmdbError(TmdbErrorCode.RATE_LIMIT); }
    if (code === 401 || code === 403) { throw new TmdbError(TmdbErrorCode.AUTH); }
    if (code !== 200 || typeof res.result !== 'string' || res.result.length > JSON_LIMIT) { throw new TmdbError(TmdbErrorCode.NETWORK); }
    return res.result;
  }

  private request(url: string, headers: Record<string, string>, type: http.HttpDataType, limit: number,
    check: () => void, op?: TmdbOperation): Promise<http.HttpResponse> {
    const task: Promise<http.HttpResponse> = this.requestTail.then((): Promise<http.HttpResponse> =>
      this.sendRequest(url, headers, type, limit, check, op));
    this.requestTail = task.then((): void => {}, (): void => {});
    return task;
  }

  private async sendRequest(url: string, headers: Record<string, string>, type: http.HttpDataType, limit: number,
    check: () => void, op?: TmdbOperation): Promise<http.HttpResponse> {
    check();
    const now: number = monoNow();
    if (this.nextRequestAt > now) { await new Promise<void>((resolve): void => { setTimeout(resolve, this.nextRequestAt - now); }); }
    check();
    this.nextRequestAt = monoNow() + REQUEST_INTERVAL_MS;
    const opts: http.HttpRequestOptions = {
      method: http.RequestMethod.GET, header: headers, usingCache: false, usingProxy: false,
      expectDataType: type, connectTimeout: 7000, readTimeout: 8000, maxLimit: limit
    };
    if (deviceInfo.sdkApiVersion >= 23) { opts.maxRedirects = 0; }
    let res: http.HttpResponse;
    try {
      res = await requestWithConsent(url, opts, this.consent.networkEpoch(),
        op === undefined ? undefined : (l: () => void): (() => void) => op.onCancel(l));
    } catch (err) {
      if (op !== undefined && op.isCancelled()) { throw new TmdbError(TmdbErrorCode.CANCELLED); }
      if (err instanceof NetworkConsentError) { throw new TmdbError(TmdbErrorCode.NETWORK_DISABLED); }
      throw new TmdbError((err as BusinessError).code === 2300028 ? TmdbErrorCode.TIMEOUT : TmdbErrorCode.NETWORK);
    }
    check();
    const status: number = res.responseCode as number;
    if (status >= 300 && status < 400) { throw new TmdbError(TmdbErrorCode.NETWORK); }
    return res;
  }

  private async requestPoster(path: string, check: () => void, op?: TmdbOperation): Promise<ArrayBuffer> {
    if (!isTmdbPosterPath(path)) { throw new TmdbError(TmdbErrorCode.NETWORK); }
    const res: http.HttpResponse = await this.request(POSTERS + path, { 'Accept': 'image/jpeg, image/png' },
      http.HttpDataType.ARRAY_BUFFER, POSTER_LIMIT, check, op);
    if (res.responseCode !== 200 || !(res.result instanceof ArrayBuffer) || res.result.byteLength === 0 || res.result.byteLength > POSTER_LIMIT) {
      throw new TmdbError(TmdbErrorCode.NETWORK);
    }
    return res.result;
  }

  private async checkPoster(source: image.ImageSource): Promise<image.ImageInfo> {
    const info: image.ImageInfo = await source.getImageInfo();
    if ((info.mimeType !== 'image/jpeg' && info.mimeType !== 'image/png') ||
      info.size.width <= 0 || info.size.width > 512 || info.size.height <= 0 || info.size.height > 1600) {
      throw new TmdbError(TmdbErrorCode.NETWORK);
    }
    return info;
  }

  private async downloadPoster(path: string, check: () => void, op?: TmdbOperation): Promise<string> {
    const bytes: ArrayBuffer = await this.requestPoster(path, check, op);
    const src: image.ImageSource = image.createImageSource(bytes);
    try { await this.checkPoster(src); } finally { await src.release().catch((): void => {}); }
    check();
    const target: string = this.repo.coverDirPath() + '/tmdb-' + util.generateRandomUUID(false) + (path.toLowerCase().endsWith('.png') ? '.png' : '.jpg');
    const staging: string = target + '.part';
    try {
      const file: fs.File = await fs.open(staging, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        if ((await fs.write(file.fd, bytes)) !== bytes.byteLength) { throw new TmdbError(TmdbErrorCode.SAVE); }
        await fs.fsync(file.fd);
      } finally { await fs.close(file); }
      check();
      await fs.rename(staging, target);
      return target;
    } finally { await this.removeFile(staging); }
  }

  private async removeFile(path: string): Promise<void> { if (path.length > 0) { await fs.unlink(path).catch((): void => {}); } }
}
