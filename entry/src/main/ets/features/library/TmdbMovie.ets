interface TmdbMovieData {
  id?: number;
  title?: string;
  original_title?: string;
  release_date?: string;
  overview?: string;
  vote_average?: number;
  poster_path?: string;
  adult?: boolean;
  genres?: TmdbGenreData[];
}

interface TmdbGenreData {
  name?: string;
}

interface TmdbSearchData {
  page?: number;
  total_pages?: number;
  total_results?: number;
  results?: TmdbMovieData[];
}

const SEARCH_RESULT_LIMIT: number = 20;

export class TmdbMovie {
  id: number = 0;
  title: string = '';
  originalTitle: string = '';
  year: number = 0;
  plot: string = '';
  genre: string = '';
  rating: number = 0;
  posterPath: string = '';
}

export class MovieSearchTerms {
  title: string = '';
  year: string = '';
}

export class TmdbSearchResult {
  page: number | undefined = undefined;
  totalPages: number | undefined = undefined;
  totalResults: number | undefined = undefined;
  rawResultCount: number = 0;
  truncated: boolean = false;
  matches: TmdbMovie[] = [];
}

export function movieBaseName(fileName: string): string {
  return fileName.slice(Math.max(fileName.lastIndexOf('/'), fileName.lastIndexOf('\\')) + 1);
}

export function movieSearchTerms(fileName: string): MovieSearchTerms {
  const terms: MovieSearchTerms = new MovieSearchTerms();
  let name: string = movieBaseName(fileName).replace(/\.[a-z0-9]{2,5}$/i, '');
  name = name.replace(/[ ._[(]+(?:4320p|2160p|1080[pi]|720p|480p|BluRay|BDRip|WEB[ ._-]?DL|WEBRip)(?:$|[^a-z0-9].*)/i, '');
  const year: RegExpMatchArray | null = name.match(/[\s._-]+[([]?((?:18|19|20)\d{2})[)\]]?$/);
  if (year !== null && year.index !== undefined) {
    terms.year = year[1];
    name = name.substring(0, year.index);
  }
  terms.title = name.replace(/[_.]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 160);
  return terms;
}

export function isMovieQuery(title: string, year: string): boolean {
  return title.length > 0 && title.length <= 160 &&
    !/^(?:[a-z][a-z\d+.-]*:\/\/|(?:file|content|https?):|[a-z]:\/|\/)|[\\\u0000-\u001f\u007f]/i.test(title) &&
    (year.length === 0 || /^(?:18|19|20)\d{2}$/.test(year));
}

export function isTmdbPosterPath(path: string): boolean {
  return /^\/[a-z0-9_-]{1,90}\.(jpg|png)$/i.test(path);
}

function comparableTitle(title: string): string {
  return title.trim().replace(/\s+/g, ' ').toLowerCase();
}

export function suggestMovie(terms: MovieSearchTerms, result: TmdbSearchResult): TmdbMovie | undefined {
  if (terms.year.length === 0 || result.page !== 1 || result.totalPages !== 1 || result.truncated ||
    result.totalResults !== result.rawResultCount || result.matches.length !== result.rawResultCount) {
    return undefined;
  }
  const title: string = comparableTitle(terms.title);
  const year: number = Number(terms.year);
  const exact: TmdbMovie[] = result.matches.filter((movie: TmdbMovie): boolean =>
    (movie.year === year || movie.year === 0) &&
    (comparableTitle(movie.title) === title || comparableTitle(movie.originalTitle) === title));
  return exact.length === 1 && exact[0].year === year ? exact[0] : undefined;
}

function text(value: string | undefined, maxLength: number): string {
  return typeof value === 'string' ?
    value.replace(/[\u0000-\u001f\u007f]+/g, ' ').trim().slice(0, maxLength) : '';
}

function movieFromData(value: TmdbMovieData): TmdbMovie | undefined {
  if (value === null || typeof value !== 'object' || value.adult === true ||
    typeof value.id !== 'number' || !Number.isInteger(value.id) || value.id <= 0 || value.id > 2147483647) {
    return undefined;
  }
  const movie: TmdbMovie = new TmdbMovie();
  movie.id = value.id;
  movie.originalTitle = text(value.original_title, 256);
  movie.title = text(value.title, 256) || movie.originalTitle;
  if (movie.title.length === 0) {
    return undefined;
  }
  const releaseDate: string = text(value.release_date, 10);
  if (/^\d{4}-\d{2}-\d{2}$/.test(releaseDate)) {
    movie.year = Number(releaseDate.substring(0, 4));
  }
  movie.plot = text(value.overview, 4000);
  if (typeof value.vote_average === 'number' && value.vote_average >= 0 && value.vote_average <= 10) {
    movie.rating = value.vote_average;
  }
  if (typeof value.poster_path === 'string' && isTmdbPosterPath(value.poster_path)) {
    movie.posterPath = value.poster_path;
  }
  if (Array.isArray(value.genres)) {
    const genres: string[] = [];
    for (const genre of value.genres.slice(0, 12)) {
      if (genre !== null && typeof genre === 'object') {
        const name: string = text(genre.name, 40);
        if (name.length > 0) {
          genres.push(name);
        }
      }
    }
    movie.genre = genres.join(' / ').slice(0, 256);
  }
  return movie;
}

function paginationNumber(value: number | undefined): number | undefined {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= 0 ? value : undefined;
}

export function readMovieSearchResult(body: string): TmdbSearchResult {
  const payload: TmdbSearchData = JSON.parse(body) as TmdbSearchData;
  if (payload === null || !Array.isArray(payload.results)) {
    throw new Error('TMDB search response');
  }
  const result: TmdbSearchResult = new TmdbSearchResult();
  result.page = paginationNumber(payload.page);
  result.totalPages = paginationNumber(payload.total_pages);
  result.totalResults = paginationNumber(payload.total_results);
  result.rawResultCount = payload.results.length;
  result.truncated = result.rawResultCount > SEARCH_RESULT_LIMIT;
  const seen: Set<number> = new Set<number>();
  for (const data of payload.results.slice(0, SEARCH_RESULT_LIMIT)) {
    const movie: TmdbMovie | undefined = movieFromData(data);
    if (movie !== undefined && !seen.has(movie.id)) {
      seen.add(movie.id);
      result.matches.push(movie);
    }
  }
  return result;
}

export function readMovieDetails(body: string, id: number): TmdbMovie {
  const movie: TmdbMovie | undefined = movieFromData(JSON.parse(body) as TmdbMovieData);
  if (movie === undefined || movie.id !== id) {
    throw new Error('TMDB movie response');
  }
  return movie;
}
