import { util } from '@kit.ArkTS';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { i18n } from '@kit.LocalizationKit';
import { http } from '@kit.NetworkKit';
import {
  allowsTmdbMatch, LibraryRepository, MediaEntry, MovieMetadata, MovieMetadataSave
} from '../../data/LibraryRepository';
import { CredentialStore } from '../network/CredentialStore';
import { NetworkConsentError, requestWithConsent } from '../privacy/NetworkConsentHttp';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import {
  isMovieQuery, isTmdbPosterPath, readMovieDetails, readMovieSearchResult, TmdbMovie, TmdbSearchResult
} from './TmdbMovie';

const TOKEN_ALIAS: string = 'cred.tmdb.read';
const API: string = 'https://api.themoviedb.org/3';
const POSTERS: string = 'https://image.tmdb.org/t/p/w342';
const JSON_LIMIT: number = 256 * 1024;
const POSTER_LIMIT: number = 1024 * 1024;
const REQUEST_INTERVAL_MS: number = 350;

export enum TmdbErrorCode {
  TOKEN_REQUIRED,
  TOKEN_FORMAT,
  STORE,
  QUERY,
  ENTRY,
  AUTH,
  RATE_LIMIT,
  TIMEOUT,
  NETWORK,
  NETWORK_DISABLED,
  SAVE,
  CANCELLED
}

export class TmdbError extends Error {
  readonly kind: TmdbErrorCode;

  constructor(kind: TmdbErrorCode) {
    super('TMDB request');
    this.kind = kind;
  }
}

export function tmdbErrorCode(error: Error): TmdbErrorCode {
  return error instanceof TmdbError ? error.kind : TmdbErrorCode.NETWORK;
}

export class TmdbOperation {
  private cancelled: boolean = false;
  private listeners: Set<() => void> = new Set<() => void>();
  readonly credentialVersion: number;
  readonly networkEpoch: number;

  constructor(credentialVersion: number, networkEpoch: number) {
    this.credentialVersion = credentialVersion;
    this.networkEpoch = networkEpoch;
  }

  isCancelled(): boolean {
    return this.cancelled;
  }

  onCancel(listener: () => void): () => void {
    if (this.cancelled) {
      listener();
      return (): void => {};
    }
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  cancel(): void {
    this.cancelled = true;
    this.listeners.forEach((listener: () => void): void => listener());
    this.listeners.clear();
  }
}

export class TmdbService {
  private static readonly shared: TmdbService = new TmdbService();

  static instance(): TmdbService {
    return TmdbService.shared;
  }

  private readonly credentials: CredentialStore = CredentialStore.instance();
  private readonly repo: LibraryRepository = LibraryRepository.instance();
  private readonly consent: PrivacyConsentService = PrivacyConsentService.instance();
  private credentialVersion: number = 0;
  private credentialTail: Promise<void> = Promise.resolve();
  private requestTail: Promise<void> = Promise.resolve();
  private nextRequestAt: number = 0;
  private rateLimitedUntil: number = 0;

  async isEnabled(): Promise<boolean> {
    return (await this.readToken()) !== undefined;
  }

  startOperation(): TmdbOperation {
    return new TmdbOperation(this.credentialVersion, this.consent.networkEpoch());
  }

  async enable(input: string): Promise<void> {
    const token: string = input.trim();
    if (!/^[a-z\d._~+\/=-]{20,1024}$/i.test(token)) {
      throw new TmdbError(TmdbErrorCode.TOKEN_FORMAT);
    }
    await this.changeCredential((): Promise<void> => this.credentials.putPersistent(TOKEN_ALIAS, token));
  }

  async disable(): Promise<void> {
    await this.changeCredential((): Promise<void> => this.credentials.removePersistent(TOKEN_ALIAS));
  }

  private changeCredential(change: () => Promise<void>): Promise<void> {
    this.credentialVersion++;
    const task: Promise<void> = this.credentialTail.then(change).catch((): void => {
      throw new TmdbError(TmdbErrorCode.STORE);
    });
    this.credentialTail = task.then((): void => {}, (): void => {});
    return task;
  }

