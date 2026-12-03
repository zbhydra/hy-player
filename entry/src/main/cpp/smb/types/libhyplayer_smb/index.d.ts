export interface SmbRequest<T> {
  readonly result: Promise<T>;
  cancel(): void;
}

export interface SmbConnection {
  readonly host: string;
  readonly share: string;
  readonly requireEncryption: boolean;
  readonly user: string;
  readonly domain: string;
  readonly password: string;
}

export interface SmbEntry {
  readonly name: string;
  readonly directory: boolean;
  readonly size: number;
}

export interface SmbListing {
  readonly entries: SmbEntry[];
  readonly truncated: boolean;
}

export interface SmbNativeFile {
  readonly size: number;
  readAt(offset: number, length: number): SmbRequest<ArrayBuffer>;
  close(): void;
}

export function listShares(connection: SmbConnection): SmbRequest<SmbListing>;
export function listDirectory(connection: SmbConnection, path: string): SmbRequest<SmbListing>;
export function stat(connection: SmbConnection, path: string): SmbRequest<SmbEntry>;
export function openFile(connection: SmbConnection, path: string): SmbRequest<SmbNativeFile>;
