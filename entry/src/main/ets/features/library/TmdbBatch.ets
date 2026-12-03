import { allowsTmdbMatch, MediaEntry } from '../../data/LibraryRepository';
import {
  isMovieQuery, movieBaseName, MovieSearchTerms, movieSearchTerms, suggestMovie, TmdbMovie, TmdbSearchResult
} from './TmdbMovie';
import { tmdbErrorCode, TmdbErrorCode, TmdbOperation, TmdbService } from './TmdbService';

export enum TmdbBatchStage {
  SEARCH,
  APPLY
}

export enum TmdbBatchStatus {
  PENDING,
  CHOOSE,
  NO_MATCH,
  READY,
  SAVED,
  SAVED_WITHOUT_POSTER,
  UNAVAILABLE
}

export class TmdbBatchItem {
  readonly id: string;
  readonly index: number;
  fileName: string;
  terms: MovieSearchTerms;
  revision: number = 0;
  checked: boolean = false;
  match: TmdbMovie | undefined = undefined;
  status: TmdbBatchStatus = TmdbBatchStatus.PENDING;
  error: TmdbErrorCode | undefined = undefined;

  constructor(entry: MediaEntry, index: number) {
    this.id = entry.id;
    this.index = index;
    this.fileName = movieBaseName(entry.fileName);
    this.terms = movieSearchTerms(this.fileName);
    if (!isMovieQuery(this.terms.title, this.terms.year)) {
      this.status = TmdbBatchStatus.CHOOSE;
      this.error = TmdbErrorCode.QUERY;
    }
  }

  setMatch(movie: TmdbMovie, checked: boolean): void {
    const summary: TmdbMovie = new TmdbMovie();
    summary.id = movie.id;
    summary.title = movie.title;
    summary.originalTitle = movie.originalTitle;
    summary.year = movie.year;
    summary.plot = movie.plot.slice(0, 360);
    summary.posterPath = movie.posterPath;
    this.match = summary;
    this.status = TmdbBatchStatus.READY;
    this.error = undefined;
    this.checked = checked;
  }

  withdraw(): void {
    this.fileName = '';
    this.terms = new MovieSearchTerms();
    this.match = undefined;
    this.checked = false;
    this.status = TmdbBatchStatus.UNAVAILABLE;
    this.error = TmdbErrorCode.ENTRY;
  }
}

export function tmdbBatchItems(entries: MediaEntry[]): TmdbBatchItem[] {
  const items: TmdbBatchItem[] = [];
  const seen: Set<string> = new Set<string>();
  for (const entry of entries) {
    if (allowsTmdbMatch(entry) && !seen.has(entry.id)) {
      seen.add(entry.id);
      items.push(new TmdbBatchItem(entry, items.length));
    }
  }
  return items;
}

export class TmdbBatchProgress {
  processed: number = 0;
  saved: number = 0;
  failed: number = 0;
  blockedBy: TmdbErrorCode | undefined = undefined;
}

function blocksBatch(kind: TmdbErrorCode): boolean {
  return kind === TmdbErrorCode.AUTH || kind === TmdbErrorCode.RATE_LIMIT || kind === TmdbErrorCode.TOKEN_REQUIRED ||
    kind === TmdbErrorCode.STORE || kind === TmdbErrorCode.NETWORK_DISABLED || kind === TmdbErrorCode.CANCELLED;
}

export async function runTmdbBatch(stage: TmdbBatchStage, items: TmdbBatchItem[], operation: TmdbOperation,
  isOpen: () => boolean, onProcessed: (item: TmdbBatchItem, progress: TmdbBatchProgress) => void):
  Promise<TmdbBatchProgress> {
  const result: TmdbBatchProgress = new TmdbBatchProgress();
  const service: TmdbService = TmdbService.instance();
  for (const item of items) {
    if (!isOpen() || operation.isCancelled()) {
      break;
    }
    const canProcess = (): boolean => isOpen() && item.status !== TmdbBatchStatus.UNAVAILABLE;
    try {
      if (item.status === TmdbBatchStatus.UNAVAILABLE) {
        result.failed++;
      } else if (stage === TmdbBatchStage.SEARCH) {
        const search: TmdbSearchResult = await service.searchResult(item.id, item.terms.title, item.terms.year,
          canProcess, operation);
        const match: TmdbMovie | undefined = suggestMovie(item.terms, search);
        if (!canProcess()) {
          result.failed++;
        } else if (match === undefined) {
          item.status = search.matches.length > 0 ? TmdbBatchStatus.CHOOSE : TmdbBatchStatus.NO_MATCH;
          item.error = undefined;
        } else {
          item.setMatch(match, false);
        }
      } else if (item.status === TmdbBatchStatus.READY && item.checked && item.match !== undefined) {
        const posterUnavailable: boolean = await service.apply(item.id, item.match.id, canProcess, operation);
        if (canProcess()) {
          item.status = posterUnavailable ? TmdbBatchStatus.SAVED_WITHOUT_POSTER : TmdbBatchStatus.SAVED;
          item.checked = false;
          item.error = undefined;
        }
        result.saved++;
      }
    } catch (err) {
      const kind: TmdbErrorCode = tmdbErrorCode(err as Error);
      if (!isOpen() || operation.isCancelled()) {
        break;
      }
      if (item.status !== TmdbBatchStatus.UNAVAILABLE) {
        if (kind === TmdbErrorCode.ENTRY) {
          item.withdraw();
        } else {
          item.error = kind;
          if (blocksBatch(kind)) {
            result.blockedBy = kind;
          }
        }
      }
      result.failed++;
    }
    result.processed++;
    if (isOpen()) {
      onProcessed(item, result);
    }
    if (result.blockedBy !== undefined) {
      break;
    }
  }
  return result;
}