  async search(entryId: string, query: string, releaseYear: string, isOpen: () => boolean,
    operation?: TmdbOperation): Promise<TmdbMovie[]> {
    const result: TmdbSearchResult = await this.searchResult(entryId, query, releaseYear, isOpen, operation);
    return result.matches;
  }

  async searchResult(entryId: string, query: string, releaseYear: string, isOpen: () => boolean,
    operation?: TmdbOperation): Promise<TmdbSearchResult> {
    const isActive: () => boolean = this.guard(isOpen, operation);
    const title: string = query.trim();
    const year: string = releaseYear.trim();
    if (!isMovieQuery(title, year)) {
      throw new TmdbError(TmdbErrorCode.QUERY);
    }
    this.checkEntry(entryId, isActive);
    const token: string = await this.requireToken();
    let encodedTitle: string;
    try {
      encodedTitle = encodeURIComponent(title);
    } catch (err) {
      throw new TmdbError(TmdbErrorCode.QUERY);
    }
    const searchPath: string = '/search/movie?include_adult=false&language=' + this.language() +
      '&query=' + encodedTitle + (year.length > 0 ? '&primary_release_year=' + year : '');
    const body: string = await this.requestJson(searchPath, token, (): void => {
      this.checkEntry(entryId, isActive);
    }, operation);
    this.checkEntry(entryId, isActive);
    try {
      return readMovieSearchResult(body);
    } catch (err) {
      throw new TmdbError(TmdbErrorCode.NETWORK);
    }
  }

  async apply(entryId: string, movieId: number, isOpen: () => boolean,
    operation?: TmdbOperation): Promise<boolean> {
    const isActive: () => boolean = this.guard(isOpen, operation);
    if (!Number.isInteger(movieId) || movieId <= 0 || movieId > 2147483647) {
      throw new TmdbError(TmdbErrorCode.ENTRY);
    }
    this.checkEntry(entryId, isActive);
    const token: string = await this.requireToken();
    const body: string = await this.requestJson('/movie/' + movieId + '?language=' + this.language(), token,
      (): void => {
        this.checkEntry(entryId, isActive);
      }, operation);
    let movie: TmdbMovie;
    try {
      movie = readMovieDetails(body, movieId);
    } catch (err) {
      throw new TmdbError(TmdbErrorCode.NETWORK);
    }
    const entry: MediaEntry = this.checkEntry(entryId, isActive);
    const metadata: MovieMetadata = new MovieMetadata();
    metadata.title = movie.title;
    metadata.year = movie.year;
    metadata.plot = movie.plot;
    metadata.rating = movie.rating;
    metadata.genre = movie.genre;
    metadata.uniqueId = 'tmdb:' + movie.id;
    const fetchPoster: boolean = movie.posterPath.length > 0 && this.repo.canSetTmdbPoster(entry.posterPath);
    if (fetchPoster) {
      try {
        metadata.posterPath = await this.downloadPoster(movie.posterPath, (): void => {
          this.checkEntry(entryId, isActive);
        }, operation);
      } catch (err) {
        this.checkEntry(entryId, isActive);
      }
    }

    let posterUsed: boolean = false;
    try {
      this.checkEntry(entryId, isActive);
      const saved: MovieMetadataSave = await this.repo.applyTmdbMetadata(entryId, metadata, isActive);
      if (!saved.ok) {
        this.checkEntry(entryId, isActive);
        throw new TmdbError(TmdbErrorCode.SAVE);
      }
      posterUsed = saved.posterUsed;
      await this.removeFile(saved.replacedPoster);
      return fetchPoster && metadata.posterPath.length === 0;
    } finally {
      if (!posterUsed) {
        await this.removeFile(metadata.posterPath);
      }
    }
  }

