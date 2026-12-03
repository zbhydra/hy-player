/**
 * External entry contracts for Open With / deep links (G-27, X-12).
 *
 * All fields originate from another application and are treated as untrusted.
 * The parser is the only place allowed to turn a Want/URI into a request; the
 * service never re-parses raw input.
 */

export enum ExternalOpenKind {
  LOCAL = 'local',
  NETWORK = 'network'
}

/** Stable error keys mapped to localized strings by the UI. */
export enum ExternalOpenError {
  NONE = '',
  INVALID = 'open_error_invalid',
  SCHEME = 'open_error_scheme',
  HOST = 'open_error_host',
  PATH = 'open_error_path',
  TRAVERSAL = 'open_error_traversal',
  CREDENTIALS = 'open_error_credentials',
  FILE_NETWORK = 'open_error_file_network',
  TOO_LARGE = 'open_error_too_large',
  UNSUPPORTED_TYPE = 'open_error_type',
  PERMISSION = 'open_error_permission',
  COPY = 'open_error_copy',
  PRIVATE = 'open_error_private',
  NETWORK_DISABLED = 'privacy_network_off',
  ROUTE = 'open_error_route'
}

export enum ExternalOpenDecision {
  OPEN = 'open',
  OPEN_HLS_VOD = 'open_hls_vod',
  CANCEL = 'cancel',
  DEFER = 'defer',
  FAILED = 'failed'
}

export class ExternalOpenRequest {
  kind: string = ExternalOpenKind.LOCAL;
  /** Validated file/content/http(s) URI. Never contains userinfo. */
  uri: string = '';
  /** Validated hostname or file name shown in the confirmation. */
  target: string = '';
  title: string = '';
  startMs: number = 0;
  /** Diagnostic provenance: want.uri / want.parameters.url / deepLink. */
  source: string = '';
}

export class ExternalOpenParseResult {
  ok: boolean = false;
  request: ExternalOpenRequest | undefined = undefined;
  error: string = ExternalOpenError.NONE;
}
