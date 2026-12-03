import { deviceInfo } from '@kit.BasicServicesKit';
import { NetworkFailureKind } from './NetworkTypes';
import { WebDavClient } from './WebDavClient';

export function networkErrorText(kind: NetworkFailureKind, statusCode: number = 0): Resource {
  switch (kind) {
    case NetworkFailureKind.API_UNSUPPORTED:
      return WebDavClient.supportsBrowse() ? $r('app.string.network_error_play_api') :
        $r('app.string.network_error_browse_api', deviceInfo.sdkApiVersion);
    case NetworkFailureKind.AUTH:
      return $r('app.string.network_error_auth');
    case NetworkFailureKind.AUTH_UNSUPPORTED:
      return $r('app.string.network_error_auth_unsupported');
    case NetworkFailureKind.FORBIDDEN:
    case NetworkFailureKind.PATH_ESCAPE:
      if (statusCode >= 300 && statusCode < 400) {
        return $r('app.string.network_error_redirect');
      }
      if (statusCode === 423) {
        return $r('app.string.network_error_locked');
      }
      if (statusCode === 507) {
        return $r('app.string.network_error_server_space');
      }
      return $r('app.string.network_error_forbidden');
    case NetworkFailureKind.NOT_FOUND:
      return $r('app.string.network_error_notfound');
    case NetworkFailureKind.NOT_WEBDAV:
      return $r('app.string.network_error_webdav');
    case NetworkFailureKind.NETWORK:
      if (statusCode === 2300028 || statusCode === 1007900028) {
        return $r('app.string.network_error_timeout');
      }
      if (statusCode === 2300047) {
        return $r('app.string.network_error_redirect');
      }
      if (statusCode >= 400 && statusCode < 600) {
        return $r('app.string.network_error_http_status', statusCode);
      }
      return $r('app.string.network_error_network');
    case NetworkFailureKind.TIMEOUT:
      return $r('app.string.network_error_timeout');
    case NetworkFailureKind.XML:
      return $r('app.string.network_error_xml');
    case NetworkFailureKind.PARSE:
      return $r('app.string.network_error_parse');
    case NetworkFailureKind.SOAP:
      return $r('app.string.network_error_soap');
    case NetworkFailureKind.UNSUPPORTED:
      return $r('app.string.network_error_unsupported');
    case NetworkFailureKind.PROXY:
      return $r('app.string.network_error_proxy');
    case NetworkFailureKind.CREDENTIAL:
      return $r('app.string.network_error_credential');
    case NetworkFailureKind.EMPTY:
      return $r('app.string.network_no_devices');
    case NetworkFailureKind.CANCELLED:
      return $r('app.string.network_error_cancelled');
    default:
      return $r('app.string.network_error_unknown');
  }
}