  async previewPoster(entryId: string, path: string, isOpen: () => boolean,
    operation?: TmdbOperation): Promise<image.PixelMap> {
    const isActive: () => boolean = this.guard(isOpen, operation);
    const checkActive = (): void => { this.checkEntry(entryId, isActive); };
    checkActive();
    await this.requireToken();
    const bytes: ArrayBuffer = await this.requestPoster(path, checkActive, operation);
    checkActive();
    const source: image.ImageSource = image.createImageSource(bytes);
    let poster: image.PixelMap | undefined = undefined;
    try {
      try {
        const info: image.ImageInfo = await this.checkPoster(source);
        checkActive();
        const scale: number = Math.min(1, 216 / info.size.width, 324 / info.size.height);
        poster = await source.createPixelMap({
          desiredSize: {
            width: Math.max(1, Math.round(info.size.width * scale)),
            height: Math.max(1, Math.round(info.size.height * scale))
          }
        });
      } finally {
        await source.release().catch((): void => {});
      }
      checkActive();
      return poster;
    } catch (err) {
      if (poster !== undefined) {
        await poster.release().catch((): void => {});
      }
      throw err as Error;
    }
  }

  private guard(isOpen: () => boolean, operation?: TmdbOperation): () => boolean {
    const epoch: number = this.consent.networkEpoch();
    if (epoch < 0) {
      throw new TmdbError(TmdbErrorCode.NETWORK_DISABLED);
    }
    const version: number = this.credentialVersion;
    return (): boolean => isOpen() && version === this.credentialVersion && this.consent.isCurrent(epoch) &&
      (operation === undefined || (!operation.isCancelled() &&
        operation.credentialVersion === version && operation.networkEpoch === epoch));
  }

  private checkEntry(entryId: string, isActive: () => boolean): MediaEntry {
    if (!isActive()) {
      throw new TmdbError(TmdbErrorCode.CANCELLED);
    }
    const entry: MediaEntry | undefined = this.repo.findEntry(entryId);
    if (entry === undefined || !allowsTmdbMatch(entry)) {
      throw new TmdbError(TmdbErrorCode.ENTRY);
    }
    return entry;
  }

  private async requireToken(): Promise<string> {
    const token: string | undefined = await this.readToken();
    if (token === undefined) {
      throw new TmdbError(TmdbErrorCode.TOKEN_REQUIRED);
    }
    return token;
  }

  private async readToken(): Promise<string | undefined> {
    try {
      await this.credentialTail;
      return await this.credentials.getPersistent(TOKEN_ALIAS);
    } catch (err) {
      throw new TmdbError(TmdbErrorCode.STORE);
    }
  }

  private language(): string {
    return i18n.System.getAppPreferredLanguage().toLowerCase().startsWith('zh') ? 'zh-CN' : 'en-US';
  }

  private async requestJson(path: string, token: string, checkActive: () => void,
    operation?: TmdbOperation): Promise<string> {
    checkActive();
    if (Date.now() < this.rateLimitedUntil) {
      throw new TmdbError(TmdbErrorCode.RATE_LIMIT);
    }
    const headers: Record<string, string> = {};
    headers['Accept'] = 'application/json';
    headers['Authorization'] = 'Bearer ' + token;
    const response: http.HttpResponse = await this.request(API + path, headers, http.HttpDataType.STRING,
      JSON_LIMIT, (): void => {
        checkActive();
        if (Date.now() < this.rateLimitedUntil) {
          throw new TmdbError(TmdbErrorCode.RATE_LIMIT);
        }
      }, operation);
    if (response.responseCode === 429) {
      this.rateLimitedUntil = Date.now() + 60000;
      throw new TmdbError(TmdbErrorCode.RATE_LIMIT);
    }
    if (response.responseCode === 401 || response.responseCode === 403) {
      throw new TmdbError(TmdbErrorCode.AUTH);
    }
    if (response.responseCode !== 200 || typeof response.result !== 'string' || response.result.length > JSON_LIMIT) {
      throw new TmdbError(TmdbErrorCode.NETWORK);
    }
    return response.result;
  }

  private request(url: string, headers: Record<string, string>, type: http.HttpDataType, limit: number,
    checkActive: () => void, operation?: TmdbOperation): Promise<http.HttpResponse> {
    const task: Promise<http.HttpResponse> = this.requestTail.then((): Promise<http.HttpResponse> =>
      this.sendRequest(url, headers, type, limit, checkActive, operation));
    this.requestTail = task.then((): void => {}, (): void => {});
    return task;
  }

  private async sendRequest(url: string, headers: Record<string, string>, type: http.HttpDataType, limit: number,
    checkActive: () => void, operation?: TmdbOperation): Promise<http.HttpResponse> {
    checkActive();
    const now: number = Date.now();
    if (this.nextRequestAt > now) {
      await new Promise<void>((resolve) => setTimeout(resolve, this.nextRequestAt - now));
    }
    checkActive();
    this.nextRequestAt = Date.now() + REQUEST_INTERVAL_MS;
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      usingCache: false,
      expectDataType: type,
      connectTimeout: 7000,
      readTimeout: 8000,
      maxLimit: limit
    };
    if (deviceInfo.sdkApiVersion >= 23) {
      options.maxRedirects = 0;
    }
    let response: http.HttpResponse;
    try {
      const onCancel: ((listener: () => void) => () => void) | undefined =
        operation === undefined ? undefined : (listener: () => void): (() => void) => operation.onCancel(listener);
      response = await requestWithConsent(url, options, this.consent.networkEpoch(), onCancel);
    } catch (err) {
      if (operation !== undefined && operation.isCancelled()) {
        throw new TmdbError(TmdbErrorCode.CANCELLED);
      }
      if (err instanceof NetworkConsentError) {
        throw new TmdbError(TmdbErrorCode.NETWORK_DISABLED);
      }
      const error: BusinessError = err as BusinessError;
      throw new TmdbError(error.code === 2300028 ? TmdbErrorCode.TIMEOUT : TmdbErrorCode.NETWORK);
    }
    checkActive();
    return response;
  }

  private async requestPoster(path: string, checkActive: () => void, operation?: TmdbOperation): Promise<ArrayBuffer> {
    if (!isTmdbPosterPath(path)) {
      throw new TmdbError(TmdbErrorCode.NETWORK);
    }
    const headers: Record<string, string> = {};
    headers['Accept'] = 'image/jpeg, image/png';
    const response: http.HttpResponse = await this.request(POSTERS + path, headers,
      http.HttpDataType.ARRAY_BUFFER, POSTER_LIMIT, checkActive, operation);
    if (response.responseCode !== 200 || !(response.result instanceof ArrayBuffer) ||
      response.result.byteLength === 0 || response.result.byteLength > POSTER_LIMIT) {
      throw new TmdbError(TmdbErrorCode.NETWORK);
    }
    return response.result;
  }

  private async checkPoster(source: image.ImageSource): Promise<image.ImageInfo> {
    const info: image.ImageInfo = await source.getImageInfo();
    if ((info.mimeType !== 'image/jpeg' && info.mimeType !== 'image/png') ||
      info.size.width <= 0 || info.size.width > 512 || info.size.height <= 0 || info.size.height > 1600) {
      throw new TmdbError(TmdbErrorCode.NETWORK);
    }
    return info;
  }

  private async downloadPoster(path: string, checkActive: () => void, operation?: TmdbOperation): Promise<string> {
    const bytes: ArrayBuffer = await this.requestPoster(path, checkActive, operation);
    const source: image.ImageSource = image.createImageSource(bytes);
    try {
      await this.checkPoster(source);
    } finally {
      await source.release().catch((): void => {});
    }
    checkActive();

    const extension: string = path.toLowerCase().endsWith('.png') ? '.png' : '.jpg';
    const target: string = this.repo.coverDirPath() + '/tmdb-' + util.generateRandomUUID(false) + extension;
    const staging: string = target + '.part';
    try {
      const file: fs.File = await fs.open(staging, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      try {
        if ((await fs.write(file.fd, bytes)) !== bytes.byteLength) {
          throw new TmdbError(TmdbErrorCode.SAVE);
        }
        await fs.fsync(file.fd);
      } finally {
        await fs.close(file);
      }
      checkActive();
      await fs.rename(staging, target);
      return target;
    } finally {
      await this.removeFile(staging);
    }
  }

  private async removeFile(path: string): Promise<void> {
    if (path.length === 0) {
      return;
    }
    try {
      await fs.unlink(path);
    } catch (err) {
      // The staging file is absent after rename or when writing never started.
    }
  }
}
