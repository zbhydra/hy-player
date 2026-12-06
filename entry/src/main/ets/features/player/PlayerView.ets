import { common } from '@kit.AbilityKit';
import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { BusinessError, deviceInfo, pasteboard, systemDateTime } from '@kit.BasicServicesKit';
import { accessibility } from '@kit.AccessibilityKit';
import { ColorMetrics, curves, FrameCallback, LengthMetrics, promptAction, Router, router, window } from '@kit.ArkUI';
import { KeyCode } from '@kit.InputKit';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { PrivacyLockService } from '../privacy/PrivacyLockService';
import { NetworkConsentError } from '../privacy/NetworkConsentHttp';
import { AuthorizedHlsSelection } from '../share/AuthorizedHlsSelection';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { EmbeddedSubtitleSnapshot } from '../../core/player/EmbeddedSubtitleState';
import { QueueRetentionStore } from '../../data/QueueRetentionStore';
import {
  MediaItem,
  MediaKind,
  MediaSpec,
  ErrorCategory,
  PlaybackError,
  PlaybackSnapshot,
  PlayerErrorStage,
  PlayerEvent,
  PlayerEventKind,
  PlayerState,
  StreamHint,
  TrackInfo,
  TrackKind
} from '../../core/player/PlayerTypes';
import { PlaybackSessionService } from '../../core/session/PlaybackSessionService';
import {
  BOOKMARK_LIMIT,
  BOOKMARK_LOAD,
  BOOKMARK_OK,
  BookmarkEntry,
  BookmarkRepository
} from './BookmarkRepository';
import { PlayerController, PlaylistQueueSnapshot, PlaylistRemoval } from '../../engine/PlayerController';
import { DEBUG_DIAGNOSTICS_ENABLED } from '../../core/DebugBuild';
import { PlaybackStartGate } from '../../engine/AvPlayerEngine';
import { FramePreviewService } from './FramePreviewService';
import { PlayerConfirmationSound } from './PlayerConfirmationSound';
import { PLAYBACK_DIAGNOSTICS_PAGE } from './PlaybackDiagnosticExport';
import { PlayerHapticCue, PlayerHaptics } from './PlayerHaptics';
import { PlaylistQueuePanel } from './PlaylistQueuePanel';
import {
  PlayerShortcut,
  PlayerShortcutKeys,
  PlayerShortcutKind,
  playerShortcutForKey
} from './PlayerShortcuts';
import { ScreenshotResult, ScreenshotService } from './ScreenshotService';
import { OsdIconButton } from './OsdIconButton';
import { isDirectMediaId } from '../folders/DirectMedia';
import { LibraryRepository, MediaEntry, MediaType, Playlist } from '../../data/LibraryRepository';
import { CompletionBehavior, SettingsRepository } from '../../data/SettingsRepository';
import { COMPLETION_BEHAVIORS, completionOverrideIndex, completionOverrideLabel, completionOverrideOptions } from
  '../settings/SettingsCatalog';
import { PerformanceTier } from '../../core/performance/AdaptivePolicy';
import { parsePlaylistUrl } from '../../core/player/PlaylistUrl';
import { PlaylistOrder, ShuffleNavigation, ShuffleTarget } from '../../core/player/PlaylistShuffle';
import { isPlayable } from '../library/Formatters';
import { COMPLETION_COUNTDOWN_MS, CompletionPolicy } from './CompletionPolicy';
import {
  SKIP_INVALID,
  SKIP_LIMIT,
  SKIP_LOAD,
  SKIP_OK,
  SkipSegment,
  SkipSegmentRepository
} from './SkipSegmentRepository';
import {
  LibraryPlayback,
  OpenedPlaybackItem,
  PlaybackLaunchRequest,
  PlaybackUrlSource,
  PlaylistLinkCredentialError,
  ResolvedPlaylistItem
} from '../library/PlaybackHandoff';
import {
  SurfaceLease,
  SurfaceLeaseEvent,
  SurfaceLeaseEventKind,
  SurfacePool
} from '../../engine/SurfaceLease';
import {
  audioTrackLabel,
  clamp,
  formatPercent,
  formatSeekDelta,
  formatSpeed,
  formatTime,
  formatTimeWithDuration,
  oneLine,
  stateLabel,
  subtitleTrackLabel
} from './PlayerFormat';
import {
  GestureAxis,
  PlayerGestureMath
} from './PlayerGestureMath';
import {
  AbLoopState,
  buildMediaInfoRows,
  chapterSupport,
  ChapterInfo,
  ChapterParseResult,
  FdChapterSource,
  MemoryChapterSource,
  formatCountdown,
  frameNumberAt,
  FrameStepInfo,
  frameStepInfo,
  MediaInfoInput,
  MediaInfoRow,
  parseChaptersFromSource,
  SleepTimerState
} from './PlaybackExtras';
import { PlayerSurfaceController } from './PlayerSurfaceController';
import { WindowPlaybackAdmission, WindowPlaybackOwner } from './WindowPlaybackAdmission';
import { InlinePlayerFrame } from './InlinePlayerMotion';
import { LayoutTokens, SpacingTokens } from '../../theme/Tokens';
import {
  PlayerColors,
  PlayerMotion,
  PlayerSizes,
  PlayerSpeedPresets,
  PlayerTiming
} from './PlayerUiTokens';
import {
  SUBTITLE_TARGET_PRIMARY,
  SUBTITLE_TARGET_SECONDARY,
  SubtitleController,
  SubtitleLoadResult
} from '../subtitles/SubtitleController';
import { SubtitleEncodings } from '../subtitles/SubtitleEncoding';
import { SubtitleFileLoader, SubtitlePickedFile } from '../subtitles/SubtitleFileLoader';
import {
  placePgsLayer, SubtitlePgsFile, SubtitlePgsLayer, SubtitlePgsPlacement, SubtitlePgsPresenter
} from '../subtitles/SubtitlePgs';
import {
  SubtitleBoxMetrics,
  SubtitleLayout,
  SubtitleLayoutInput,
  SubtitleLayoutMetrics
} from '../subtitles/SubtitleLayout';
import {
  SubtitleAlign,
  SubtitleDemo,
  SubtitleDemoFiles,
  SubtitleLimits,
  SubtitlePosition,
  SubtitleSpanItem,
  SubtitleStyleConfig,
  SubtitleTrackDisplay,
  SubtitleTrackStatus
} from '../subtitles/SubtitleTypes';
import { SubtitleTime } from '../subtitles/SubtitleTextUtil';

const DOMAIN: number = 0x0000;
const TAG: string = 'PlayerPage';
const INITIAL_SURFACE_RETRIES: number = 3;

const FILE_NOT_FOUND: number = 13900002;
const LOCAL_RAW: string = 'probe_local.mp4';
const HTTP_MP4_URL: string = 'https://media.w3.org/2010/05/sintel/trailer.mp4';
const HLS_URL: string = 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8';
const BAD_URL: string = 'https://media.w3.org/2010/05/sintel/s2-missing-probe.mp4';

const LOCAL_ID: string = 'f2-local';
const HTTP_ID: string = 'f2-http';
const HLS_ID: string = 'f2-hls';
const BAD_ID: string = 'f2-404';

const VIDEO_FOCUS_ID: string = 'player-video-focus';
const SHEET_CLOSE_FOCUS_ID: string = 'player-sheet-close';
const UNLOCK_FOCUS_ID: string = 'player-unlock';

interface SubtitleBlockProps {
  display: SubtitleTrackDisplay;
  box: SubtitleBoxMetrics;
}

enum PlayerSheetKind {
  NONE = 'none',
  SPEED = 'speed',
  AUDIO = 'audio',
  SUBTITLE = 'subtitle',
  RATIO = 'ratio',
  MORE = 'more',
  QUEUE = 'queue',
  PLAYBACK = 'playback',
  MEDIA_INFO = 'mediaInfo',
  BOOKMARK = 'bookmark',
  SKIP = 'skip',
  SHORTCUTS = 'shortcuts'
}

enum VideoFitMode {
  CONTAIN = 'contain',
  COVER = 'cover',
  RATIO_16_9 = '16:9',
  RATIO_4_3 = '4:3',
  ORIGINAL = 'original'
}

enum EmbeddedSubtitleDisplay {
  FOLLOW_TRACK,
  HIDDEN,
  OFF
}

class VideoFitOption {
  value: string;
  label: string;
  hint: string;

  constructor(value: string, label: string, hint: string) {
    this.value = value;
    this.label = label;
    this.hint = hint;
  }
}

const VIDEO_FIT_OPTIONS: VideoFitOption[] = [
  new VideoFitOption(VideoFitMode.CONTAIN, '适应', '保持比例，留黑边'),
  new VideoFitOption(VideoFitMode.COVER, '填充', '保持比例，裁切填满'),
  new VideoFitOption(VideoFitMode.RATIO_16_9, '16:9', '按 16:9 画面窗口显示'),
  new VideoFitOption(VideoFitMode.RATIO_4_3, '4:3', '按 4:3 画面窗口显示'),
  new VideoFitOption(VideoFitMode.ORIGINAL, '原始', '按片源宽高比显示')
];

const SLEEP_PRESET_MINUTES: number[] = [15, 30, 60, 90];
const SLEEP_MIN_MINUTES: number = 1;
const SLEEP_MAX_MINUTES: number = 720;
const SKIP_MIN_DURATION_MS: number = 500;
const SKIP_UNDO_WINDOW_MS: number = 5000;
const SEEK_HAPTIC_STEP_MS: number = 5000;
const SEEK_HAPTIC_MAX_PULSES: number = 3;

enum PlayerHudKind {
  NONE = 'none',
  SEEK = 'seek',
  BRIGHTNESS = 'brightness',
  VOLUME = 'volume',
  SPEED = 'speed',
  LOCK = 'lock'
}

interface PlayerRouteParams {
  handoffId?: string;
  directPlaybackId?: number;
  networkConsentEpoch?: number;
  rawfile?: string;
  url?: string;
  networkMediaId?: string;
  title?: string;
  startPositionMs?: number;
  hls?: boolean;
}

interface OutroCompletion {
  readonly controller: PlayerController;
  readonly item: MediaItem;
  readonly intent: number;
  readonly active: () => boolean;
  token: number;
  ended: boolean;
  undoPending: boolean;
}

class PlaybackRetryAction {
  readonly controller: PlayerController;
  readonly item: MediaItem;
  readonly queueIndex: number;
  readonly queueRevision: number;
  readonly interrupted: boolean;
  readonly error?: PlaybackError;

  constructor(controller: PlayerController, item: MediaItem, queueIndex: number, queueRevision: number,
    interrupted: boolean, error?: PlaybackError) {
    this.controller = controller;
    this.item = item;
    this.queueIndex = queueIndex;
    this.queueRevision = queueRevision;
    this.interrupted = interrupted;
    this.error = error;
  }
}

/** F2 test/library bridge: the shell can pass a rawfile or url via router params. */
class PlayerSources {
  static local(title: string = 'probe_local.mp4', startMs: number = 0): MediaItem {
    return new MediaItem(LOCAL_ID, title, MediaSpec.rawfile(LOCAL_RAW, title), startMs);
  }

  static http(): MediaItem {
    return new MediaItem(HTTP_ID, HTTP_MP4_URL,
      MediaSpec.url(HTTP_MP4_URL, HTTP_MP4_URL, undefined, StreamHint.PROGRESSIVE));
  }

  static hls(): MediaItem {
    return new MediaItem(HLS_ID, 'HLS 测试流 · x36xhzz',
      MediaSpec.url(HLS_URL, 'HLS 测试流 · x36xhzz', undefined, StreamHint.HLS));
  }

  static bad(): MediaItem {
    return new MediaItem(BAD_ID, '错误源 404',
      MediaSpec.url(BAD_URL, '错误源 404', undefined, StreamHint.PROGRESSIVE));
  }

}

/**
 * Full-screen production player page (W2-F2).
 *
 * The page owns the SURFACE lease, the frozen PlayerController/Engine A, the
 * OSD/gesture/sheet layers, adaptive layout and the text-subtitle overlay
 * (SRT/VTT/ASS basic/SSA/SMI/SUB, dual tracks, offset/style). Bitmap subtitles
 * (PGS/VobSub) and full libass effects (M2) are intentionally not implemented.
 * Probe source buttons live in the More sheet so reviewers can reproduce
 * local/HTTP/HLS/404 paths without a media library.
 */
export class PlayerViewLifecycle {
  readonly show: () => void;
  readonly hide: () => void;
  readonly back: () => boolean;
  readonly close: () => Promise<boolean>;
  readonly captureInlineMotion: () => (() => boolean) | undefined;
  readonly flushInlineImmersive: (frame?: InlinePlayerFrame) => void;

  constructor(show: () => void, hide: () => void, back: () => boolean, close: () => Promise<boolean>,
    captureInlineMotion: () => (() => boolean) | undefined,
    flushInlineImmersive: (frame?: InlinePlayerFrame) => void) {
    this.show = show;
    this.hide = hide;
    this.back = back;
    this.close = close;
    this.captureInlineMotion = captureInlineMotion;
    this.flushInlineImmersive = flushInlineImmersive;
  }
}

class SurfaceProbeFrame extends FrameCallback {
  private readonly probe: () => void;

  constructor(probe: () => void) {
    super();
    this.probe = probe;
  }

  onFrame(_frameTimeInNano: number): void {
    this.probe();
  }

  onIdle(_timeLeftInNano: number): void {}
}

@Component
export struct PlayerView {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @StorageProp('performance.tier') private performanceTier: PerformanceTier = PerformanceTier.MEDIUM;
  onLifecycle: (lifecycle: PlayerViewLifecycle | undefined) => void = (): void => {};
  inlineRoute: Record<string, Object> | undefined = undefined;
  @Prop @Watch('onInlineMiniChanged') inlineMini: boolean = false;
  @Prop inlineFrame: InlinePlayerFrame | undefined = undefined;
  @Prop inlineChromeOpacity: number = 1;
  inlineMotionPending: () => boolean = (): boolean => false;
  inlineFullAreaIsCurrent: (width: number, height: number) => boolean = (_width: number, _height: number): boolean => true;
  onInlineMotionInvalidated: () => void = (): void => {};
  onInlineBack: () => void = (): void => {};
  onInlineExpand: () => void = (): void => {};
  onInlineInsets: (right: number, bottom: number) => void = (_right: number, _bottom: number): void => {};
  onReleased: () => void = (): void => {};
  @State private playbackMounted: boolean = false;
  @State private privatePlaybackHidden: boolean = false;
  @State private inlineSurfaceUnavailable: boolean = false;
  @StorageProp('privacy.locked') private privacyLocked: boolean = false;
  @State private retiringPlayback: boolean = false;
  private admission: WindowPlaybackAdmission | undefined = undefined;
  private owner: WindowPlaybackOwner | undefined = undefined;
  private inlineImmersiveDeferred: boolean = false;
  private retiringController: PlayerController | undefined = undefined;
  private inlineLibraryListener: (() => void) | undefined = undefined;
  private surfaceController: PlayerSurfaceController = new PlayerSurfaceController();
  private controller: PlayerController | undefined = undefined;
  private checkedHls: AuthorizedHlsSelection | undefined = undefined;
  private bookmarks: BookmarkRepository = BookmarkRepository.instance();
  private pool: SurfacePool | undefined = undefined;
  private listener: ((event: PlayerEvent) => void) | undefined = undefined;
  private surfaceId: string = '';
  private inlineInitialSource: (() => void) | undefined = undefined;
  private retrySurfaceOnOpen: ((event: PlayerEvent) => void) | undefined = undefined;
  private retrySurfaceOnBound: ((event: PlayerEvent) => void) | undefined = undefined;
  private disposed: boolean = false;
  private libraryOpened: OpenedPlaybackItem | undefined = undefined;
  private directRequest: PlaybackLaunchRequest | undefined = undefined;
  @State private directIndex: number = 0;
  @State private directCount: number = 0;
  @State private directSwitching: boolean = false;
  /** The item and size whose orientation was applied; a manual rotation lasts until these change. */
  private orientationKey: string = '';
  private orientationChoice: window.Orientation = window.Orientation.AUTO_ROTATION;
  private outgoingLibraryFile: OpenedPlaybackItem | undefined = undefined;
  private playlistSpeed: number = 1;
  private playlistOpenSequence: number = 0;
  private queueRetentionOwner: number = -1;
  private queueRetentionLocal: boolean = false;
  private queueRetentionPlaylist: boolean = false;
  private queueRetentionPlaylistId: string | null = '';
  private queueRetentionStarted: boolean = false;
  private queueRetentionCurrentId: string = '';
  private restoredQueueLocalOnly: boolean = false;
  private retainedQueueBeforeStart: (() => boolean) | undefined = undefined;
  private pendingShuffleTarget: ShuffleTarget | undefined;
  private pendingShuffleRevision: number = -1;
  private shuffleReservationGeneration: number = 0;
  private completionPolicy: CompletionPolicy = new CompletionPolicy();
  private completionPlaylistId: string = '';
  private completionRouteIdentity: string = '';
  private completionGeneration: number = 0;
  private completionTimerId: number = -1;
  private deferredCompletion: (() => void) | undefined = undefined;
  private unsubscribeCompletionConsent: (() => void) | undefined = undefined;
  private context: common.UIAbilityContext | undefined = undefined;
  private subtitleController: SubtitleController | undefined = undefined;
  private pgsSelection: number = 0;
  private pendingPgsFile: SubtitlePgsFile | undefined = undefined;
  private pendingVobSubIndex: fs.File | undefined = undefined;
  private pgsSeekInFlight: boolean = false;
  private pgsPresenter: SubtitlePgsPresenter = new SubtitlePgsPresenter(
    (layers: SubtitlePgsLayer[]): void => { this.pgsLayers = layers; },
    (file: SubtitlePgsFile): void => { this.handlePgsFailure(file); });
  @State private pgsLayers: SubtitlePgsLayer[] = [];
  @State private pgsLabel: string = '';
  private lastSubtitleRefreshAt: number = 0;
  private lastSubtitleSignature: string = '';
  private subtitlePerfCount: number = 0;
  private subtitlePerfTotalMs: number = 0;
  private subtitlePerfMaxMs: number = 0;
  private subtitlePerfRefreshTotalMs: number = 0;
  private subtitlePerfRefreshMaxMs: number = 0;
  private subtitlePerfLastLogAt: number = 0;
  private videoFitByItem: Map<string, string> = new Map<string, string>();

  private win: window.Window | undefined = undefined;
  private windowSizeListener: ((size: window.Size) => void) | undefined = undefined;
  private avoidAreaListener: ((options: window.AvoidAreaOptions) => void) | undefined = undefined;
  private windowVisibilityListener: ((visible: boolean) => void) | undefined = undefined;
  private windowFocusListener: ((type: window.WindowEventType) => void) | undefined = undefined;
  private keepScreenOnApplied: boolean = false;
  private pageHidden: boolean = false;
  private windowVisible: boolean = true;
  private windowFocused: boolean = true;
  private playerImmersive: boolean = true;
  private fullscreenPending: boolean = false;
  private desktopRestoreMode: window.WindowStatusType | undefined = undefined;

  private osdTimerId: number = -1;
  private hudTimerId: number = -1;
  private toastTimerId: number = -1;
  private bufferingTimerId: number = -1;
  private sheetCloseTimerId: number = -1;
  private sheetScrollResetTimerId: number = -1;
  private sheetScroller: Scroller = new Scroller();
  private longPressTimerId: number = -1;
  private shortcutKeys: PlayerShortcutKeys = new PlayerShortcutKeys();
  private seekHapticAnchorMs: number = -1;
  private seekHapticPulses: number = 0;
  private boundaryHapticDone: boolean = false;
  private sheetCloseKeys: Set<string> = new Set<string>();
  private osdHasFocus: boolean = false;
  private sheetInputFocused: boolean = false;
  private volumeBeforeMute: number = 1;

  private abLoop: AbLoopState = new AbLoopState();
  private abLoopRevision: number = 0;
  private abSeekInFlight: boolean = false;
  private seekRequestSeq: number = 0;
  private seekInFlight: boolean = false;
  /** Where the thumb stays while seekTo() is queued or running; -1 when no seek is pending. */
  private seekHoldMs: number = -1;
  private sliderSeekItem: MediaItem | undefined = undefined;
  private sliderSeekMoved: boolean = false;
  private lastFrameStepAtMs: number = 0;
  private frameSeekInFlight: boolean = false;
  private chapterGeneration: number = 0;
  private chapterParsed: boolean = false;
  private sleepTimer: SleepTimerState = new SleepTimerState();
  private sleepTickTimerId: number = -1;
  private sleepFadeTimerId: number = -1;
  private sleepExpiring: boolean = false;
  private sleepFadeStartVolume: number = 1;
  private sleepWarn60: boolean = false;
  private sleepWarn10: boolean = false;
  private lastMediaInfoRefreshAt: number = 0;

  private panIgnored: boolean = false;
  private pinchIgnored: boolean = false;
  private gestureAxis: GestureAxis = GestureAxis.NONE;
  private panStartX: number = 0;
  private panStartY: number = 0;
  private panStartPositionMs: number = 0;
  private panStartBrightness: number = 0.5;
  private panStartVolume: number = 1;
  private panStartTranslateX: number = 0;
  private panStartTranslateY: number = 0;
  private pinchStartScale: number = 1;
  private verticalOnLeftHalf: boolean = true;
  private lastBrightnessApplyAt: number = 0;
  private speedBeforeLongPress: number = 1;
  private longPressActive: boolean = false;
  private pendingDefaultSpeed: number = 0;
  private brightnessFollowSystem: boolean = true;
  private lastBrightnessLogPercent: number = -1;
  private lastVolumeApplyAt: number = 0;
  private lastVolumeLogPercent: number = -1;

  @State private titleText: string = 'HyPlayer';
  @State private stateText: string = 'idle';
  @State private avStateText: string = 'none';
  @State private sourceText: string = 'none';
  @State private livePlayback: boolean = false;
  @State private positionMs: number = 0;
  /** What the slider and time labels show: a pending seek target, else positionMs. Logic reads positionMs. */
  @State private shownPositionMs: number = 0;
  @State private durationMs: number = -1;
  @State private sliderValue: number = 0;
  @State private sliderMax: number = 1;
  @State private speedValue: number = 1;
  @State private firstFrame: boolean = false;
  @State private playbackClockAdvanced: boolean = false;
  @State private buffering: boolean = false;
  @State private bufferingUi: boolean = false;
  @State private surfaceLost: boolean = false;
  @State private surfaceInfo: string = 'lease=- epoch=0 bound=no';
  @State private errorText: string = '';
  @State private errorDetail: string = '';
  @State private launchError: string = '';
  /**
   * AVPlayer reports a concrete source error (e.g. 5411007/404) and then a
   * generic 5400102 prepare failure for the same open. Keep the concrete one
   * for the user-facing card; raw codes stay in hilog.
   */
  private concreteError: PlaybackError | undefined = undefined;
  @State private retryAction: PlaybackRetryAction | undefined = undefined;
  @State private retrying: boolean = false;
  @State private tracks: TrackInfo[] = [];
  @State private playing: boolean = false;
  @State private ended: boolean = false;
  @State private completionSeconds: number = 0;
  @State private fileCompletionIndex: number = -1;
  @State private fileCompletionSaving: boolean = false;
  @State private completionCancelled: boolean = false;
  @State private interruptedPlaylistIndex: number = -1;
  @State private playlistSelectionInterrupted: boolean = false;
  @State private playlistSize: number = 0;
  @State private playlistIndex: number = -1;
  @State private playlistSwitching: boolean = false;
  @State private queueIdle: boolean = false;
  @State private playlistOrder: PlaylistOrder = PlaylistOrder.SEQUENTIAL;
  @State private shuffleHasPrevious: boolean = false;
  @State private shuffleHasNext: boolean = false;
  @State private shuffleReservedDirection: number = 0;
  @State private queuePanelSnapshot: PlaylistQueueSnapshot = new PlaylistQueueSnapshot();

  @State private subtitlePrimary: SubtitleTrackDisplay = new SubtitleTrackDisplay();
  @State private subtitleSecondary: SubtitleTrackDisplay = new SubtitleTrackDisplay();
  @State private subtitlePrimaryLabel: string = '';
  @State private subtitlePrimaryMeta: string = '';
  @State private subtitleSecondaryLabel: string = '';
  @State private subtitleSecondaryMeta: string = '';
  @State private subtitleDual: boolean = false;
  @State private subtitleOffsetPrimary: number = 0;
  @State private subtitleOffsetSecondary: number = 0;
  @State private subtitleOffsetStep: number = 50;
  @State private subtitleFontPct: number = 3.2;
  @State private subtitleColor: string = '#FFFFFF';
  @State private subtitleOutline: boolean = true;
  @State private subtitleShadow: boolean = true;
  @State private subtitleBackground: boolean = false;
  @State private subtitlePosition: SubtitlePosition = SubtitlePosition.BOTTOM;
  @State private subtitlePrimaryEncoding: string = SubtitleEncodings.AUTO;
  @State private subtitleSecondaryEncoding: string = SubtitleEncodings.AUTO;
  @State private subtitlePrimaryDetected: string = '';
  @State private subtitleSecondaryDetected: string = '';
  @State private subtitlePickerBusy: boolean = false;
  @State private subtitleNote: string = '';
  @State private embeddedSubtitle: EmbeddedSubtitleSnapshot = new EmbeddedSubtitleSnapshot();
  @State private embeddedSubtitleSelectionFailed: boolean = false;
  @State private embeddedSubtitleDisplay: EmbeddedSubtitleDisplay = EmbeddedSubtitleDisplay.FOLLOW_TRACK;
  @State private subtitleFilePreferred: boolean = false;
  private embeddedSubtitleRequest: number = 0;
  private subtitleMediaKey: string = '';
  @State private subtitleOverlayVisible: boolean = false;
  @State private subtitlePrimaryBoxState: SubtitleBoxMetrics = new SubtitleBoxMetrics();
  @State private subtitleSecondaryBoxState: SubtitleBoxMetrics = new SubtitleBoxMetrics();

  @State private osdInteractive: boolean = true;
  @State private osdOpacity: number = 1;
  @State private osdOffset: number = 0;
  private bottomControlsHeightVp: number = 0;
  private osdHideFinish: (() => void) | undefined = undefined;
  @State private shortcutDeviceSeen: boolean = false;

  @State private hudVisible: boolean = false;
  @State private hudOpacity: number = 0;
  @State private hudKind: PlayerHudKind = PlayerHudKind.NONE;
  @State private hudTitle: string = '';
  @State private hudValue: string = '';
  @State private hudDetail: string = '';
  @State private hudProgress: number = 0;

  @State private activeSheet: PlayerSheetKind = PlayerSheetKind.NONE;
  @State private sheetOpen: boolean = false;
  @State private sheetOffset: number = 1000;
  @State private sheetScrimOpacity: number = 0;
  @State private bookmarkNote: string = '';
  @State private bookmarkList: BookmarkEntry[] = [];
  @State private bookmarkLoadFailed: boolean = false;
  @State private bookmarkBusy: boolean = false;
  @State private skipEnabled: boolean = true;
  @State private skipIntroStartMs: number = -1;
  @State private skipIntroEndMs: number = -1;
  @State private skipOutroStartMs: number = -1;
  @State private skipOutroEndMs: number = -1;
  @State private skipPendingKind: string = '';
  @State private skipPendingStartMs: number = -1;
  @State private skipPromptKind: string = '';
  @State private skipPromptVisible: boolean = false;
  @State private skipUndoVisible: boolean = false;
  private skipPromptTimerId: number = -1;
  private skipUndoTimerId: number = -1;
  private skipUndoFromMs: number = -1;
  private outroCompletion: OutroCompletion | undefined = undefined;
  private skipIntroShown: boolean = false;
  private skipOutroShown: boolean = false;
  private skipRepo: SkipSegmentRepository = SkipSegmentRepository.instance();
  /** Invalidates in-flight skip/undo confirmation across media/lifecycle. */
  private skipSeekToken: number = 0;
  private settingsRepo: SettingsRepository = SettingsRepository.instance();
  private confirmationSound: PlayerConfirmationSound = new PlayerConfirmationSound();
  private confirmationSettingListener: () => void = (): void => this.updateConfirmationSound();

  @State private dragging: boolean = false;
  @State private dragPreviewMs: number = 0;
  @State private previewPixelMap: image.PixelMap | undefined = undefined;
  @State private previewVisible: boolean = false;
  @State private previewTimeMs: number = 0;
  @State private previewFailed: boolean = false;
  private previewService: FramePreviewService | undefined = undefined;
  private previewTimer: number = -1;
  private previewToken: number = 0;
  @State private screenshotBusy: boolean = false;
  @State private locked: boolean = false;

  @State private oneHandMode: boolean = false;
  @State private isLandscape: boolean = false;
  @State private isCompactPortrait: boolean = false;
  @State private windowWidthVp: number = 360;
  @State private windowHeightVp: number = 800;
  @State private viewWidthVp: number = 360;
  @State private viewHeightVp: number = 800;
  @State private safeTop: number = PlayerSizes.SAFE_TOP_FALLBACK;
  /** Raw top system/cutout inset (no fallback); 0 when the status bar is hidden. */
  @State private systemTopVp: number = 0;
  @State private safeBottom: number = PlayerSizes.SAFE_BOTTOM_FALLBACK;
  @State private safeLeft: number = PlayerSizes.SAFE_SIDE_FALLBACK;
  @State private safeRight: number = PlayerSizes.SAFE_SIDE_FALLBACK;

  @State private brightnessValue: number = 0.5;
  @State private appVolume: number = 1;

  @State private videoScale: number = 1;
  @State private videoTranslateX: number = 0;
  @State private videoTranslateY: number = 0;
  @State private videoFitMode: string = VideoFitMode.CONTAIN;
  @State private videoFrameWidthVp: number = 360;
  @State private videoFrameHeightVp: number = 800;
  @State private videoWidthPx: number = 0;
  @State private videoHeightPx: number = 0;
  @State private currentItemId: string = '';

  @State private toastText: string = '';
  @State private toastVisible: boolean = false;

  // F10a: A-B loop / frame step / chapters / sleep timer / keep screen / info.
  @State private abAMs: number = -1;
  @State private abBMs: number = -1;
  @State private frameInfoLabel: string = '';
  @State private frameCounterLabel: string = '';
  @State private chapterInfoText: string = '正在检测…';
  @State private chapterList: ChapterInfo[] = [];
  @State private chapterLoading: boolean = false;
  @State private sleepActiveFlag: boolean = false;
  @State private sleepRemainingSec: number = -1;
  @State private sleepCustomText: string = '';
  @State private keepScreenEnabled: boolean = true;
  @State private mediaInfoRows: MediaInfoRow[] = [];
  @State private mediaInfoCopyBusy: boolean = false;

  aboutToAppear(): void {
    const admission: WindowPlaybackAdmission | undefined = WindowPlaybackAdmission.fromContext(this.getUIContext());
    const params: PlayerRouteParams | undefined = this.readPlayerRoute();
    const route: Record<string, Object> | undefined = params === undefined ? undefined :
      params as Object as Record<string, Object>;
    const canStart = (): boolean => !this.privacyLocked && PrivacyLockService.instance().foregroundSession() >= 0;
    const owner: WindowPlaybackOwner | undefined = admission?.claim(route, this.inlineRoute !== undefined,
      canStart, (): Promise<void> => this.releasePlayback());
    if (admission === undefined || owner === undefined) {
      this.launchError = this.resourceText($r('app.string.player_no_source'));
      if (this.inlineRoute !== undefined) {
        this.onReleased();
      }
      return;
    }
    this.admission = admission;
    this.owner = owner;
    this.playbackMounted = true;
    if (owner.inline) {
      this.inlineLibraryListener = (): void => this.checkInlineLibrarySource();
      LibraryRepository.instance().addListener(this.inlineLibraryListener);
    }
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.context = context;
    this.settingsRepo.initSync(context);
    this.settingsRepo.addListener(this.confirmationSettingListener);
    this.unsubscribeCompletionConsent = PrivacyConsentService.instance().onRevoked((): void => {
      this.cancelCompletion(true);
    });
    this.skipEnabled = this.settingsRepo.settings.skipSegmentsEnabled;
    this.subtitleController = new SubtitleController(context);
    this.pool = new SurfacePool((event: SurfaceLeaseEvent): void => {
      this.onLeaseEvent(event);
    });
    this.surfaceController.onCreated = (surfaceId: string): void => {
      this.handleSurfaceCreated(surfaceId);
    };
    this.surfaceController.onChanged = (surfaceId: string, rect: SurfaceRect): void => {
      this.handleSurfaceChanged(surfaceId, rect);
    };
    this.surfaceController.onDestroyed = (surfaceId: string): void => {
      this.handleSurfaceDestroyed(surfaceId);
    };

    this.controller = new PlayerController(context);
    this.listener = (event: PlayerEvent): void => {
      this.retrySurfaceOnBound?.(event);
      this.retrySurfaceOnOpen?.(event);
      this.onPlayerEvent(event);
    };
    this.controller.addListener(this.listener);
    // F6 handoff: the ability owns the one AVSession/continuous task; the page
    // only binds its controller so normal UI playback gets system media
    // controls and background audio.
    PlaybackSessionService.getInstance().bindController(this.controller);

    this.loadKeepScreenPreference();
    this.refreshFrameInfo();
    this.showOsd(true);
    this.openInitialSource(params);
    this.setupWindow(context);
    const lifecycle: PlayerViewLifecycle = new PlayerViewLifecycle(
      (): void => this.showPage(), (): void => this.hidePage(),
      (): boolean => this.handleBackPress(), (): Promise<boolean> => this.closePlayback(),
      (): (() => boolean) | undefined => this.captureInlineMotion(),
      (frame?: InlinePlayerFrame): void => this.flushInlineImmersive(frame));
    this.onLifecycle(lifecycle);
  }

  aboutToDisappear(): void {
    this.onLifecycle(undefined);
    this.closePlayback();
  }

  private closePlayback(): Promise<boolean> {
    return this.admission?.retire(this.owner) ?? Promise.resolve(true);
  }

  private checkInlineLibrarySource(): void {
    const opened: OpenedPlaybackItem | undefined = this.libraryOpened;
    if (opened === undefined) {
      return;
    }
    const current: MediaEntry | undefined = LibraryRepository.instance().findEntry(opened.mediaItem.id);
    if (current === undefined || current.missing || current.sandboxPath !== opened.path ||
      current.playbackAlias.length > 0) {
      this.privatePlaybackHidden = true;
      this.onInlineMotionInvalidated();
      this.closePlayback();
    }
  }

  private beginRelease(): void {
    this.disposed = true;
    this.retiringPlayback = true;
    this.onInlineMotionInvalidated();
    this.inlineInitialSource = undefined;
    this.retrySurfaceOnOpen = undefined;
    this.retrySurfaceOnBound = undefined;
    if (this.inlineLibraryListener !== undefined) {
      LibraryRepository.instance().removeListener(this.inlineLibraryListener);
      this.inlineLibraryListener = undefined;
    }
    this.retireCheckedHls();
    this.closePgsSubtitle();
    this.releaseShuffleReservation();
    this.pendingShuffleTarget = undefined;
    this.unsubscribeCompletionConsent?.();
    this.unsubscribeCompletionConsent = undefined;
    this.settingsRepo.removeListener(this.confirmationSettingListener);
    this.updateConfirmationSound();
    this.shortcutKeys.reset();
    this.closePreviewSource();
    this.skipSeekToken++;
    this.chapterGeneration++;
    this.cancelAllTimers();
    this.cancelSleepTimer('page-disappear', false);
    this.abLoop.clear();
    this.detachWindowObservers();
    const win: window.Window | undefined = this.win;
    this.win = undefined;
    if (win !== undefined) {
      win.setWindowKeepScreenOn(false).catch((err: BusinessError) => {
        this.log('restore keep-screen-on failed code=' + err.code);
      });
      win.setWindowBrightness(-1).catch((err: BusinessError) => {
        this.log('restore brightness failed code=' + err.code);
      });
      this.restorePlayerWindow(win);
      win.setPreferredOrientation(window.Orientation.AUTO_ROTATION).catch((err: BusinessError) => {
        this.log('restore orientation failed code=' + err.code);
      });
    }

    const listener: ((event: PlayerEvent) => void) | undefined = this.listener;
    const controller: PlayerController | undefined = this.controller;
    this.controller = undefined;
    this.listener = undefined;
    this.subtitleController = undefined;
    this.retiringController = controller;
    if (controller !== undefined) {
      if (listener !== undefined) {
        controller.removeListener(listener);
      }
      PlaybackSessionService.getInstance().unbindController(controller);
      controller.saveProgress();
      if (controller.canReportProgress() && !controller.isSourceTransitioning()) {
        LibraryPlayback.saveNow(controller.snapshot());
      }
    }
  }

  private async releasePlayback(): Promise<void> {
    if (!this.disposed) {
      this.beginRelease();
    }
    const controller: PlayerController | undefined = this.retiringController;
    if (controller !== undefined) {
      try {
        await controller.release();
      } catch (err) {
        this.closeUnusedLibraryFile(controller);
        this.closeUnusedOutgoingFile(controller);
        this.logError('release failed', err as BusinessError);
        throw err as Error;
      }
      this.retiringController = undefined;
      this.log('window playback controller release resolved');
    }
    const current: OpenedPlaybackItem | undefined = this.libraryOpened;
    const outgoing: OpenedPlaybackItem | undefined = this.outgoingLibraryFile;
    this.libraryOpened = undefined;
    this.outgoingLibraryFile = undefined;
    if (current !== undefined || outgoing !== undefined) {
      const currentClosed: boolean = current === undefined || await current.closeVerified();
      const outgoingClosed: boolean = outgoing === undefined || await outgoing.closeVerified();
      this.log('window playback fd close confirmed=' + (currentClosed && outgoingClosed));
    }
    this.disposePool();
    this.playbackMounted = false;
    this.onReleased();
  }

  private showPage(): void {
    this.log('PAGE onPageShow');
    this.pageHidden = false;
    this.refreshPgsSubtitle(this.positionMs);
    this.windowVisible = true;
    this.updateConfirmationSound();
    const win: window.Window | undefined = this.win;
    if (win !== undefined) {
      this.inlineImmersiveDeferred = false;
      this.applyImmersive(win);
      this.updateAvoidAreas();
      this.updateKeepScreenOn();
    }
    this.resumeSleepTick();
    this.checkSleepDeadline();
    this.showOsd(true);
  }

  private hidePage(): void {
    this.log('PAGE onPageHide');
    this.pageHidden = true;
    this.onInlineMotionInvalidated();
    this.retireCheckedHls();
    this.pgsPresenter.suspend();
    this.updateConfirmationSound();
    this.playlistOpenSequence++;
    this.releaseShuffleReservation();
    this.dismissQueuePanel();
    this.shortcutKeys.reset();
    this.closePreviewSource();
    this.skipSeekToken++;
    this.hideSkipPrompt();
    this.hideSkipUndo();
    this.endLongPressSpeed('page-hide');
    this.hudVisible = false;
    this.hudOpacity = 0;
    this.hudKind = PlayerHudKind.NONE;
    if (this.sheetCloseTimerId >= 0) {
      this.activeSheet = PlayerSheetKind.NONE;
      this.sheetInputFocused = false;
    }
    this.cancelAllTimers();
    this.stopSleepTick();
    const controller: PlayerController | undefined = this.controller;
    if (controller !== undefined) {
      controller.saveProgress();
      // Do not add the incoming item to history at the outgoing item's position.
      if (controller.canReportProgress() && !controller.isSourceTransitioning()) {
        LibraryPlayback.saveNow(controller.snapshot());
      }
    }
    const win: window.Window | undefined = this.win;
    if (win !== undefined && this.keepScreenOnApplied) {
      this.keepScreenOnApplied = false;
      win.setWindowKeepScreenOn(false).catch((err: BusinessError) => {
        this.log('hide keep-screen-on failed code=' + err.code);
      });
    }
  }

  private handleBackPress(): boolean {
    this.cancelCompletion(true);
    if (this.locked) {
      this.setLocked(false);
      return true;
    }
    if (this.activeSheet !== PlayerSheetKind.NONE) {
      this.closeSheet();
      return true;
    }
    return false;
  }

  private log(line: string): void {
    hilog.info(DOMAIN, TAG, '%{public}s', line);
  }

  private logError(prefix: string, err: BusinessError): void {
    // Error messages can embed URIs/paths; only the numeric code is safe.
    hilog.error(DOMAIN, TAG, '%{public}s code=%{public}d', prefix, err.code);
  }

  private cancelAllTimers(): void {
    this.cancelCompletion();
    this.cancelOsdHide();
    this.cancelHudHide();
    if (this.toastTimerId >= 0) {
      clearTimeout(this.toastTimerId);
      this.toastTimerId = -1;
    }
    if (this.bufferingTimerId >= 0) {
      clearTimeout(this.bufferingTimerId);
      this.bufferingTimerId = -1;
    }
    if (this.sheetCloseTimerId >= 0) {
      clearTimeout(this.sheetCloseTimerId);
      this.sheetCloseTimerId = -1;
    }
    if (this.sheetScrollResetTimerId >= 0) {
      clearTimeout(this.sheetScrollResetTimerId);
      this.sheetScrollResetTimerId = -1;
    }
    if (this.skipPromptTimerId >= 0) {
      clearTimeout(this.skipPromptTimerId);
      this.skipPromptTimerId = -1;
    }
    if (this.skipUndoTimerId >= 0) {
      clearTimeout(this.skipUndoTimerId);
      this.skipUndoTimerId = -1;
    }
    if (this.longPressTimerId >= 0) {
      clearTimeout(this.longPressTimerId);
      this.longPressTimerId = -1;
    }
  }

  private openInitialSource(params: PlayerRouteParams | undefined): void {
    let request: PlaybackLaunchRequest | undefined = undefined;
    try {
      if (typeof params?.handoffId === 'string') {
        request = LibraryPlayback.consume(params.handoffId);
        if (request === undefined) {
          if (!DEBUG_DIAGNOSTICS_ENABLED) {
            this.launchError = this.resourceText($r('app.string.player_no_source'));
          }
          return;
        }
      }
      this.completionRouteIdentity = this.playbackRouteIdentity(params);
      if (request !== undefined) {
        this.queueRetentionOwner = QueueRetentionStore.instance().beginPlayer();
        this.queueRetentionLocal = request.items.length > 0;
        this.queueRetentionPlaylist = request.playlistIds.length > 0;
      }
    } catch (err) {
      this.log('library handoff consume failed');
    }
    const owner: WindowPlaybackOwner | undefined = this.owner;
    if (owner?.inline === true) {
      this.inlineInitialSource = (): void => this.dispatchInitialSource(params, request);
      this.probeInitialSurface(owner, INITIAL_SURFACE_RETRIES);
    } else {
      this.dispatchInitialSource(params, request);
    }
  }

  private dispatchInitialSource(params: PlayerRouteParams | undefined, request: PlaybackLaunchRequest | undefined): void {
    if (request?.checkedHls !== undefined) {
      this.openCheckedHlsSource(request.checkedHls);
      return;
    }
    if (request?.liveItem !== undefined) {
      this.openLiveSource(request, request.liveItem);
      return;
    }
    if (request !== undefined && request.playlistIds.length > 0) {
      const controller: PlayerController | undefined = this.controller;
      if (controller !== undefined) {
        this.queueRetentionPlaylistId = request.persistentPlaylistId;
        this.completionPlaylistId = request.retainedOrder === undefined ? request.persistentPlaylistId ?? '' : '';
        controller.setPlaylistQueue(request.playlistIds, request.index);
        if (request.retainedOrder !== undefined) {
          this.restoredQueueLocalOnly = true;
          this.retainedQueueBeforeStart = request.canStart;
          controller.setPlaylistOrder(request.retainedOrder, controller.playlistRevision);
          this.playlistOrder = controller.playlistOrder;
        }
        this.playlistSpeed = request.defaultSpeed;
        this.playlistSize = request.playlistIds.length;
        this.playlistIndex = controller.currentIndex;
        this.openPlaylistIndex(this.playlistIndex, 0);
      }
      return;
    }
    if (request?.urlSource !== undefined) {
      if (request.urlSource.libraryItemId.length > 0) {
        this.openLibraryUrl(request, request.urlSource).catch((err: BusinessError): void => {
          if (this.disposed) {
            return;
          }
          if (err instanceof NetworkConsentError) {
            promptAction.showToast({ message: $r('app.string.privacy_network_off') });
          } else if (err instanceof PlaylistLinkCredentialError) {
            promptAction.showToast({ message: $r('app.string.playlist_link_credential_unavailable') });
          } else {
            this.log('library URL open failed code=' + err.code);
          }
        });
        return;
      }
      this.openRouteSource({
        url: request.urlSource.url,
        title: request.urlSource.title,
        startPositionMs: request.urlSource.startPositionMs,
        hls: request.urlSource.hls
      });
      return;
    }
    if (request !== undefined && request.items.length > 0) {
      if (request.canOpenIndex !== undefined) {
        this.directRequest = request;
        this.directIndex = request.index;
        this.directCount = request.items.length;
        // No switch may start before the first descriptor has been handed over or closed.
        this.directSwitching = true;
      }
      this.openLibraryRequest(request).catch((err: BusinessError) => {
        if (request?.canStart?.() === false || this.disposed) {
          return;
        }
        this.logError('library open failed', err);
        if (DEBUG_DIAGNOSTICS_ENABLED && !request.items.some((item): boolean => isDirectMediaId(item.id))) {
          this.showToast('媒体打开失败，回退到示例');
          this.openRouteSource();
        } else if (this.currentItemId.length === 0) {
          this.launchError = this.resourceText(err.code === FILE_NOT_FOUND ? $r('app.string.toast_file_missing') :
            $r('app.string.player_error_io'));
        }
      }).finally((): void => {
        this.directSwitching = false;
      });
      return;
    }
    this.openRouteSource(params);
  }

  private canMovePlaylist(direction: number): boolean {
    if (this.directCount > 0) {
      return !this.directSwitching && this.openableDirect(this.directIndex + direction, direction) >= 0;
    }
    if (this.playlistSwitching || direction === this.shuffleReservedDirection) {
      return false;
    }
    if (this.playlistOrder === PlaylistOrder.SHUFFLE) {
      return direction < 0 ? this.shuffleHasPrevious : this.shuffleHasNext;
    }
    const index: number = this.playlistIndex + direction;
    return index >= 0 && index < this.playlistSize;
  }

  private movePlaylist(direction: number): void {
    if (this.directCount > 0) {
      this.cancelCompletion(true);
      this.openDirectIndex(this.openableDirect(this.directIndex + direction, direction));
      return;
    }
    if (direction === this.shuffleReservedDirection) {
      return;
    }
    this.cancelCompletion(true);
    if (this.canMovePlaylist(direction)) {
      const navigation: ShuffleNavigation | undefined = this.controller?.shuffleNavigation(direction, direction > 0);
      this.openPlaylistIndex(navigation ?? (this.playlistIndex + direction), direction);
    }
  }

  /** First item from index onwards that may still be opened, or -1. */
  private openableDirect(index: number, direction: number, wrap: boolean = false): number {
    const request: PlaybackLaunchRequest | undefined = this.directRequest;
    for (let tried = 0; request !== undefined && tried < this.directCount; tried++) {
      const next: number = index + direction * tried;
      const target: number = wrap ? (next + this.directCount) % this.directCount : next;
      if (target < 0 || target >= this.directCount) {
        return -1;
      }
      if (request.canOpenIndex?.(target) === true) {
        return target;
      }
    }
    return -1;
  }

  /** Switches inside a folder. The old descriptor is closed only after the player let go of it. */
  private async openDirectIndex(index: number): Promise<void> {
    const request: PlaybackLaunchRequest | undefined = this.directRequest;
    const controller: PlayerController | undefined = this.controller;
    const session: number = PrivacyLockService.instance().foregroundSession();
    const owner: WindowPlaybackOwner | undefined = this.owner;
    if (owner === undefined || request === undefined || controller === undefined || this.directSwitching || this.disposed || session < 0 ||
      index < 0 || index >= this.directCount) {
      return;
    }
    if (request.canOpenIndex?.(index) !== true) {
      this.showToast(this.resourceText($r('app.string.toast_playback_failed')));
      return;
    }
    const active = (): boolean => !this.disposed && !this.pageHidden && this.controller === controller &&
      PrivacyLockService.instance().foregroundSession() === session && this.admission?.isCurrent(owner) === true;
    this.directSwitching = true;
    try {
      if (controller.canReportProgress() && !controller.isSourceTransitioning()) {
        LibraryPlayback.saveNow(controller.snapshot());
      }
      await controller.reset();
      if (this.disposed) {
        return;
      }
      const opened: OpenedPlaybackItem | undefined = this.libraryOpened;
      if (opened !== undefined && controller.ownsFileDescriptor(opened.file.fd)) {
        throw new Error('previous direct source is still in use');
      }
      this.closePreviewSource();
      this.resetZoom(false);
      this.closeLibraryFile();
      this.launchError = '';
      this.directIndex = index;
      // A new request per switch: an earlier one must never see this index or this check.
      const next: PlaybackLaunchRequest = new PlaybackLaunchRequest();
      request.items[index].startPositionMs = LibraryPlayback.savedPosition(request.items[index].id);
      next.items = request.items;
      next.index = index;
      next.defaultSpeed = request.defaultSpeed;
      next.canStart = (): boolean => active() && request.canOpenIndex?.(index) === true;
      await this.openLibraryRequest(next);
      if (this.libraryOpened === undefined && !this.disposed) {
        // The player was already reset, so an interrupted switch needs a visible way out.
        this.launchError = this.resourceText($r('app.string.toast_playback_failed'));
      }
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.logError('direct switch failed', error);
      if (!this.disposed) {
        this.launchError = this.resourceText(error.code === FILE_NOT_FOUND ? $r('app.string.toast_file_missing') :
          $r('app.string.player_error_io'));
      }
    } finally {
      this.directSwitching = false;
    }
  }

  private openQueuePanel(): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.playlistSize === 0 || !this.playerInputActive() ||
      PrivacyLockService.instance().foregroundSession() < 0) {
      return;
    }
    this.cancelCompletion(true);
    this.queuePanelSnapshot = controller.playlistSnapshot();
    this.openSheet(PlayerSheetKind.QUEUE);
  }

  private canUseQueuePanel(revision: number): boolean {
    return this.activeSheet === PlayerSheetKind.QUEUE && this.sheetOpen && this.playerInputActive() &&
      this.controller?.playlistRevision === revision && PrivacyLockService.instance().foregroundSession() >= 0;
  }

  private setQueueOrder(order: PlaylistOrder, revision: number): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || !this.canUseQueuePanel(revision) ||
      !controller.setPlaylistOrder(order, revision)) {
      return;
    }
    this.cancelCompletion(true);
    this.releaseShuffleReservation();
    this.pendingShuffleTarget = undefined;
    this.playlistOrder = order;
    this.refreshShuffleControls(controller);
    this.queuePanelSnapshot = controller.playlistSnapshot();
    this.publishRetainedQueue(controller, this.queuePanelSnapshot);
  }

  private refreshShuffleControls(controller: PlayerController): void {
    this.shuffleHasPrevious = controller.shuffleNavigation(-1, false)?.peek() !== undefined;
    this.shuffleHasNext = controller.shuffleNavigation(1, true)?.peek() !== undefined;
  }

  private releaseShuffleReservation(generation: number = this.shuffleReservationGeneration): void {
    if (generation === this.shuffleReservationGeneration) {
      this.shuffleReservedDirection = 0;
    }
  }

  private shuffleRetryTarget(id: string, revision: number): ShuffleTarget | undefined {
    const target: ShuffleTarget | undefined = this.pendingShuffleTarget;
    if (this.playlistOrder !== PlaylistOrder.SHUFFLE || target?.id !== id) {
      return undefined;
    }
    // A round is a list of IDs. A history index belongs to the previous queue revision.
    return this.pendingShuffleRevision === revision || target.round !== undefined ? target : undefined;
  }

  private availableShuffleRound(controller: PlayerController, target?: ShuffleTarget): ShuffleTarget | undefined {
    if (target === undefined || target.round === undefined || controller.playlistOrder !== PlaylistOrder.SHUFFLE) {
      return target;
    }
    const networkAllowed: boolean = PrivacyConsentService.instance().allowsNetwork();
    const availableIds: Set<string> = new Set<string>();
    for (const entry of LibraryRepository.instance().rawItems()) {
      if (controller.playlistIndexOf(entry.id) >= 0 && isPlayable(entry) && !entry.missing &&
        (entry.playbackAlias.length === 0 || networkAllowed)) {
        availableIds.add(entry.id);
      }
    }
    return new ShuffleTarget(target.id, -1, target.round.filter((id: string): boolean => availableIds.has(id)));
  }

  private selectQueueItem(id: string, revision: number): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.playlistSwitching || !this.canUseQueuePanel(revision)) {
      return;
    }
    const snapshot: PlaylistQueueSnapshot = this.queuePanelSnapshot;
    const index: number = snapshot.ids.indexOf(id);
    const entry: MediaEntry | undefined = LibraryRepository.instance().findEntry(id);
    if (index < 0 || id === snapshot.currentId || entry === undefined || entry.missing) {
      return;
    }
    this.cancelCompletion(true);
    this.openPlaylistIndex(index, 0, -1, 0, undefined, true);
  }

  private editQueueItem(id: string, neighborId: string, revision: number, byDrag: boolean = false): boolean {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || !this.canUseQueuePanel(revision)) {
      return false;
    }
    const repo: LibraryRepository = LibraryRepository.instance();
    const entry: MediaEntry | undefined = repo.findEntry(id);
    const neighbor: MediaEntry | undefined = neighborId.length > 0 ? repo.findEntry(neighborId) : undefined;
    if (entry === undefined || !isPlayable(entry) ||
      (neighborId.length > 0 && (neighbor === undefined || !isPlayable(neighbor)))) {
      return false;
    }
    if (controller.playlistIdAt(controller.currentIndex) === id) {
      if (neighborId.length === 0) {
        this.removeQueueItems([id], revision);
        return false;
      }
      if (!byDrag) {
        return false;
      }
    }
    if (controller.editPlaylistItem(id, neighborId, revision)) {
      this.cancelCompletion(true);
      this.releaseShuffleReservation();
      this.publishRetainedQueue(controller, this.publishQueueEdit(controller));
      return true;
    }
    return false;
  }

  private publishQueueEdit(controller: PlayerController): PlaylistQueueSnapshot {
    this.refreshShuffleControls(controller);
    const snapshot: PlaylistQueueSnapshot = controller.playlistSnapshot();
    this.playlistIndex = controller.currentIndex;
    this.playlistSize = snapshot.ids.length;
    this.playlistOrder = snapshot.order;
    if (this.activeSheet === PlayerSheetKind.QUEUE && this.sheetOpen) {
      this.queuePanelSnapshot = snapshot;
    }
    return snapshot;
  }

  private publishRetainedQueue(controller: PlayerController, state?: PlaylistQueueSnapshot): void {
    const store: QueueRetentionStore = QueueRetentionStore.instance();
    if (!store.enabled || !this.queueRetentionStarted || this.queueRetentionOwner < 0 ||
      this.disposed || this.pageHidden || this.controller !== controller) {
      return;
    }
    if (this.queueRetentionPlaylist) {
      const snapshot: PlaylistQueueSnapshot = state ?? controller.playlistSnapshot();
      store.save(this.queueRetentionOwner, snapshot.ids, this.queueRetentionCurrentId, snapshot.order,
        this.queueRetentionPlaylistId);
    } else if (this.queueRetentionLocal) {
      const item: MediaItem | undefined = controller.currentItem;
      if (item?.spec.kind === MediaKind.FD) {
        const entry: MediaEntry | undefined = LibraryRepository.instance().findEntry(item.id);
        if (entry !== undefined && store.isEligible(entry)) {
          store.save(this.queueRetentionOwner, [item.id], item.id, PlaylistOrder.SEQUENTIAL);
        }
      }
    }
  }

  private visibleQueueEntries(ids: string[]): Map<string, MediaEntry> {
    const wanted: Set<string> = new Set<string>(ids);
    const visible: Map<string, MediaEntry> = new Map<string, MediaEntry>();
    for (const entry of LibraryRepository.instance().rawItems()) {
      if (wanted.has(entry.id) && isPlayable(entry)) {
        visible.set(entry.id, entry);
      }
    }
    return visible;
  }

  private async removeQueueItems(ids: string[], revision: number, clear: boolean = false): Promise<void> {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || !this.canUseQueuePanel(revision)) {
      return;
    }
    const snapshot: PlaylistQueueSnapshot = controller.playlistSnapshot();
    const selected: Map<string, MediaEntry> = this.visibleQueueEntries(ids);
    const targets: string[] = clear ? snapshot.ids :
      snapshot.ids.filter((id: string): boolean => selected.has(id));
    const retiresCurrent: boolean = snapshot.currentId.length > 0 && targets.includes(snapshot.currentId);
    if (targets.length === 0 || (retiresCurrent && this.playlistSwitching)) {
      return;
    }
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const active = (): boolean => !this.disposed && this.controller === controller && this.playerInputActive() &&
      lock.foregroundSession() === session;
    const readyToRemove = (): boolean => active() && this.activeSheet === PlayerSheetKind.QUEUE && this.sheetOpen &&
      (clear || this.visibleQueueEntries(targets).size === targets.length);
    this.cancelCompletion(true);
    this.releaseShuffleReservation();
    if (retiresCurrent) {
      this.playlistOpenSequence++;
      this.playlistSwitching = true;
      if (controller.canReportProgress() && !controller.isSourceTransitioning()) {
        LibraryPlayback.saveNow(controller.snapshot());
      }
    }
    let change: PlaylistRemoval | undefined;
    let retiredIntent: number = -1;
    let removalRevision: number = -1;
    try {
      const removal: Promise<PlaylistRemoval> = controller.removePlaylistItems(targets, revision, readyToRemove);
      retiredIntent = controller.playbackIntent;
      removalRevision = controller.playlistRevision;
      change = await removal;
      if (change.retiredCurrent) {
        this.closeUnusedLibraryFile(controller);
        await this.closeUnusedOutgoingFile(controller);
      }
    } catch (err) {
      if (active()) {
        this.showToast(this.resourceText($r('app.string.player_queue_remove_failed')));
      }
      return;
    } finally {
      if (retiresCurrent) {
        this.playlistSwitching = false;
      }
      if (!this.disposed && this.controller === controller) {
        const updated: PlaylistQueueSnapshot = this.publishQueueEdit(controller);
        if (change !== undefined && change.removed > 0 && updated.revision === removalRevision &&
          active() && consent.networkEpoch() === epoch) {
          this.publishRetainedQueue(controller, updated);
        }
      }
    }
    if (this.disposed || this.controller !== controller || change?.retiredCurrent !== true) {
      return;
    }
    this.queueIdle = true;
    this.currentItemId = '';
    this.titleText = '';
    this.interruptedPlaylistIndex = -1;
    this.playlistSelectionInterrupted = false;
    this.pendingShuffleTarget = undefined;
    this.clearAb(true);
    this.closePreviewSource();
    this.mediaInfoRows = [];
    const mayAdvance = (): boolean => active() && consent.networkEpoch() === epoch;
    if (controller.playbackIntent === retiredIntent && mayAdvance() &&
      (change.nextShuffle !== undefined || change.nextIndex >= 0)) {
      await this.openPlaylistIndex(change.nextShuffle ?? change.nextIndex, 1, -1, 0, mayAdvance);
    }
  }

  private clearQueue(revision: number): void {
    if (this.playlistSwitching || !this.canUseQueuePanel(revision)) {
      return;
    }
    AlertDialog.show({
      title: $r('app.string.player_queue_clear'),
      message: $r('app.string.player_queue_clear_message'),
      primaryButton: { value: $r('app.string.action_cancel'), action: (): void => {} },
      secondaryButton: {
        value: $r('app.string.player_queue_clear'),
        action: (): void => { this.removeQueueItems([], revision, true); }
      }
    });
  }

  private deduplicateQueue(revision: number): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.playlistSwitching || !this.canUseQueuePanel(revision)) {
      return;
    }
    const snapshot: PlaylistQueueSnapshot = controller.playlistSnapshot();
    const repo: LibraryRepository = LibraryRepository.instance();
    const entries: Map<string, MediaEntry> = this.visibleQueueEntries(snapshot.ids);
    const firstByFile: Map<string, string> = new Map<string, string>();
    const duplicates: string[] = [];
    for (const id of snapshot.ids) {
      const entry: MediaEntry | undefined = entries.get(id);
      if (entry === undefined || !repo.canImportPlaylistEntry(entry) || !Number.isSafeInteger(entry.size) ||
        entry.size <= 0) {
        continue;
      }
      const key: string = JSON.stringify([entry.sandboxPath, entry.size]);
      const previous: string | undefined = firstByFile.get(key);
      if (previous === undefined) {
        firstByFile.set(key, id);
      } else if (id === snapshot.currentId) {
        duplicates.push(previous);
        firstByFile.set(key, id);
      } else {
        duplicates.push(id);
      }
    }
    if (duplicates.length > 0) {
      this.removeQueueItems(duplicates, revision);
    } else {
      this.showToast(this.resourceText($r('app.string.player_queue_no_duplicates')));
    }
  }

  private async addQueueSelection(playlistId: string, ids: string[], revision: number): Promise<void> {
    const controller: PlayerController | undefined = this.controller;
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const active = (): boolean => this.controller === controller && !this.playlistSwitching &&
      session >= 0 && lock.foregroundSession() === session && this.canUseQueuePanel(revision);
    if (controller === undefined || !active()) {
      return;
    }
    const entries: Map<string, MediaEntry> = this.visibleQueueEntries(ids);
    const members: string[] = controller.playlistSnapshot().ids.filter((id: string): boolean =>
      entries.get(id)?.missing === false);
    const size: number | undefined = await LibraryRepository.instance().addToPlaylist(playlistId, members, active);
    if (active()) {
      this.showToast(size === undefined ? this.resourceText($r('app.string.library_save_failed')) :
        this.resourceText($r('app.string.toast_added_count'), size));
    }
  }

  private async openPlaylistIndex(index: number | ShuffleNavigation, direction: number, startOverrideMs: number = -1,
    previousSkips: number = 0, canContinue?: () => boolean, queueSelection: boolean = false,
    retryRouteActive?: () => boolean): Promise<void> {
    const controller: PlayerController | undefined = this.controller;
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    if (this.playlistSwitching || this.disposed || this.pageHidden || controller === undefined || session < 0) {
      return;
    }
    const sequence: number = ++this.playlistOpenSequence;
    this.releaseShuffleReservation();
    const revision: number = controller.playlistRevision;
    const navigation: ShuffleNavigation | undefined = typeof index === 'number' ? undefined : index;
    const initialIndex: number = typeof index === 'number' ? index : -1;
    const retry: ShuffleTarget | undefined = !queueSelection && direction === 0 && navigation === undefined ?
      this.shuffleRetryTarget(controller.playlistIdAt(initialIndex), revision) : undefined;
    let intent: number = controller.playbackIntent;
    const automatic: boolean = canContinue !== undefined;
    const active = (): boolean => !this.disposed && !this.pageHidden && this.controller === controller &&
      sequence === this.playlistOpenSequence && controller.playlistRevision === revision &&
      lock.foregroundSession() === session && (!queueSelection || this.playerInputActive()) &&
      retryRouteActive?.() !== false &&
      this.retainedQueueBeforeStart?.() !== false &&
      (canContinue === undefined || (controller.playbackIntent === intent && canContinue()));
    const needsRecovery = (): boolean => automatic || queueSelection || navigation !== undefined || retry !== undefined ||
      controller.playlistRevision !== revision;
    const afterDispatch = (): void => { intent = controller.playbackIntent; };
    this.playlistSwitching = true;
    let skipped: number = previousSkips;
    try {
      for (let orderedIndex: number = initialIndex; active(); orderedIndex += direction) {
        const next: ShuffleTarget | undefined = navigation?.take();
        if (navigation !== undefined && next === undefined) {
          break;
        }
        const target: number = next === undefined ? orderedIndex : controller.playlistIndexOf(next.id);
        const id: string = controller.playlistIdAt(target);
        if (id.length === 0) {
          break;
        }
        const advance = (): void => {
          this.openPlaylistIndex(navigation ?? (target + direction), direction, -1, skipped + 1);
        };
        try {
          if (await this.openPlaylistItem(controller, target, id, direction, startOverrideMs, active, afterDispatch,
            needsRecovery, automatic, next ?? retry, advance)) {
            break;
          }
        } catch (err) {
          if (direction === 0 || !(err instanceof NetworkConsentError || err instanceof PlaylistLinkCredentialError)) {
            throw err as Error;
          }
        }
        skipped++;
        if (direction === 0) {
          break;
        }
      }
      if (active() && skipped > 0) {
        this.showToast(this.resourceText($r('app.string.player_playlist_skipped'), skipped));
      }
    } catch (err) {
      if (active()) {
        this.showPlaylistOpenFailure(err as Error);
      }
    } finally {
      this.playlistSwitching = false;
      if (needsRecovery()) {
        this.showInterruptedPlaylistSwitch(controller, automatic);
      }
      const completion: (() => void) | undefined = this.deferredCompletion;
      this.deferredCompletion = undefined;
      completion?.();
    }
  }

  private showPlaylistOpenFailure(error?: Error): void {
    if (error instanceof NetworkConsentError) {
      this.showToast(this.resourceText($r('app.string.privacy_network_off')));
    } else if (error instanceof PlaylistLinkCredentialError) {
      this.showToast(this.resourceText($r('app.string.playlist_link_credential_unavailable')));
    } else if (error === undefined) {
      this.showToast(this.resourceText($r('app.string.player_playlist_skipped'), 1));
    } else {
      this.logError('playlist item open failed', error as BusinessError);
      if (!this.hasError()) {
        this.showToast(this.resourceText($r('app.string.toast_playback_failed')));
      }
    }
  }

  private async openPlaylistItem(controller: PlayerController, index: number, id: string, direction: number,
    startOverrideMs: number, active: () => boolean, afterDispatch: () => void, needsRecovery: () => boolean,
    automatic: boolean, shuffleTarget: ShuffleTarget | undefined, advance: () => void): Promise<boolean> {
    const selected = (): boolean => active() && controller.playlistIdAt(index) === id;
    const outgoing: OpenedPlaybackItem | undefined = this.outgoingLibraryFile;
    if (outgoing !== undefined) {
      // A failed reset can leave the old descriptor assigned to AVPlayer.
      if (!selected()) {
        return false;
      }
      const resetting: Promise<void> = controller.reset();
      afterDispatch();
      await resetting;
      if (!selected()) {
        return false;
      }
      if (controller.ownsFileDescriptor(outgoing.file.fd)) {
        throw new Error('previous playlist source is still in use');
      }
      await this.closeOutgoingLibraryFile();
    }
    const source: ResolvedPlaylistItem | undefined =
      await LibraryPlayback.resolvePlaylistItem(id, selected, this.restoredQueueLocalOnly);
    if (source === undefined) {
      return false;
    }
    const local: OpenedPlaybackItem | undefined = source.localFile;
    let canContinueAfterDenial: boolean = false;
    let reservation: number = -1;
    const startup: PlaybackStartGate = new PlaybackStartGate(source.beforeOpen,
      (): void => {
        this.releaseShuffleReservation(reservation);
        controller.recordPlaylistStart(source.item, this.availableShuffleRound(controller, shuffleTarget));
        if (controller.currentItem === source.item) {
          this.pendingShuffleTarget = undefined;
          this.retainedQueueBeforeStart = undefined;
          this.queueRetentionStarted = true;
          this.queueRetentionCurrentId = id;
          this.publishRetainedQueue(controller);
        }
        this.refreshShuffleControls(controller);
        if (this.activeSheet === PlayerSheetKind.QUEUE && this.sheetOpen) {
          this.queuePanelSnapshot = controller.playlistSnapshot();
        }
        LibraryRepository.instance().markOpened(id);
      }, (): void => {
        this.releaseShuffleReservation(reservation);
        if (this.libraryOpened === local) {
          this.closeUnusedLibraryFile(controller);
        }
        if (needsRecovery() && !this.playlistSwitching && controller.currentItem === source.item) {
          this.showInterruptedPlaylistSwitch(controller, automatic);
        }
        if (!canContinueAfterDenial || !active() || this.playlistSwitching || controller.currentIndex !== index) {
          return;
        }
        if (direction === 0) {
          this.showPlaylistOpenFailure(startup.failure);
        } else {
          advance();
        }
      });
    let accepted: boolean = false;
    let openSucceeded: boolean = false;
    try {
      let chapters: ChapterParseResult | undefined;
      if (startup.verify() && local !== undefined) {
        chapters = await this.readChaptersForFd(local.file.fd, local.size);
      }
      if (startup.verify()) {
        const opening: Promise<void> = controller.openItem(source.item, startOverrideMs, (): boolean => {
          if (!selected() || !startup.verify()) {
            return false;
          }
          if (controller.canReportProgress() && !controller.isSourceTransitioning()) {
            LibraryPlayback.saveNow(controller.snapshot());
          }
          if (!startup.verify()) {
            return false;
          }
          this.prepareSourceSwitch(source.item);
          this.pendingShuffleTarget = shuffleTarget;
          this.pendingShuffleRevision = controller.playlistRevision;
          if (shuffleTarget !== undefined) {
            reservation = ++this.shuffleReservationGeneration;
            this.shuffleReservedDirection = shuffleTarget.direction;
          }
          if (chapters !== undefined) {
            this.applyChapterResult(chapters, this.chapterGeneration);
          }
          this.armLibraryDefaultSpeed(this.playlistSpeed);
          this.outgoingLibraryFile = this.libraryOpened;
          this.libraryOpened = local;
          accepted = true;
          return true;
        }, startup);
        afterDispatch();
        await opening;
        openSucceeded = true;
      }
    } finally {
      if (!openSucceeded || !startup.assigned || startup.denied) {
        this.releaseShuffleReservation(reservation);
      }
      if (local !== undefined && (!accepted || !startup.assigned || startup.denied) &&
        !controller.ownsFileDescriptor(local.file.fd)) {
        if (this.libraryOpened === local) {
          this.libraryOpened = undefined;
        }
        await local.close();
      }
      if (accepted && !this.disposed && this.controller === controller) {
        this.playlistIndex = controller.currentIndex;
        await this.closeUnusedOutgoingFile(controller);
      }
    }
    if (startup.failure !== undefined) {
      throw startup.failure;
    }
    canContinueAfterDenial = accepted && startup.assigned && !startup.denied;
    return canContinueAfterDenial;
  }

  private showInterruptedPlaylistSwitch(controller: PlayerController, automatic: boolean,
    startupError?: PlaybackError): void {
    // The engine can suppress IDLE events during a source transition.
    if (this.disposed || this.controller !== controller || controller.canReportProgress() ||
      (startupError === undefined && controller.snapshot().state !== PlayerState.IDLE)) {
      return;
    }
    const index: number = controller.currentIndex;
    if (index >= 0 && controller.playlistIdAt(index) === controller.currentItem?.id) {
      this.stateText = PlayerState.IDLE;
      this.ended = false;
      this.playlistSelectionInterrupted = !automatic;
      this.interruptedPlaylistIndex = index;
      this.updateRetryAction(startupError, true);
      this.dismissQueuePanel();
      if (!this.pageHidden) {
        this.showOsd(true);
      }
    }
  }

  private retireCheckedHls(): void {
    const selection: AuthorizedHlsSelection | undefined = this.checkedHls;
    this.checkedHls = undefined;
    selection?.retire();
  }

  private openCheckedHlsSource(selection: AuthorizedHlsSelection): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.disposed || this.pageHidden) {
      selection.retire();
      return;
    }
    this.retireCheckedHls();
    this.checkedHls = selection;
    const active = (): boolean => this.checkedHls === selection && !this.disposed && !this.pageHidden &&
      this.controller === controller;
    const item: MediaItem | undefined = selection.take(active);
    if (item === undefined) {
      this.retireCheckedHls();
      this.launchError = this.resourceText(PrivacyConsentService.instance().allowsNetwork() ?
        $r('app.string.player_no_source') : $r('app.string.privacy_network_off'));
      return;
    }
    controller.openItem(item, -1, (): boolean => {
      if (!selection.isCurrent()) {
        return false;
      }
      this.prepareSourceSwitch(item);
      controller.setQueue([item], 0);
      return selection.isCurrent();
    }).catch((err: BusinessError): void => {
      if (this.checkedHls === selection) {
        this.log('checked HLS open failed code=' + err.code);
      }
    });
  }

  private openLiveSource(request: PlaybackLaunchRequest, item: MediaItem): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.disposed) {
      return;
    }
    const active = (): boolean => !this.disposed && !this.pageHidden && controller === this.controller &&
      request.canStart?.() === true;
    const blocked = (): void => {
      if (!this.disposed && this.controller === controller) {
        this.launchError = this.resourceText(PrivacyConsentService.instance().allowsNetwork() ?
          $r('app.string.player_no_source') : $r('app.string.privacy_network_off'));
      }
    };
    const startup: PlaybackStartGate = new PlaybackStartGate(active, (): void => {}, blocked);
    controller.openItem(item, 0, (): boolean => {
      this.prepareSourceSwitch(item);
      controller.setQueue([item], 0);
      return true;
    }, startup).then((): void => {
      if (startup.denied) {
        blocked();
      }
    }).catch((err: BusinessError): void => {
      if (err instanceof NetworkConsentError) {
        blocked();
      } else {
        this.log('live open failed code=' + err.code);
      }
    });
  }

  private async openLibraryUrl(request: PlaybackLaunchRequest, source: PlaybackUrlSource): Promise<void> {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.disposed) {
      return;
    }
    const active = (): boolean => !this.disposed && controller === this.controller && request.canStart?.() === true;
    const item: MediaItem | undefined = await LibraryPlayback.resolveNetworkItem(source, active);
    if (item === undefined) {
      return;
    }
    await controller.openItem(item, -1, (): boolean => {
      if (!active()) {
        return false;
      }
      this.startChapterLoadForItem(item);
      this.prepareLibraryPlayback(controller, item, request.defaultSpeed);
      request.onStarted?.();
      return true;
    });
  }

  private openRouteSource(routeParams?: PlayerRouteParams): void {
    if (this.disposed) {
      return;
    }
    const params: PlayerRouteParams | undefined = routeParams ?? this.readPlayerRoute();
    const item: MediaItem | undefined = this.resolveInitialItem(params);
    if (item === undefined) {
      this.launchError = this.resourceText($r('app.string.player_no_source'));
      return;
    }
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    if (item.spec.kind === MediaKind.URL && !consent.isCurrent(params?.networkConsentEpoch ?? consent.networkEpoch())) {
      promptAction.showToast({ message: $r('app.string.privacy_network_off') });
      return;
    }
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined) {
      return;
    }
    this.pendingDefaultSpeed = 0;
    this.clearAb(true);
    this.mediaInfoRows = [];
    this.startChapterLoadForItem(item);
    controller.setQueue([item], 0);
    this.titleText = item.title;
    this.currentItemId = item.id;
    this.refreshSkipMarks(item.id);
    this.applyVideoFit(this.savedVideoFit(item.id), false);
    this.bindSubtitleFile(item.id);
    this.showOsd(true);
    this.log('PAGE open initial queued');
    controller.openItem(item).catch((err: BusinessError) => {
      this.log('open initial failed code=' + err.code);
    });
  }

  private async openLibraryRequest(request: PlaybackLaunchRequest): Promise<void> {
    const index: number = Math.max(0, Math.min(request.index, request.items.length - 1));
    const clicked = request.items[index];
    this.log('LIBRARY request items=' + request.items.length + ' index=' + index);
    const active = (): boolean => request.canStart?.() !== false && !this.disposed;
    const opened: OpenedPlaybackItem | undefined = await LibraryPlayback.openItem(clicked, active);
    if (opened === undefined) {
      return;
    }
    let handedOff: boolean = false;
    try {
      const controller: PlayerController | undefined = this.controller;
      if (!active() || controller === undefined) {
        return;
      }
      // The page holds the provisional fd until the controller accepts open.
      const chapterGeneration: number = this.resetChapterStateFor(opened.mediaItem);
      await this.loadChaptersForFd(opened.file.fd, opened.size, chapterGeneration, active);
      if (!active()) {
        return;
      }
      const start = (): boolean => {
        if (!active() || this.controller !== controller) {
          return false;
        }
        this.prepareLibraryPlayback(controller, opened.mediaItem, request.defaultSpeed);
        this.closeLibraryFile();
        this.libraryOpened = opened;
        handedOff = true;
        request.onStarted?.();
        return true;
      };
      if (request.canStart !== undefined) {
        await controller.openItem(opened.mediaItem, -1, start);
      } else if (start()) {
        await controller.openItem(opened.mediaItem);
      }
    } finally {
      if (!handedOff) {
        active();
        await opened.close();
      }
    }
  }

  private prepareLibraryPlayback(controller: PlayerController, item: MediaItem, requestedSpeed: number): void {
    this.clearAb(true);
    this.mediaInfoRows = [];
    controller.setQueue([item], 0);
    this.seekHoldMs = -1;
    this.titleText = item.title;
    this.currentItemId = item.id;
    this.refreshSkipMarks(item.id);
    this.applyVideoFit(this.savedVideoFit(item.id), false);
    this.bindSubtitleFile(item.id);
    this.showOsd(true);
    this.armLibraryDefaultSpeed(requestedSpeed);
  }

  private armLibraryDefaultSpeed(requestedSpeed: number): void {
    // The default speed is applied once on the next READY transition. It must
    // be armed before openItem(): READY may fire while openItem is awaiting.
    if (typeof requestedSpeed === 'number' && Number.isFinite(requestedSpeed) &&
      requestedSpeed > 0 && Math.abs(requestedSpeed - 1.0) > 0.001) {
      this.pendingDefaultSpeed = requestedSpeed;
      this.log('LIBRARY defaultSpeed pending=' + requestedSpeed);
    } else {
      this.pendingDefaultSpeed = 0;
    }
  }

  /** Applies the library default speed exactly once, on the first READY. */
  private applyPendingDefaultSpeed(): void {
    const rate: number = this.pendingDefaultSpeed;
    if (rate <= 0) {
      return;
    }
    this.pendingDefaultSpeed = 0;
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined) {
      return;
    }
    this.speedValue = rate;
    this.log('LIBRARY defaultSpeed applied=' + rate);
    controller.setSpeed(rate).catch((err: BusinessError) => {
      this.logError('default speed failed', err);
    });
  }

  private savedVideoFit(itemId: string): string {
    const saved: string | undefined = this.videoFitByItem.get(itemId);
    return saved !== undefined ? saved : VideoFitMode.CONTAIN;
  }

  /**
   * Applies a picture-fit mode. CONTAIN/COVER are AVPlayer scale types;
   * 16:9 / 4:3 / ORIGINAL resize the surface frame and keep contain inside it.
   */
  private applyVideoFit(mode: string, persist: boolean): void {
    let next: string = VideoFitMode.CONTAIN;
    for (let i = 0; i < VIDEO_FIT_OPTIONS.length; i++) {
      if (VIDEO_FIT_OPTIONS[i].value === mode) {
        next = mode;
        break;
      }
    }
    this.videoFitMode = next;
    const controller: PlayerController | undefined = this.controller;
    if (controller !== undefined) {
      const scaleType: media.VideoScaleType = next === VideoFitMode.COVER ?
        media.VideoScaleType.VIDEO_SCALE_TYPE_FIT_CROP :
        media.VideoScaleType.VIDEO_SCALE_TYPE_SCALED_ASPECT;
      controller.setVideoScaleType(scaleType);
    }
    this.updateVideoFrame();
    if (persist && this.currentItemId.length > 0) {
      this.videoFitByItem.set(this.currentItemId, next);
    }
    this.log('ACTION video-fit=' + next + ' frame=' + Math.round(this.videoFrameWidthVp) +
      'x' + Math.round(this.videoFrameHeightVp) + ' video=' + this.videoWidthPx +
      'x' + this.videoHeightPx);
  }

  private updateVideoFrame(): void {
    const width: number = this.windowWidthVp;
    const height: number = this.windowHeightVp;
    if (!(width > 0) || !(height > 0)) {
      return;
    }
    let aspect: number = 0;
    if (this.videoFitMode === VideoFitMode.RATIO_16_9) {
      aspect = 16 / 9;
    } else if (this.videoFitMode === VideoFitMode.RATIO_4_3) {
      aspect = 4 / 3;
    } else if (this.videoFitMode === VideoFitMode.ORIGINAL &&
      this.videoWidthPx > 0 && this.videoHeightPx > 0) {
      aspect = this.videoWidthPx / this.videoHeightPx;
    }
    if (aspect <= 0) {
      this.videoFrameWidthVp = width;
      this.videoFrameHeightVp = height;
      return;
    }
    if (width / height > aspect) {
      this.videoFrameHeightVp = height;
      this.videoFrameWidthVp = height * aspect;
    } else {
      this.videoFrameWidthVp = width;
      this.videoFrameHeightVp = width / aspect;
    }
  }

  private videoFitLabel(): string {
    for (let i = 0; i < VIDEO_FIT_OPTIONS.length; i++) {
      if (VIDEO_FIT_OPTIONS[i].value === this.videoFitMode) {
        return VIDEO_FIT_OPTIONS[i].label;
      }
    }
    return '适应';
  }

  private closeLibraryFile(): void {
    const opened: OpenedPlaybackItem | undefined = this.libraryOpened;
    this.libraryOpened = undefined;
    if (opened !== undefined) {
      opened.close().catch((err: BusinessError) => {
        this.log('library fd close failed code=' + err.code);
      });
    }
  }

  private async closeOutgoingLibraryFile(): Promise<void> {
    const opened: OpenedPlaybackItem | undefined = this.outgoingLibraryFile;
    this.outgoingLibraryFile = undefined;
    if (opened !== undefined) {
      await opened.close();
    }
  }

  private async closeUnusedOutgoingFile(controller: PlayerController): Promise<void> {
    const opened: OpenedPlaybackItem | undefined = this.outgoingLibraryFile;
    if (opened !== undefined && !controller.ownsFileDescriptor(opened.file.fd)) {
      await this.closeOutgoingLibraryFile();
    }
  }

  private closeUnusedLibraryFile(controller: PlayerController): void {
    const opened: OpenedPlaybackItem | undefined = this.libraryOpened;
    if (opened !== undefined && !controller.ownsFileDescriptor(opened.file.fd)) {
      this.closeLibraryFile();
    }
  }

  private static urlKey(url: string): string {
    let hashA: number = 0x811c9dc5;
    let hashB: number = 0x9e3779b9;
    for (let i = 0; i < url.length; i++) {
      const code: number = url.charCodeAt(i);
      hashA ^= code;
      hashA = Math.imul(hashA, 0x01000193);
      hashB = Math.imul(hashB ^ code, 0x85ebca6b);
    }
    const a: string = (hashA >>> 0).toString(16);
    const b: string = (hashB >>> 0).toString(16);
    return ('00000000' + a).slice(-8) + ('00000000' + b).slice(-8);
  }

  private readPlayerRoute(): PlayerRouteParams | undefined {
    if (this.inlineRoute !== undefined) {
      return this.inlineRoute as Object as PlayerRouteParams;
    }
    try {
      return this.getUIContext().getRouter().getParams() as PlayerRouteParams;
    } catch (err) {
      this.log('route params unavailable');
      return undefined;
    }
  }

  private playbackRouteIdentity(params?: PlayerRouteParams): string {
    if (typeof params?.handoffId === 'string' && params.handoffId.length > 0) {
      return 'handoff:' + params.handoffId;
    }
    return typeof params?.directPlaybackId === 'number' && params.directPlaybackId > 0 ?
      'direct:' + params.directPlaybackId.toString() : '';
  }

  private resolveInitialItem(params?: PlayerRouteParams): MediaItem | undefined {
    try {
      if (params !== undefined && params !== null) {
        const startMs: number = params.startPositionMs !== undefined ? params.startPositionMs : 0;
        if (DEBUG_DIAGNOSTICS_ENABLED && params.rawfile !== undefined && params.rawfile.length > 0) {
          const title: string = params.title !== undefined && params.title.length > 0 ?
            params.title : params.rawfile;
          return PlayerSources.local(title, startMs);
        }
        if (params.url !== undefined && params.url.length > 0) {
          const title: string = params.title !== undefined && params.title.length > 0 ?
            params.title : params.url;
          const hint: StreamHint = params.hls === true ? StreamHint.HLS : StreamHint.AUTO;
          const networkId: string | undefined = params.networkMediaId;
          const itemId: string = typeof networkId === 'string' && /^webdav:[0-9a-f]{64}$/.test(networkId) ?
            networkId : 'url-' + PlayerView.urlKey(params.url);
          const item: MediaItem = new MediaItem(itemId, title,
            MediaSpec.url(params.url, title, undefined, hint), startMs);
          return item;
        }
      }
    } catch (err) {
      this.log('route params unavailable');
    }
    return DEBUG_DIAGNOSTICS_ENABLED ? PlayerSources.local() : undefined;
  }

  private disposePool(): void {
    const pool: SurfacePool | undefined = this.pool;
    this.pool = undefined;
    if (pool !== undefined) {
      pool.startDraining();
      pool.dispose();
    }
  }

  // ---------------------------------------------------------------------
  // Window / immersive / safe area / orientation
  // ---------------------------------------------------------------------

  private setupWindow(context: common.UIAbilityContext): void {
    window.getLastWindow(context).then((win: window.Window): void => {
      if (this.disposed) {
        return;
      }
      this.win = win;
      this.readWindowProperties(win);
      this.windowSizeListener = (size: window.Size): void => {
        const width: number = this.getUIContext().px2vp(size.width);
        const height: number = this.getUIContext().px2vp(size.height);
        this.onNativeWindowSize(width, height);
        this.updateAvoidAreas();
        this.log('WINDOW size=' + Math.round(width) + 'x' + Math.round(height) +
          (width > height ? ' landscape' : ' portrait'));
      };
      win.on('windowSizeChange', this.windowSizeListener);
      this.avoidAreaListener = (options: window.AvoidAreaOptions): void => {
        this.updateAvoidAreas();
      };
      win.on('avoidAreaChange', this.avoidAreaListener);
      this.windowVisibilityListener = (visible: boolean): void => {
        this.windowVisible = visible;
        this.updateConfirmationSound();
        if (!visible) {
          this.onInlineMotionInvalidated();
          this.cancelSliderSeek();
          this.cancelCompletion();
          this.shortcutKeys.reset();
          if (this.activeSheet === PlayerSheetKind.QUEUE) {
            this.playlistOpenSequence++;
            this.releaseShuffleReservation();
            this.dismissQueuePanel();
          }
        } else {
          this.flushInlineImmersive();
        }
        this.log('WINDOW visibility=' + visible);
        this.updateKeepScreenOn();
      };
      win.on('windowVisibilityChange', this.windowVisibilityListener);
      this.windowFocused = win.isFocused();
      this.updateConfirmationSound();
      this.windowFocusListener = (event: window.WindowEventType): void => {
        if (event === window.WindowEventType.WINDOW_ACTIVE) {
          this.windowFocused = true;
          this.flushInlineImmersive();
          this.updateConfirmationSound();
        } else if (event === window.WindowEventType.WINDOW_INACTIVE) {
          this.windowFocused = false;
          this.onInlineMotionInvalidated();
          this.cancelCompletion();
          this.updateConfirmationSound();
          this.shortcutKeys.reset();
        }
      };
      win.on('windowEvent', this.windowFocusListener);
      this.updateAvoidAreas();
      this.applyImmersive(win);
      this.log('WINDOW ready ' + Math.round(this.windowWidthVp) + 'x' +
        Math.round(this.windowHeightVp));
    }).catch((err: BusinessError) => {
      this.logError('getLastWindow failed', err);
    });
  }

  private readWindowProperties(win: window.Window): void {
    try {
      const props: window.WindowProperties = win.getWindowProperties();
      const width: number = this.getUIContext().px2vp(props.windowRect.width);
      const height: number = this.getUIContext().px2vp(props.windowRect.height);
      this.applyWindowSize(width, height);
      if (props.brightness >= 0) {
        this.brightnessFollowSystem = false;
        this.brightnessValue = clamp(props.brightness, 0, 1);
      } else {
        this.brightnessFollowSystem = true;
        this.brightnessValue = 0.5;
      }
      this.log('WINDOW brightness=' + props.brightness +
        ' followSystem=' + this.brightnessFollowSystem);
    } catch (err) {
      this.logError('read window properties failed', err as BusinessError);
    }
  }

  private applyImmersive(win: window.Window): void {
    this.applyImmersiveLayout(win);
    this.applyOrientationChoice(win);
  }

  private applyImmersiveLayout(win: window.Window): void {
    if (!this.fullscreenPending && !this.usesDesktopWindow(win)) {
      this.setImmersiveLayout(win, this.playerImmersive && !this.inlineMini).catch((err: BusinessError) => {
        this.logError('set player window layout failed', err);
      });
    }
  }

  onInlineMiniChanged(): void {
    if (this.owner?.inline === true) {
      this.inlineImmersiveDeferred = true;
      this.flushInlineImmersive();
    }
  }

  private flushInlineImmersive(frame?: InlinePlayerFrame): void {
    const win: window.Window | undefined = this.win;
    const owner: WindowPlaybackOwner | undefined = this.owner;
    if (this.inlineMotionPending() || win === undefined || owner?.inline !== true ||
      this.admission?.isCurrent(owner) !== true || !this.playerInputActive() || this.privacyLocked ||
      PrivacyLockService.instance().foregroundSession() < 0) {
      return;
    }
    if (frame !== undefined) {
      this.applyWindowSize(frame.width, frame.height);
    }
    if (this.inlineImmersiveDeferred) {
      this.inlineImmersiveDeferred = false;
      this.applyImmersive(win);
    }
  }

  private setImmersiveLayout(win: window.Window, enabled: boolean): Promise<void> {
    const layout: Promise<void> = win.setWindowLayoutFullScreen(enabled);
    win.setSpecificSystemBarEnabled('status', !enabled).catch((err: BusinessError) => {
      this.logError('set status bar visibility failed', err);
    });
    win.setSpecificSystemBarEnabled('navigation', !enabled).catch((err: BusinessError) => {
      this.logError('set navigation bar visibility failed', err);
    });
    win.setSpecificSystemBarEnabled('navigationIndicator', !enabled).catch((err: BusinessError) => {
      this.logError('set navigation indicator visibility failed', err);
    });
    return layout;
  }

  private usesDesktopWindow(win: window.Window): boolean {
    const device: string = deviceInfo.deviceType;
    if (device === '2in1' || this.desktopRestoreMode !== undefined) {
      return true;
    }
    if (device === 'tablet') {
      try {
        const mode: window.WindowStatusType = win.getWindowStatus();
        return mode === window.WindowStatusType.MAXIMIZE || mode === window.WindowStatusType.FLOATING;
      } catch (err) {
        return false;
      }
    }
    return false;
  }

  private exitDesktopFullscreen(win: window.Window, previousMode: window.WindowStatusType | undefined): Promise<void> {
    if (previousMode === window.WindowStatusType.FLOATING) {
      return win.recover();
    }
    return win.maximize(window.MaximizePresentation.EXIT_IMMERSIVE);
  }

  private restorePlayerWindow(win: window.Window): void {
    const previousMode: window.WindowStatusType | undefined = this.desktopRestoreMode;
    if (this.usesDesktopWindow(win)) {
      if (previousMode === undefined || this.fullscreenPending) {
        return;
      }
      this.desktopRestoreMode = undefined;
      try {
        if (win.getWindowStatus() === window.WindowStatusType.FULL_SCREEN) {
          this.exitDesktopFullscreen(win, previousMode).catch((err: BusinessError) => {
            this.logError('restore desktop window failed', err);
          });
        }
      } catch (err) {
        this.logError('read window mode for restore failed', err as BusinessError);
      }
    } else {
      this.setImmersiveLayout(win, false).catch((err: BusinessError) => {
        this.logError('restore window layout failed', err);
      });
    }
  }

  private detachWindowObservers(): void {
    const win: window.Window | undefined = this.win;
    const sizeListener: ((size: window.Size) => void) | undefined = this.windowSizeListener;
    const areaListener: ((options: window.AvoidAreaOptions) => void) | undefined = this.avoidAreaListener;
    const visibilityListener: ((visible: boolean) => void) | undefined = this.windowVisibilityListener;
    const focusListener: ((type: window.WindowEventType) => void) | undefined = this.windowFocusListener;
    if (win !== undefined) {
      try {
        if (sizeListener !== undefined) {
          win.off('windowSizeChange', sizeListener);
        }
        if (areaListener !== undefined) {
          win.off('avoidAreaChange', areaListener);
        }
        if (visibilityListener !== undefined) {
          win.off('windowVisibilityChange', visibilityListener);
        }
        if (focusListener !== undefined) {
          win.off('windowEvent', focusListener);
        }
      } catch (err) {
        this.log('remove window observers failed');
      }
    }
    this.windowSizeListener = undefined;
    this.avoidAreaListener = undefined;
    this.windowVisibilityListener = undefined;
    this.windowFocusListener = undefined;
  }

  private applyWindowSize(width: number, height: number): void {
    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
      return;
    }
    this.windowWidthVp = width;
    this.windowHeightVp = height;
    this.isLandscape = width > height;
    this.updateVideoFrame();
    const compactPortrait: boolean = width < 600 && height >= width;
    if (this.isCompactPortrait !== compactPortrait) {
      this.isCompactPortrait = compactPortrait;
    }
    if (!compactPortrait && this.oneHandMode) {
      this.oneHandMode = false;
      this.log('ONE-HAND disabled by window change');
    }
    if (this.videoScale > 1.01) {
      this.videoScale = 1;
      this.videoTranslateX = 0;
      this.videoTranslateY = 0;
    }
    this.recomputeSubtitleLayout();
  }

  private onNativeWindowSize(width: number, height: number): void {
    if (width !== this.windowWidthVp || height !== this.windowHeightVp) {
      this.onInlineMotionInvalidated();
    } else if (this.inlineMotionPending()) {
      return;
    }
    this.applyWindowSize(width, height);
  }

  private onPlaybackAreaSize(width: number, height: number): void {
    if (!this.inlineMini && !this.inlineMotionPending() && this.inlineFrame === undefined &&
      Number.isFinite(width) && width > 0 && Number.isFinite(height) && height > 0 &&
      this.inlineFullAreaIsCurrent(width, height)) {
      this.applyWindowSize(width, height);
    }
  }

  private updateAvoidAreas(): void {
    const win: window.Window | undefined = this.win;
    if (win === undefined) {
      return;
    }
    try {
      const system: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const cutout: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const gesture: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM_GESTURE);
      const nav: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const topPx: number = Math.max(
        system.visible ? system.topRect.height : 0,
        cutout.visible ? cutout.topRect.height : 0);
      const bottomPx: number = Math.max(
        system.visible ? system.bottomRect.height : 0,
        nav.visible ? nav.bottomRect.height : 0,
        gesture.visible ? gesture.bottomRect.height : 0);
      const leftPx: number = Math.max(
        cutout.visible ? cutout.leftRect.width : 0,
        gesture.visible ? gesture.leftRect.width : 0);
      const rightPx: number = Math.max(
        cutout.visible ? cutout.rightRect.width : 0,
        gesture.visible ? gesture.rightRect.width : 0);
      const ctx: UIContext = this.getUIContext();
      this.systemTopVp = ctx.px2vp(topPx);
      this.safeTop = Math.max(PlayerSizes.SAFE_TOP_FALLBACK, this.systemTopVp);
      this.safeBottom = Math.max(PlayerSizes.SAFE_BOTTOM_FALLBACK, ctx.px2vp(bottomPx));
      this.safeLeft = Math.max(PlayerSizes.SAFE_SIDE_FALLBACK, ctx.px2vp(leftPx));
      this.safeRight = Math.max(PlayerSizes.SAFE_SIDE_FALLBACK, ctx.px2vp(rightPx));
      this.log('AVOID safe top=' + Math.round(this.safeTop) + ' bottom=' +
        Math.round(this.safeBottom) + ' left=' + Math.round(this.safeLeft) +
        ' right=' + Math.round(this.safeRight));
      this.recomputeSubtitleLayout();
    } catch (err) {
      this.logError('read avoid areas failed', err as BusinessError);
      this.systemTopVp = PlayerSizes.SAFE_TOP_FALLBACK;
      this.safeTop = PlayerSizes.SAFE_TOP_FALLBACK;
      this.safeBottom = PlayerSizes.SAFE_BOTTOM_FALLBACK;
      this.safeLeft = PlayerSizes.SAFE_SIDE_FALLBACK;
      this.safeRight = PlayerSizes.SAFE_SIDE_FALLBACK;
      this.recomputeSubtitleLayout();
    }
    if (this.owner?.inline === true) {
      this.onInlineInsets(this.safeRight, this.safeBottom);
    }
  }

  /**
   * P-17: keep the screen on only for foreground video playback. Pause,
   * background/page-hide, lost window focus, audio-only and the user's
   * settings switch all release the flag.
   */
  private updateKeepScreenOn(): void {
    const win: window.Window | undefined = this.win;
    if (win === undefined) {
      return;
    }
    const want: boolean = this.keepScreenEnabled && this.playing && !this.pageHidden &&
      this.windowVisible && this.hasVideoTrack();
    if (want === this.keepScreenOnApplied) {
      return;
    }
    this.keepScreenOnApplied = want;
    this.log('KEEP-SCREEN want=' + want + ' playing=' + this.playing +
      ' enabled=' + this.keepScreenEnabled + ' hidden=' + this.pageHidden +
      ' windowVisible=' + this.windowVisible + ' video=' + this.hasVideoTrack());
    win.setWindowKeepScreenOn(want).catch((err: BusinessError) => {
      this.keepScreenOnApplied = !want;
      this.log('keep-screen-on ' + want + ' failed code=' + err.code);
    });
  }

  private hasVideoTrack(): boolean {
    if (this.videoWidthPx > 0 && this.videoHeightPx > 0) {
      return true;
    }
    for (let i = 0; i < this.tracks.length; i++) {
      if (this.tracks[i].kind === TrackKind.VIDEO) {
        return true;
      }
    }
    return false;
  }

  private loadKeepScreenPreference(): void {
    const saved: boolean | undefined = AppStorage.get<boolean>('player.keepScreenOn.enabled');
    this.keepScreenEnabled = saved !== undefined ? saved : true;
    this.log('KEEP-SCREEN preference=' + this.keepScreenEnabled);
  }

  private setKeepScreenEnabled(enabled: boolean): void {
    this.keepScreenEnabled = enabled;
    try {
      AppStorage.setOrCreate('player.keepScreenOn.enabled', enabled);
    } catch (err) {
      this.log('keep-screen preference write failed');
    }
    this.log('ACTION keep-screen=' + enabled);
    this.updateKeepScreenOn();
    this.showToast(this.resourceText(enabled ? $r('app.string.player_keep_screen_enabled') :
      $r('app.string.player_keep_screen_disabled')));
  }

  /** Turns the window to match the video once per item. Desktop windows and the mini player are left alone. */
  private followVideoOrientation(snap: PlaybackSnapshot): void {
    if (snap.itemId.length === 0) {
      return;
    }
    const sized: boolean = snap.videoWidth > 0 && snap.videoHeight > 0;
    // Audio has no size. Wait until it plays, so that a video still being prepared is not mistaken for it.
    if (!sized && snap.state !== PlayerState.ENDED &&
      (snap.state !== PlayerState.PLAYING || snap.positionMs < 1500)) {
      return;
    }
    const key: string = snap.itemId + '|' + snap.videoWidth + 'x' + snap.videoHeight;
    if (key === this.orientationKey) {
      return;
    }
    this.orientationKey = key;
    this.orientationChoice = snap.videoWidth > snap.videoHeight ? window.Orientation.AUTO_ROTATION_LANDSCAPE :
      (snap.videoWidth < snap.videoHeight ? window.Orientation.PORTRAIT : window.Orientation.AUTO_ROTATION);
    const win: window.Window | undefined = this.win;
    if (win !== undefined) {
      this.applyOrientationChoice(win);
    }
  }

  /** False while the page must not turn the window; showing it or finishing the motion applies the choice. */
  private mayTurnWindow(): boolean {
    if (this.disposed || this.pageHidden || this.privacyLocked) {
      return false;
    }
    if (this.inlineMotionPending()) {
      this.inlineImmersiveDeferred = true;
      return false;
    }
    return true;
  }

  private applyOrientationChoice(win: window.Window): void {
    if (!this.mayTurnWindow()) {
      return;
    }
    const choice: window.Orientation = this.inlineMini || this.usesDesktopWindow(win) ?
      window.Orientation.AUTO_ROTATION : this.orientationChoice;
    win.setPreferredOrientation(choice).catch((err: BusinessError) => {
      this.log('auto orientation failed code=' + err.code);
    });
  }

  private applyOrientation(landscape: boolean): void {
    let win: window.Window | undefined = this.win;
    if (win === undefined) {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      window.getLastWindow(context).then((created: window.Window): void => {
        if (this.disposed) {
          return;
        }
        this.win = created;
        this.applyOrientationTo(created, landscape);
      }).catch((err: BusinessError) => {
        this.logError('getLastWindow for orientation failed', err);
        this.showToast('方向切换失败');
      });
      return;
    }
    this.applyOrientationTo(win, landscape);
  }

  private applyOrientationTo(win: window.Window, landscape: boolean): void {
    if (this.inlineMini || this.usesDesktopWindow(win)) {
      return;
    }
    const target: window.Orientation = landscape ? window.Orientation.AUTO_ROTATION_LANDSCAPE : window.Orientation.PORTRAIT;
    this.orientationChoice = target;
    if (!this.mayTurnWindow()) {
      return;
    }
    this.log('ACTION orientation=' + (landscape ? 'LANDSCAPE' : 'PORTRAIT'));
    win.setPreferredOrientation(target).then((): void => {
      this.log('ORIENTATION applied=' + (landscape ? 'LANDSCAPE' : 'PORTRAIT'));
      this.showToast(landscape ? '已切换横屏' : '已切换竖屏');
    }).catch((err: BusinessError) => {
      this.logError('orientation failed', err);
      this.showToast('方向切换失败');
    });
  }

  // ---------------------------------------------------------------------
  // SURFACE lease binding (same contract as F1/S3)
  // ---------------------------------------------------------------------

  private currentLease(): SurfaceLease | undefined {
    const pool: SurfacePool | undefined = this.pool;
    if (pool === undefined) {
      return undefined;
    }
    return pool.getRootLease();
  }

  private captureInlineMotion(): (() => boolean) | undefined {
    const owner: WindowPlaybackOwner | undefined = this.owner;
    const controller: PlayerController | undefined = this.controller;
    const item: MediaItem | undefined = controller?.currentItem;
    const opened: OpenedPlaybackItem | undefined = this.libraryOpened;
    const lease: SurfaceLease | undefined = this.currentLease();
    const session: number = PrivacyLockService.instance().foregroundSession();
    if (owner?.inline !== true || controller === undefined || item?.spec.kind !== MediaKind.FD ||
      opened === undefined || opened.mediaItem !== item || lease === undefined || session < 0 ||
      this.win === undefined) {
      return undefined;
    }
    const surfaceId: string = lease.surfaceId;
    const epoch: number = lease.epoch;
    const current = (): boolean => this.playerInputActive() && !this.fullscreenPending &&
      !this.privatePlaybackHidden && !this.privacyLocked && !this.inlineSurfaceUnavailable && !this.surfaceLost &&
      PrivacyLockService.instance().foregroundSession() === session && this.owner === owner &&
      this.admission?.isCurrent(owner) === true && this.controller === controller && controller.currentItem === item &&
      !controller.isSourceTransitioning() && this.libraryOpened === opened && this.currentLease() === lease &&
      this.surfaceId === surfaceId && surfaceId.length > 0 && lease.surfaceId === surfaceId && lease.epoch === epoch;
    if (!current() || !this.hasVideoTrack()) {
      return undefined;
    }
    const snap: PlaybackSnapshot = controller.snapshot();
    return snap.firstFrameRendered && snap.surfaceBound && snap.surfaceLeaseId === lease.id &&
      snap.surfaceEpoch === epoch ? current : undefined;
  }

  private canReceiveSurface(): boolean {
    const owner: WindowPlaybackOwner | undefined = this.owner;
    return !this.disposed && (owner?.inline !== true ||
      (!this.privacyLocked && !this.inlineSurfaceUnavailable && this.admission?.isCurrent(owner) === true &&
        (this.inlineInitialSource === undefined || owner.canStart())));
  }

  private readSurfaceOnLoad(): void {
    if (this.owner?.inline === true && (!this.canReceiveSurface() || this.surfaceId.length > 0)) {
      return;
    }
    const id: string = this.surfaceController.getXComponentSurfaceId();
    if (this.surfaceId.length === 0 && id.length > 0) {
      this.handleSurfaceCreated(id);
    }
  }

  private probeInitialSurface(owner: WindowPlaybackOwner, remaining: number): void {
    this.getUIContext().postFrameCallback(new SurfaceProbeFrame((): void => {
      if (this.inlineInitialSource === undefined || this.owner !== owner || this.disposed ||
        this.admission?.isCurrent(owner) !== true) {
        return;
      }
      if (!this.canReceiveSurface()) {
        this.closePlayback();
        return;
      }
      this.readSurfaceOnLoad();
      if (this.inlineInitialSource === undefined) {
        return;
      }
      if (remaining > 1) {
        this.probeInitialSurface(owner, remaining - 1);
      } else {
        this.inlineSurfaceUnavailable = true;
        this.startInlineSource();
      }
    }));
  }

  private startInlineSource(): void {
    const dispatch: (() => void) | undefined = this.inlineInitialSource;
    this.inlineInitialSource = undefined;
    dispatch?.();
  }

  private handleSurfaceCreated(surfaceId: string): void {
    if (!this.canReceiveSurface() || surfaceId.length === 0) {
      return;
    }
    const pool: SurfacePool | undefined = this.pool;
    if (pool === undefined) {
      return;
    }
    const existing: SurfaceLease | undefined = pool.getRootLease();
    if (existing !== undefined && existing.surfaceId === surfaceId &&
      existing.state !== 'lost') {
      this.log('SURFACE created duplicate ignored len=' + surfaceId.length +
        ' epoch=' + existing.epoch);
      return;
    }
    if (this.attachCreatedSurface(pool, surfaceId)) {
      this.startInlineSource();
    }
  }

  private attachCreatedSurface(pool: SurfacePool, surfaceId: string): boolean {
    this.surfaceId = surfaceId;
    const lease: SurfaceLease = pool.onSurfaceCreated(surfaceId);
    this.log('SURFACE created len=' + surfaceId.length + ' lease=' + lease.id +
      ' epoch=' + lease.epoch);
    return this.controller?.attachSurface(surfaceId, lease.epoch, lease.id) === true;
  }

  private handleSurfaceChanged(surfaceId: string, rect: SurfaceRect): void {
    if (!this.canReceiveSurface() || surfaceId.length === 0) {
      return;
    }
    this.log('SURFACE changed len=' + surfaceId.length + ' rect=' +
      rect.surfaceWidth + 'x' + rect.surfaceHeight);
    if (surfaceId !== this.surfaceId) {
      this.handleSurfaceCreated(surfaceId);
      return;
    }
    const pool: SurfacePool | undefined = this.pool;
    if (pool === undefined) {
      return;
    }
    const lease: SurfaceLease = pool.onSurfaceChanged(surfaceId);
    const controller: PlayerController | undefined = this.controller;
    if (controller !== undefined) {
      if (this.inlineMotionPending()) {
        const snap: PlaybackSnapshot = controller.snapshot();
        if (snap.surfaceBound && snap.surfaceLeaseId === lease.id && snap.surfaceEpoch === lease.epoch) {
          return;
        }
      }
      controller.attachSurface(surfaceId, lease.epoch, lease.id);
    }
  }

  private handleSurfaceDestroyed(surfaceId: string): void {
    if (this.disposed || surfaceId.length === 0) {
      return;
    }
    if (surfaceId !== this.surfaceId) {
      this.log('SURFACE destroy ignored stale len=' + surfaceId.length);
      return;
    }
    this.retrySurfaceOnBound = undefined;
    const pool: SurfacePool | undefined = this.pool;
    const lease: SurfaceLease | undefined = this.currentLease();
    const leaseId: string = lease !== undefined ? lease.id : '';
    if (pool !== undefined) {
      pool.onSurfaceDestroyed(surfaceId);
    }
    const epoch: number = lease !== undefined ? lease.epoch : 0;
    this.log('SURFACE destroyed len=' + surfaceId.length + ' lease=' + leaseId +
      ' epoch=' + epoch);
    this.surfaceLost = true;
    this.onInlineMotionInvalidated();
    this.pgsPresenter.suspend();
    this.surfaceId = '';
    const controller: PlayerController | undefined = this.controller;
    if (controller !== undefined) {
      controller.detachSurface(surfaceId, epoch, leaseId, 'xcomponent-destroyed');
    }
  }

  private onLeaseEvent(event: SurfaceLeaseEvent): void {
    this.log('LEASE ' + event.kind + ' ' + event.detail);
    if (event.kind === SurfaceLeaseEventKind.LOST) {
      this.surfaceLost = true;
      this.pgsPresenter.suspend();
    }
  }

  // ---------------------------------------------------------------------
  // Player events / derived UI state
  // ---------------------------------------------------------------------

  private onPlayerEvent(event: PlayerEvent): void {
    const snap: PlaybackSnapshot = event.snapshot;
    if (this.queueIdle && snap.itemId.length > 0 && snap.state !== PlayerState.IDLE) {
      this.queueIdle = false;
    }
    const controller: PlayerController | undefined = this.controller;
    if (event.kind === PlayerEventKind.STATE && controller?.isSourceTransitioning() === true) {
      this.onInlineMotionInvalidated();
    }
    if (event.kind === PlayerEventKind.STATE && snap.state === PlayerState.PLAYING && this.queueRetentionLocal &&
      !this.queueRetentionStarted && controller?.canReportProgress() === true && controller.currentItem?.spec.kind === MediaKind.FD) {
      this.queueRetentionStarted = true;
      this.publishRetainedQueue(controller);
    }
    this.notePlaybackClock(event);
    const embedded: EmbeddedSubtitleSnapshot = snap.embeddedSubtitle;
    const subtitleChanged: boolean = embedded.trackIndex !== this.embeddedSubtitle.trackIndex ||
      embedded.selecting !== this.embeddedSubtitle.selecting ||
      embedded.waitingForText !== this.embeddedSubtitle.waitingForText ||
      embedded.hasTimedText !== this.embeddedSubtitle.hasTimedText ||
      embedded.blocksExternal !== this.embeddedSubtitle.blocksExternal || embedded.cue !== this.embeddedSubtitle.cue;
    if (subtitleChanged) {
      this.embeddedSubtitle = embedded;
    }
    if (this.playlistSize > 0 && this.playlistIndex !== snap.queueIndex) {
      this.playlistIndex = snap.queueIndex;
      if (this.activeSheet === PlayerSheetKind.QUEUE && this.sheetOpen && this.controller !== undefined) {
        this.queuePanelSnapshot = this.controller.playlistSnapshot();
      }
    }
    const previousState: string = this.stateText;
    if (this.stateText !== snap.state) {
      this.stateText = snap.state;
    }
    if (this.avStateText !== snap.avState) {
      this.avStateText = snap.avState;
    }
    if (snap.title.length > 0 && this.titleText !== snap.title) {
      this.titleText = snap.title;
    }
    if (this.sourceText !== snap.sourceLabel) {
      this.sourceText = snap.sourceLabel;
    }
    if (this.livePlayback !== snap.live) {
      this.livePlayback = snap.live;
    }
    if (this.durationMs !== snap.durationMs) {
      this.durationMs = snap.durationMs;
      this.sliderMax = snap.durationMs > 0 ? snap.durationMs : 1;
      this.refreshFrameCounter();
    }
    if (this.speedValue !== snap.speed) {
      this.speedValue = snap.speed;
    }
    if (this.videoWidthPx !== snap.videoWidth || this.videoHeightPx !== snap.videoHeight) {
      this.videoWidthPx = snap.videoWidth;
      this.videoHeightPx = snap.videoHeight;
      this.updateVideoFrame();
    }
    this.followVideoOrientation(snap);
    if (snap.itemId.length > 0 && snap.itemId !== this.currentItemId) {
      this.currentItemId = snap.itemId;
      this.seekHoldMs = -1;
      this.closePreviewSource();
      if (this.activeSheet === PlayerSheetKind.BOOKMARK) {
        this.refreshBookmarks();
      }
      this.refreshSkipMarks(snap.itemId);
      this.applyVideoFit(this.savedVideoFit(snap.itemId), false);
    }
    if (this.firstFrame !== snap.firstFrameRendered) {
      this.firstFrame = snap.firstFrameRendered;
    }
    if (this.buffering !== snap.buffering) {
      this.buffering = snap.buffering;
    }
    if (this.surfaceLost !== snap.surfaceLost) {
      this.surfaceLost = snap.surfaceLost;
    }
    this.updateSurfaceInfo(snap);
    this.updateTracks(event, snap);
    this.applyPosition(snap);
    if (event.kind === PlayerEventKind.ERROR && event.error !== undefined &&
      event.error.code !== 5400102) {
      this.concreteError = event.error;
    }
    this.updateError(snap);
    const nextPlaying: boolean = snap.state === PlayerState.PLAYING ||
      snap.state === PlayerState.BUFFERING;
    if (this.playing !== nextPlaying) {
      this.playing = nextPlaying;
    }
    const nextEnded: boolean = snap.state === PlayerState.ENDED;
    if (this.ended !== nextEnded) {
      this.ended = nextEnded;
    }
    this.pgsSeekInFlight = snap.seekInFlight || snap.state === PlayerState.SEEKING;
    if (this.pgsPresenter.selected() !== undefined) {
      this.refreshPgsSubtitle(snap.positionMs);
    }
    this.updateBufferingUi();
    this.updateKeepScreenOn();
    if (event.kind === PlayerEventKind.TIME || event.kind === PlayerEventKind.STATE) {
      this.checkAbLoop(snap);
      this.checkSkipPrompt(snap);
      this.checkSleepDeadline();
      this.refreshFrameCounter();
      this.refreshMediaInfoIfOpen();
    }
    if (event.kind === PlayerEventKind.TIME || event.kind === PlayerEventKind.STATE ||
      event.kind === PlayerEventKind.ENDED || event.kind === PlayerEventKind.SUBTITLE || subtitleChanged) {
      this.refreshSubtitles(snap.positionMs, event.kind !== PlayerEventKind.TIME || subtitleChanged);
    }
    if (this.controller?.canReportProgress() === true) {
      LibraryPlayback.reportProgress(snap,
        event.kind === PlayerEventKind.ENDED || snap.state === PlayerState.PAUSED);
    }
    this.onCompletionEvent(event);

    if (event.kind === PlayerEventKind.FIRST_FRAME) {
      this.log('EVENT first-frame');
      this.showOsd(true);
    } else if (event.kind === PlayerEventKind.ENDED) {
      this.log('EVENT ended');
      this.ended = true;
      this.endLongPressSpeed('ended');
      this.showOsd(true);
      this.cancelOsdHide();
    } else if (event.kind === PlayerEventKind.ERROR) {
      this.log('EVENT error');
    } else if (event.kind === PlayerEventKind.TRACKS) {
      this.log('EVENT tracks count=' + this.tracks.length);
    } else if (event.kind === PlayerEventKind.SURFACE) {
      this.log('EVENT surface');
      this.recomputeSubtitleLayout();
    } else if (event.kind === PlayerEventKind.SPEED) {
      this.log('EVENT speed=' + snap.speed);
    }

    if (snap.state === PlayerState.ERROR && previousState !== PlayerState.ERROR) {
      this.onEnteredError();
    } else if (previousState === PlayerState.ERROR && snap.state !== PlayerState.ERROR) {
      this.restoreVideoFocus();
    }
    if (snap.state === PlayerState.PLAYING && previousState !== PlayerState.PLAYING) {
      this.scheduleOsdHide();
    }
    if (snap.state === PlayerState.PAUSED && previousState !== PlayerState.PAUSED) {
      this.scheduleOsdHide();
    }
    if (snap.state === PlayerState.READY && previousState !== PlayerState.READY) {
      // Keep the session duck baseline in sync with the page's app gain.
      PlaybackSessionService.getInstance().notifyUserVolume(this.appVolume);
      this.applyPendingDefaultSpeed();
    }
  }

  private cancelCompletion(announce: boolean = false): void {
    this.completionGeneration++;
    this.deferredCompletion = undefined;
    this.outroCompletion = undefined;
    if (this.completionTimerId >= 0) {
      clearTimeout(this.completionTimerId);
      this.completionTimerId = -1;
    }
    if (!announce || this.completionSeconds > 0) {
      this.completionCancelled = announce && this.completionSeconds > 0;
    }
    this.completionSeconds = 0;
  }

  private onCompletionEvent(event: PlayerEvent): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || event.snapshot.live) {
      return;
    }
    if (event.kind === PlayerEventKind.STATE &&
      (event.snapshot.state === PlayerState.PLAYING || event.snapshot.state === PlayerState.ERROR)) {
      this.interruptedPlaylistIndex = -1;
      if (this.retryAction?.interrupted === true) {
        this.retryAction = undefined;
      }
      if (event.snapshot.state === PlayerState.ERROR) {
        this.releaseShuffleReservation();
      }
    }
    const errorStage: PlayerErrorStage | undefined = event.error?.stage;
    if (event.kind === PlayerEventKind.ERROR && this.shuffleReservedDirection !== 0 &&
      event.snapshot.itemId === controller.currentItem?.id &&
      (errorStage === PlayerErrorStage.OPEN || errorStage === PlayerErrorStage.PREPARE ||
        errorStage === PlayerErrorStage.PLAY)) {
      this.playlistOpenSequence++;
      this.releaseShuffleReservation();
      if (event.snapshot.state !== PlayerState.ERROR) {
        this.showInterruptedPlaylistSwitch(controller, false, event.error);
      }
    }
    if (event.kind === PlayerEventKind.STATE && event.snapshot.state !== PlayerState.ENDED &&
      this.completionSeconds > 0) {
      this.cancelCompletion();
    }
    if (event.kind === PlayerEventKind.ENDED && controller.engineState !== 'completed') {
      return;
    }
    const item: MediaItem | undefined = this.completionPolicy.completedItem(event, controller.currentItem);
    if (item === undefined) {
      return;
    }
    if (this.abLoop.isActive()) {
      // The final time update may arrive too late to seek back to A.
      this.runAbLoop(true);
      return;
    }
    const outro: OutroCompletion | undefined = this.outroCompletion;
    if (outro !== undefined && outro.item === item && outro.controller === controller &&
      outro.token === this.skipSeekToken && outro.intent === controller.playbackIntent) {
      outro.ended = outro.active();
      return;
    }
    this.dispatchCompletion(controller, item);
  }

  private dispatchCompletion(controller: PlayerController, item: MediaItem): void {
    const entry: MediaEntry | undefined = this.completionEntry(item);
    const playlist: Playlist | undefined = entry === undefined ? undefined : this.completionPlaylist(entry.id);
    const behavior: CompletionBehavior = CompletionPolicy.resolve(entry?.completionBehavior, playlist?.completionBehavior,
      this.settingsRepo.settings.completionBehavior);
    const followsQueue: boolean = behavior === CompletionBehavior.ASK || behavior === CompletionBehavior.NEXT ||
      behavior === CompletionBehavior.REPEAT_PLAYLIST;
    const shuffle: ShuffleNavigation | undefined = followsQueue ?
      controller.shuffleNavigation(1, behavior === CompletionBehavior.REPEAT_PLAYLIST) : undefined;
    const planned: number | ShuffleNavigation = shuffle ??
      CompletionPolicy.nextIndex(behavior, this.directCount > 0 ? this.directIndex : controller.currentIndex,
        this.directCount > 0 ? this.directCount : this.playlistSize);
    const target: number | ShuffleNavigation = followsQueue && this.directCount > 0 &&
      typeof planned === 'number' && planned >= 0 ?
      this.openableDirect(planned, 1, behavior === CompletionBehavior.REPEAT_PLAYLIST) : planned;
    if (behavior !== CompletionBehavior.REPEAT_ITEM && behavior !== CompletionBehavior.EXIT &&
      (typeof target === 'number' ? target < 0 : target.peek() === undefined)) {
      return;
    }
    this.cancelCompletion();
    const allowed: () => boolean = this.completionAuthorization(controller, item, behavior, entry, playlist);
    const intent: number = controller.playbackIntent;
    const samePlayback = (): boolean =>
      allowed() && controller.currentItem === item && controller.playbackIntent === intent;
    const atEnd = (): boolean => samePlayback() && controller.state === PlayerState.ENDED &&
      controller.engineState === 'completed' && !controller.isSourceTransitioning();
    const next = (): void => {
      if (atEnd() && this.directCount > 0) {
        if (typeof target === 'number') {
          // The target may have become unavailable during the countdown.
          this.openDirectIndex(followsQueue ?
            this.openableDirect(target, 1, behavior === CompletionBehavior.REPEAT_PLAYLIST) : target);
        }
      } else if (atEnd()) {
        this.openPlaylistIndex(target, 0, -1, 0, allowed);
      }
    };
    const apply = (): void => {
      if (!atEnd()) {
        return;
      }
      if (behavior === CompletionBehavior.REPEAT_ITEM) {
        this.repeatCompletedItem(controller, samePlayback);
      } else if (behavior === CompletionBehavior.EXIT) {
        this.exitCompletedItem(atEnd);
      } else if (behavior === CompletionBehavior.ASK) {
        this.tickCompletionCountdown(this.uptimeMs() + COMPLETION_COUNTDOWN_MS, atEnd, next);
      } else {
        next();
      }
    };
    if (this.playlistSwitching) {
      this.deferredCompletion = apply;
    } else {
      apply();
    }
  }

  private completionEntry(item: MediaItem): MediaEntry | undefined {
    const entry: MediaEntry | undefined = LibraryRepository.instance().findEntry(item.id);
    if (entry === undefined || entry.missing) {
      return undefined;
    }
    if (entry.playbackAlias.length > 0) {
      return item.spec.kind === MediaKind.URL && item.spec.stableKey === item.id &&
        parsePlaylistUrl(item.spec.url)?.alias === entry.playbackAlias ? entry : undefined;
    }
    const opened: OpenedPlaybackItem | undefined = this.libraryOpened;
    return item.spec.kind === MediaKind.FD && opened !== undefined && opened.mediaItem === item &&
      opened.file.fd === item.spec.fd && opened.path.length > 0 && opened.path === entry.sandboxPath ?
      entry : undefined;
  }

  private completionPlaylist(itemId: string): Playlist | undefined {
    if (this.completionPlaylistId.length === 0 || this.playlistSize <= 0) {
      return undefined;
    }
    const list: Playlist | undefined = LibraryRepository.instance().findPlaylist(this.completionPlaylistId);
    return list?.itemIds.includes(itemId) === true ? list : undefined;
  }

  private refreshFileCompletion(item: MediaItem | undefined): void {
    const entry: MediaEntry | undefined = item === undefined ? undefined : this.completionEntry(item);
    this.fileCompletionIndex = entry === undefined ? -1 : completionOverrideIndex(entry.completionBehavior);
  }

  private async setFileCompletion(index: number): Promise<void> {
    const controller: PlayerController | undefined = this.controller;
    const item: MediaItem | undefined = controller?.currentItem;
    if (item === undefined || this.fileCompletionSaving || index < 0 || index > COMPLETION_BEHAVIORS.length) {
      return;
    }
    const entry: MediaEntry | undefined = this.completionEntry(item);
    if (entry === undefined) {
      this.refreshFileCompletion(item);
      return;
    }
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const active = (): boolean => this.playerInputActive() && !this.locked && this.sheetOpen &&
      this.activeSheet === PlayerSheetKind.PLAYBACK && this.controller === controller &&
      controller?.currentItem === item && session >= 0 && lock.foregroundSession() === session &&
      this.completionEntry(item) !== undefined;
    if (!active()) {
      return;
    }
    this.cancelCompletion(true);
    this.fileCompletionSaving = true;
    try {
      const saved: boolean = await LibraryRepository.instance().setItemCompletionBehavior(
        entry, index === 0 ? undefined : COMPLETION_BEHAVIORS[index - 1], active);
      if (active()) {
        this.refreshFileCompletion(item);
        if (!saved) {
          this.showToast(this.resourceText($r('app.string.library_save_failed')));
        }
      }
    } finally {
      this.fileCompletionSaving = false;
    }
  }

  private completionScope(controller: PlayerController, item: MediaItem): () => boolean {
    const generation: number = this.completionGeneration;
    const revision: number = controller.playlistRevision;
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const persistentId: string = this.completionPlaylistId;
    return (): boolean => this.playerInputActive() && this.controller === controller && !this.locked &&
      this.activeSheet === PlayerSheetKind.NONE && !this.sleepExpiring && !this.abLoop.isActive() &&
      controller.playlistRevision === revision && persistentId === this.completionPlaylistId &&
      generation === this.completionGeneration &&
      session >= 0 && lock.foregroundSession() === session && consent.networkEpoch() === epoch &&
      (item.spec.kind !== MediaKind.URL || consent.isCurrent(epoch));
  }

  private completionAuthorization(controller: PlayerController, item: MediaItem,
    behavior: CompletionBehavior, entry: MediaEntry | undefined, playlist: Playlist | undefined): () => boolean {
    const active: () => boolean = this.completionScope(controller, item);
    const repo: LibraryRepository = LibraryRepository.instance();
    const fromLibrary: boolean = this.playlistSize > 0 ||
      (this.libraryOpened?.mediaItem === item && !isDirectMediaId(item.id)) ||
      (item.spec.kind === MediaKind.URL && item.spec.stableKey === item.id);
    return (): boolean => {
      if (!active()) {
        return false;
      }
      const latest: MediaEntry | undefined = repo.findEntry(item.id);
      const currentList: Playlist | undefined = entry === undefined ? undefined : this.completionPlaylist(item.id);
      if (currentList?.id !== playlist?.id || currentList?.completionBehavior !== playlist?.completionBehavior ||
        CompletionPolicy.resolve(latest?.completionBehavior, currentList?.completionBehavior,
          this.settingsRepo.settings.completionBehavior) !== behavior) {
        return false;
      }
      if (entry === undefined) {
        return !fromLibrary && (latest === undefined || isDirectMediaId(item.id));
      }
      return latest !== undefined && !latest.missing &&
        latest.sandboxPath === entry.sandboxPath && latest.playbackAlias === entry.playbackAlias &&
        latest.fingerprint === entry.fingerprint && latest.completionBehavior === entry.completionBehavior &&
        (controller.currentItem !== item || this.completionEntry(item) !== undefined);
    };
  }

  private tickCompletionCountdown(deadline: number, active: () => boolean, next: () => void): void {
    this.completionTimerId = -1;
    if (!active()) {
      this.cancelCompletion(true);
      return;
    }
    const remaining: number = deadline - this.uptimeMs();
    this.completionSeconds = Math.max(0, Math.ceil(remaining / 1000));
    if (remaining <= 0) {
      next();
      return;
    }
    this.completionTimerId = setTimeout((): void => {
      this.tickCompletionCountdown(deadline, active, next);
    }, Math.min(1000, remaining));
  }

  private async repeatCompletedItem(controller: PlayerController, active: () => boolean): Promise<void> {
    try {
      const restarted: boolean = await controller.replayVerified(0, 2500, (): boolean => !active(), false);
      if (!restarted && active() && !this.hasError()) {
        this.showToast(this.resourceText($r('app.string.player_completion_repeat_failed')));
      }
    } catch (err) {
      if (active()) {
        this.logError('repeat at completion', err as BusinessError);
        if (!this.hasError()) {
          this.showToast(this.resourceText($r('app.string.player_completion_repeat_failed')));
        }
      }
    }
  }

  private currentPlayerRouteIndex(navigation: Router): number {
    if (this.completionRouteIdentity.length === 0) {
      return -1;
    }
    const top: router.RouterState = navigation.getState();
    const owner: WindowPlaybackOwner | undefined = this.owner;
    if (owner?.inline === true) {
      return top?.name === 'Index' && this.admission?.isCurrent(owner) === true ? top.index : -1;
    }
    const index: number | undefined = this.queryRouterPageInfo()?.index;
    if (top?.name !== 'PlayerPage' || index === undefined || index < 1 || top.index !== index) {
      return -1;
    }
    const indexed: router.RouterState | undefined = navigation.getStateByIndex(index);
    // The indexed stack can still report the outgoing route while a replacement becomes current.
    if (indexed?.index !== index || indexed.name !== top.name ||
      this.playbackRouteIdentity(indexed.params as PlayerRouteParams) !== this.completionRouteIdentity ||
      this.playbackRouteIdentity(navigation.getParams() as PlayerRouteParams) !== this.completionRouteIdentity) {
      return -1;
    }
    return index;
  }

  private exitCompletedItem(active: () => boolean): void {
    if (!active() || this.completionRouteIdentity.length === 0) {
      return;
    }
    try {
      const navigation: Router = this.getUIContext().getRouter();
      const index: number = this.currentPlayerRouteIndex(navigation);
      if (index < 1 || !active()) {
        return;
      }
      if (this.owner?.inline === true) {
        this.closePlayback();
        return;
      }
      if (index > 1) {
        this.goBack(navigation);
        return;
      }
    } catch (err) {
      this.logError('exit at completion', err as BusinessError);
    }
    if (active()) {
      this.showToast(this.resourceText($r('app.string.player_completion_exit_failed')));
    }
  }

  private updateSurfaceInfo(snap: PlaybackSnapshot): void {
    const next: string = 'lease=' + (snap.surfaceLeaseId.length > 0 ? snap.surfaceLeaseId : '-') +
      ' epoch=' + snap.surfaceEpoch + ' bound=' + (snap.surfaceBound ? 'yes' : 'no');
    if (this.surfaceInfo !== next) {
      this.surfaceInfo = next;
    }
  }

  private updateTracks(event: PlayerEvent, snap: PlaybackSnapshot): void {
    const changed: boolean = event.kind === PlayerEventKind.TRACKS ||
      this.tracks.length !== snap.tracks.length ||
      (snap.state === PlayerState.READY && this.tracks.length === 0);
    if (changed) {
      this.tracks = snap.tracks.slice();
      this.refreshFrameInfo();
      this.refreshMediaInfoIfOpen();
    }
  }

  private effectivePlaybackError(snap: PlaybackSnapshot): PlaybackError | undefined {
    // An open can report a concrete source error followed by a generic prepare failure.
    return snap.error?.code === 5400102 ? this.concreteError ?? snap.error : snap.error;
  }

  private updateRetryAction(error: PlaybackError | undefined, interrupted: boolean = false): void {
    const controller: PlayerController | undefined = this.controller;
    const item: MediaItem | undefined = controller?.currentItem;
    const recoverable: boolean = error?.category === ErrorCategory.RETRY && error.retryable;
    if (controller === undefined || item === undefined || this.completionRouteIdentity.length === 0 ||
      (!recoverable && !(interrupted && error === undefined))) {
      this.retryAction = undefined;
      return;
    }
    const index: number = interrupted ? this.interruptedPlaylistIndex :
      (this.playlistSize > 0 ? controller.currentIndex : -1);
    if ((interrupted || this.playlistSize > 0) && (index < 0 || controller.playlistIdAt(index) !== item.id)) {
      this.retryAction = undefined;
      return;
    }
    const latest: PlaybackRetryAction | undefined = this.retryAction;
    const revision: number = controller.playlistRevision;
    if (latest?.controller !== controller || latest.item !== item || latest.queueIndex !== index ||
      latest.queueRevision !== revision || latest.interrupted !== interrupted || latest.error !== error) {
      this.retryAction = new PlaybackRetryAction(controller, item, index, revision, interrupted, error);
    }
  }

  private updateError(snap: PlaybackSnapshot): void {
    if (snap.state === PlayerState.ERROR) {
      const shown: PlaybackError | undefined = this.effectivePlaybackError(snap);
      this.updateRetryAction(shown);
      if (shown !== undefined) {
        const reason: Resource | undefined = this.userErrorResource(shown.userMessageKey);
        const nextText: string = reason === undefined ? '' : this.resourceText(reason);
        const nextDetail: string = this.resourceText(this.retryAction !== undefined ? $r('app.string.player_error_hint_retry') :
          $r('app.string.player_error_hint_check_source'));
        if (this.errorText !== nextText) {
          this.errorText = nextText;
        }
        if (this.errorDetail !== nextDetail) {
          this.errorDetail = nextDetail;
        }
      } else {
        this.errorText = '';
        this.errorDetail = this.resourceText($r('app.string.player_error_hint_check_source'));
      }
    } else {
      this.concreteError = undefined;
      if (this.interruptedPlaylistIndex < 0 || this.retryAction?.interrupted !== true) {
        this.retryAction = undefined;
      }
      if (this.errorText.length > 0 || this.errorDetail.length > 0) {
        this.errorText = '';
        this.errorDetail = '';
      }
    }
  }

  private userErrorResource(key: string): Resource | undefined {
    if (this.livePlayback && (key === 'player.error.unsupported' || key === 'player.error.format')) {
      return $r('app.string.player_flv_unsupported');
    }
    switch (key) {
      case 'player.error.surface':
        return $r('app.string.player_error_surface');
      case 'player.error.permission':
        return $r('app.string.player_error_permission');
      case 'player.error.badParameter':
        return $r('app.string.player_error_bad_parameter');
      case 'player.error.unsupported':
        return $r('app.string.player_error_unsupported');
      case 'player.error.memory':
        return $r('app.string.player_error_memory');
      case 'player.error.state':
        return $r('app.string.player_error_state');
      case 'player.error.io':
        return $r('app.string.player_error_io');
      case 'player.error.timeout':
        return $r('app.string.player_error_timeout');
      case 'player.error.service':
        return $r('app.string.player_error_service');
      case 'player.error.format':
        return $r('app.string.player_error_format');
      case 'player.error.audioInterrupt':
        return $r('app.string.player_error_audio_interrupt');
      case 'player.error.seekMode':
        return $r('app.string.player_error_seek_mode');
      case 'player.error.retryLater':
        return $r('app.string.player_error_stream_changed');
      case 'player.error.dns':
        return $r('app.string.player_error_dns');
      case 'player.error.network':
        return $r('app.string.player_error_network');
      case 'player.error.networkPermission':
        return $r('app.string.player_error_network_permission');
      case 'player.error.serverRejected':
        return $r('app.string.player_error_server_rejected');
      case 'player.error.notFound':
        return $r('app.string.player_error_not_found');
      case 'player.error.certificate':
        return $r('app.string.player_error_certificate');
      case 'player.error.requestUnsupported':
        return $r('app.string.player_error_request_unsupported');
      case 'player.error.cleartext':
        return $r('app.string.player_error_cleartext');
      default:
        return undefined;
    }
  }

  private onEnteredError(): void {
    this.log('STATE error: show opaque error card');
    this.cancelSliderSeek();
    this.dismissQueuePanel();
    this.endLongPressSpeed('error');
    this.cancelHudHide();
    this.hudVisible = false;
    this.hudOpacity = 0;
    this.sheetOpen = false;
    this.activeSheet = PlayerSheetKind.NONE;
    this.sheetInputFocused = false;
    this.sheetOffset = 1000;
    this.sheetScrimOpacity = 0;
    this.locked = false;
    this.osdInteractive = false;
    this.osdOpacity = 0;
    this.osdOffset = 4;
    this.osdHideFinish = undefined;
    this.recomputeSubtitleLayout();
  }

  private updateBufferingUi(): void {
    const eligible: boolean = this.buffering && this.firstFrame && !this.hasError() &&
      !this.surfaceLost;
    if (!eligible) {
      if (this.bufferingTimerId >= 0) {
        clearTimeout(this.bufferingTimerId);
        this.bufferingTimerId = -1;
      }
      if (this.bufferingUi) {
        this.bufferingUi = false;
      }
      return;
    }
    if (this.bufferingUi || this.bufferingTimerId >= 0) {
      return;
    }
    this.bufferingTimerId = setTimeout((): void => {
      this.bufferingTimerId = -1;
      if (this.buffering && this.firstFrame && !this.hasError() && !this.surfaceLost) {
        this.bufferingUi = true;
      }
    }, PlayerTiming.BUFFERING_SPINNER_DELAY_MS);
  }

  private hasError(): boolean {
    return this.stateText === PlayerState.ERROR || this.interruptedPlaylistIndex >= 0 || this.launchError.length > 0;
  }

  private initialLoadingVisible(): boolean {
    if (this.hasError() || this.surfaceLost || this.firstFrame) {
      return false;
    }
    const state: string = this.stateText;
    return (state === PlayerState.IDLE && (!this.queueIdle || this.playlistSwitching)) ||
      state === PlayerState.PREPARING || state === PlayerState.BUFFERING || state === PlayerState.SEEKING ||
      (!this.inlineSurfaceUnavailable &&
        (state === PlayerState.READY || (state === PlayerState.PAUSED && !this.playbackClockAdvanced)));
  }

  private notePlaybackClock(event: PlayerEvent): void {
    const snap: PlaybackSnapshot = event.snapshot;
    if (snap.state === PlayerState.IDLE || snap.state === PlayerState.PREPARING || snap.state === PlayerState.RELEASING) {
      this.playbackClockAdvanced = false;
    } else if (event.kind === PlayerEventKind.TIME && event.message.startsWith('position=') &&
      snap.avState === 'playing' && !snap.seekInFlight && Number.isFinite(snap.positionMs) && snap.positionMs > 0) {
      this.playbackClockAdvanced = true;
    }
  }

  private motionMs(duration: number): number {
    return this.useReducedMotion() ? 0 : duration;
  }

  private useReducedMotion(): boolean {
    return this.performanceTier === PerformanceTier.LOW || this.prefersReducedMotion();
  }

  private prefersReducedMotion(): boolean {
    if (this.settingsRepo.settings.reduceMotion) {
      return true;
    }
    if (deviceInfo.sdkApiVersion < 23) {
      return false;
    }
    try {
      return accessibility.isAnimationReduceEnabledSync();
    } catch (err) {
      return false;
    }
  }

  private screenReaderOpen(): boolean {
    try {
      return accessibility.isScreenReaderOpenSync();
    } catch (err) {
      return false;
    }
  }

  // ---------------------------------------------------------------------
  // OSD / HUD / toast timing
  // ---------------------------------------------------------------------

  private showOsd(interactive: boolean): void {
    this.cancelOsdHide();
    this.osdHideFinish = undefined;
    if (this.locked || this.activeSheet !== PlayerSheetKind.NONE) {
      this.osdInteractive = false;
      this.osdOpacity = 0;
      this.osdOffset = 4;
      return;
    }
    if (interactive) {
      this.osdInteractive = true;
    }
    animateTo({
      duration: this.motionMs(PlayerMotion.OSD_SHOW_MS),
      curve: curves.cubicBezierCurve(0.2, 0, 0, 1)
    }, (): void => {
      this.osdOpacity = 1;
      this.osdOffset = 0;
    });
    this.recomputeSubtitleLayout();
    this.scheduleOsdHide();
  }

  private hideOsd(force: boolean): void {
    this.cancelOsdHide();
    if (!force && (this.locked || this.hasError() || this.ended ||
      this.activeSheet !== PlayerSheetKind.NONE || this.dragging || this.hudVisible ||
      this.osdHasActiveFocus())) {
      return;
    }
    this.osdInteractive = false;
    if (this.osdOpacity <= 0.05) {
      return;
    }
    const finish = (): void => {
      if (this.osdHideFinish === finish && !this.disposed) {
        this.osdHideFinish = undefined;
        this.recomputeSubtitleLayout();
      }
    };
    this.osdHideFinish = finish;
    animateTo({
      duration: this.motionMs(PlayerMotion.OSD_HIDE_MS),
      curve: curves.cubicBezierCurve(0.4, 0, 1, 1),
      onFinish: finish
    }, (): void => {
      this.osdOpacity = 0;
      this.osdOffset = 4;
    });
    this.recomputeSubtitleLayout();
  }

  private toggleOsd(): void {
    if (this.osdInteractive && this.osdOpacity > 0.5) {
      this.log('OSD hide by single-tap');
      this.hideOsd(true);
    } else {
      this.log('OSD show by single-tap');
      this.showOsd(true);
    }
  }

  private scheduleOsdHide(): void {
    this.cancelOsdHide();
    if (!this.osdInteractive || this.locked || this.hasError() || this.ended ||
      this.activeSheet !== PlayerSheetKind.NONE || this.dragging || this.hudVisible ||
      this.osdHasActiveFocus() || this.screenReaderOpen()) {
      return;
    }
    const delay: number = this.playing ? PlayerTiming.OSD_HIDE_WHILE_PLAYING_MS :
      PlayerTiming.OSD_HIDE_WHILE_PAUSED_MS;
    this.osdTimerId = setTimeout((): void => {
      this.osdTimerId = -1;
      this.hideOsd(false);
    }, delay);
  }

  private osdHasActiveFocus(): boolean {
    return this.osdHasFocus && this.getUIContext().getFocusController().isActive();
  }

  private cancelOsdHide(): void {
    if (this.osdTimerId >= 0) {
      clearTimeout(this.osdTimerId);
      this.osdTimerId = -1;
    }
  }

  private showHud(kind: PlayerHudKind, title: string, value: string, detail: string,
    progress: number): void {
    this.cancelHudHide();
    this.cancelOsdHide();
    this.hudKind = kind;
    this.hudTitle = title;
    this.hudValue = value;
    this.hudDetail = detail;
    this.hudProgress = clamp(progress, 0, 1);
    if (!this.hudVisible) {
      this.hudVisible = true;
      this.hudOpacity = 0;
      animateTo({
        duration: this.motionMs(PlayerMotion.HUD_IN_MS),
        curve: curves.cubicBezierCurve(0.2, 0, 0, 1)
      }, (): void => {
        this.hudOpacity = 1;
      });
    } else {
      this.hudOpacity = 1;
    }
  }

  private hideHud(delayMs: number): void {
    this.cancelHudHide();
    this.hudTimerId = setTimeout((): void => {
      this.hudTimerId = -1;
      animateTo({
        duration: this.motionMs(PlayerMotion.HUD_OUT_MS),
        curve: curves.cubicBezierCurve(0.4, 0, 1, 1)
      }, (): void => {
        this.hudOpacity = 0;
      });
      setTimeout((): void => {
        if (this.disposed || this.hudOpacity > 0.01) {
          return;
        }
        this.hudVisible = false;
        this.hudKind = PlayerHudKind.NONE;
        this.scheduleOsdHide();
      }, this.motionMs(PlayerMotion.HUD_OUT_MS) + 20);
    }, delayMs);
  }

  private cancelHudHide(): void {
    if (this.hudTimerId >= 0) {
      clearTimeout(this.hudTimerId);
      this.hudTimerId = -1;
    }
  }

  private showToast(text: string): void {
    this.toastText = text;
    this.toastVisible = true;
    if (this.toastTimerId >= 0) {
      clearTimeout(this.toastTimerId);
    }
    this.toastTimerId = setTimeout((): void => {
      this.toastTimerId = -1;
      this.toastVisible = false;
      this.toastText = '';
    }, PlayerTiming.TOAST_MS);
    // Toast text may include a user-selected file name; log only its size.
    this.log('TOAST len=' + text.length);
  }

  // ---------------------------------------------------------------------
  // F10a: A-B loop / frame step / chapters / sleep timer / media info
  // ---------------------------------------------------------------------

  private syncAbState(): void {
    this.abAMs = this.abLoop.aMs;
    this.abBMs = this.abLoop.bMs;
  }

  private abStatusText(): Resource {
    // Read @State mirrors, not the non-observable AbLoopState object, so the
    // sheet refreshes immediately after set A / set B / clear.
    if (this.abAMs < 0) {
      return $r('app.string.player_ab_status_empty');
    }
    if (this.abBMs <= this.abAMs) {
      return $r('app.string.player_ab_status_start', this.abTime(this.abAMs));
    }
    return $r('app.string.player_ab_status_active', this.abTime(this.abAMs), this.abTime(this.abBMs));
  }

  private abTime(positionMs: number): string {
    return formatTime(positionMs) + '.' + Math.floor(positionMs / 100) % 10;
  }

  private canUseAb(): boolean {
    return this.durationMs > 0 && this.stateText !== PlayerState.ERROR &&
      this.stateText !== PlayerState.IDLE && this.stateText !== PlayerState.PREPARING;
  }

  private setAbA(): void {
    if (!this.canUseAb()) {
      this.showToast(this.resourceText($r('app.string.player_ab_unavailable')));
      this.log('AB set-A rejected: source not seekable');
      return;
    }
    const error: string = this.abLoop.setA(this.dragging ? this.dragPreviewMs : this.positionMs, this.durationMs);
    if (error.length > 0) {
      this.showToast(this.resourceText($r('app.string.player_ab_unavailable')));
      return;
    }
    this.abLoopRevision++;
    this.syncAbState();
    this.log('AB set A=' + this.abLoop.aMs + 'ms b=' + this.abLoop.bMs);
    this.playHaptic(PlayerHapticCue.CONFIRM);
    this.showToast(this.resourceText($r('app.string.player_ab_saved_start'), this.abTime(this.abLoop.aMs)));
  }

  private setAbB(): void {
    if (!this.canUseAb()) {
      this.showToast(this.resourceText($r('app.string.player_ab_unavailable')));
      this.log('AB set-B rejected: source not seekable');
      return;
    }
    const error: string = this.abLoop.setB(this.dragging ? this.dragPreviewMs : this.positionMs, this.durationMs);
    if (error.length > 0) {
      const feedback: string = this.abLoop.hasA() ?
        this.resourceText($r('app.string.player_ab_gap'), String(AbLoopState.MIN_GAP_MS / 1000)) :
        this.resourceText($r('app.string.player_ab_start_required'));
      this.showToast(feedback);
      this.log('AB set-B rejected: ' + error);
      return;
    }
    this.abLoopRevision++;
    this.syncAbState();
    this.log('AB set B=' + this.abLoop.bMs + 'ms a=' + this.abLoop.aMs);
    this.playHaptic(PlayerHapticCue.CONFIRM);
    this.showToast(this.resourceText($r('app.string.player_ab_saved_end'), this.abTime(this.abLoop.bMs)));
  }

  private clearAb(silent: boolean = false): void {
    const had: boolean = this.abLoop.hasA();
    this.abLoop.clear();
    this.abLoopRevision++;
    this.syncAbState();
    if (had) {
      this.log('AB cleared');
      if (!silent) {
        this.showToast(this.resourceText($r('app.string.player_ab_cleared')));
      }
    }
  }

  private checkAbLoop(snap: PlaybackSnapshot): void {
    if (snap.state === PlayerState.PLAYING && !snap.seekInFlight && this.abLoop.shouldLoop(snap.positionMs)) {
      this.runAbLoop(false);
    }
  }

  private runAbLoop(fromEnded: boolean): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.abSeekInFlight || this.seekInFlight || this.dragging ||
      !this.abLoop.isActive()) {
      return;
    }
    this.abSeekInFlight = true;
    const revision: number = this.abLoopRevision;
    const itemId: string = this.currentItemId;
    const cancelled = (): boolean => this.disposed || this.controller !== controller ||
      this.currentItemId !== itemId || revision !== this.abLoopRevision;
    const target: number = this.abLoop.aMs;
    this.log('AB seek target=' + target + 'ms ended=' + fromEnded);
    const result: Promise<boolean> = fromEnded ? controller.replayVerified(target, 2500, cancelled, false) :
      controller.seekVerified(target, 2500, cancelled, false);
    result.then((confirmed: boolean): void => {
      this.abSeekInFlight = false;
      if (cancelled()) {
        return;
      }
      if (!confirmed) {
        this.clearAb(true);
        this.showToast('定位失败');
      } else if (!fromEnded && controller.state === PlayerState.ENDED) {
        this.runAbLoop(true);
      }
    }).catch((err: BusinessError) => {
      this.abSeekInFlight = false;
      if (!cancelled()) {
        this.logError('AB seek failed', err);
        this.clearAb(true);
        this.showToast('定位失败');
      }
    });
  }

  private refreshFrameInfo(): void {
    const info: FrameStepInfo = frameStepInfo(this.tracks);
    this.frameInfoLabel = info.label;
    this.refreshFrameCounter();
  }

  private refreshFrameCounter(): void {
    const info: FrameStepInfo = frameStepInfo(this.tracks);
    if (this.stateText === PlayerState.PAUSED && this.durationMs > 0) {
      const frame: number = frameNumberAt(this.positionMs, info.stepMs);
      this.frameCounterLabel = '≈ 第 ' + frame + ' 帧 · ' + info.label;
    } else {
      this.frameCounterLabel = info.label;
    }
  }

  private canFrameStep(): boolean {
    return this.stateText === PlayerState.PAUSED && this.durationMs > 0 && !this.hasError();
  }

  private frameStepHint(): string {
    if (this.stateText === PlayerState.SEEKING || this.frameSeekInFlight) {
      return '定位中… · 系统 seek 最近帧，帧号为估算';
    }
    if (this.canFrameStep()) {
      return '暂停中可用 · 系统 seek 最近帧，帧号为估算';
    }
    if (this.stateText === PlayerState.PLAYING || this.stateText === PlayerState.BUFFERING) {
      return '请先暂停再逐帧';
    }
    return '当前源不支持逐帧';
  }

  /**
   * P-08: paused-only ±1 frame via SEEK_CLOSEST. AVPlayer has no frame-exact
   * API; the step is an estimate from the track frame_rate (30fps fallback),
   * so the UI always shows "≈". Seeks are single-flight: a new step is
   * ignored while the previous seek is SEEKING or awaiting seekDone.
   */
  private frameStep(direction: number): void {
    if (this.stateText === PlayerState.SEEKING || this.frameSeekInFlight) {
      this.showToast('逐帧定位中，请稍候');
      return;
    }
    if (!this.canFrameStep()) {
      this.showToast(this.stateText === PlayerState.PLAYING ? '请先暂停再逐帧' :
        '当前源不支持逐帧');
      return;
    }
    const now: number = Date.now();
    if (now - this.lastFrameStepAtMs < 120) {
      return;
    }
    this.lastFrameStepAtMs = now;
    const info: FrameStepInfo = frameStepInfo(this.tracks);
    const target: number = clamp(this.positionMs + direction * info.stepMs, 0, this.durationMs);
    this.frameSeekInFlight = true;
    this.log('FRAME step dir=' + direction + ' fps=' + info.fps + ' fromTrack=' +
      info.fromTrack + ' stepMs=' + Math.round(info.stepMs) + ' target=' +
      Math.round(target) + ' approximate=true');
    this.seekTo(target, 'frame-step').then((): void => {
      this.frameSeekInFlight = false;
      if (!this.disposed) {
        this.refreshFrameCounter();
      }
    });
  }

  private resetChapterStateFor(item: MediaItem): number {
    const generation: number = ++this.chapterGeneration;
    this.chapterParsed = false;
    this.chapterLoading = true;
    this.chapterList = [];
    this.chapterInfoText = '正在解析章节…';
    if (item.spec.kind === MediaKind.URL) {
      this.chapterParsed = true;
      this.chapterLoading = false;
      this.chapterInfoText = chapterSupport(item.spec, this.durationMs).reason;
      this.log('CHAPTER skipped remote source');
    }
    return generation;
  }

  private startChapterLoadForItem(item: MediaItem): void {
    const generation: number = this.resetChapterStateFor(item);
    if (item.spec.kind === MediaKind.RAWFILE) {
      this.loadChaptersForRawfile(item.spec.rawfileName, generation);
    } else if (item.spec.kind === MediaKind.FD && !this.chapterParsed) {
      // fd sources are parsed before openItem() to keep the shared file
      // pointer safe; see openLibraryRequest().
      this.chapterParsed = true;
      this.chapterLoading = false;
      this.chapterInfoText = chapterSupport(item.spec, this.durationMs).reason;
    }
  }

  private async loadChaptersForRawfile(rawfileName: string, generation: number): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) {
      this.failChapterLoad(generation, '章节解析不可用');
      return;
    }
    try {
      // Packaged rawfiles are small; reading the content avoids HAP fd
      // seek/offset differences and keeps parsing deterministic.
      const content: Uint8Array = await context.resourceManager.getRawFileContent(rawfileName);
      this.log('CHAPTER rawfile=' + rawfileName + ' bytes=' + content.length);
      const source: MemoryChapterSource = new MemoryChapterSource(content);
      const result: ChapterParseResult =
        await parseChaptersFromSource(source, this.durationMs > 0 ? this.durationMs : 0);
      this.applyChapterResult(result, generation);
    } catch (err) {
      this.failChapterLoad(generation, '章节解析失败，已降级');
    }
  }

  /** Reads while the page exclusively owns the fd. */
  private async readChaptersForFd(fd: number, size: number,
    durationHintMs: number = 0): Promise<ChapterParseResult | undefined> {
    try {
      const source: FdChapterSource = new FdChapterSource(fd, 0, size);
      return await parseChaptersFromSource(source, durationHintMs);
    } catch (err) {
      return undefined;
    } finally {
      try {
        fs.lseek(fd, 0, fs.WhenceType.SEEK_SET);
      } catch (err) {
        this.log('CHAPTER fd rewind failed');
      }
    }
  }

  private async loadChaptersForFd(fd: number, size: number, generation: number,
    active: () => boolean): Promise<void> {
    const result: ChapterParseResult | undefined = await this.readChaptersForFd(fd, size, Math.max(0, this.durationMs));
    if (!active()) {
      return;
    }
    if (result === undefined) {
      this.failChapterLoad(generation, '章节解析失败，已降级');
    } else {
      this.applyChapterResult(result, generation);
    }
  }

  private applyChapterResult(result: ChapterParseResult, generation: number): void {
    if (this.disposed || generation !== this.chapterGeneration) {
      return;
    }
    this.chapterParsed = true;
    this.chapterLoading = false;
    this.chapterList = result.chapters.slice();
    this.chapterInfoText = result.supported ?
      '已解析 ' + result.chapters.length + ' 个章节' : result.reason;
    this.log('CHAPTER parsed container=' + result.container + ' count=' +
      result.chapters.length + ' reason=' + result.reason + ' debug=' + result.debug);
  }

  private failChapterLoad(generation: number, reason: string): void {
    if (this.disposed || generation !== this.chapterGeneration) {
      return;
    }
    this.chapterParsed = true;
    this.chapterLoading = false;
    this.chapterList = [];
    this.chapterInfoText = reason;
    this.log('CHAPTER failed reason=' + reason);
  }

  private currentChapterIndex(): number {
    if (this.chapterList.length === 0) {
      return -1;
    }
    let index: number = 0;
    for (let i = 0; i < this.chapterList.length; i++) {
      if (this.positionMs >= this.chapterList[i].startMs) {
        index = i;
      } else {
        break;
      }
    }
    return index;
  }

  private chapterJump(delta: number): void {
    if (this.chapterList.length === 0) {
      this.showToast(this.chapterInfoText);
      return;
    }
    const current: number = this.currentChapterIndex();
    let target: number = current + delta;
    if (target < 0) {
      target = 0;
    }
    if (target >= this.chapterList.length) {
      target = this.chapterList.length - 1;
    }
    const chapter: ChapterInfo = this.chapterList[target];
    this.log('ACTION chapter jump index=' + target + ' delta=' + delta +
      ' start=' + chapter.startMs);
    this.seekTo(chapter.startMs, 'chapter');
  }

  private chapterJumpTo(index: number): void {
    if (index < 0 || index >= this.chapterList.length) {
      return;
    }
    const chapter: ChapterInfo = this.chapterList[index];
    this.log('ACTION chapter select index=' + index + ' start=' + chapter.startMs);
    this.seekTo(chapter.startMs, 'chapter');
  }

  private showChapterInfo(): void {
    if (this.chapterList.length > 0) {
      this.showToast('已解析 ' + this.chapterList.length + ' 个章节，可在下方点选');
      return;
    }
    this.log('CHAPTER probe loading=' + this.chapterLoading + ' status=' + this.chapterInfoText);
    this.showToast(this.chapterInfoText);
  }

  private uptimeMs(): number {
    try {
      return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false);
    } catch (err) {
      return Date.now();
    }
  }

  private sleepActive(): boolean {
    return this.sleepTimer.isActive();
  }

  private sleepRemainingLabel(): string {
    if (this.sleepRemainingSec < 0) {
      return '--:--';
    }
    return formatCountdown(this.sleepRemainingSec * 1000);
  }

  private startSleepTimer(minutes: number, source: string): void {
    if (!(minutes >= SLEEP_MIN_MINUTES) || minutes > SLEEP_MAX_MINUTES) {
      this.showSleepRangeError();
      return;
    }
    this.stopSleepFade(true);
    this.sleepTimer.start(minutes, this.uptimeMs());
    this.sleepActiveFlag = true;
    this.sleepWarn60 = false;
    this.sleepWarn10 = false;
    this.sleepRemainingSec = Math.ceil(this.sleepTimer.remainingMs(this.uptimeMs()) / 1000);
    this.startSleepTick();
    this.log('SLEEP start minutes=' + minutes + ' source=' + source + ' deadlineUptimeMs=' +
      Math.round(this.sleepTimer.deadlineUptimeMs));
    this.showToast(this.resourceText($r('app.string.player_sleep_started'), Math.round(minutes)));
  }

  private startSleepTimerFromInput(): void {
    const text: string = this.sleepCustomText.trim();
    if (text.length === 0) {
      this.showToast(this.resourceText($r('app.string.player_sleep_input_empty')));
      return;
    }
    const minutes: number = Number(text);
    if (!Number.isFinite(minutes) || minutes <= 0) {
      this.showSleepRangeError();
      return;
    }
    this.startSleepTimer(Math.round(minutes), 'custom');
  }

  private showSleepRangeError(): void {
    this.showToast(this.resourceText($r('app.string.player_sleep_input_range'), SLEEP_MIN_MINUTES, SLEEP_MAX_MINUTES));
  }

  private cancelSleepTimer(reason: string, notify: boolean): void {
    const wasActive: boolean = this.sleepTimer.isActive() || this.sleepExpiring;
    this.stopSleepTick();
    this.stopSleepFade(true);
    this.sleepTimer.cancel();
    this.sleepActiveFlag = false;
    this.sleepRemainingSec = -1;
    this.sleepWarn60 = false;
    this.sleepWarn10 = false;
    if (wasActive) {
      this.log('SLEEP cancel reason=' + reason);
      if (notify) {
        this.showToast(this.resourceText($r('app.string.player_sleep_cancelled')));
      }
    }
  }

  private startSleepTick(): void {
    this.stopSleepTick();
    this.sleepTickTimerId = setInterval((): void => {
      this.tickSleepTimer();
    }, 1000);
  }

  private stopSleepTick(): void {
    if (this.sleepTickTimerId >= 0) {
      clearInterval(this.sleepTickTimerId);
      this.sleepTickTimerId = -1;
    }
  }

  private resumeSleepTick(): void {
    if (!this.disposed && this.sleepTimer.isActive()) {
      this.startSleepTick();
    }
  }

  private tickSleepTimer(): void {
    if (!this.sleepTimer.isActive()) {
      this.stopSleepTick();
      return;
    }
    const remaining: number = this.sleepTimer.remainingMs(this.uptimeMs());
    const seconds: number = Math.ceil(remaining / 1000);
    this.sleepRemainingSec = seconds;
    if (seconds <= 0) {
      this.expireSleepTimer();
      return;
    }
    if (!this.sleepWarn60 && seconds <= 60 && seconds > 10) {
      this.sleepWarn60 = true;
      this.showToast(this.resourceText($r('app.string.player_sleep_minute_warning')));
    }
    if (!this.sleepWarn10 && seconds <= 10) {
      this.sleepWarn10 = true;
      this.showToast(this.resourceText($r('app.string.player_sleep_seconds_warning'), seconds));
    }
  }

  /** Background timer throttling/catch-up: called on TIME events and page show. */
  private checkSleepDeadline(): void {
    if (!this.sleepTimer.isActive() || this.sleepExpiring) {
      return;
    }
    if (this.sleepTimer.remainingMs(this.uptimeMs()) <= 0) {
      this.expireSleepTimer();
    }
  }

  private expireSleepTimer(): void {
    if (!this.sleepTimer.isActive() || this.sleepExpiring) {
      return;
    }
    this.sleepExpiring = true;
    this.stopSleepTick();
    this.sleepTimer.cancel();
    this.sleepActiveFlag = false;
    this.sleepRemainingSec = 0;
    this.sleepFadeStartVolume = this.appVolume;
    this.log('SLEEP expired -> fade 3s then pause volume=' +
      this.sleepFadeStartVolume.toFixed(2));
    let step: number = 0;
    const totalSteps: number = 30;
    this.sleepFadeTimerId = setInterval((): void => {
      step++;
      const controller: PlayerController | undefined = this.controller;
      if (controller !== undefined) {
        controller.setVolume(this.sleepFadeStartVolume * Math.max(0, 1 - step / totalSteps));
      }
      if (step >= totalSteps) {
        if (this.sleepFadeTimerId >= 0) {
          clearInterval(this.sleepFadeTimerId);
          this.sleepFadeTimerId = -1;
        }
        const done: PlayerController | undefined = this.controller;
        if (done !== undefined) {
          done.pause().catch((err: BusinessError) => {
            this.logError('sleep pause failed', err);
          });
          done.setVolume(this.sleepFadeStartVolume);
          PlaybackSessionService.getInstance().notifyUserVolume(this.sleepFadeStartVolume);
        }
        this.sleepExpiring = false;
        this.sleepRemainingSec = -1;
        this.log('SLEEP paused volumeRestored=' + this.sleepFadeStartVolume.toFixed(2));
        this.showToast(this.resourceText($r('app.string.player_sleep_expired')));
      }
    }, 100);
  }

  private stopSleepFade(restore: boolean): void {
    if (this.sleepFadeTimerId >= 0) {
      clearInterval(this.sleepFadeTimerId);
      this.sleepFadeTimerId = -1;
    }
    if (restore && this.sleepExpiring) {
      const controller: PlayerController | undefined = this.controller;
      if (controller !== undefined) {
        controller.setVolume(this.sleepFadeStartVolume);
      }
      PlaybackSessionService.getInstance().notifyUserVolume(this.sleepFadeStartVolume);
    }
    this.sleepExpiring = false;
  }

  private refreshMediaInfoIfOpen(): void {
    if (this.activeSheet !== PlayerSheetKind.MEDIA_INFO) {
      return;
    }
    const now: number = Date.now();
    if (now - this.lastMediaInfoRefreshAt < 1000) {
      return;
    }
    this.lastMediaInfoRefreshAt = now;
    this.refreshMediaInfo();
  }

  private refreshMediaInfo(): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined) {
      this.mediaInfoRows = [];
      return;
    }
    const snapshot: PlaybackSnapshot = controller.snapshot();
    const item: MediaItem | undefined = controller.currentItem;
    const spec: MediaSpec | undefined = item !== undefined ? item.spec : undefined;
    const title: string = item !== undefined ? item.title : this.titleText;
    const external: string = this.subtitlePrimaryLabel.length > 0 ? this.subtitlePrimaryLabel : '';
    const resources = getContext(this).resourceManager;
    this.mediaInfoRows = buildMediaInfoRows(new MediaInfoInput(snapshot, spec, title, external),
      (name: string, fallback: string, ...args: Array<string | number>): string => {
        try {
          return resources.getStringByNameSync(name, ...args);
        } catch (err) {
          return fallback;
        }
      });
  }

  private openMediaInfo(): void {
    this.lastMediaInfoRefreshAt = 0;
    this.refreshMediaInfo();
    this.openSheet(PlayerSheetKind.MEDIA_INFO);
    this.log('MEDIA-INFO open rows=' + this.mediaInfoRows.length);
  }

  private mediaInfoText(): string {
    const lines: string[] = [];
    for (let i = 0; i < this.mediaInfoRows.length; i++) {
      const row: MediaInfoRow = this.mediaInfoRows[i];
      const line: string = this.resourceText($r('app.string.player_media_info_row'), row.label, row.value);
      lines.push(line.length > 0 ? line : row.label + '：' + row.value);
    }
    return lines.join('\n');
  }

  private copyMediaInfo(): void {
    if (this.mediaInfoCopyBusy || this.mediaInfoRows.length === 0) {
      return;
    }
    this.mediaInfoCopyBusy = true;
    const text: string = this.mediaInfoText();
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
      pasteboard.getSystemPasteboard().setData(data).then((): void => {
        this.mediaInfoCopyBusy = false;
        this.showToast(this.resourceText($r('app.string.player_media_info_copied')));
        this.log('MEDIA-INFO copied chars=' + text.length);
      }).catch((err: BusinessError) => {
        this.mediaInfoCopyBusy = false;
        this.logError('media info copy failed', err);
        this.showToast(this.resourceText($r('app.string.player_media_info_copy_failed')));
      });
    } catch (err) {
      this.mediaInfoCopyBusy = false;
      this.log('media info copy unavailable');
      this.showToast(this.resourceText($r('app.string.player_media_info_copy_failed')));
    }
  }

  // ---------------------------------------------------------------------
  // Sheet panel
  // ---------------------------------------------------------------------

  private openSheet(kind: PlayerSheetKind): void {
    this.hideSkipPrompt();
    this.hideSkipUndo();
    this.skipSeekToken++;
    if (this.locked || this.hasError()) {
      return;
    }
    if (kind === PlayerSheetKind.PLAYBACK) {
      const controller: PlayerController | undefined = this.controller;
      const item: MediaItem | undefined =
        controller !== undefined ? controller.currentItem : undefined;
      this.refreshFileCompletion(item);
      if (item !== undefined && !this.chapterParsed && !this.chapterLoading) {
        this.startChapterLoadForItem(item);
      }
    }
    this.endLongPressSpeed('sheet-open');
    if (this.sheetCloseTimerId >= 0) {
      clearTimeout(this.sheetCloseTimerId);
      this.sheetCloseTimerId = -1;
    }
    this.activeSheet = kind;
    this.sheetInputFocused = false;
    this.sheetOpen = false;
    this.sheetOffset = 1000;
    this.sheetScrimOpacity = 0;
    this.hudVisible = false;
    this.hudOpacity = 0;
    // Clear the OSD immediately (not via fade) so no capsule shows under the sheet.
    this.cancelOsdHide();
    this.osdInteractive = false;
    this.osdOpacity = 0;
    this.osdOffset = 4;
    this.osdHideFinish = undefined;
    const duration: number = this.sheetDuration(kind);
    setTimeout((): void => {
      if (this.activeSheet !== kind || this.disposed) {
        return;
      }
      this.sheetOpen = true;
      animateTo({
        duration: this.motionMs(duration),
        curve: curves.cubicBezierCurve(0.2, 0, 0, 1)
      }, (): void => {
        this.sheetOffset = 0;
        this.sheetScrimOpacity = 0.62;
      });
    }, 0);
    this.recomputeSubtitleLayout();
    this.scheduleSheetScrollTop(kind);
    this.log('SHEET open kind=' + kind);
  }

  /**
   * The sheet Scroll is reused across openings; reset it after the new body
   * mounted so a previously scrolled sheet cannot hide its first row under
   * the header (chapter refresh button / close button overlap).
   */
  private scheduleSheetScrollTop(kind: PlayerSheetKind): void {
    if (this.sheetScrollResetTimerId >= 0) {
      clearTimeout(this.sheetScrollResetTimerId);
    }
    this.sheetScrollResetTimerId = setTimeout((): void => {
      this.sheetScrollResetTimerId = -1;
      if (this.disposed || this.activeSheet !== kind) {
        return;
      }
      this.sheetScroller.scrollTo({ xOffset: 0, yOffset: 0 });
      if (this.sheetOpen && !this.sheetInputFocused) {
        this.focusPlayerNode(SHEET_CLOSE_FOCUS_ID);
      }
      this.log('SHEET scroll-top kind=' + kind);
    }, 30);
  }

  private dismissQueuePanel(): void {
    if (this.activeSheet === PlayerSheetKind.QUEUE) {
      if (this.sheetCloseTimerId >= 0) {
        clearTimeout(this.sheetCloseTimerId);
        this.sheetCloseTimerId = -1;
      }
      this.activeSheet = PlayerSheetKind.NONE;
      this.sheetOpen = false;
      this.sheetInputFocused = false;
      this.sheetOffset = 1000;
      this.sheetScrimOpacity = 0;
      this.queuePanelSnapshot = new PlaylistQueueSnapshot();
      this.recomputeSubtitleLayout();
    }
  }

  private closeSheet(sourceSwitch: boolean = false): void {
    if (this.activeSheet === PlayerSheetKind.NONE) {
      return;
    }
    const kind: PlayerSheetKind = this.activeSheet;
    if (kind === PlayerSheetKind.QUEUE && !sourceSwitch) {
      this.playlistOpenSequence++;
      this.releaseShuffleReservation();
    }
    const duration: number = this.sheetDuration(kind);
    if (this.sheetScrollResetTimerId >= 0) {
      clearTimeout(this.sheetScrollResetTimerId);
      this.sheetScrollResetTimerId = -1;
    }
    this.sheetOpen = false;
    this.osdInteractive = true;
    animateTo({
      duration: this.motionMs(duration),
      curve: curves.cubicBezierCurve(0.4, 0, 1, 1)
    }, (): void => {
      this.sheetOffset = 1000;
      this.sheetScrimOpacity = 0;
    });
    if (this.sheetCloseTimerId >= 0) {
      clearTimeout(this.sheetCloseTimerId);
    }
    this.sheetCloseTimerId = setTimeout((): void => {
      this.sheetCloseTimerId = -1;
      this.activeSheet = PlayerSheetKind.NONE;
      if (kind === PlayerSheetKind.QUEUE) {
        this.queuePanelSnapshot = new PlaylistQueueSnapshot();
      }
      this.sheetInputFocused = false;
      this.sheetOffset = 1000;
      this.sheetScrimOpacity = 0;
      this.showOsd(true);
      this.restoreVideoFocus();
    }, this.motionMs(duration) + 30);
    this.log('SHEET close kind=' + kind);
  }

  private sheetDuration(kind: PlayerSheetKind): number {
    return kind === PlayerSheetKind.MORE || kind === PlayerSheetKind.PLAYBACK ||
      kind === PlayerSheetKind.MEDIA_INFO || kind === PlayerSheetKind.BOOKMARK ||
      kind === PlayerSheetKind.SKIP || kind === PlayerSheetKind.SHORTCUTS || kind === PlayerSheetKind.QUEUE ?
      PlayerMotion.SHEET_LARGE_MS : PlayerMotion.SHEET_MS;
  }

  private resourceText(resource: Resource, ...args: Array<string | number>): string {
    try {
      return getContext(this).resourceManager.getStringSync(resource.id, ...args);
    } catch (err) {
      return '';
    }
  }

  private bookmarkText(resource: Resource): string {
    try {
      return getContext(this).resourceManager.getStringSync(resource.id);
    } catch (err) {
      return '';
    }
  }

  // ---------------------------------------------------------------------
  // P-12 manual intro/outro skip
  // ---------------------------------------------------------------------

  private refreshSkipMarks(itemId: string, preservePending: boolean = false): void {
    if (!preservePending) {
      this.skipPendingKind = '';
      this.skipPendingStartMs = -1;
      this.skipSeekToken++;
    }
    this.skipIntroShown = false;
    this.skipOutroShown = false;
    this.hideSkipPrompt();
    this.hideSkipUndo();
    this.skipIntroStartMs = -1;
    this.skipIntroEndMs = -1;
    this.skipOutroStartMs = -1;
    this.skipOutroEndMs = -1;
    if (itemId.length === 0) {
      return;
    }
    const segment: SkipSegment | undefined = this.skipRepo.get(itemId);
    if (segment !== undefined) {
      this.skipIntroStartMs = segment.introStartMs;
      this.skipIntroEndMs = segment.introEndMs;
      this.skipOutroStartMs = segment.outroStartMs;
      this.skipOutroEndMs = segment.outroEndMs;
    }
  }

  private introMarked(): boolean {
    return this.skipIntroStartMs >= 0 && this.skipIntroEndMs > this.skipIntroStartMs;
  }

  private outroMarked(): boolean {
    return this.skipOutroStartMs >= 0 && this.skipOutroEndMs > this.skipOutroStartMs;
  }

  private checkSkipPrompt(snap: PlaybackSnapshot): void {
    const pos: number = snap.positionMs;
    // Range occupancy and stale-prompt cleanup must also run while paused,
    // seeking, locked or under a sheet; only presenting a new prompt depends
    // on active playback and the normal UI state.
    if (this.introMarked() && (pos < this.skipIntroStartMs || pos >= this.skipIntroEndMs)) {
      this.skipIntroShown = false;
    }
    if (this.outroMarked() && (pos < this.skipOutroStartMs || pos >= this.skipOutroEndMs)) {
      this.skipOutroShown = false;
    }
    if (this.skipPromptVisible) {
      const activeStart: number = this.skipPromptKind === 'intro' ?
        this.skipIntroStartMs : this.skipOutroStartMs;
      const activeEnd: number = this.skipPromptKind === 'intro' ?
        this.skipIntroEndMs : this.skipOutroEndMs;
      if (pos < activeStart || pos >= activeEnd) {
        this.hideSkipPrompt();
      }
      return;
    }
    if (!this.skipEnabled || this.locked || this.dragging || this.pageHidden ||
      this.activeSheet !== PlayerSheetKind.NONE) {
      this.hideSkipPrompt();
      return;
    }
    if (snap.state !== PlayerState.PLAYING && snap.state !== PlayerState.BUFFERING) {
      return;
    }
    if (this.skipUndoVisible) {
      return;
    }
    if (this.introMarked() && !this.skipIntroShown &&
      pos >= this.skipIntroStartMs && pos < this.skipIntroEndMs) {
      if (this.showSkipPrompt('intro')) {
        this.skipIntroShown = true;
        return;
      }
    }
    if (this.outroMarked() && !this.skipOutroShown &&
      pos >= this.skipOutroStartMs && pos < this.skipOutroEndMs) {
      if (this.showSkipPrompt('outro')) {
        this.skipOutroShown = true;
      }
    }
  }

  private showSkipPrompt(kind: string): boolean {
    if (this.skipUndoVisible) {
      return false;
    }
    if (this.skipPromptTimerId >= 0) {
      clearTimeout(this.skipPromptTimerId);
    }
    this.skipPromptKind = kind;
    this.skipPromptVisible = true;
    this.skipPromptTimerId = setTimeout((): void => {
      this.skipPromptTimerId = -1;
      if (!this.disposed) {
        this.hideSkipPrompt();
      }
    }, 5000);
    return true;
  }

  private hideSkipPrompt(): void {
    if (this.skipPromptTimerId >= 0) {
      clearTimeout(this.skipPromptTimerId);
      this.skipPromptTimerId = -1;
    }
    this.skipPromptVisible = false;
    this.skipPromptKind = '';
  }

  private hideSkipUndo(preserveCompletion: boolean = false): void {
    if (!preserveCompletion) {
      this.outroCompletion = undefined;
    }
    if (this.skipUndoTimerId >= 0) {
      clearTimeout(this.skipUndoTimerId);
      this.skipUndoTimerId = -1;
    }
    this.skipUndoVisible = false;
    this.skipUndoFromMs = -1;
  }

  private dispatchOutroCompletion(outro: OutroCompletion | undefined): void {
    if (outro === undefined || this.outroCompletion !== outro || outro.undoPending) {
      return;
    }
    const controller: PlayerController = outro.controller;
    const current: boolean = outro.token === this.skipSeekToken &&
      controller.currentItem === outro.item && controller.playbackIntent === outro.intent &&
      !controller.isSourceTransitioning() && outro.active();
    const completed: boolean = outro.ended &&
      controller.state === PlayerState.ENDED && controller.engineState === 'completed';
    if (current && this.skipUndoTimerId >= 0 && (!outro.ended || completed)) {
      return;
    }
    this.outroCompletion = undefined;
    if (current && completed) {
      this.dispatchCompletion(controller, outro.item);
    }
  }

  private skipNow(): void {
    if (this.abLoop.isActive()) {
      this.showToast(this.resourceText($r('app.string.player_ab_blocks_skip')));
      this.hideSkipPrompt();
      return;
    }
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.pageHidden || this.disposed) {
      return;
    }
    const kind: string = this.skipPromptKind;
    const from: number = Math.max(0, Math.round(this.positionMs));
    let target: number = -1;
    if (kind === 'intro' && this.introMarked()) {
      target = this.skipIntroEndMs;
    } else if (kind === 'outro' && this.outroMarked()) {
      target = this.durationMs > 0 ? this.durationMs : this.skipOutroEndMs;
    }
    if (target < 0) {
      this.hideSkipPrompt();
      return;
    }
    const max: number = this.durationMs > 0 ? this.durationMs : target;
    const seekTarget: number = clamp(target, 0, max);
    const token: number = ++this.skipSeekToken;
    const itemId: string = this.currentItemId;
    const cancelled = (): boolean => this.disposed || this.pageHidden ||
      token !== this.skipSeekToken || this.currentItemId !== itemId;
    const item: MediaItem | undefined = controller.currentItem;
    const outro: OutroCompletion | undefined = kind === 'outro' && item !== undefined ? {
      controller,
      item,
      token,
      intent: controller.playbackIntent,
      active: this.completionScope(controller, item),
      ended: false,
      undoPending: false
    } : undefined;
    this.outroCompletion = outro;
    controller.seekVerified(seekTarget, 2500, cancelled).then((ok: boolean): void => {
      if (cancelled()) {
        return;
      }
      if (!ok || this.hasError()) {
        this.showToast(this.resourceText($r('app.string.player_skip_failed')));
        this.dispatchOutroCompletion(outro);
        return;
      }
      this.skipUndoFromMs = from;
      this.hideSkipPrompt();
      if (kind === 'intro') {
        this.skipIntroShown = false;
      } else {
        this.skipOutroShown = false;
      }
      if (this.skipUndoTimerId >= 0) {
        clearTimeout(this.skipUndoTimerId);
      }
      this.skipUndoVisible = true;
      const timerId: number = setTimeout((): void => {
        if (this.skipUndoTimerId !== timerId) {
          return;
        }
        this.skipUndoTimerId = -1;
        if (!this.disposed) {
          this.hideSkipUndo(true);
          this.dispatchOutroCompletion(outro);
        }
      }, SKIP_UNDO_WINDOW_MS);
      this.skipUndoTimerId = timerId;
    });
  }

  private undoSkip(): void {
    const controller: PlayerController | undefined = this.controller;
    const from: number = this.skipUndoFromMs;
    if (controller === undefined || from < 0 || this.pageHidden || this.disposed) {
      return;
    }
    const token: number = ++this.skipSeekToken;
    const outro: OutroCompletion | undefined = this.outroCompletion;
    if (outro !== undefined) {
      outro.token = token;
      outro.undoPending = true;
    }
    const itemId: string = this.currentItemId;
    const cancelled = (): boolean => this.disposed || this.pageHidden ||
      token !== this.skipSeekToken || this.currentItemId !== itemId;
    const settle = (ok: boolean): void => {
      if (cancelled()) {
        return;
      }
      if (!ok || this.stateText === PlayerState.ENDED || this.hasError()) {
        this.showToast(this.resourceText($r('app.string.player_skip_undo_failed')));
        if (outro !== undefined) {
          outro.undoPending = false;
          this.dispatchOutroCompletion(outro);
        }
        return;
      }
      this.hideSkipUndo();
      this.showToast(this.resourceText($r('app.string.player_skip_undone')));
    };
    const verified: Promise<boolean> = this.ended || this.stateText === PlayerState.ENDED ?
      controller.replayVerified(from, 5000, cancelled) :
      controller.seekVerified(from, 2500, cancelled);
    verified.then(settle, (): void => settle(false));
  }

  private markSkipStart(kind: string): void {
    if (this.currentItemId.length === 0) {
      return;
    }
    this.skipPendingKind = kind;
    this.skipPendingStartMs = Math.max(0, Math.round(this.positionMs));
    this.showToast(this.resourceText(kind === 'intro' ? $r('app.string.player_skip_intro_started') :
      $r('app.string.player_skip_outro_started')));
  }

  private markSkipEnd(kind: string): void {
    if (this.currentItemId.length === 0) {
      return;
    }
    if (this.skipPendingKind !== kind || this.skipPendingStartMs < 0) {
      this.showToast(this.resourceText(kind === 'intro' ? $r('app.string.player_skip_intro_start_required') :
        $r('app.string.player_skip_outro_start_required')));
      return;
    }
    const start: number = this.skipPendingStartMs;
    const end: number = Math.max(0, Math.round(this.positionMs));
    if (end < start + SKIP_MIN_DURATION_MS) {
      this.showToast(this.resourceText($r('app.string.player_skip_range_min'),
        String(SKIP_MIN_DURATION_MS / 1000)));
      return;
    }
    let introStart: number = this.skipIntroStartMs;
    let introEnd: number = this.skipIntroEndMs;
    let outroStart: number = this.skipOutroStartMs;
    let outroEnd: number = this.skipOutroEndMs;
    if (kind === 'intro') {
      introStart = start;
      introEnd = end;
    } else {
      outroStart = start;
      outroEnd = end;
    }
    const result: string = this.skipRepo.save(this.currentItemId, introStart, introEnd,
      outroStart, outroEnd);
    if (result !== SKIP_OK) {
      this.showToast(this.skipSaveError(result));
      return;
    }
    this.skipPendingKind = '';
    this.skipPendingStartMs = -1;
    this.refreshSkipMarks(this.currentItemId);
    this.showToast(this.resourceText(kind === 'intro' ? $r('app.string.player_skip_intro_saved') :
      $r('app.string.player_skip_outro_saved')));
  }

  private clearSkipMarks(): void {
    if (this.currentItemId.length === 0) {
      return;
    }
    const result: string = this.skipRepo.clear(this.currentItemId);
    if (result !== SKIP_OK) {
      this.showToast(this.skipSaveError(result));
      return;
    }
    this.refreshSkipMarks(this.currentItemId);
    this.showToast(this.resourceText($r('app.string.player_skip_cleared')));
  }

  private toggleSkipEnabled(): void {
    this.skipEnabled = !this.skipEnabled;
    this.settingsRepo.setSkipSegmentsEnabled(this.skipEnabled);
    if (!this.skipEnabled) {
      this.hideSkipPrompt();
      this.hideSkipUndo();
    }
    this.showToast(this.resourceText(this.skipEnabled ? $r('app.string.player_skip_enabled') :
      $r('app.string.player_skip_disabled')));
  }

  private skipSaveError(result: string): string {
    if (result === SKIP_LOAD) {
      return this.resourceText($r('app.string.player_skip_save_load_failed'));
    }
    if (result === SKIP_INVALID) {
      return this.resourceText($r('app.string.player_skip_save_invalid'));
    }
    if (result === SKIP_LIMIT) {
      return this.resourceText($r('app.string.player_skip_save_limit'));
    }
    return this.resourceText($r('app.string.player_skip_save_failed'));
  }

  private skipStatusText(): string {
    if (this.skipRepo.hasLoadFailure()) {
      return this.resourceText($r('app.string.player_skip_status_load_failed'));
    }
    const parts: string[] = [];
    if (this.introMarked()) {
      parts.push(this.resourceText($r('app.string.player_skip_intro_range'),
        formatTime(this.skipIntroStartMs), formatTime(this.skipIntroEndMs)));
    } else if (this.skipPendingKind === 'intro' && this.skipPendingStartMs >= 0) {
      parts.push(this.resourceText($r('app.string.player_skip_intro_pending'), formatTime(this.skipPendingStartMs)));
    } else {
      parts.push(this.resourceText($r('app.string.player_skip_intro_unset')));
    }
    if (this.outroMarked()) {
      parts.push(this.resourceText($r('app.string.player_skip_outro_range'),
        formatTime(this.skipOutroStartMs), formatTime(this.skipOutroEndMs)));
    } else if (this.skipPendingKind === 'outro' && this.skipPendingStartMs >= 0) {
      parts.push(this.resourceText($r('app.string.player_skip_outro_pending'), formatTime(this.skipPendingStartMs)));
    } else {
      parts.push(this.resourceText($r('app.string.player_skip_outro_unset')));
    }
    return parts.join(' · ');
  }

  private openSkipSheet(): void {
    // Reload persisted marks but keep a pending start, so the user can close
    // the sheet, play to the endpoint, and reopen without losing the start.
    this.refreshSkipMarks(this.currentItemId, true);
    this.openSheet(PlayerSheetKind.SKIP);
  }

  private openBookmarkSheet(): void {
    this.bookmarkNote = '';
    this.refreshBookmarks();
    this.openSheet(PlayerSheetKind.BOOKMARK);
  }

  private refreshBookmarks(): void {
    this.bookmarkList = this.bookmarks.list(this.currentItemId);
    this.bookmarkLoadFailed = this.bookmarks.hasLoadFailure();
  }

  private addBookmark(): void {
    if (this.currentItemId.length === 0 || this.bookmarkBusy) {
      return;
    }
    const at: number = Math.max(0, Math.round(this.positionMs));
    const result: string = this.bookmarks.add(this.currentItemId, at, this.bookmarkNote);
    if (result === BOOKMARK_LIMIT) {
      this.showToast(this.bookmarkText($r('app.string.bookmark_limit')));
      return;
    }
    if (result === BOOKMARK_LOAD) {
      this.showToast(this.bookmarkText($r('app.string.bookmark_load_failed')));
      return;
    }
    if (result !== BOOKMARK_OK) {
      this.showToast(this.bookmarkText($r('app.string.bookmark_save_failed')));
      return;
    }
    this.bookmarkNote = '';
    this.refreshBookmarks();
    this.playHaptic(PlayerHapticCue.BOOKMARK);
    this.showToast(this.bookmarkText($r('app.string.bookmark_added')));
  }

  private deleteBookmark(entry: BookmarkEntry): void {
    AlertDialog.show({
      title: $r('app.string.bookmark_delete_title'),
      message: $r('app.string.bookmark_delete_body'),
      primaryButton: {
        value: $r('app.string.action_cancel'),
        action: (): void => {}
      },
      secondaryButton: {
        value: $r('app.string.bookmark_delete'),
        fontColor: PlayerColors.DANGER,
        action: (): void => {
          const result: string = this.bookmarks.remove(entry.id, entry.itemId);
          if (result === BOOKMARK_OK) {
            this.refreshBookmarks();
            this.showToast(this.bookmarkText($r('app.string.bookmark_deleted')));
          } else if (result === BOOKMARK_LOAD) {
            this.showToast(this.bookmarkText($r('app.string.bookmark_load_failed')));
          } else {
            this.showToast(this.bookmarkText($r('app.string.bookmark_save_failed')));
          }
        }
      }
    });
  }

  private jumpBookmark(entry: BookmarkEntry): void {
    if (entry.itemId !== this.currentItemId) {
      return;
    }
    this.seekTo(entry.timeMs, 'bookmark').then((confirmed: boolean): void => {
      if (confirmed) {
        if (this.activeSheet === PlayerSheetKind.BOOKMARK) {
          this.closeSheet();
        }
        this.showToast(this.bookmarkText($r('app.string.bookmark_jump')) + ' ' + formatTime(this.positionMs));
      }
    });
  }

  private async exportBookmarks(): Promise<void> {
    if (this.bookmarkBusy || this.currentItemId.length === 0) {
      return;
    }
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) {
      return;
    }
    if (this.bookmarkLoadFailed || this.bookmarks.hasLoadFailure()) {
      this.showToast(this.bookmarkText($r('app.string.bookmark_load_failed')));
      return;
    }
    const list: BookmarkEntry[] = this.bookmarks.list(this.currentItemId);
    if (list.length === 0) {
      this.showToast(this.bookmarkText($r('app.string.bookmark_empty')));
      return;
    }
    this.bookmarkBusy = true;
    try {
      const text: string | undefined = this.bookmarks.exportJson(this.currentItemId);
      if (text === undefined) {
        this.showToast(this.bookmarkText($r('app.string.bookmark_load_failed')));
        return;
      }
      const documentPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = ['HyPlayer-bookmarks.json'];
      options.fileSuffixChoices = ['JSON|.json'];
      const uris: string[] = await documentPicker.save(options);
      if (uris.length === 0) {
        return;
      }
      let file: fs.File | undefined = undefined;
      try {
        file = await fs.open(uris[0],
          fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        const encoded: Uint8Array = new util.TextEncoder().encodeInto(text);
        const buffer: ArrayBuffer = encoded.buffer.slice(encoded.byteOffset,
          encoded.byteOffset + encoded.byteLength);
        const written: number = fs.writeSync(file.fd, buffer);
        if (written !== encoded.byteLength) {
          throw new Error('short write');
        }
        fs.fsyncSync(file.fd);
      } finally {
        if (file !== undefined) {
          await fs.close(file);
        }
      }
      this.showToast(this.bookmarkText($r('app.string.bookmark_export_done')));
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.log('bookmark export failed code=' + e.code);
      this.showToast(this.bookmarkText($r('app.string.bookmark_export_failed')));
    } finally {
      this.bookmarkBusy = false;
    }
  }

  private openSheetTitle(): ResourceStr {
    if (this.activeSheet === PlayerSheetKind.SPEED) {
      return $r('app.string.player_sheet_speed_title');
    }
    if (this.activeSheet === PlayerSheetKind.AUDIO) {
      return $r('app.string.player_sheet_audio_title');
    }
    if (this.activeSheet === PlayerSheetKind.SUBTITLE) {
      return $r('app.string.subtitle_settings');
    }
    if (this.activeSheet === PlayerSheetKind.RATIO) {
      return $r('app.string.player_sheet_ratio_title');
    }
    if (this.activeSheet === PlayerSheetKind.PLAYBACK) {
      return $r('app.string.more_playback_settings');
    }
    if (this.activeSheet === PlayerSheetKind.MEDIA_INFO) {
      return $r('app.string.more_media_info');
    }
    if (this.activeSheet === PlayerSheetKind.BOOKMARK) {
      return $r('app.string.bookmark_title');
    }
    if (this.activeSheet === PlayerSheetKind.SKIP) {
      return $r('app.string.skip_title');
    }
    if (this.activeSheet === PlayerSheetKind.SHORTCUTS) {
      return $r('app.string.shortcuts_title');
    }
    if (this.activeSheet === PlayerSheetKind.QUEUE) {
      return $r('app.string.player_queue_title');
    }
    return $r('app.string.player_sheet_more_title');
  }

  // ---------------------------------------------------------------------
  // Player actions
  // ---------------------------------------------------------------------

  private togglePlayPause(): void {
    this.cancelCompletion(true);
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.hasError()) {
      return;
    }
    this.showOsd(true);
    this.log('ACTION toggle-play state=' + this.stateText);
    if (!controller.isSourceTransitioning() && (this.playing || this.ended ||
      this.stateText === PlayerState.READY || this.stateText === PlayerState.PAUSED)) {
      this.playConfirmation(PlayerHapticCue.CONFIRM);
    }
    controller.togglePlayPause().catch((err: BusinessError) => {
      this.logError('toggle play failed', err);
      this.showToast('播放控制失败');
    });
  }

  /** Positions reported before a pending seek lands are stale; showing them makes the thumb jump back. */
  private applyPosition(snap: PlaybackSnapshot): void {
    if (this.dragging) {
      return;
    }
    this.positionMs = snap.positionMs;
    // ENDED stays allowed: seekTo() applies the hold before a seek from the end leaves ENDED.
    this.shownPositionMs = this.seekHoldMs >= 0 && snap.state !== PlayerState.ERROR &&
      snap.state !== PlayerState.IDLE ? this.seekHoldMs : snap.displayPositionMs;
    this.sliderValue = this.durationMs > 0 ? clamp(this.shownPositionMs, 0, this.sliderMax) : 0;
  }

  private async seekTo(targetMs: number, reason: string): Promise<boolean> {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.disposed || this.livePlayback) {
      return false;
    }
    const max: number = this.durationMs > 0 ? this.durationMs : targetMs;
    const target: number = clamp(targetMs, 0, max);
    const itemId: string = this.currentItemId;
    const request: number = ++this.seekRequestSeq;
    this.seekInFlight = true;
    this.seekHoldMs = target;
    this.applyPosition(controller.snapshot());
    this.pgsPresenter.suspend();
    const cancelled = (): boolean => this.disposed || this.controller !== controller ||
      this.currentItemId !== itemId || request !== this.seekRequestSeq;
    this.log('ACTION seek ' + Math.round(target) + 'ms reason=' + reason);
    let confirmed: boolean = false;
    try {
      confirmed = await controller.seek(target, cancelled);
    } catch (err) {
      this.logError('seek failed', err as BusinessError);
    }
    if (request === this.seekRequestSeq) {
      this.seekInFlight = false;
      this.seekHoldMs = -1;
    }
    if (cancelled()) {
      return false;
    }
    this.applyPosition(controller.snapshot());
    this.refreshPgsSubtitle(this.positionMs);
    if (!confirmed) {
      this.showToast('定位失败');
    }
    return confirmed;
  }

  private changeSpeed(rate: number): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined) {
      return;
    }
    // A manual speed choice always wins over a pending library default.
    this.pendingDefaultSpeed = 0;
    this.speedValue = rate;
    this.log('ACTION speed ' + rate);
    controller.setSpeed(rate).catch((err: BusinessError) => {
      this.logError('speed failed', err);
      this.showToast('倍速设置失败');
    });
  }

  private selectAudioTrack(track: TrackInfo): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined) {
      return;
    }
    if (this.stateText === PlayerState.ENDED) {
      this.showToast(this.livePlayback ? this.resourceText($r('app.string.player_live_reconnect_before_track')) :
        '请先重播再切换音轨');
      return;
    }
    this.log('ACTION select-track ' + track.index);
    controller.selectTrack(track.index).then((): void => {
      this.showToast('已切换音轨');
    }).catch((err: BusinessError) => {
      this.logError('select track failed', err);
      this.showToast('音轨切换失败');
    });
  }

  private async retry(action: PlaybackRetryAction): Promise<void> {
    const controller: PlayerController = action.controller;
    if (this.retryAction !== action || this.retrying || this.launchError.length > 0 || this.playlistSwitching ||
      this.locked || !this.playerInputActive() || this.controller !== controller ||
      controller.currentItem !== action.item || controller.playlistRevision !== action.queueRevision ||
      PrivacyLockService.instance().foregroundSession() < 0 ||
      (action.item.spec.kind === MediaKind.URL && !PrivacyConsentService.instance().allowsNetwork())) {
      return;
    }
    const routeActive = (): boolean => {
      try {
        return this.playerInputActive() && !this.locked &&
          this.currentPlayerRouteIndex(this.getUIContext().getRouter()) > 0;
      } catch (err) {
        this.logError('retry route unavailable', err as BusinessError);
        return false;
      }
    };
    if (!routeActive()) {
      return;
    }
    if (action.queueIndex >= 0) {
      const entry: MediaEntry | undefined = LibraryRepository.instance().findEntry(action.item.id);
      if (controller.playlistIdAt(action.queueIndex) !== action.item.id || entry === undefined ||
        entry.missing) {
        return;
      }
    }
    const snap: PlaybackSnapshot = controller.snapshot();
    const error: PlaybackError | undefined = this.effectivePlaybackError(snap);
    if (action.interrupted) {
      if (this.interruptedPlaylistIndex !== action.queueIndex || controller.canReportProgress() ||
        (error !== undefined && (error.category !== ErrorCategory.RETRY || !error.retryable))) {
        return;
      }
    } else if (snap.state !== PlayerState.ERROR || error !== action.error ||
      error?.category !== ErrorCategory.RETRY || !error.retryable) {
      return;
    }
    this.cancelCompletion(true);
    this.retrying = true;
    try {
      if (action.queueIndex >= 0) {
        const position: number = action.interrupted ? -1 : controller.retryPositionMs();
        await this.openPlaylistIndex(action.queueIndex, 0, position, 0, undefined, false, routeActive);
      } else {
        this.concreteError = undefined;
        this.firstFrame = false;
        this.playbackClockAdvanced = false;
        this.log('ACTION retry');
        await this.retrySingleItem(action, routeActive);
      }
    } catch (err) {
      this.logError('retry failed', err as BusinessError);
      if (this.controller === controller && this.playerInputActive()) {
        this.showToast(this.resourceText($r('app.string.player_error_retry_failed')));
      }
    } finally {
      this.retrying = false;
    }
  }

  private async retrySingleItem(action: PlaybackRetryAction, routeActive: () => boolean): Promise<void> {
    const controller: PlayerController = action.controller;
    const owner: WindowPlaybackOwner | undefined = this.owner;
    const opened: OpenedPlaybackItem | undefined = this.libraryOpened;
    if (!this.inlineSurfaceUnavailable || owner === undefined || !owner.inline ||
      opened === undefined || opened.mediaItem !== action.item ||
      action.item.spec.kind !== MediaKind.FD) {
      await controller.retry();
      return;
    }
    const repo: LibraryRepository = LibraryRepository.instance();
    if (repo.findEntry(action.item.id)?.mediaType !== MediaType.VIDEO) {
      await controller.retry();
      return;
    }
    const lock: PrivacyLockService = PrivacyLockService.instance();
    const session: number = lock.foregroundSession();
    const current = (): boolean => {
      if (!this.inlineSurfaceUnavailable || this.privacyLocked || this.privatePlaybackHidden ||
        session < 0 || lock.foregroundSession() !== session || this.owner !== owner ||
        this.admission?.isCurrent(owner) !== true ||
        this.controller !== controller || controller.currentItem !== action.item ||
        controller.playlistRevision !== action.queueRevision || this.libraryOpened !== opened) {
        return false;
      }
      const entry: MediaEntry | undefined = repo.findEntry(action.item.id);
      return entry !== undefined && entry.mediaType === MediaType.VIDEO && !entry.missing &&
        entry.playbackAlias.length === 0 && entry.sandboxPath === opened.path;
    };
    const restoreSurface = (event: PlayerEvent): void => {
      const snap: PlaybackSnapshot = event.snapshot;
      if (event.kind !== PlayerEventKind.STATE || snap.state !== PlayerState.PREPARING ||
        snap.avState !== 'idle' || snap.sourceLabel !== MediaKind.FD ||
        snap.itemId !== action.item.id || !controller.isSourceTransitioning()) {
        return;
      }
      this.retrySurfaceOnOpen = undefined;
      const pool: SurfacePool | undefined = this.pool;
      if (pool === undefined || !routeActive() || !current()) {
        return;
      }
      const id: string = this.surfaceController.getXComponentSurfaceId();
      if (id.length > 0 && this.attachCreatedSurface(pool, id)) {
        const lease: SurfaceLease | undefined = pool.getRootLease();
        if (lease !== undefined) {
          this.waitForRetrySurface(controller, lease, current);
        }
      }
    };
    try {
      // The queued open emits PREPARING after retiring or resetting the previous AVPlayer.
      // Cache the Surface while the player is idle for its first assignment in initialized.
      await controller.openItem(action.item, controller.retryPositionMs(), (): boolean => {
        if (this.retryAction !== action || !routeActive() || !current()) {
          return false;
        }
        this.retrySurfaceOnBound = undefined;
        this.retrySurfaceOnOpen = restoreSurface;
        return true;
      });
    } finally {
      if (this.retrySurfaceOnOpen === restoreSurface) {
        this.retrySurfaceOnOpen = undefined;
      }
    }
  }

  private waitForRetrySurface(controller: PlayerController, lease: SurfaceLease, current: () => boolean): void {
    const binding = lease.binding();
    this.retrySurfaceOnBound = (event: PlayerEvent): void => {
      if (event.kind !== PlayerEventKind.SURFACE && event.kind !== PlayerEventKind.STATE) {
        return;
      }
      if (!current() || this.currentLease() !== lease || lease.epoch !== binding.epoch ||
        lease.surfaceId !== binding.surfaceId) {
        this.retrySurfaceOnBound = undefined;
        return;
      }
      const snap: PlaybackSnapshot = event.snapshot;
      if (snap.itemId !== controller.currentItem?.id || snap.sourceLabel !== MediaKind.FD) {
        return;
      }
      if (event.kind === PlayerEventKind.STATE) {
        if (snap.state === PlayerState.READY || snap.state === PlayerState.ERROR ||
          (snap.state === PlayerState.PREPARING && snap.avState === 'idle')) {
          this.retrySurfaceOnBound = undefined;
        }
        return;
      }
      if (controller.isSourceTransitioning() || !snap.surfaceBound ||
        snap.surfaceLeaseId !== binding.leaseId || snap.surfaceEpoch !== binding.epoch) {
        return;
      }
      // A Surface cache entry precedes the native setter and can lose its lease in between.
      const applied: PlaybackSnapshot = controller.snapshot();
      if (applied.surfaceBound && applied.surfaceLeaseId === binding.leaseId && applied.surfaceEpoch === binding.epoch) {
        this.retrySurfaceOnBound = undefined;
        this.inlineSurfaceUnavailable = false;
      }
    };
  }

  private switchSource(item: MediaItem, label: string): void {
    if (!DEBUG_DIAGNOSTICS_ENABLED) {
      return;
    }
    this.cancelCompletion(true);
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.playlistSwitching) {
      return;
    }
    if (item.spec.kind === MediaKind.URL && !PrivacyConsentService.instance().allowsNetwork()) {
      promptAction.showToast({ message: $r('app.string.privacy_network_off') });
      return;
    }
    let previousLibrary: OpenedPlaybackItem | undefined = undefined;
    controller.openItem(item, -1, (): boolean => {
      if (this.disposed || this.controller !== controller) {
        return false;
      }
      this.prepareSourceSwitch(item);
      if (this.playlistSize > 0) {
        this.completionPlaylistId = '';
        this.queueRetentionPlaylistId = '';
        controller.setQueue([item], 0);
        this.playlistOpenSequence++;
        this.releaseShuffleReservation();
        this.playlistSize = 0;
        this.playlistOrder = PlaylistOrder.SEQUENTIAL;
        this.pendingShuffleTarget = undefined;
        this.playlistIndex = -1;
      }
      previousLibrary = this.libraryOpened;
      this.libraryOpened = undefined;
      return true;
    }).then((): void => {
      if (!this.disposed) {
        this.closeUnusedOutgoingFile(controller);
      }
      const previous: OpenedPlaybackItem | undefined = previousLibrary;
      if (previous !== undefined) {
        previous.close().catch((err: BusinessError) => {
          this.log('library fd close after switch failed code=' + err.code);
        });
      }
    }).catch((err: Error): void => {
      if (err instanceof NetworkConsentError) {
        if (!this.disposed) {
          promptAction.showToast({ message: $r('app.string.privacy_network_off') });
        }
        return;
      }
      this.logError('open source failed', err as BusinessError);
      // A failed engine switch can leave the outgoing source in use.
      if (previousLibrary !== undefined) {
        this.libraryOpened = previousLibrary;
      }
      this.showToast('打开失败');
    });
  }

  private prepareSourceSwitch(item: MediaItem): void {
    this.completionCancelled = false;
    this.closePreviewSource();
    this.closeSheet(true);
    this.locked = false;
    this.endLongPressSpeed('source-switch');
    this.clearAb(true);
    this.mediaInfoRows = [];
    this.refreshFrameInfo();
    this.resetZoom(false);
    this.errorText = '';
    this.errorDetail = '';
    this.concreteError = undefined;
    this.retryAction = undefined;
    this.ended = false;
    this.firstFrame = false;
    this.playbackClockAdvanced = false;
    this.bufferingUi = false;
    this.pendingDefaultSpeed = 0;
    this.tracks = [];
    this.seekHoldMs = -1;
    this.positionMs = 0;
    this.shownPositionMs = 0;
    this.sliderValue = 0;
    this.durationMs = -1;
    this.livePlayback = item.spec.isLive();
    this.sliderMax = 1;
    this.speedValue = 1;
    this.titleText = item.title;
    this.currentItemId = item.id;
    this.refreshSkipMarks(item.id);
    this.startChapterLoadForItem(item);
    this.applyVideoFit(this.savedVideoFit(item.id), false);
    this.bindSubtitleFile(item.id);
    this.showOsd(true);
    this.log('ACTION source-switch');
  }

  private toggleOrientation(): void {
    if (this.inlineMini || (this.win !== undefined && this.usesDesktopWindow(this.win))) {
      return;
    }
    const wantLandscape: boolean = !this.isLandscape;
    this.hideOsd(true);
    this.showToast(wantLandscape ? '正在切换横屏…' : '正在切换竖屏…');
    setTimeout((): void => {
      if (!this.disposed) {
        this.applyOrientation(wantLandscape);
      }
    }, 100);
    setTimeout((): void => {
      if (!this.disposed) {
        this.showOsd(true);
      }
    }, 420);
  }

  private async captureScreenshot(): Promise<void> {
    if (this.screenshotBusy || this.disposed) {
      return;
    }
    const surfaceId: string = this.surfaceController.getXComponentSurfaceId();
    if (surfaceId.length === 0 || this.surfaceId.length === 0) {
      this.showToast(this.resourceText($r('app.string.screenshot_not_ready')));
      return;
    }
    const context: common.UIAbilityContext | undefined = this.context;
    if (context === undefined) {
      this.showToast(this.resourceText($r('app.string.screenshot_failed')));
      return;
    }
    this.screenshotBusy = true;
    this.closeSheet();
    try {
      const result: ScreenshotResult = await ScreenshotService.captureToFile(
        context, surfaceId, (): boolean => this.disposed || this.pageHidden);
      if (this.disposed || this.pageHidden) {
        return;
      }
      if (result === ScreenshotResult.SAVED) {
        this.showToast(this.resourceText($r('app.string.screenshot_saved')));
      } else if (result === ScreenshotResult.CANCELLED) {
        this.showToast(this.resourceText($r('app.string.screenshot_cancelled')));
      } else if (result === ScreenshotResult.NOT_READY) {
        this.showToast(this.resourceText($r('app.string.screenshot_not_ready')));
      } else {
        this.showToast(this.resourceText($r('app.string.screenshot_failed')));
      }
    } finally {
      if (!this.disposed) {
        this.screenshotBusy = false;
      }
    }
  }

  private scheduleDragPreview(targetMs: number): void {
    if (!this.dragging || this.locked || this.pageHidden || this.disposed) {
      return;
    }
    this.previewVisible = true;
    this.previewTimeMs = Math.max(0, Math.round(targetMs));
    if (this.hudVisible) {
      // The preview card carries the target time; drop any lingering seek HUD
      // immediately so it cannot cover the thumbnail in short landscape.
      this.cancelHudHide();
      this.hudVisible = false;
      this.hudOpacity = 0;
      this.hudKind = PlayerHudKind.NONE;
      this.scheduleOsdHide();
    }
    if (this.previewTimer >= 0) {
      clearTimeout(this.previewTimer);
      this.previewTimer = -1;
    }
    const token: number = ++this.previewToken;
    this.previewTimer = setTimeout((): void => {
      this.previewTimer = -1;
      this.requestDragPreview(targetMs, token);
    }, 150);
  }

  private requestDragPreview(targetMs: number, token: number): void {
    if (!this.dragging || this.locked || this.pageHidden || this.disposed ||
      token !== this.previewToken) {
      return;
    }
    const opened: OpenedPlaybackItem | undefined = this.libraryOpened;
    if (opened === undefined || opened.path.length === 0) {
      this.previewFailed = true;
      return;
    }
    let service: FramePreviewService;
    const existing: FramePreviewService | undefined = this.previewService;
    if (existing === undefined) {
      service = new FramePreviewService();
      this.previewService = service;
    } else {
      service = existing;
    }
    const sink = (frame: image.PixelMap | undefined, atMs: number,
      cbToken: number): boolean => {
      return this.onPreviewFrame(frame, atMs, cbToken);
    };
    if (service.isReady()) {
      service.request(targetMs, token, sink);
      return;
    }
    service.open(opened.path).then((ok: boolean): void => {
      if (!ok) {
        if (token === this.previewToken) {
          this.previewFailed = true;
        }
        return;
      }
      if (this.dragging && !this.pageHidden && !this.disposed) {
        // The target may have moved while opening; re-debounce the latest one.
        this.scheduleDragPreview(this.dragPreviewMs);
      }
    }).catch((err: BusinessError): void => {
      // Never log the path/message here; only the numeric code is safe.
      this.log('preview open rejected code=' + err.code);
      if (token === this.previewToken) {
        this.previewFailed = true;
      }
    });
  }

  private onPreviewFrame(frame: image.PixelMap | undefined, atMs: number,
    token: number): boolean {
    if (this.disposed || this.pageHidden || !this.dragging ||
      token !== this.previewToken) {
      return false;
    }
    this.previewTimeMs = Math.max(0, Math.round(atMs));
    if (frame === undefined) {
      this.previewFailed = true;
      return false;
    }
    this.previewPixelMap = frame;
    this.previewFailed = false;
    this.previewVisible = true;
    return true;
  }

  private hideDragPreview(): void {
    this.previewToken++;
    if (this.previewTimer >= 0) {
      clearTimeout(this.previewTimer);
      this.previewTimer = -1;
    }
    this.previewVisible = false;
    this.previewFailed = false;
    this.previewPixelMap = undefined;
  }

  private closePreviewSource(): void {
    if (this.sliderSeekItem === undefined) {
      this.hideDragPreview();
    } else {
      this.cancelSliderSeek();
    }
    const service: FramePreviewService | undefined = this.previewService;
    this.previewService = undefined;
    if (service !== undefined) {
      service.release();
    }
  }

  private setLocked(locked: boolean): void {
    const changed: boolean = this.locked !== locked;
    if (locked) {
      this.cancelSliderSeek();
      this.hideDragPreview();
      this.skipSeekToken++;
      this.hideSkipPrompt();
      this.hideSkipUndo();
    }
    if (locked) {
      this.endLongPressSpeed('lock');
      this.closeSheet();
      this.cancelHudHide();
      this.hudVisible = false;
      this.hudOpacity = 0;
      this.cancelOsdHide();
      this.osdInteractive = false;
      this.osdOpacity = 0;
      this.osdOffset = 4;
      this.osdHideFinish = undefined;
      this.locked = true;
      setTimeout((): void => {
        if (this.locked) {
          this.focusPlayerNode(UNLOCK_FOCUS_ID);
        }
      }, 30);
      this.showToast('播放器已锁定 · 点“解锁”退出');
      this.log('ACTION lock=true');
    } else {
      this.locked = false;
      this.showOsd(true);
      this.restoreVideoFocus();
      this.showToast('已解锁');
      this.log('ACTION lock=false');
    }
    this.recomputeSubtitleLayout();
    if (changed) {
      this.playConfirmation(PlayerHapticCue.LOCK);
    }
  }

  private setOneHand(enabled: boolean): void {
    if (!this.isCompactPortrait) {
      this.showToast('仅手机竖屏支持单手模式');
      return;
    }
    animateTo({
      duration: this.motionMs(PlayerMotion.SHEET_MS),
      curve: curves.cubicBezierCurve(0.2, 0, 0, 1)
    }, (): void => {
      this.oneHandMode = enabled;
    });
    this.log('ACTION one-hand=' + enabled);
  }

  private resetZoom(animated: boolean): void {
    if (!animated || this.motionMs(10) === 0) {
      this.videoScale = 1;
      this.videoTranslateX = 0;
      this.videoTranslateY = 0;
      return;
    }
    animateTo({
      curve: curves.springMotion(0.35, 0.86, 0)
    }, (): void => {
      this.videoScale = 1;
      this.videoTranslateX = 0;
      this.videoTranslateY = 0;
    });
  }

  private goBack(navigation: Router = this.getUIContext().getRouter()): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller !== undefined) {
      controller.saveProgress();
    }
    if (this.owner?.inline === true) {
      if (!this.handleBackPress()) {
        this.onInlineBack();
      }
      return;
    }
    navigation.back();
  }

  private playerInputActive(): boolean {
    return !this.disposed && !this.pageHidden && this.windowVisible && this.windowFocused;
  }

  private confirmationSoundEnabled(): boolean {
    return this.playerInputActive() && this.settingsRepo.settings.playbackSoundsEnabled;
  }

  private updateConfirmationSound(): void {
    this.confirmationSound.setActiveResources(this.confirmationSoundEnabled() ? this.context?.resourceManager : undefined);
  }

  private playConfirmation(cue: PlayerHapticCue): void {
    this.playHaptic(cue);
    if (!this.confirmationSoundEnabled()) {
      return;
    }
    const itemId: string = this.currentItemId;
    this.confirmationSound.play((): number => {
      return this.confirmationSoundEnabled() && this.currentItemId === itemId ? this.appVolume : 0;
    });
  }

  private playHaptic(cue: PlayerHapticCue): void {
    if (!this.playerInputActive() || !this.settingsRepo.settings.playbackHapticsEnabled) {
      return;
    }
    const itemId: string = this.currentItemId;
    PlayerHaptics.instance().play(cue, (): boolean => {
      if (!this.playerInputActive() || !this.settingsRepo.settings.playbackHapticsEnabled ||
        this.currentItemId !== itemId) {
        return false;
      }
      if (cue !== PlayerHapticCue.SEEK && cue !== PlayerHapticCue.BOUNDARY) {
        return true;
      }
      return !this.locked && this.activeSheet === PlayerSheetKind.NONE &&
        !this.prefersReducedMotion();
    }, (): void => {
      this.settingsRepo.setPlaybackHapticsEnabled(false);
      if (this.playerInputActive()) {
        this.showToast(this.resourceText($r('app.string.playback_haptics_permission_denied')));
      }
    });
  }

  private beginSeekHaptics(positionMs: number): void {
    this.seekHapticAnchorMs = positionMs;
    this.seekHapticPulses = 0;
  }

  private previewSeekHaptic(positionMs: number): void {
    if (!Number.isFinite(positionMs) || this.seekHapticAnchorMs < 0 || this.seekHapticPulses >= SEEK_HAPTIC_MAX_PULSES ||
      Math.abs(positionMs - this.seekHapticAnchorMs) < SEEK_HAPTIC_STEP_MS) {
      return;
    }
    this.seekHapticAnchorMs = positionMs;
    this.seekHapticPulses++;
    this.playHaptic(PlayerHapticCue.SEEK);
  }

  private playBoundaryHaptic(previous: number, next: number): void {
    if (!this.boundaryHapticDone && previous !== next && (next === 0 || next === 1)) {
      this.boundaryHapticDone = true;
      this.playHaptic(PlayerHapticCue.BOUNDARY);
    }
  }

  private focusPlayerNode(id: string): void {
    if (this.playerInputActive()) {
      try {
        this.getUIContext().getFocusController().requestFocus(id);
      } catch (err) {
        this.logError('request player focus failed', err as BusinessError);
      }
    }
  }

  private restoreVideoFocus(): void {
    setTimeout((): void => {
      if (!this.locked && !this.hasError() && this.activeSheet === PlayerSheetKind.NONE) {
        this.focusPlayerNode(VIDEO_FOCUS_ID);
      }
    }, 30);
  }

  private activatePlayerFocus(): void {
    const focus = this.getUIContext().getFocusController();
    if (!focus.isActive()) {
      focus.activate(true);
    }
  }

  private onSheetCloseKey(event: KeyEvent): boolean {
    const key: number = event.keyCode;
    if (key !== KeyCode.KEYCODE_ENTER && key !== KeyCode.KEYCODE_NUMPAD_ENTER && key !== KeyCode.KEYCODE_SPACE) {
      return false;
    }
    const id: string = `${event.deviceId}:${key}`;
    if (event.type !== KeyType.Down) {
      const pressedHere: boolean = this.sheetCloseKeys.delete(id);
      const handled: boolean = this.shortcutKeys.release(event.deviceId, key);
      if (pressedHere && handled && event.type === KeyType.Up && this.sheetOpen && this.playerInputActive()) {
        this.closeSheet();
      }
      return handled || pressedHere;
    }
    if (!this.sheetOpen || !this.playerInputActive() || event.metaKey !== 0 ||
      event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Alt']) ||
      event.getModifierKeyState?.(['Shift'])) {
      return false;
    }
    if (this.shortcutKeys.press(event.deviceId, key, PlayerShortcutKind.BACK, this.uptimeMs())) {
      this.sheetCloseKeys.add(id);
    }
    return true;
  }

  private onPlayerKey(event: KeyEvent, videoFocused: boolean): boolean {
    const key: number = event.keyCode;
    if (event.type !== KeyType.Down) {
      return this.shortcutKeys.release(event.deviceId, key);
    }
    this.cancelCompletion(true);
    if (!this.playerInputActive() || this.sheetInputFocused) {
      return false;
    }
    if (!this.shortcutDeviceSeen && (event.keySource === KeySource.Keyboard ||
      event.keySource === KeySource.JOYSTICK)) {
      this.shortcutDeviceSeen = true;
    }
    if (event.metaKey !== 0 || event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Alt'])) {
      return false;
    }
    const shift: boolean = event.getModifierKeyState?.(['Shift']) === true;
    const joystick: boolean = event.keySource === KeySource.JOYSTICK;
    const shortcut: PlayerShortcut | undefined = playerShortcutForKey(key, shift, videoFocused, joystick);
    if (shortcut === undefined) {
      const dpadNavigation: boolean = joystick && (key === KeyCode.KEYCODE_DPAD_UP ||
        key === KeyCode.KEYCODE_DPAD_DOWN || key === KeyCode.KEYCODE_DPAD_LEFT || key === KeyCode.KEYCODE_DPAD_RIGHT);
      if (dpadNavigation) {
        this.activatePlayerFocus();
      }
      if ((key === KeyCode.KEYCODE_TAB || dpadNavigation) && !this.osdInteractive && !this.locked && !this.hasError() &&
        this.activeSheet === PlayerSheetKind.NONE) {
        this.showOsd(true);
      }
      return false;
    }
    if (shortcut.kind !== PlayerShortcutKind.BACK && (this.activeSheet !== PlayerSheetKind.NONE ||
      (this.locked && shortcut.kind !== PlayerShortcutKind.LOCK) ||
      (this.hasError() && shortcut.kind !== PlayerShortcutKind.FULLSCREEN))) {
      return false;
    }
    if (this.shortcutKeys.press(event.deviceId, key, shortcut.kind, this.uptimeMs())) {
      this.activatePlayerFocus();
      this.performPlayerShortcut(shortcut);
    }
    return true;
  }

  private performPlayerShortcut(shortcut: PlayerShortcut): void {
    if (shortcut.kind === PlayerShortcutKind.BACK) {
      if (!this.handleBackPress()) {
        this.shortcutFullscreen(true);
      }
      return;
    }
    if (shortcut.kind === PlayerShortcutKind.LOCK) {
      this.setLocked(!this.locked);
      return;
    }
    if (this.osdInteractive) {
      this.scheduleOsdHide();
    } else {
      this.showOsd(true);
    }
    if (shortcut.kind === PlayerShortcutKind.FULLSCREEN) {
      this.shortcutFullscreen(false);
      return;
    }
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || controller.isSourceTransitioning()) {
      return;
    }
    switch (shortcut.kind) {
      case PlayerShortcutKind.PLAY_PAUSE:
        this.togglePlayPause();
        break;
      case PlayerShortcutKind.SEEK:
        this.seekByShortcut(shortcut.value);
        break;
      case PlayerShortcutKind.VOLUME:
        this.volumeByShortcut(shortcut.value);
        break;
      case PlayerShortcutKind.MUTE:
        this.toggleShortcutMute();
        break;
      case PlayerShortcutKind.FRAME:
        if (!this.dragging && !this.seekInFlight && !this.abSeekInFlight) {
          this.frameStep(shortcut.value);
        }
        break;
      case PlayerShortcutKind.SPEED:
        this.speedByShortcut(shortcut.value);
        break;
    }
  }

  private seekByShortcut(deltaMs: number): void {
    if (this.durationMs <= 0 || this.dragging || this.seekInFlight || this.abSeekInFlight ||
      this.stateText === PlayerState.SEEKING) {
      return;
    }
    const target: number = clamp(this.positionMs + deltaMs, 0, this.durationMs);
    if (target !== this.positionMs) {
      this.seekTo(target, 'shortcut');
    }
  }

  private setAppVolumeValue(gain: number): void {
    this.appVolume = gain;
    if (gain > 0) {
      this.volumeBeforeMute = gain;
    }
  }

  private volumeByShortcut(delta: number): void {
    if (this.sleepExpiring || this.gestureAxis === GestureAxis.VERTICAL) {
      return;
    }
    const gain: number = clamp(Math.round((this.appVolume + delta) * 100) / 100, 0, 1);
    if (gain !== this.appVolume) {
      this.setAppVolumeValue(gain);
      PlaybackSessionService.getInstance().notifyUserVolume(gain);
    }
    this.showHud(PlayerHudKind.VOLUME, this.resourceText($r('app.string.shortcuts_app_volume')),
      formatPercent(gain), '', gain);
    this.hideHud(PlayerTiming.HUD_LINGER_MS);
  }

  private toggleShortcutMute(): void {
    if (this.sleepExpiring || this.gestureAxis === GestureAxis.VERTICAL) {
      return;
    }
    const muted: boolean = this.appVolume > 0;
    this.setAppVolumeValue(muted ? 0 : this.volumeBeforeMute);
    PlaybackSessionService.getInstance().notifyUserVolume(this.appVolume);
    this.showToast(this.resourceText(muted ? $r('app.string.shortcuts_muted') : $r('app.string.shortcuts_unmuted')));
  }

  private speedByShortcut(direction: number): void {
    if (this.longPressActive) {
      return;
    }
    let next: number = this.speedValue;
    for (const rate of PlayerSpeedPresets.VALUES) {
      if (direction > 0 && rate > this.speedValue + 0.001) {
        next = rate;
        break;
      }
      if (direction < 0 && rate < this.speedValue - 0.001) {
        next = rate;
      }
    }
    if (next !== this.speedValue) {
      this.changeSpeed(next);
    }
  }

  private async shortcutFullscreen(exitOnly: boolean): Promise<void> {
    if (this.fullscreenPending) {
      return;
    }
    const win: window.Window | undefined = this.win;
    if (win === undefined) {
      if (exitOnly) {
        this.goBack();
      }
      return;
    }
    this.fullscreenPending = true;
    try {
      if (this.usesDesktopWindow(win)) {
        const mode: window.WindowStatusType = win.getWindowStatus();
        if (mode === window.WindowStatusType.FULL_SCREEN) {
          const previousMode: window.WindowStatusType | undefined = this.desktopRestoreMode;
          await this.exitDesktopFullscreen(win, previousMode);
          this.desktopRestoreMode = undefined;
        } else if (exitOnly) {
          this.goBack();
        } else if (mode !== window.WindowStatusType.FLOATING && mode !== window.WindowStatusType.MAXIMIZE) {
          this.showToast(this.resourceText(mode === window.WindowStatusType.SPLIT_SCREEN ?
            $r('app.string.shortcuts_fullscreen_split') : $r('app.string.shortcuts_fullscreen_failed')));
        } else {
          await win.maximize(window.MaximizePresentation.ENTER_IMMERSIVE);
          if (this.disposed) {
            await this.exitDesktopFullscreen(win, mode);
          } else {
            this.desktopRestoreMode = mode;
          }
        }
      } else if (!this.playerImmersive && exitOnly) {
        this.goBack();
      } else {
        const enabled: boolean = !this.playerImmersive;
        await this.setImmersiveLayout(win, enabled);
        this.playerImmersive = enabled;
      }
    } catch (err) {
      this.logError('shortcut fullscreen failed', err as BusinessError);
      if (this.playerInputActive()) {
        this.showToast(this.resourceText($r('app.string.shortcuts_fullscreen_failed')));
      }
    } finally {
      this.fullscreenPending = false;
      if (this.disposed && this.desktopRestoreMode !== undefined) {
        this.restorePlayerWindow(win);
      }
      const owner: WindowPlaybackOwner | undefined = this.owner;
      if (this.inlineMini && this.win === win && owner !== undefined && this.admission?.isCurrent(owner) === true) {
        this.onInlineMiniChanged();
      }
    }
  }

  // ---------------------------------------------------------------------
  // Gestures
  // ---------------------------------------------------------------------

  private fingerX(event: GestureEvent): number {
    if (event.fingerList !== undefined && event.fingerList.length > 0) {
      return event.fingerList[0].localX;
    }
    return this.viewWidthVp / 2;
  }

  private fingerY(event: GestureEvent): number {
    if (event.fingerList !== undefined && event.fingerList.length > 0) {
      return event.fingerList[0].localY;
    }
    return this.viewHeightVp / 2;
  }

  private onVideoSingleTap(): void {
    if (this.locked || this.hasError()) {
      return;
    }
    this.focusPlayerNode(VIDEO_FOCUS_ID);
    this.log('GESTURE single-tap osdInteractive=' + this.osdInteractive +
      ' opacity=' + this.osdOpacity.toFixed(2));
    this.toggleOsd();
  }

  private onVideoDoubleTap(): void {
    if (this.locked || this.hasError()) {
      return;
    }
    this.focusPlayerNode(VIDEO_FOCUS_ID);
    this.log('GESTURE double-tap state=' + this.stateText);
    this.showOsd(true);
    this.togglePlayPause();
  }

  private onLongPressStart(): void {
    if (this.locked || this.hasError() || this.activeSheet !== PlayerSheetKind.NONE) {
      return;
    }
    if (!this.playing || this.longPressActive) {
      if (!this.playing) {
        this.showToast('播放中长按可临时加速');
      }
      return;
    }
    this.longPressActive = true;
    this.speedBeforeLongPress = this.speedValue > 0 ? this.speedValue : 1;
    this.changeSpeed(PlayerTiming.LONG_PRESS_SPEED);
    this.showHud(PlayerHudKind.SPEED, '临时倍速', '2.0x',
      '松开恢复 ' + formatSpeed(this.speedBeforeLongPress), 0);
    this.longPressTimerId = setTimeout((): void => {
      this.longPressTimerId = -1;
      this.endLongPressSpeed('safety-timeout');
    }, PlayerTiming.LONG_PRESS_SAFETY_MS);
    this.log('GESTURE long-press speed=2.0 previous=' + this.speedBeforeLongPress);
  }

  private endLongPressSpeed(reason: string): void {
    if (!this.longPressActive) {
      return;
    }
    this.longPressActive = false;
    if (this.longPressTimerId >= 0) {
      clearTimeout(this.longPressTimerId);
      this.longPressTimerId = -1;
    }
    this.changeSpeed(this.speedBeforeLongPress);
    this.hideHud(180);
    this.log('GESTURE long-press end reason=' + reason + ' restore=' +
      this.speedBeforeLongPress);
  }

  private onPanStart(event: GestureEvent): void {
    this.panIgnored = false;
    this.gestureAxis = GestureAxis.NONE;
    this.panStartX = this.fingerX(event);
    this.panStartY = this.fingerY(event);
    this.panStartPositionMs = this.positionMs;
    this.beginSeekHaptics(this.panStartPositionMs);
    this.boundaryHapticDone = false;
    this.panStartBrightness = this.brightnessValue;
    this.panStartVolume = this.appVolume;
    this.panStartTranslateX = this.videoTranslateX;
    this.panStartTranslateY = this.videoTranslateY;
    this.verticalOnLeftHalf = this.panStartX < this.viewWidthVp / 2;
    this.cancelOsdHide();
    this.endLongPressSpeed('pan-start');
    if (this.locked || this.hasError() || this.activeSheet !== PlayerSheetKind.NONE) {
      this.panIgnored = true;
      return;
    }
    if (this.panStartX < 8 || this.panStartX > this.viewWidthVp - 8) {
      this.panIgnored = true;
      this.log('GESTURE pan ignored: edge x=' + Math.round(this.panStartX));
      this.scheduleOsdHide();
    }
  }

  private onPanUpdate(event: GestureEvent): void {
    if (this.panIgnored) {
      return;
    }
    const dx: number = event.offsetX;
    const dy: number = event.offsetY;
    if (this.videoScale > 1.01) {
      const maxX: number = PlayerGestureMath.maxTranslate(this.videoScale, this.viewWidthVp);
      const maxY: number = PlayerGestureMath.maxTranslate(this.videoScale, this.viewHeightVp);
      this.videoTranslateX = clamp(this.panStartTranslateX + dx, -maxX, maxX);
      this.videoTranslateY = clamp(this.panStartTranslateY + dy, -maxY, maxY);
      return;
    }
    if (this.gestureAxis === GestureAxis.NONE) {
      const axis: GestureAxis = PlayerGestureMath.axisFor(dx, dy);
      if (axis === GestureAxis.NONE) {
        return;
      }
      if (axis === GestureAxis.HORIZONTAL && (this.durationMs <= 0 || this.stateText === PlayerState.ERROR)) {
        return;
      }
      this.gestureAxis = axis;
      if (axis === GestureAxis.HORIZONTAL) {
        this.dragging = true;
        this.dragPreviewMs = this.positionMs;
      }
    }
    if (this.gestureAxis === GestureAxis.HORIZONTAL) {
      const target: number = PlayerGestureMath.seekTarget(this.panStartPositionMs, dx,
        this.viewWidthVp, this.durationMs);
      this.dragPreviewMs = target;
      this.sliderValue = target;
      this.previewSeekHaptic(target);
      const delta: number = target - this.panStartPositionMs;
      this.showHud(PlayerHudKind.SEEK, delta >= 0 ? '快进' : '快退',
        formatTimeWithDuration(target, this.durationMs),
        formatSeekDelta(delta) + ' · 松开跳转', target / Math.max(1, this.durationMs));
      return;
    }
    if (this.gestureAxis === GestureAxis.VERTICAL) {
      if (this.verticalOnLeftHalf) {
        const nextBrightness: number = PlayerGestureMath.brightnessFor(this.panStartBrightness,
          dy, this.viewHeightVp);
        this.playBoundaryHaptic(this.brightnessValue, nextBrightness);
        this.brightnessValue = nextBrightness;
        const now: number = Date.now();
        if (now - this.lastBrightnessApplyAt >= 50) {
          this.lastBrightnessApplyAt = now;
          this.applyBrightness(nextBrightness);
          const percent: number = Math.round(nextBrightness * 100);
          if (percent !== this.lastBrightnessLogPercent) {
            this.lastBrightnessLogPercent = percent;
            this.log('BRIGHTNESS gesture=' + percent + '%');
          }
        }
        this.showHud(PlayerHudKind.BRIGHTNESS, '亮度', formatPercent(nextBrightness),
          '左半屏竖滑 · 退出播放器恢复系统亮度', nextBrightness);
      } else {
        const nextVolume: number = PlayerGestureMath.volumeGainFor(this.panStartVolume,
          dy, this.viewHeightVp);
        this.playBoundaryHaptic(this.appVolume, nextVolume);
        this.setAppVolumeValue(nextVolume);
        const now: number = Date.now();
        if (now - this.lastVolumeApplyAt >= 80) {
          this.lastVolumeApplyAt = now;
          PlaybackSessionService.getInstance().notifyUserVolume(nextVolume);
          const percent: number = Math.round(nextVolume * 100);
          if (percent !== this.lastVolumeLogPercent) {
            this.lastVolumeLogPercent = percent;
            this.log('VOLUME gesture=' + percent + '% app-gain');
          }
        }
        this.showHud(PlayerHudKind.VOLUME, '音量', formatPercent(nextVolume),
          '应用音量 · 右半屏竖滑', nextVolume);
      }
    }
  }

  private onPanEnd(): void {
    if (this.panIgnored) {
      this.scheduleOsdHide();
      this.resetPanState();
      return;
    }
    if (this.gestureAxis === GestureAxis.HORIZONTAL && this.dragging) {
      const target: number = this.dragPreviewMs;
      this.dragging = false;
      this.seekTo(target, 'gesture-horizontal');
      this.showOsd(true);
      this.hideHud(900);
      this.log('GESTURE seek end target=' + Math.round(target));
    } else if (this.gestureAxis === GestureAxis.VERTICAL) {
      this.hideHud(900);
      PlaybackSessionService.getInstance().notifyUserVolume(this.appVolume);
      this.log('GESTURE vertical end brightness=' + formatPercent(this.brightnessValue) +
        ' volume=' + formatPercent(this.appVolume) + ' app-gain');
    }
    this.resetPanState();
  }

  private onPanCancel(): void {
    if (this.dragging) {
      this.dragging = false;
      this.sliderValue = this.durationMs > 0 ? clamp(this.shownPositionMs, 0, this.sliderMax) : 0;
      this.hideHud(0);
    } else if (this.gestureAxis === GestureAxis.VERTICAL) {
      this.hideHud(0);
      PlaybackSessionService.getInstance().notifyUserVolume(this.appVolume);
      this.log('GESTURE vertical cancel brightness=' + formatPercent(this.brightnessValue) +
        ' volume=' + formatPercent(this.appVolume) + ' app-gain');
    }
    this.scheduleOsdHide();
    this.resetPanState();
  }

  private resetPanState(): void {
    this.gestureAxis = GestureAxis.NONE;
    this.panIgnored = false;
  }

  private onPinchStart(): void {
    this.pinchIgnored = this.locked || this.hasError() ||
      this.activeSheet !== PlayerSheetKind.NONE;
    if (this.pinchIgnored) {
      return;
    }
    this.pinchStartScale = this.videoScale;
    this.cancelOsdHide();
  }

  private onPinchUpdate(event: GestureEvent): void {
    if (this.pinchIgnored) {
      return;
    }
    const nextScale: number = PlayerGestureMath.zoomScale(this.pinchStartScale, event.scale);
    this.videoScale = nextScale;
    const maxX: number = PlayerGestureMath.maxTranslate(nextScale, this.viewWidthVp);
    const maxY: number = PlayerGestureMath.maxTranslate(nextScale, this.viewHeightVp);
    this.videoTranslateX = clamp(this.videoTranslateX, -maxX, maxX);
    this.videoTranslateY = clamp(this.videoTranslateY, -maxY, maxY);
  }

  private onPinchEnd(): void {
    if (this.pinchIgnored) {
      return;
    }
    if (this.videoScale <= 1.03) {
      this.resetZoom(true);
      this.log('GESTURE pinch reset to 1.0');
    } else {
      this.log('GESTURE pinch scale=' + this.videoScale.toFixed(2));
    }
  }

  private applyBrightness(value: number): void {
    const win: window.Window | undefined = this.win;
    if (win === undefined) {
      return;
    }
    win.setWindowBrightness(clamp(value, 0, 1)).catch((err: BusinessError) => {
      this.log('setWindowBrightness failed code=' + err.code);
    });
  }

  // ---------------------------------------------------------------------
  // Subtitles (F3): external parser/renderer + embedded track selection
  // ---------------------------------------------------------------------

  /**
   * External text subtitles are parsed and rendered by the app itself, so a
   * playback-time switch does not need the AVPlayer reset+reopen dance that
   * the system addSubtitle path requires. Embedded tracks are only selected
   * through the engine; their text extraction is a documented M1 limitation.
   */
  private bindSubtitleFile(fileKey: string): void {
    this.closePgsSubtitle();
    this.pgsSeekInFlight = false;
    if (fileKey !== this.subtitleMediaKey) {
      this.subtitleMediaKey = fileKey;
      this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.FOLLOW_TRACK;
    }
    this.embeddedSubtitleRequest++;
    this.embeddedSubtitle = new EmbeddedSubtitleSnapshot();
    this.embeddedSubtitleSelectionFailed = false;
    this.subtitleFilePreferred = false;
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined) {
      return;
    }
    subtitle.setFileKey(fileKey);
    this.syncSubtitleSettingsFromController();
    this.updateSubtitleStatuses();
    this.forceSubtitleRefresh();
    subtitle.restoreSavedTracks().then((): void => {
      if (this.disposed) {
        return;
      }
      this.updateSubtitleStatuses();
      this.forceSubtitleRefresh();
    }).catch((): void => {
      this.log('SUB restore skipped');
    });
  }

  private syncSubtitleSettingsFromController(): void {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined) {
      return;
    }
    const style: SubtitleStyleConfig = subtitle.getStyle();
    this.subtitleDual = subtitle.isDual();
    this.subtitleOffsetPrimary = subtitle.offsetOf(SUBTITLE_TARGET_PRIMARY);
    this.subtitleOffsetSecondary = subtitle.offsetOf(SUBTITLE_TARGET_SECONDARY);
    this.subtitlePrimaryEncoding = subtitle.encodingChoiceOf(SUBTITLE_TARGET_PRIMARY);
    this.subtitleSecondaryEncoding = subtitle.encodingChoiceOf(SUBTITLE_TARGET_SECONDARY);
    this.subtitleFontPct = style.fontScalePct;
    this.subtitleColor = style.color;
    this.subtitleOutline = style.outline;
    this.subtitleShadow = style.shadow;
    this.subtitleBackground = style.background;
    this.subtitlePosition = style.position;
  }

  private updateSubtitleStatuses(): void {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined) {
      return;
    }
    const primary: SubtitleTrackStatus = subtitle.status(SUBTITLE_TARGET_PRIMARY);
    const secondary: SubtitleTrackStatus = subtitle.status(SUBTITLE_TARGET_SECONDARY);
    this.subtitlePrimaryLabel = this.pgsLabel.length > 0 ? this.pgsLabel : (primary.ready ? primary.label : '');
    this.subtitlePrimaryMeta = this.pgsPresenter.selected()?.format ?? primary.meta;
    this.subtitlePrimaryDetected = this.pgsLabel.length > 0 ? '' : primary.encoding;
    this.subtitleSecondaryLabel = secondary.ready ? secondary.label : '';
    this.subtitleSecondaryMeta = secondary.meta;
    this.subtitleSecondaryDetected = secondary.encoding;
  }

  private refreshSubtitles(timeMs: number, force: boolean): void {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined) {
      return;
    }
    const now: number = Date.now();
    if (!force && now - this.lastSubtitleRefreshAt < 80) {
      return;
    }
    this.lastSubtitleRefreshAt = now;
    const frame = subtitle.refresh(timeMs, this.embeddedSubtitle, this.preferSubtitleFiles());
    this.subtitlePerfCount++;
    this.subtitlePerfTotalMs += frame.lookupMs;
    if (frame.lookupMs > this.subtitlePerfMaxMs) {
      this.subtitlePerfMaxMs = frame.lookupMs;
    }
    if (force || frame.signature !== this.lastSubtitleSignature) {
      this.lastSubtitleSignature = frame.signature;
      this.subtitlePrimary = frame.primary;
      this.subtitleSecondary = frame.secondary;
    }
    this.recomputeSubtitleLayout();
    const refreshMs: number = Math.max(0, Date.now() - now);
    this.subtitlePerfRefreshTotalMs += refreshMs;
    if (refreshMs > this.subtitlePerfRefreshMaxMs) {
      this.subtitlePerfRefreshMaxMs = refreshMs;
    }
    if (this.subtitlePerfCount >= 200 || (this.subtitlePerfCount >= 20 &&
      now - this.subtitlePerfLastLogAt > 5000)) {
      const average: number = this.subtitlePerfTotalMs / Math.max(1, this.subtitlePerfCount);
      const refreshAverage: number =
        this.subtitlePerfRefreshTotalMs / Math.max(1, this.subtitlePerfCount);
      this.log('SUB PERF lookups=' + this.subtitlePerfCount + ' lookup avg=' +
        average.toFixed(2) + 'ms max=' + this.subtitlePerfMaxMs + 'ms refresh avg=' +
        refreshAverage.toFixed(2) + 'ms max=' + this.subtitlePerfRefreshMaxMs + 'ms');
      this.subtitlePerfLastLogAt = now;
      this.subtitlePerfCount = 0;
      this.subtitlePerfTotalMs = 0;
      this.subtitlePerfMaxMs = 0;
      this.subtitlePerfRefreshTotalMs = 0;
      this.subtitlePerfRefreshMaxMs = 0;
    }
  }

  /**
   * Boxes are stored in state and refreshed explicitly. This avoids relying on
   * a deep builder re-evaluation after the OSD opacity animation and keeps the
   * subtitle/control-panel collision logic deterministic.
   */
  private recomputeSubtitleLayout(): void {
    const metrics: SubtitleLayoutMetrics = this.subtitleMetrics();
    if (!this.sameSubtitleBox(this.subtitlePrimaryBoxState, metrics.primary)) {
      this.subtitlePrimaryBoxState = metrics.primary;
    }
    if (!this.sameSubtitleBox(this.subtitleSecondaryBoxState, metrics.secondary)) {
      this.subtitleSecondaryBoxState = metrics.secondary;
    }
    const visible: boolean = this.subtitleVisible();
    if (this.subtitleOverlayVisible !== visible) {
      this.subtitleOverlayVisible = visible;
    }
  }

  private sameSubtitleBox(a: SubtitleBoxMetrics, b: SubtitleBoxMetrics): boolean {
    return a.visible === b.visible &&
      Math.abs(a.topVp - b.topVp) < 0.1 &&
      Math.abs(a.leftVp - b.leftVp) < 0.1 &&
      Math.abs(a.widthVp - b.widthVp) < 0.1 &&
      Math.abs(a.heightVp - b.heightVp) < 0.1 &&
      Math.abs(a.fontSizeVp - b.fontSizeVp) < 0.1 &&
      Math.abs(a.lineHeightVp - b.lineHeightVp) < 0.1 &&
      a.align === b.align &&
      Math.abs(a.outlineVp - b.outlineVp) < 0.1 &&
      Math.abs(a.shadowVp - b.shadowVp) < 0.1 &&
      Math.abs(a.backgroundOpacity - b.backgroundOpacity) < 0.01;
  }

  private forceSubtitleRefresh(): void {
    this.lastSubtitleRefreshAt = 0;
    this.lastSubtitleSignature = '';
    this.refreshSubtitles(this.positionMs, true);
    this.refreshPgsSubtitle(this.positionMs);
  }

  private canPickPgs(target: number): boolean {
    return target === SUBTITLE_TARGET_PRIMARY && this.controller?.currentItem?.spec.kind === MediaKind.FD &&
      this.videoWidthPx > 0 && this.videoHeightPx > 0 && !this.livePlayback;
  }

  private refreshPgsSubtitle(timeMs: number): void {
    if (this.pgsPresenter.selected() === undefined) {
      return;
    }
    const adjusted: number = timeMs - this.subtitleOffsetPrimary;
    if (this.disposed || this.pageHidden || this.surfaceLost || this.seekInFlight || this.pgsSeekInFlight ||
      this.ended || this.hasError() || adjusted < 0 || !this.preferSubtitleFiles()) {
      this.pgsPresenter.suspend();
      return;
    }
    this.pgsPresenter.refresh(adjusted);
  }

  private closePgsSubtitle(): void {
    this.pgsSelection++;
    this.closeVobSubIndex();
    this.pendingPgsFile?.close();
    this.pendingPgsFile = undefined;
    this.pgsPresenter.setFile();
    this.pgsLabel = '';
  }

  private closeVobSubIndex(): void {
    const index: fs.File | undefined = this.pendingVobSubIndex;
    this.pendingVobSubIndex = undefined;
    if (index !== undefined) {
      SubtitlePgsFile.closeLocal(index);
    }
  }

  private handlePgsFailure(file: SubtitlePgsFile): void {
    if (this.pgsPresenter.selected() !== file || this.disposed) {
      return;
    }
    this.closePgsSubtitle();
    this.updateSubtitleStatuses();
    if (!this.subtitleHasAnyTrack()) {
      this.subtitleFilePreferred = false;
    }
    this.forceSubtitleRefresh();
    this.showToast(this.resourceText(file.format === 'VobSub' ? $r('app.string.player_subtitle_vobsub_unavailable') :
      $r('app.string.player_subtitle_pgs_unavailable')));
  }

  private async pickVobSub(context: common.UIAbilityContext, picked: SubtitlePickedFile,
    current: () => boolean): Promise<SubtitlePgsFile | undefined> {
    let index: fs.File | undefined = undefined;
    let data: fs.File | undefined = undefined;
    try {
      index = SubtitlePgsFile.openLocal(picked.vobSubIndexUri);
      this.pendingVobSubIndex = index;
      const label: string = this.resourceText($r('app.string.player_subtitle_vobsub_partner'));
      const partner: string | undefined = await SubtitleFileLoader.pickVobSubPartner(context, label);
      if (partner === undefined || !current() || this.pendingVobSubIndex !== index ||
        this.controller?.isSourceTransitioning() !== false) {
        return undefined;
      }
      data = SubtitlePgsFile.openLocal(partner);
      return SubtitlePgsFile.openPair(index, data, context.cacheDir, picked.name);
    } catch (error) {
      if (current()) {
        this.showToast(this.resourceText($r('app.string.player_subtitle_vobsub_unavailable')));
      }
      return undefined;
    } finally {
      if (data !== undefined) {
        SubtitlePgsFile.closeLocal(data);
      }
      if (index !== undefined && this.pendingVobSubIndex === index) {
        this.closeVobSubIndex();
      }
    }
  }

  private async loadPgsSubtitle(subtitle: SubtitleController, picked: SubtitlePickedFile,
    current: () => boolean, prepared?: SubtitlePgsFile): Promise<void> {
    if (!current() || this.controller?.isSourceTransitioning() !== false) {
      prepared?.close();
      return;
    }
    let file: SubtitlePgsFile | undefined = undefined;
    let committed: boolean = false;
    try {
      file = prepared ?? SubtitlePgsFile.open(picked.pgsUri, picked.name);
      this.pendingPgsFile = file;
      const initial = await file.frame(Math.max(0, Math.floor(this.positionMs - this.subtitleOffsetPrimary)));
      if (!current() || this.controller?.isSourceTransitioning() !== false) {
        return;
      }
      subtitle.clear(SUBTITLE_TARGET_PRIMARY);
      this.embeddedSubtitleRequest++;
      this.embeddedSubtitleSelectionFailed = false;
      this.subtitleFilePreferred = true;
      this.pgsPresenter.setFile(file, initial);
      this.pgsLabel = file.label;
      committed = true;
      this.updateSubtitleStatuses();
      this.forceSubtitleRefresh();
      this.showToast(this.resourceText($r('app.string.player_subtitle_file_loaded'), picked.name));
    } catch (error) {
      if (current()) {
        this.showToast(this.resourceText(picked.vobSubIndexUri.length > 0 ?
          $r('app.string.player_subtitle_vobsub_unavailable') : $r('app.string.player_subtitle_pgs_unavailable')));
      }
    } finally {
      if (this.pendingPgsFile === file) {
        this.pendingPgsFile = undefined;
      }
      if (!committed) {
        file?.close();
      }
    }
  }

  private subtitleDisplayText(display: SubtitleTrackDisplay): string {
    let text: string = '';
    for (let i = 0; i < display.spans.length; i++) {
      text += display.spans[i].text;
    }
    text = oneLine(text);
    return text.length > 48 ? text.substring(0, 48) + '…' : text;
  }

  private subtitleStyleConfig(): SubtitleStyleConfig {
    const style: SubtitleStyleConfig = new SubtitleStyleConfig();
    style.fontScalePct = this.subtitleFontPct;
    style.color = this.subtitleColor;
    style.outline = this.subtitleOutline;
    style.shadow = this.subtitleShadow;
    style.background = this.subtitleBackground;
    style.position = this.subtitlePosition;
    return style;
  }

  private commitSubtitleStyle(reason: string): void {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined) {
      return;
    }
    subtitle.setStyle(this.subtitleStyleConfig());
    this.forceSubtitleRefresh();
    this.log('ACTION subtitle-style reason=' + reason);
  }

  private subtitleLayoutInput(): SubtitleLayoutInput {
    const input: SubtitleLayoutInput = new SubtitleLayoutInput();
    input.viewWidthVp = this.viewWidthVp;
    input.viewHeightVp = this.viewHeightVp;
    input.safeTop = this.safeTop;
    input.safeBottom = this.safeBottom;
    input.safeLeft = this.safeLeft;
    input.safeRight = this.safeRight;
    input.osdVisible = this.hasSubtitleControlInset();
    input.bottomInsetVp = this.subtitleBottomInset();
    input.primary = this.subtitlePrimary;
    input.secondary = this.subtitleSecondary;
    input.style = this.subtitleStyleConfig();
    input.dual = this.subtitleDual;
    return input;
  }

  private subtitleMetrics(): SubtitleLayoutMetrics {
    return SubtitleLayout.compute(this.subtitleLayoutInput());
  }

  private subtitleBottomInset(): number {
    const safeInset: number = this.safeBottom + 18;
    if (!this.hasSubtitleControlInset()) {
      return safeInset;
    }
    return this.bottomControlsHeightVp > 0 ? Math.max(safeInset, this.bottomControlsHeightVp) : this.viewHeightVp;
  }

  private hasSubtitleControlInset(): boolean {
    return !this.locked && (this.osdOpacity > 0.05 || this.osdHideFinish !== undefined);
  }

  private updateBottomControlArea(area: Area): void {
    const height: number = parseFloat(area.height.toString());
    if (!Number.isFinite(height) || height <= 0 || height === this.bottomControlsHeightVp) {
      return;
    }
    this.bottomControlsHeightVp = height;
    this.recomputeSubtitleLayout();
  }

  private subtitleVisible(): boolean {
    if (this.hasError() || this.surfaceLost || this.initialLoadingVisible() ||
      this.activeSheet !== PlayerSheetKind.NONE) {
      return false;
    }
    return this.subtitlePrimaryBoxState.visible ||
      (this.subtitleDual && this.subtitleSecondaryBoxState.visible);
  }

  private subtitleActive(): boolean {
    return this.embeddedSubtitleEnabled() || (!this.blocksSubtitleFiles() && this.subtitleHasAnyTrack());
  }

  private subtitleFontSizePx(box: SubtitleBoxMetrics): string {
    return this.getUIContext().vp2px(Math.max(1, box.fontSizeVp)) + 'px';
  }

  private subtitleLineHeightPx(box: SubtitleBoxMetrics): string {
    return this.getUIContext().vp2px(Math.max(1, box.lineHeightVp)) + 'px';
  }

  private subtitleShadows(box: SubtitleBoxMetrics): ShadowOptions[] {
    const shadows: ShadowOptions[] = [];
    const outline: number = Math.max(0, box.outlineVp);
    if (outline > 0.05) {
      shadows.push({ radius: 0, color: '#000000', offsetX: outline, offsetY: 0 });
      shadows.push({ radius: 0, color: '#000000', offsetX: -outline, offsetY: 0 });
      shadows.push({ radius: 0, color: '#000000', offsetX: 0, offsetY: outline });
      shadows.push({ radius: 0, color: '#000000', offsetX: 0, offsetY: -outline });
    }
    if (box.shadowVp > 0.05) {
      shadows.push({
        radius: box.shadowVp * 1.6,
        color: '#B3000000',
        offsetX: 0,
        offsetY: box.shadowVp * 0.7
      });
    }
    return shadows;
  }

  private subtitleBackgroundColor(box: SubtitleBoxMetrics): string {
    if (box.backgroundOpacity <= 0) {
      return '#00000000';
    }
    const alpha: number = Math.max(0, Math.min(255,
      Math.round(box.backgroundOpacity * 255)));
    let hex: string = alpha.toString(16).toUpperCase();
    if (hex.length === 1) {
      hex = '0' + hex;
    }
    return '#' + hex + '000000';
  }

  private subtitleTextAlign(display: SubtitleTrackDisplay): TextAlign {
    if (display.align === SubtitleAlign.START) {
      return TextAlign.Start;
    }
    if (display.align === SubtitleAlign.END) {
      return TextAlign.End;
    }
    return TextAlign.Center;
  }

  private async pickSubtitle(target: number): Promise<void> {
    const context: common.UIAbilityContext | undefined = this.context;
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (context === undefined || subtitle === undefined || this.subtitlePickerBusy || !this.canUseExternalSubtitle(target)) {
      return;
    }
    const itemId: string = this.currentItemId;
    const controller: PlayerController | undefined = this.controller;
    const item: MediaItem | undefined = controller?.currentItem;
    const dash: boolean = item?.spec.isDash() === true;
    const pgsSelection: number = this.pgsSelection;
    const allowPgs: boolean = this.canPickPgs(target);
    let request: number = this.embeddedSubtitleRequest;
    const current = (): boolean => !this.disposed && itemId === this.currentItemId &&
      controller === this.controller && item === controller?.currentItem &&
      subtitle === this.subtitleController && request === this.embeddedSubtitleRequest && pgsSelection === this.pgsSelection;
    this.subtitlePickerBusy = true;
    try {
      const picked: SubtitlePickedFile | undefined = await SubtitleFileLoader.pick(context, allowPgs);
      if (picked === undefined || !current()) {
        return;
      }
      if (picked.pgsUri.length > 0) {
        await this.loadPgsSubtitle(subtitle, picked, current);
        return;
      }
      if (picked.vobSubIndexUri.length > 0) {
        const paired: SubtitlePgsFile | undefined = await this.pickVobSub(context, picked, current);
        if (paired !== undefined) {
          await this.loadPgsSubtitle(subtitle, picked, current, paired);
        }
        return;
      }
      const result: SubtitleLoadResult = await subtitle.loadPicked(target, picked);
      if (!current()) {
        return;
      }
      if (result.status.ready) {
        if (target === SUBTITLE_TARGET_PRIMARY && this.pgsLabel.length > 0) {
          this.closePgsSubtitle();
        }
        request = ++this.embeddedSubtitleRequest;
        this.embeddedSubtitleSelectionFailed = false;
        if (dash || target === SUBTITLE_TARGET_PRIMARY || !this.displaysEmbeddedSubtitle()) {
          this.subtitleFilePreferred = true;
        }
      }
      this.applySubtitleLoadResult(target, result);
      if (result.status.ready) {
        this.showToast(this.resourceText($r('app.string.player_subtitle_file_loaded'), picked.name));
      }
    } catch (err) {
      if (current()) {
        this.log('SUB picker/load failed');
        this.showToast(this.subtitleErrorText(err));
      }
    } finally {
      this.subtitlePickerBusy = false;
    }
  }

  private async loadSubtitleDemo(target: number, demo: SubtitleDemo): Promise<void> {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (!DEBUG_DIAGNOSTICS_ENABLED || subtitle === undefined || this.subtitlePickerBusy ||
      !this.canUseExternalSubtitle(target)) {
      return;
    }
    this.subtitlePickerBusy = true;
    try {
      const result: SubtitleLoadResult = await subtitle.loadDemo(target, demo);
      if (target === SUBTITLE_TARGET_PRIMARY && result.status.ready && this.pgsLabel.length > 0) {
        this.closePgsSubtitle();
      }
      this.applySubtitleLoadResult(target, result);
      this.showToast('已加载 ' + demo.label + ' · ' + result.cueCount + ' 条');
    } catch (err) {
      this.log('SUB demo load failed name=' + demo.rawfile);
      this.showToast(this.subtitleErrorText(err));
    } finally {
      this.subtitlePickerBusy = false;
    }
  }

  private applySubtitleLoadResult(target: number, result: SubtitleLoadResult): void {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (target === SUBTITLE_TARGET_PRIMARY) {
      this.subtitlePrimaryLabel = result.status.label;
      this.subtitlePrimaryMeta = result.status.meta;
      this.subtitlePrimaryDetected = result.encoding;
      if (subtitle !== undefined) {
        this.subtitlePrimaryEncoding = subtitle.encodingChoiceOf(SUBTITLE_TARGET_PRIMARY);
      }
    } else {
      this.subtitleSecondaryLabel = result.status.label;
      this.subtitleSecondaryMeta = result.status.meta;
      this.subtitleSecondaryDetected = result.encoding;
      if (subtitle !== undefined) {
        this.subtitleSecondaryEncoding = subtitle.encodingChoiceOf(SUBTITLE_TARGET_SECONDARY);
      }
      if (!this.subtitleDual) {
        this.subtitleDual = true;
        if (subtitle !== undefined) {
          subtitle.setDual(true);
        }
      }
    }
    this.subtitleNote = result.warning;
    this.forceSubtitleRefresh();
  }

  private async setSubtitleEncoding(target: number, choice: string): Promise<void> {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined || this.subtitlePickerBusy || !this.canUseExternalSubtitle(target)) {
      return;
    }
    this.subtitlePickerBusy = true;
    try {
      const result: SubtitleLoadResult = await subtitle.setEncoding(target, choice);
      this.applySubtitleLoadResult(target, result);
      this.showToast('字幕编码已切换为 ' + SubtitleEncodings.label(choice));
    } catch (err) {
      this.showToast(this.subtitleErrorText(err));
    } finally {
      this.subtitlePickerBusy = false;
    }
  }

  private clearSubtitle(target: number): void {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined) {
      return;
    }
    if (target === SUBTITLE_TARGET_PRIMARY) {
      this.closePgsSubtitle();
    }
    subtitle.clear(target);
    if (this.pgsPresenter.selected() === undefined && !subtitle.hasAny()) {
      this.subtitleFilePreferred = false;
    }
    if (target === SUBTITLE_TARGET_PRIMARY) {
      this.subtitlePrimaryLabel = '';
      this.subtitlePrimaryMeta = '';
      this.subtitlePrimaryDetected = '';
      this.subtitlePrimaryEncoding = SubtitleEncodings.AUTO;
    } else {
      this.subtitleSecondaryLabel = '';
      this.subtitleSecondaryMeta = '';
      this.subtitleSecondaryDetected = '';
      this.subtitleSecondaryEncoding = SubtitleEncodings.AUTO;
      this.subtitleDual = false;
      subtitle.setDual(false);
    }
    this.subtitleNote = '';
    this.forceSubtitleRefresh();
    this.log('ACTION subtitle-clear target=' + target);
    this.showToast('已关闭字幕');
  }

  private async clearAllSubtitles(): Promise<void> {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined) {
      return;
    }
    const itemId: string = this.currentItemId;
    const controller: PlayerController | undefined = this.controller;
    const item: MediaItem | undefined = controller?.currentItem;
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const network: boolean = item?.spec.kind === MediaKind.URL;
    const local: boolean = item?.spec.kind === MediaKind.FD;
    const epoch: number = consent.networkEpoch();
    const request: number = ++this.embeddedSubtitleRequest;
    const needsDeselect: boolean = this.embeddedSubtitle.selecting || this.embeddedSubtitle.trackIndex >= 0 ||
      this.embeddedSubtitleDisplay === EmbeddedSubtitleDisplay.HIDDEN;
    const current = (): boolean => !this.disposed && !this.pageHidden && itemId === this.currentItemId &&
      controller === this.controller && item === controller?.currentItem &&
      subtitle === this.subtitleController && request === this.embeddedSubtitleRequest &&
      (!network || consent.isCurrent(epoch));
    this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.HIDDEN;
    this.closePgsSubtitle();
    subtitle.clearAll();
    this.subtitleFilePreferred = false;
    this.embeddedSubtitleSelectionFailed = false;
    this.subtitlePrimaryLabel = '';
    this.subtitlePrimaryMeta = '';
    this.subtitleSecondaryLabel = '';
    this.subtitleSecondaryMeta = '';
    this.subtitlePrimaryDetected = '';
    this.subtitleSecondaryDetected = '';
    this.subtitlePrimaryEncoding = SubtitleEncodings.AUTO;
    this.subtitleSecondaryEncoding = SubtitleEncodings.AUTO;
    this.subtitleDual = false;
    this.subtitleNote = '';
    this.forceSubtitleRefresh();
    this.log('ACTION subtitle-clear-all');
    let embeddedClosed: boolean = !needsDeselect;
    if (needsDeselect && !local && controller !== undefined && current() && !controller.isSourceTransitioning()) {
      try {
        await controller.selectEmbeddedSubtitle(-1);
        embeddedClosed = !controller.isSourceTransitioning() &&
          this.embeddedSubtitle.trackIndex < 0 && !this.embeddedSubtitle.selecting;
      } catch (err) {
        if (current()) {
          this.logError('embedded subtitle deselect failed', err as BusinessError);
        }
      }
    }
    if (current()) {
      if (embeddedClosed) {
        this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.OFF;
      }
      const message: Resource = embeddedClosed ? $r('app.string.player_subtitle_all_cleared') :
        local ? $r('app.string.player_subtitle_files_cleared_embedded_hidden') :
        $r('app.string.player_subtitle_files_cleared_native_unconfirmed');
      this.showToast(this.resourceText(message));
    }
  }

  private setSubtitleDual(enabled: boolean): void {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined) {
      return;
    }
    this.subtitleDual = enabled;
    subtitle.setDual(enabled);
    this.forceSubtitleRefresh();
    this.log('ACTION subtitle-dual=' + enabled);
  }

  private setSubtitleOffsetStep(step: number): void {
    if (step !== 10 && step !== 50 && step !== 100) {
      return;
    }
    this.subtitleOffsetStep = step;
    this.log('ACTION subtitle-offset-step=' + step);
  }

  private adjustSubtitleOffset(target: number, deltaMs: number): void {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined) {
      return;
    }
    const value: number = subtitle.adjustOffset(target, deltaMs);
    if (target === SUBTITLE_TARGET_PRIMARY) {
      this.subtitleOffsetPrimary = value;
    } else {
      this.subtitleOffsetSecondary = value;
    }
    this.forceSubtitleRefresh();
    this.log('ACTION subtitle-offset target=' + target + ' value=' + value);
  }

  private resetSubtitleOffset(target: number): void {
    const subtitle: SubtitleController | undefined = this.subtitleController;
    if (subtitle === undefined) {
      return;
    }
    subtitle.resetOffset(target);
    if (target === SUBTITLE_TARGET_PRIMARY) {
      this.subtitleOffsetPrimary = 0;
    } else {
      this.subtitleOffsetSecondary = 0;
    }
    this.forceSubtitleRefresh();
    this.log('ACTION subtitle-offset-reset target=' + target);
  }

  private setSubtitleFont(pct: number): void {
    this.subtitleFontPct = pct;
    this.commitSubtitleStyle('font');
  }

  private setSubtitleColor(color: string): void {
    this.subtitleColor = color;
    this.commitSubtitleStyle('color');
  }

  private setSubtitleOutline(enabled: boolean): void {
    this.subtitleOutline = enabled;
    this.commitSubtitleStyle('outline');
  }

  private setSubtitleShadow(enabled: boolean): void {
    this.subtitleShadow = enabled;
    this.commitSubtitleStyle('shadow');
  }

  private setSubtitleBackground(enabled: boolean): void {
    this.subtitleBackground = enabled;
    this.commitSubtitleStyle('background');
  }

  private setSubtitlePosition(position: SubtitlePosition): void {
    this.subtitlePosition = position;
    this.commitSubtitleStyle('position');
  }

  private preferSubtitleFiles(): boolean {
    return this.subtitleFilePreferred || this.embeddedSubtitleDisplay !== EmbeddedSubtitleDisplay.FOLLOW_TRACK;
  }

  private embeddedSubtitleEnabled(): boolean {
    return this.embeddedSubtitleDisplay === EmbeddedSubtitleDisplay.FOLLOW_TRACK &&
      (this.embeddedSubtitle.selecting || this.embeddedSubtitle.trackIndex >= 0);
  }

  private displaysEmbeddedSubtitle(): boolean {
    return this.embeddedSubtitle.hasTimedText && !this.preferSubtitleFiles();
  }

  private blocksSubtitleFiles(): boolean {
    return this.embeddedSubtitle.blocksExternal && this.displaysEmbeddedSubtitle();
  }

  private canUseExternalSubtitle(target: number): boolean {
    return !this.blocksSubtitleFiles() && (target !== SUBTITLE_TARGET_PRIMARY || !this.displaysEmbeddedSubtitle());
  }

  private async chooseEmbeddedSubtitle(trackIndex: number): Promise<boolean> {
    const controller: PlayerController | undefined = this.controller;
    const item: MediaItem | undefined = controller?.currentItem;
    const hide: boolean = trackIndex < 0;
    if (controller === undefined || item === undefined || (!hide && this.subtitlePickerBusy)) {
      return false;
    }
    if (!hide && this.stateText === PlayerState.ENDED) {
      this.showToast(this.resourceText(this.livePlayback ? $r('app.string.player_live_reconnect_before_track') :
        $r('app.string.player_subtitle_replay_to_select')));
      return false;
    }
    const request: number = ++this.embeddedSubtitleRequest;
    const itemId: string = this.currentItemId;
    const consent: PrivacyConsentService = PrivacyConsentService.instance();
    const epoch: number = consent.networkEpoch();
    const current = (): boolean => !this.disposed && !this.pageHidden && request === this.embeddedSubtitleRequest &&
      controller === this.controller && item === controller.currentItem && itemId === this.currentItemId &&
      (item.spec.kind !== MediaKind.URL || consent.isCurrent(epoch));
    this.embeddedSubtitleSelectionFailed = false;
    if (hide) {
      this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.HIDDEN;
      this.forceSubtitleRefresh();
    }
    if (!current()) {
      return false;
    }
    if (hide && item.spec.kind === MediaKind.FD) {
      // The selected FD track keeps delivering timed cues while its overlay is hidden.
      this.showToast(this.resourceText($r('app.string.player_subtitle_embedded_hidden_local')));
      return true;
    }
    if (!hide && this.embeddedSubtitleDisplay === EmbeddedSubtitleDisplay.OFF) {
      this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.HIDDEN;
    }
    try {
      await controller.selectEmbeddedSubtitle(trackIndex);
      if (!current() || controller.isSourceTransitioning()) {
        return false;
      }
      if (hide) {
        const confirmed: boolean = this.embeddedSubtitle.trackIndex < 0 && !this.embeddedSubtitle.selecting;
        if (confirmed) {
          this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.OFF;
        }
        this.showToast(this.resourceText(confirmed ? $r('app.string.player_subtitle_embedded_off_confirmed') :
          $r('app.string.player_subtitle_embedded_hidden')));
        return true;
      }
      if (this.embeddedSubtitle.trackIndex !== trackIndex || this.embeddedSubtitle.selecting) {
        return false;
      }
      this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.FOLLOW_TRACK;
      this.subtitleFilePreferred = false;
      if (this.pgsLabel.length > 0) {
        this.closePgsSubtitle();
        this.updateSubtitleStatuses();
      }
      this.forceSubtitleRefresh();
      return true;
    } catch (err) {
      if (current()) {
        this.logError('embedded subtitle select failed', err as BusinessError);
        if (hide) {
          this.showToast(this.resourceText($r('app.string.player_subtitle_embedded_hidden')));
          return true;
        }
        this.embeddedSubtitleSelectionFailed = true;
        const message: Resource = this.displaysEmbeddedSubtitle() ?
          $r('app.string.player_subtitle_switch_failed') : $r('app.string.player_subtitle_unconfirmed_file');
        this.showToast(this.resourceText(message));
      }
      return false;
    }
  }

  private subtitleErrorText(err: Error): string {
    const business: BusinessError = err as BusinessError;
    if (business.code === 13900012 || business.code === 201) {
      return '没有读取该文件的权限，请重新选择字幕文件';
    }
    if (business.code !== undefined) {
      return '字幕加载失败（' + business.code + '）';
    }
    return '字幕加载失败，请检查文件格式';
  }

  private subtitleHasTrack(target: number): boolean {
    return target === SUBTITLE_TARGET_PRIMARY ?
      this.subtitlePrimaryLabel.length > 0 : this.subtitleSecondaryLabel.length > 0;
  }

  private subtitleHasAnyTrack(): boolean {
    return this.subtitlePrimaryLabel.length > 0 || this.subtitleSecondaryLabel.length > 0;
  }

  private subtitleTrackTitle(target: number): string {
    if (target === SUBTITLE_TARGET_PRIMARY) {
      return this.subtitlePrimaryLabel.length > 0 ? this.subtitlePrimaryLabel : '未加载';
    }
    return this.subtitleSecondaryLabel.length > 0 ? this.subtitleSecondaryLabel : '未加载';
  }

  private subtitleTrackMeta(target: number): string {
    if (target === SUBTITLE_TARGET_PRIMARY) {
      if (this.subtitlePrimaryMeta.length === 0 && this.canPickPgs(target)) {
        return this.resourceText($r('app.string.player_subtitle_local_formats'));
      }
      return this.subtitlePrimaryMeta.length > 0 ? this.subtitlePrimaryMeta :
        '选择示例或从文件中选择 SRT、VTT、ASS、SSA、SMI、SUB、TTML';
    }
    return this.subtitleSecondaryMeta.length > 0 ? this.subtitleSecondaryMeta :
      '为第二语言加载一个字幕文件';
  }

  private subtitleEncodingText(target: number): string {
    const detected: string = target === SUBTITLE_TARGET_PRIMARY ?
      this.subtitlePrimaryDetected : this.subtitleSecondaryDetected;
    const choice: string = target === SUBTITLE_TARGET_PRIMARY ?
      this.subtitlePrimaryEncoding : this.subtitleSecondaryEncoding;
    if (detected.length === 0) {
      return '未识别';
    }
    return SubtitleEncodings.label(detected) +
      (choice === SubtitleEncodings.AUTO ? '（自动）' : '（手动）');
  }

  private subtitleEncodingChoice(target: number): string {
    return target === SUBTITLE_TARGET_PRIMARY ?
      this.subtitlePrimaryEncoding : this.subtitleSecondaryEncoding;
  }

  private subtitleOffsetValue(target: number): number {
    return target === SUBTITLE_TARGET_PRIMARY ?
      this.subtitleOffsetPrimary : this.subtitleOffsetSecondary;
  }

  private subtitleDemoActive(target: number, demo: SubtitleDemo): boolean {
    const label: string = target === SUBTITLE_TARGET_PRIMARY ?
      this.subtitlePrimaryLabel : this.subtitleSecondaryLabel;
    return label === demo.label;
  }

  // ---------------------------------------------------------------------
  // Derived UI
  // ---------------------------------------------------------------------

  private audioTracks(): TrackInfo[] {
    const result: TrackInfo[] = [];
    for (let i = 0; i < this.tracks.length; i++) {
      if (this.tracks[i].kind === TrackKind.AUDIO) {
        result.push(this.tracks[i]);
      }
    }
    return result;
  }

  private subtitleTracks(): TrackInfo[] {
    const result: TrackInfo[] = [];
    for (let i = 0; i < this.tracks.length; i++) {
      if (this.tracks[i].kind === TrackKind.SUBTITLE) {
        result.push(this.tracks[i]);
      }
    }
    return result;
  }

  private displayPositionMs(): number {
    return this.dragging ? this.dragPreviewMs : this.shownPositionMs;
  }

  private timeLabel(): string {
    return formatTimeWithDuration(this.displayPositionMs(), this.durationMs) +
      ' / ' + formatTime(this.durationMs);
  }

  private stateChipVisible(): boolean {
    return this.stateText !== PlayerState.PLAYING && !this.hasError() && !this.ended;
  }

  private sourceSubtitle(): string {
    const source: string = oneLine(this.sourceText);
    const title: string = oneLine(this.titleText);
    if (source.length === 0 || source === title || source === MediaKind.FD) {
      return '';
    }
    return source;
  }

  private oneHandOffset(): number {
    if (!this.oneHandMode || !this.isCompactPortrait) {
      return 0;
    }
    return Math.min(140, this.windowHeightVp * 0.18);
  }

  private bottomPadding(): number {
    return this.safeBottom + (this.isLandscape ? 6 : 10);
  }

  private topPadding(): number {
    // Landscape fullscreen hides the status bar: dock the top bar to the edge
    // instead of reserving the portrait status-bar fallback.
    return this.isLandscape ? Math.max(6, this.systemTopVp) : this.safeTop + 8;
  }

  private sidePadding(): number {
    return this.isLandscape ? 16 : 12;
  }

  private controlGap(): number {
    return this.isLandscape ? 10 : 8;
  }

  /** Preferred spacing, reduced when five buttons would not fit. */
  private actionSpacing(): number {
    const available: number = this.windowWidthVp - this.safeLeft - this.safeRight - 2 * this.sidePadding() - 20;
    const fitting: number = (available - 5 * PlayerSizes.TOUCH_TARGET) / 4;
    return Math.max(2, Math.min(this.isLandscape ? 24 : 16, fitting));
  }

  private contentMaxWidth(): number {
    return this.windowWidthVp >= 900 ? PlayerSizes.CONTROLS_MAX_WIDTH : this.windowWidthVp;
  }

  private canUseOneHand(): boolean {
    return this.isCompactPortrait;
  }

  // ---------------------------------------------------------------------
  // Builders: overlays
  // ---------------------------------------------------------------------

  @Builder
  private loadingOverlay() {
    if (this.initialLoadingVisible() && this.activeSheet === PlayerSheetKind.NONE) {
      Column({ space: 12 }) {
        LoadingProgress().width(40).height(40).color(PlayerColors.TEXT_PRIMARY)
        Text(this.stateText === PlayerState.PREPARING ? '正在打开…' :
          (this.stateText === PlayerState.READY ? '准备播放…' : '加载中…'))
          .fontSize(15)
          .fontColor(PlayerColors.TEXT_PRIMARY)
        Text(this.sourceSubtitle())
          .fontSize(11)
          .fontColor(PlayerColors.TEXT_TERTIARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 24, right: 24 })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(PlayerColors.PAGE_BG)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder
  private surfaceLostOverlay() {
    if (this.surfaceLost && !this.inlineSurfaceUnavailable && !this.hasError() && this.activeSheet === PlayerSheetKind.NONE) {
      Column({ space: 10 }) {
        LoadingProgress().width(34).height(34).color(PlayerColors.TEXT_PRIMARY)
        Text('画面恢复中…')
          .fontSize(15)
          .fontColor(PlayerColors.TEXT_PRIMARY)
        Text(this.surfaceInfo)
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_TERTIARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 20, right: 20 })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(PlayerColors.PAGE_BG)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder
  private bufferingPill() {
    if (this.bufferingUi && !this.hasError() && !this.surfaceLost &&
      this.activeSheet === PlayerSheetKind.NONE) {
      Row({ space: 8 }) {
        LoadingProgress().width(18).height(18).color(PlayerColors.TEXT_PRIMARY)
        Text('缓冲中')
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY)
      }
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .backgroundColor('#CC000000')
      .borderRadius(20)
      .border({ width: 1, color: PlayerColors.BORDER })
      .position({ x: this.viewWidthVp / 2 - 44, y: this.topPadding() + 66 })
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder
  private endedOverlay() {
    if (this.ended && !this.hasError() && !this.locked &&
      this.activeSheet === PlayerSheetKind.NONE) {
      Column({ space: 12 }) {
        Text(this.livePlayback ? $r('app.string.player_live_ended') : '播放结束')
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor(PlayerColors.TEXT_PRIMARY)
        Text(oneLine(this.titleText))
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 32, right: 32 })
        Button(this.livePlayback ? $r('app.string.player_live_reconnect') : '重播')
          .height(48)
          .width(120)
          .fontSize(15)
          .fontColor(PlayerColors.ACCENT_ON)
          .backgroundColor(PlayerColors.ACCENT)
          .borderRadius(24)
          .onClick((): void => {
            this.togglePlayPause();
          })
          .accessibilityText(this.livePlayback ?
            this.resourceText($r('app.string.player_live_reconnect_a11y')) : '从头重播')
        if (this.playlistSize > 1 || this.directCount > 1) {
          this.playlistButtons()
        }
        if (this.completionSeconds > 0 || this.completionCancelled) {
          Row({ space: 8 }) {
            if (this.completionSeconds > 0) {
              Text($r('app.string.player_completion_countdown', this.completionSeconds))
                .fontSize(13)
                .fontColor(PlayerColors.TEXT_SECONDARY)
              Button($r('app.string.player_completion_cancel'))
                .height(44)
                .fontColor(PlayerColors.TEXT_PRIMARY)
                .backgroundColor(PlayerColors.CONTROL_CHIP)
                .onClick((): void => this.cancelCompletion(true))
            } else {
              Text($r('app.string.player_completion_cancelled'))
                .fontSize(13)
                .fontColor(PlayerColors.TEXT_SECONDARY)
            }
          }
          .height(44)
          .justifyContent(FlexAlign.Center)
        }
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor('#66000000')
      .hitTestBehavior(HitTestMode.Default)
    }
  }

  @Builder
  private errorRetryButton(action: PlaybackRetryAction) {
    Button($r('app.string.action_retry'))
      .height(48)
      .width(108)
      .fontSize(15)
      .fontColor(PlayerColors.ACCENT_ON)
      .backgroundColor(PlayerColors.ACCENT)
      .borderRadius(24)
      .enabled(!this.playlistSwitching && !this.retrying)
      .onClick((): void => {
        this.retry(action);
      })
      .accessibilityText($r('app.string.player_error_retry_a11y'))
  }

  @Builder
  private errorOverlay() {
    if (this.hasError()) {
      Column({ space: 12 }) {
        Text(this.interruptedPlaylistIndex >= 0 ? (this.playlistSelectionInterrupted ?
          $r('app.string.player_queue_interrupted') : $r('app.string.player_completion_cancelled')) :
          $r('app.string.network_play_failed'))
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .fontColor(PlayerColors.TEXT_PRIMARY)
        if (this.interruptedPlaylistIndex < 0 && (this.launchError.length > 0 || this.errorText.length > 0)) {
          Text(this.launchError.length > 0 ? this.launchError : this.errorText)
            .fontSize(15)
            .fontColor(PlayerColors.TEXT_PRIMARY)
            .textAlign(TextAlign.Center)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.interruptedPlaylistIndex >= 0) {
          Text(this.retryAction !== undefined ? $r('app.string.player_error_hint_retry') :
            $r('app.string.player_error_hint_check_source'))
            .fontSize(11)
            .fontColor(PlayerColors.TEXT_TERTIARY)
        } else if (this.errorDetail.length > 0) {
          Text(this.errorDetail)
            .fontSize(11)
            .fontColor(PlayerColors.TEXT_TERTIARY)
            .textAlign(TextAlign.Center)
            .maxLines(2)
        }
        Row({ space: 12 }) {
          if (this.launchError.length === 0 && this.retryAction !== undefined) {
            this.errorRetryButton(this.retryAction)
          }
          Button($r('app.string.action_back'))
            .height(48)
            .width(108)
            .fontSize(15)
            .fontColor(PlayerColors.TEXT_PRIMARY)
            .backgroundColor(PlayerColors.SURFACE_CHIP)
            .borderRadius(24)
            .border({ width: 1, color: PlayerColors.BORDER_STRONG })
            .onClick((): void => {
              if (this.owner?.inline === true) {
                this.closePlayback();
              } else {
                this.goBack();
              }
            })
            .accessibilityText($r('app.string.action_back'))
        }
        .margin({ top: 6 })
        Button($r('app.string.playback_diagnostics_export'))
          .height(48)
          .fontSize(15)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP)
          .borderRadius(24)
          .border({ width: 1, color: PlayerColors.BORDER_STRONG })
          .onClick((): void => {
            router.pushUrl({ url: PLAYBACK_DIAGNOSTICS_PAGE }).catch((err: BusinessError): void => {
              this.logError('playback diagnostics page push failed', err);
              this.showToast(this.resourceText($r('app.string.playback_diagnostics_open_failed')));
            });
          })
        if (this.playlistSize > 1 || this.directCount > 1) {
          this.playlistButtons()
        }
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ left: 28, right: 28 })
      .backgroundColor(PlayerColors.SCRIM_ERROR)
      .hitTestBehavior(HitTestMode.Default)
    }
  }

  @Builder
  private hudOverlay() {
    if (this.hudVisible) {
      Column() {
        Column({ space: 6 }) {
          Text(this.hudTitle)
            .fontSize(13)
            .fontColor(PlayerColors.TEXT_SECONDARY)
          Text(this.hudValue)
            .fontSize(30)
            .fontWeight(FontWeight.Medium)
            .fontColor(PlayerColors.TEXT_PRIMARY)
            .maxLines(1)
          if (this.hudDetail.length > 0) {
            Text(this.hudDetail)
              .fontSize(11)
              .fontColor(PlayerColors.TEXT_TERTIARY)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .padding({ left: 16, right: 16 })
          }
          if (this.hudKind === PlayerHudKind.SEEK ||
            this.hudKind === PlayerHudKind.BRIGHTNESS ||
            this.hudKind === PlayerHudKind.VOLUME) {
            Stack({ alignContent: Alignment.Start }) {
              Row()
                .width('100%')
                .height(4)
                .backgroundColor('#33FFFFFF')
                .borderRadius(2)
              Row()
                .width((this.hudProgress * 100) + '%')
                .height(4)
                .backgroundColor(PlayerColors.ACCENT)
                .borderRadius(2)
            }
            .width(220)
            .height(4)
            .margin({ top: 4 })
          }
        }
        .padding({ left: 22, right: 22, top: 14, bottom: 14 })
        .backgroundColor('#D9000000')
        .borderRadius(16)
        .border({ width: 1, color: PlayerColors.BORDER })
        .opacity(this.hudOpacity)
        .translate({ y: -56 })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder
  private lockOverlay() {
    if (this.locked) {
      Stack({ alignContent: Alignment.Center }) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor(PlayerColors.SCRIM_LOCK)
          .hitTestBehavior(HitTestMode.Block)
        Column({ space: 12 }) {
          Text('播放器已锁定')
            .fontSize(15)
            .fontColor(PlayerColors.TEXT_PRIMARY)
          Text('触摸锁已开启，播放不会中断')
            .fontSize(11)
            .fontColor(PlayerColors.TEXT_TERTIARY)
          Button('解锁')
            .id(UNLOCK_FOCUS_ID)
            .height(48)
            .width(128)
            .fontSize(16)
            .fontColor(PlayerColors.ACCENT_ON)
            .backgroundColor(PlayerColors.ACCENT)
            .borderRadius(24)
            .onClick((): void => {
              this.setLocked(false);
            })
            .accessibilityText('解锁播放器')
        }
        .padding({ left: 24, right: 24, top: 20, bottom: 20 })
        .backgroundColor('#FF1C1C1C')
        .borderRadius(18)
        .border({ width: 1, color: PlayerColors.BORDER_STRONG })
        .accessibilityGroup(true)
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Default)
    }
  }

  @Builder
  private skipPromptOverlay() {
    if (this.skipPromptVisible || this.skipUndoVisible) {
      Column() {
        if (this.skipUndoVisible) {
          Row({ space: 10 }) {
            Text($r('app.string.player_skip_done'))
              .fontSize(13)
              .fontColor(PlayerColors.TEXT_PRIMARY)
            Text($r('app.string.player_skip_undo'))
              .fontSize(13)
              .fontColor(PlayerColors.ACCENT)
              .height(PlayerSizes.TOUCH_TARGET)
              .padding({ left: 12, right: 12 })
              .textAlign(TextAlign.Center)
              .onClick((): void => {
                this.undoSkip();
              })
              .accessibilityText($r('app.string.player_skip_undo_a11y'))
          }
          .height(PlayerSizes.TOUCH_TARGET)
          .padding({ left: 14, right: 4 })
          .backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE)
          .borderRadius(22)
          .backdropBlur(this.amoled ? 0 : 12)
        } else {
          Row({ space: 8 }) {
            Text(this.skipPromptKind === 'intro' ? $r('app.string.player_skip_intro_action') :
              $r('app.string.player_skip_outro_action'))
              .fontSize(13)
              .fontColor(PlayerColors.TEXT_PRIMARY)
            Text(this.skipPromptKind === 'intro' ?
              formatTime(this.skipIntroEndMs) : formatTime(this.skipOutroEndMs))
              .fontSize(11)
              .fontColor(PlayerColors.TEXT_TERTIARY)
              .fontFeature('"tnum" on')
          }
          .height(PlayerSizes.TOUCH_TARGET)
          .padding({ left: 14, right: 14 })
          .backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE)
          .borderRadius(22)
          .backdropBlur(this.amoled ? 0 : 12)
          .onClick((): void => {
            this.skipNow();
          })
          .accessibilityText(this.skipPromptKind === 'intro' ? $r('app.string.player_skip_intro_action') :
            $r('app.string.player_skip_outro_action'))
        }
      }
      .width('100%')
      .height('100%')
      .padding({ top: this.isLandscape ? 72 : 160, left: 16, right: 16 })
      .justifyContent(FlexAlign.Start)
      .alignItems(HorizontalAlign.End)
      .hitTestBehavior(HitTestMode.Transparent)
    }
  }

  @Builder
  private toastOverlay() {
    if (this.toastVisible && this.toastText.length > 0) {
      Column() {
        Text(this.toastText)
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding({ left: 16, right: 16, top: 10, bottom: 10 })
          .backgroundColor('#E6000000')
          .borderRadius(12)
          .border({ width: 1, color: PlayerColors.BORDER })
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.End)
      .padding({ left: 32, right: 32, bottom: this.safeBottom + 150 })
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder
  private sheetScrim() {
    Column()
      .width('100%')
      .height('100%')
      .backgroundColor('#000000')
      .opacity(this.sheetScrimOpacity)
      .hitTestBehavior(this.sheetOpen ? HitTestMode.Block : HitTestMode.None)
      .onClick((): void => {
        this.closeSheet();
      })
      .focusable(false)
      .accessibilityLevel('no-hide-descendants')
  }

  @Builder
  private sheetPanel() {
    Column() {
      Row() {
        Text(this.openSheetTitle())
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Button($r('app.string.action_close'))
          .id(SHEET_CLOSE_FOCUS_ID)
          .height(PlayerSizes.TOUCH_TARGET)
          .fontSize(13)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP)
          .borderRadius(12)
          .onClick((): void => {
            this.closeSheet();
          })
          .onKeyPreIme((event: KeyEvent): boolean => this.onSheetCloseKey(event))
          .onBlur((): void => {
            this.sheetCloseKeys.clear();
          })
          .accessibilityText($r('app.string.action_close'))
      }
      .width('100%')
      .height(52)

      if (this.activeSheet === PlayerSheetKind.QUEUE) {
        PlaylistQueuePanel({
          snapshot: this.queuePanelSnapshot,
          switching: this.playlistSwitching,
          onSelect: (id: string, revision: number): void => this.selectQueueItem(id, revision),
          onEdit: (id: string, neighborId: string, revision: number, byDrag?: boolean): boolean =>
            this.editQueueItem(id, neighborId, revision, byDrag),
          onRemove: (ids: string[], revision: number): void => { this.removeQueueItems(ids, revision); },
          onClear: (revision: number): void => this.clearQueue(revision),
          onDeduplicate: (revision: number): void => this.deduplicateQueue(revision),
          onAddToPlaylist: (id: string, ids: string[], revision: number): void => {
            this.addQueueSelection(id, ids, revision);
          },
          onOrder: (order: PlaylistOrder, revision: number): void => this.setQueueOrder(order, revision),
          onSearchFocus: (focused: boolean): void => { this.sheetInputFocused = focused; }
        })
          .height(this.isLandscape ? 280 : 440)
      } else {
        Scroll(this.sheetScroller) {
          Column({ space: 12 }) {
            if (this.activeSheet === PlayerSheetKind.SPEED) {
              this.speedSheetBody()
            } else if (this.activeSheet === PlayerSheetKind.AUDIO) {
              this.audioSheetBody()
            } else if (this.activeSheet === PlayerSheetKind.SUBTITLE) {
              this.subtitleSheetBody()
            } else if (this.activeSheet === PlayerSheetKind.RATIO) {
              this.ratioSheetBody()
            } else if (this.activeSheet === PlayerSheetKind.PLAYBACK) {
              this.playbackSheetBody()
            } else if (this.activeSheet === PlayerSheetKind.MEDIA_INFO) {
              this.mediaInfoSheetBody()
            } else if (this.activeSheet === PlayerSheetKind.BOOKMARK) {
              this.bookmarkSheetBody()
            } else if (this.activeSheet === PlayerSheetKind.SKIP) {
              this.skipSheetBody()
            } else if (this.activeSheet === PlayerSheetKind.MORE) {
              this.moreSheetBody()
            } else if (this.activeSheet === PlayerSheetKind.SHORTCUTS) {
              this.shortcutsSheetBody()
            }
          }
          .width('100%')
          .padding({ top: 10, bottom: 8 })
        }
        .width('100%')
        .constraintSize({ maxHeight: this.isLandscape ? 280 : 440 })
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .constraintSize({ maxWidth: PlayerSizes.SHEET_MAX_WIDTH })
    .padding({
      left: 16,
      right: 16,
      top: 8,
      bottom: this.safeBottom + 12
    })
    .backgroundColor(PlayerColors.SURFACE_PANEL)
    .borderRadius({ topLeft: 20, topRight: 20 })
    .border({ width: 1, color: PlayerColors.BORDER })
    .translate({ y: this.sheetOffset })
    .hitTestBehavior(HitTestMode.Default)
    .focusable(this.sheetOpen && !this.locked)
  }

  @Builder
  private sheetOverlay() {
    if (this.activeSheet !== PlayerSheetKind.NONE) {
      Stack({ alignContent: Alignment.Bottom }) {
        this.sheetScrim()
        Row() {
          this.sheetPanel()
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Default)
    }
  }

  // ---------------------------------------------------------------------
  // Builders: sheet bodies
  // ---------------------------------------------------------------------

  @Builder
  private speedSheetBody() {
    Text('当前 ' + formatSpeed(this.speedValue) + ' · 长按画面可临时 2x')
      .fontSize(12)
      .fontColor(PlayerColors.TEXT_TERTIARY)
      .width('100%')
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(PlayerSpeedPresets.VALUES, (rate: number): void => {
        Button(formatSpeed(rate))
          .width(84)
          .height(PlayerSizes.TOUCH_TARGET)
          .fontSize(13)
          .fontColor(Math.abs(this.speedValue - rate) < 0.001 ?
            PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
          .backgroundColor(Math.abs(this.speedValue - rate) < 0.001 ?
            PlayerColors.ACCENT : PlayerColors.SURFACE_CHIP)
          .borderRadius(12)
          .margin({ right: 8, bottom: 8 })
          .onClick((): void => {
            this.changeSpeed(rate);
          })
          .accessibilityText('设置倍速 ' + formatSpeed(rate))
          .accessibilitySelected(Math.abs(this.speedValue - rate) < 0.001)
      }, (rate: number): string => rate.toString())
    }
    .width('100%')
    Text('0.5x–4.0x · 长按画面可临时加速')
      .fontSize(10)
      .fontColor(PlayerColors.TEXT_DISABLED)
      .width('100%')
      .maxLines(2)
  }

  @Builder
  private audioSheetBody() {
    Text('内封音轨 ' + this.audioTracks().length + ' 条 · 点击切换')
      .fontSize(12)
      .fontColor(PlayerColors.TEXT_TERTIARY)
      .width('100%')
    if (this.audioTracks().length === 0) {
      Text('此片源没有可切换音轨')
        .fontSize(14)
        .fontColor(PlayerColors.TEXT_SECONDARY)
        .width('100%')
        .padding({ top: 12, bottom: 12 })
    } else {
      ForEach(this.audioTracks(), (track: TrackInfo, index: number): void => {
        this.trackRow(track, index + 1, track.selected, (): void => {
          this.selectAudioTrack(track);
        })
      }, (track: TrackInfo): string => 'audio-' + track.index)
    }
  }

  @Builder
  private subtitleSheetBody() {
    if (this.blocksSubtitleFiles()) {
      Text($r('app.string.player_subtitle_dash_embedded_active'))
        .fontSize(11)
        .fontColor(PlayerColors.TEXT_TERTIARY)
        .width('100%')
    } else if (this.canUseExternalSubtitle(SUBTITLE_TARGET_PRIMARY)) {
      this.subtitleTrackSection(SUBTITLE_TARGET_PRIMARY)
    }

    if (!this.blocksSubtitleFiles()) {
    Row() {
      Column({ space: 2 }) {
        Text('双字幕')
          .fontSize(14)
          .fontColor(PlayerColors.TEXT_PRIMARY)
        Text('主字幕在下方，副字幕在上方；每条字幕最多 2 行')
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_TERTIARY)
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: this.subtitleDual })
        .width(64)
        .height(PlayerSizes.TOUCH_TARGET)
        .selectedColor(PlayerColors.ACCENT)
        .hitTestBehavior(HitTestMode.None)
        .accessibilityText('双字幕')
        .accessibilityChecked(this.subtitleDual)
    }
    .width('100%')
    .height(56)
    .padding({ left: 12, right: 12 })
    .backgroundColor(PlayerColors.SURFACE_CHIP)
    .borderRadius(12)
    .onClick((): void => {
      this.setSubtitleDual(!this.subtitleDual);
    })
    .accessibilityGroup(true)
    .accessibilityText('双字幕')
    .accessibilityChecked(this.subtitleDual)
    }

    if (this.subtitleDual && this.canUseExternalSubtitle(SUBTITLE_TARGET_SECONDARY)) {
      this.subtitleTrackSection(SUBTITLE_TARGET_SECONDARY)
    }

    if (!this.blocksSubtitleFiles() &&
      (this.canUseExternalSubtitle(SUBTITLE_TARGET_PRIMARY) || this.subtitleDual)) {
    Text('字幕延迟')
      .fontSize(13)
      .fontColor(PlayerColors.TEXT_PRIMARY)
      .fontWeight(FontWeight.Medium)
      .width('100%')
    Text('正值字幕更晚、负值更早；每轨范围 ±60 秒，可按 10/50/100ms 调整。')
      .fontSize(10)
      .fontColor(PlayerColors.TEXT_TERTIARY)
      .width('100%')
      .maxLines(2)
    if (this.canUseExternalSubtitle(SUBTITLE_TARGET_PRIMARY)) {
      this.subtitleOffsetRow(SUBTITLE_TARGET_PRIMARY)
    }
    if (this.subtitleDual && this.canUseExternalSubtitle(SUBTITLE_TARGET_SECONDARY)) {
      this.subtitleOffsetRow(SUBTITLE_TARGET_SECONDARY)
    }
    }

    this.subtitleStyleSection()

    Text(this.resourceText($r('app.string.player_subtitle_embedded_count'), this.subtitleTracks().length))
      .fontSize(12)
      .fontColor(PlayerColors.TEXT_SECONDARY)
      .width('100%')
    if (this.subtitleTracks().length === 0) {
      Text($r('app.string.player_subtitle_embedded_none'))
        .fontSize(11)
        .fontColor(PlayerColors.TEXT_DISABLED)
        .width('100%')
        .maxLines(2)
    } else {
      ForEach(this.subtitleTracks(), (track: TrackInfo, index: number): void => {
        this.trackRow(track, index + 1, !this.preferSubtitleFiles() && this.embeddedSubtitle.trackIndex === track.index,
          (): void => {
            this.chooseEmbeddedSubtitle(track.index);
          })
      }, (track: TrackInfo): string => 'subtitle-' + track.index)
      if (this.embeddedSubtitleDisplay !== EmbeddedSubtitleDisplay.FOLLOW_TRACK) {
        Text(this.embeddedSubtitleDisplay === EmbeddedSubtitleDisplay.OFF ?
          $r('app.string.player_subtitle_embedded_off_confirmed') :
          this.controller?.currentItem?.spec.kind === MediaKind.FD ? $r('app.string.player_subtitle_embedded_hidden_local') :
          $r('app.string.player_subtitle_embedded_hidden'))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .width('100%')
      } else if (this.embeddedSubtitle.selecting) {
        Text($r('app.string.player_subtitle_embedded_switching'))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .width('100%')
      } else if (this.displaysEmbeddedSubtitle()) {
        Text($r('app.string.player_subtitle_embedded_active'))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .width('100%')
      } else if (!this.subtitleFilePreferred && this.embeddedSubtitle.waitingForText) {
        Text($r('app.string.player_subtitle_no_cue_file'))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .width('100%')
      } else if (this.embeddedSubtitleSelectionFailed && this.embeddedSubtitle.trackIndex < 0) {
        Text($r('app.string.player_subtitle_unconfirmed_file'))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .width('100%')
      }
      if (this.embeddedSubtitleEnabled()) {
        Button(this.controller?.currentItem?.spec.kind === MediaKind.FD ? $r('app.string.player_subtitle_embedded_hide') :
          $r('app.string.player_subtitle_embedded_off'))
          .height(PlayerSizes.TOUCH_TARGET)
          .onClick((): void => {
            this.chooseEmbeddedSubtitle(-1);
          })
      }
    }

    if (this.subtitleNote.length > 0) {
      Text(this.subtitleNote)
        .fontSize(10)
        .fontColor(PlayerColors.TEXT_SECONDARY)
        .width('100%')
        .maxLines(4)
        .padding(10)
        .backgroundColor('#1A5AA7FF')
        .borderRadius(10)
    }

    Button('关闭全部字幕')
      .height(PlayerSizes.TOUCH_TARGET)
      .width('100%')
      .fontSize(13)
      .fontColor(this.subtitleActive() ? PlayerColors.TEXT_PRIMARY :
        PlayerColors.TEXT_DISABLED)
      .backgroundColor(PlayerColors.SURFACE_CHIP)
      .borderRadius(12)
      .enabled(this.subtitleActive())
      .onClick((): void => {
        this.clearAllSubtitles();
      })
      .accessibilityText('关闭全部字幕')
  }

  @Builder
  private subtitleTrackSection(target: number) {
    Column({ space: 6 }) {
      Row() {
        Text(target === SUBTITLE_TARGET_PRIMARY ? '主字幕' : '副字幕')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .layoutWeight(1)
        if (this.subtitleHasTrack(target)) {
          Text('已加载')
            .fontSize(10)
            .fontColor(PlayerColors.ACCENT)
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE)
            .borderRadius(8)
        }
      }
      .width('100%')

      Text(this.subtitleTrackTitle(target))
        .fontSize(14)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.subtitleTrackMeta(target))
        .fontSize(10)
        .fontColor(PlayerColors.TEXT_TERTIARY)
        .width('100%')
        .maxLines(2)
      if (this.subtitleHasTrack(target)) {
        Text('编码：' + this.subtitleEncodingText(target))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .width('100%')
          .maxLines(1)
      }
      Row({ space: 8 }) {
        Button(this.subtitleHasTrack(target) ? $r('app.string.player_subtitle_replace_file') :
          $r('app.string.player_subtitle_pick_file'))
          .height(PlayerSizes.TOUCH_TARGET)
          .layoutWeight(1)
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.CONTROL_CHIP)
          .borderRadius(10)
          .border({ width: 1, color: PlayerColors.BORDER })
          .enabled(!this.subtitlePickerBusy)
          .onClick((): void => {
            this.pickSubtitle(target);
          })
          .accessibilityText(this.resourceText($r('app.string.player_subtitle_pick_file')))
        Button('关闭')
          .height(PlayerSizes.TOUCH_TARGET)
          .width(68)
          .fontSize(12)
          .fontColor(this.subtitleHasTrack(target) ? PlayerColors.TEXT_PRIMARY :
            PlayerColors.TEXT_DISABLED)
          .backgroundColor(PlayerColors.CONTROL_CHIP)
          .borderRadius(10)
          .border({ width: 1, color: PlayerColors.BORDER })
          .enabled(this.subtitleHasTrack(target))
          .onClick((): void => {
            this.clearSubtitle(target);
          })
          .accessibilityText('关闭该字幕')
      }
      .width('100%')

      if (DEBUG_DIAGNOSTICS_ENABLED) {
        Text('示例字幕')
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_TERTIARY)
          .width('100%')
        this.subtitleDemoChips(target)
      }
      if (this.subtitleHasTrack(target) && (target !== SUBTITLE_TARGET_PRIMARY || this.pgsLabel.length === 0)) {
        this.subtitleEncodingRow(target)
      }
    }
    .width('100%')
    .padding(10)
    .backgroundColor(PlayerColors.SURFACE_CHIP)
    .borderRadius(12)
  }

  @Builder
  private subtitleDemoChips(target: number) {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(SubtitleDemoFiles.ALL, (demo: SubtitleDemo): void => {
        Button(demo.label)
          .height(PlayerSizes.TOUCH_TARGET)
          .fontSize(11)
          .fontColor(this.subtitleDemoActive(target, demo) ?
            PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
          .backgroundColor(this.subtitleDemoActive(target, demo) ?
            PlayerColors.ACCENT : PlayerColors.CONTROL_CHIP)
          .borderRadius(10)
          .padding({ left: 10, right: 10 })
          .margin({ right: 6, bottom: 6 })
          .enabled(!this.subtitlePickerBusy)
          .onClick((): void => {
            this.loadSubtitleDemo(target, demo);
          })
          .accessibilityText('加载' + demo.label + '，' + demo.detail)
      }, (demo: SubtitleDemo): string => demo.id)
    }
    .width('100%')
  }

  @Builder
  private subtitleEncodingRow(target: number) {
    Column({ space: 4 }) {
      Text('手动编码（识别错误时使用）')
        .fontSize(10)
        .fontColor(PlayerColors.TEXT_TERTIARY)
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(SubtitleEncodings.MANUAL_CHOICES, (choice: string): void => {
          Button(SubtitleEncodings.label(choice))
            .height(PlayerSizes.TOUCH_TARGET)
            .fontSize(11)
            .fontColor(choice === this.subtitleEncodingChoice(target) ?
              PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
            .backgroundColor(choice === this.subtitleEncodingChoice(target) ?
              PlayerColors.ACCENT : PlayerColors.CONTROL_CHIP)
            .borderRadius(9)
            .padding({ left: 10, right: 10 })
            .margin({ right: 6, bottom: 6 })
            .enabled(!this.subtitlePickerBusy)
            .onClick((): void => {
              this.setSubtitleEncoding(target, choice);
            })
            .accessibilityText('字幕编码 ' + SubtitleEncodings.label(choice))
        }, (choice: string): string => choice)
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  private subtitleOffsetRow(target: number) {
    Column({ space: 6 }) {
      Row() {
        Text(target === SUBTITLE_TARGET_PRIMARY ? '主字幕延迟' : '副字幕延迟')
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .layoutWeight(1)
        Text(SubtitleTime.formatOffset(this.subtitleOffsetValue(target)))
          .fontSize(13)
          .fontColor(PlayerColors.ACCENT)
          .fontFeature('"tnum" on')
      }
      .width('100%')
      Row({ space: 6 }) {
        ForEach(SubtitleLimits.OFFSET_STEPS, (step: number): void => {
          Button(step + 'ms')
            .height(PlayerSizes.TOUCH_TARGET)
            .fontSize(11)
            .fontColor(this.subtitleOffsetStep === step ?
              PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
            .backgroundColor(this.subtitleOffsetStep === step ?
              PlayerColors.ACCENT : PlayerColors.CONTROL_CHIP)
            .borderRadius(9)
            .padding({ left: 10, right: 10 })
            .onClick((): void => {
              this.setSubtitleOffsetStep(step);
            })
            .accessibilityText('延迟步进 ' + step + ' 毫秒')
        }, (step: number): string => step.toString())
      }
      .width('100%')
      Row({ space: 6 }) {
        Button('-' + this.subtitleOffsetStep + 'ms')
          .height(PlayerSizes.TOUCH_TARGET)
          .layoutWeight(1)
          .fontSize(11)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.CONTROL_CHIP)
          .borderRadius(9)
          .onClick((): void => {
            this.adjustSubtitleOffset(target, -this.subtitleOffsetStep);
          })
          .accessibilityText('字幕提前 ' + this.subtitleOffsetStep + ' 毫秒')
        Button('归零')
          .height(PlayerSizes.TOUCH_TARGET)
          .width(58)
          .fontSize(11)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.CONTROL_CHIP)
          .borderRadius(9)
          .onClick((): void => {
            this.resetSubtitleOffset(target);
          })
          .accessibilityText('字幕延迟归零')
        Button('+' + this.subtitleOffsetStep + 'ms')
          .height(PlayerSizes.TOUCH_TARGET)
          .layoutWeight(1)
          .fontSize(11)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.CONTROL_CHIP)
          .borderRadius(9)
          .onClick((): void => {
            this.adjustSubtitleOffset(target, this.subtitleOffsetStep);
          })
          .accessibilityText('字幕延后 ' + this.subtitleOffsetStep + ' 毫秒')
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .backgroundColor(PlayerColors.SURFACE_CHIP)
    .borderRadius(12)
  }

  @Builder
  private subtitleStyleSection() {
    Column({ space: 8 }) {
      Text('字幕样式')
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .fontWeight(FontWeight.Medium)
        .width('100%')
      Row({ space: 6 }) {
        Text('字号')
          .fontSize(11)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .width(48)
        this.subtitleChoiceChip('小', Math.abs(this.subtitleFontPct - 2.4) < 0.01,
          'font', '2.4')
        this.subtitleChoiceChip('标准', Math.abs(this.subtitleFontPct - 3.2) < 0.01,
          'font', '3.2')
        this.subtitleChoiceChip('大', Math.abs(this.subtitleFontPct - 4.2) < 0.01,
          'font', '4.2')
      }
      .width('100%')
      Row({ space: 6 }) {
        Text('颜色')
          .fontSize(11)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .width(48)
        this.subtitleColorChip('白', '#FFFFFF')
        this.subtitleColorChip('黄', '#FFE066')
        this.subtitleColorChip('青', '#66E0FF')
        this.subtitleColorChip('绿', '#8CFF9E')
      }
      .width('100%')
      Row() {
        Text('描边')
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.subtitleOutline })
          .width(64)
          .height(PlayerSizes.TOUCH_TARGET)
          .selectedColor(PlayerColors.ACCENT)
          .onChange((isOn: boolean): void => {
            this.setSubtitleOutline(isOn);
          })
          .accessibilityText('字幕描边')
      }
      .width('100%')
      .height(PlayerSizes.TOUCH_TARGET)
      Row() {
        Text('阴影')
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.subtitleShadow })
          .width(64)
          .height(PlayerSizes.TOUCH_TARGET)
          .selectedColor(PlayerColors.ACCENT)
          .onChange((isOn: boolean): void => {
            this.setSubtitleShadow(isOn);
          })
          .accessibilityText('字幕阴影')
      }
      .width('100%')
      .height(PlayerSizes.TOUCH_TARGET)
      Row() {
        Text('背景')
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.subtitleBackground })
          .width(64)
          .height(PlayerSizes.TOUCH_TARGET)
          .selectedColor(PlayerColors.ACCENT)
          .onChange((isOn: boolean): void => {
            this.setSubtitleBackground(isOn);
          })
          .accessibilityText('字幕背景')
      }
      .width('100%')
      .height(PlayerSizes.TOUCH_TARGET)
      Row({ space: 6 }) {
        Text('位置')
          .fontSize(11)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .width(48)
        this.subtitleChoiceChip('底部', this.subtitlePosition === SubtitlePosition.BOTTOM,
          'position', 'bottom')
        this.subtitleChoiceChip('居中', this.subtitlePosition === SubtitlePosition.MIDDLE,
          'position', 'middle')
        this.subtitleChoiceChip('顶部', this.subtitlePosition === SubtitlePosition.TOP,
          'position', 'top')
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .backgroundColor(PlayerColors.SURFACE_CHIP)
    .borderRadius(12)
  }

  @Builder
  private subtitleChoiceChip(label: string, active: boolean, group: string, value: string) {
    Button(label)
      .height(PlayerSizes.TOUCH_TARGET)
      .fontSize(11)
      .fontColor(active ? PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
      .backgroundColor(active ? PlayerColors.ACCENT : PlayerColors.CONTROL_CHIP)
      .borderRadius(9)
      .padding({ left: 10, right: 10 })
      .onClick((): void => {
        this.onSubtitleChoice(group, value);
      })
      .accessibilityText(label)
      .accessibilitySelected(active)
  }

  private onSubtitleChoice(group: string, value: string): void {
    if (group === 'font') {
      const pct: number = parseFloat(value);
      if (Number.isFinite(pct) && pct > 0) {
        this.setSubtitleFont(pct);
      }
      return;
    }
    if (group === 'position') {
      if (value === 'top') {
        this.setSubtitlePosition(SubtitlePosition.TOP);
      } else if (value === 'middle') {
        this.setSubtitlePosition(SubtitlePosition.MIDDLE);
      } else {
        this.setSubtitlePosition(SubtitlePosition.BOTTOM);
      }
    }
  }

  @Builder
  private subtitleColorChip(label: string, color: string) {
    Button(label)
      .height(PlayerSizes.TOUCH_TARGET)
      .fontSize(11)
      .fontColor('#000000')
      .backgroundColor(color)
      .borderRadius(9)
      .border({
        width: this.subtitleColor === color ? 2 : 1,
        color: this.subtitleColor === color ? PlayerColors.ACCENT : PlayerColors.BORDER
      })
      .padding({ left: 10, right: 10 })
      .onClick((): void => {
        this.setSubtitleColor(color);
      })
      .accessibilityText('字幕颜色 ' + label)
      .accessibilitySelected(this.subtitleColor === color)
  }

  @Builder
  private ratioSheetBody() {
    Text('当前 ' + this.videoFitLabel() + ' · 默认适应，保持比例留黑边')
      .fontSize(12)
      .fontColor(PlayerColors.TEXT_TERTIARY)
      .width('100%')
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(VIDEO_FIT_OPTIONS, (option: VideoFitOption): void => {
        Button(option.label)
          .height(PlayerSizes.TOUCH_TARGET)
          .fontSize(13)
          .fontColor(this.videoFitMode === option.value ?
            PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
          .backgroundColor(this.videoFitMode === option.value ?
            PlayerColors.ACCENT : PlayerColors.SURFACE_CHIP)
          .borderRadius(12)
          .padding({ left: 16, right: 16 })
          .margin({ right: 8, bottom: 8 })
          .onClick((): void => {
            this.applyVideoFit(option.value, true);
          })
          .accessibilityText('画面比例 ' + option.label)
          .accessibilitySelected(this.videoFitMode === option.value)
      }, (option: VideoFitOption): string => option.value)
    }
    .width('100%')
    Text('适应/填充只改变渲染方式；16:9、4:3、原始会调整画面窗口，其余区域留黑。按文件记忆本次会话内的选择。')
      .fontSize(10)
      .fontColor(PlayerColors.TEXT_DISABLED)
      .width('100%')
      .maxLines(3)
  }

  @Builder
  private playbackSheetBody() {
    if (this.fileCompletionIndex >= 0) {
      Text($r('app.string.playback_completion_file'))
        .width('100%')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(PlayerColors.TEXT_PRIMARY)
      Select(completionOverrideOptions($r('app.string.playback_completion_file_inherit')))
        .selected(this.fileCompletionIndex)
        .value(completionOverrideLabel(this.fileCompletionIndex, $r('app.string.playback_completion_file_inherit')))
        .height(PlayerSizes.TOUCH_TARGET)
        .width('100%')
        .enabled(!this.fileCompletionSaving)
        .accessibilityText($r('app.string.playback_completion_file'))
        .onSelect((index: number): void => { this.setFileCompletion(index); })
      Divider().color(PlayerColors.BORDER)
    }
    this.chapterSection()

    Divider().color(PlayerColors.BORDER)

    Text($r('app.string.player_ab_title'))
      .fontSize(14)
      .fontWeight(FontWeight.Medium)
      .fontColor(PlayerColors.TEXT_PRIMARY)
      .width('100%')
    Text(this.abStatusText())
      .fontSize(12)
      .fontColor(PlayerColors.TEXT_SECONDARY)
      .width('100%')
    Row({ space: 8 }) {
      Button($r('app.string.player_ab_set_start'))
        .height(PlayerSizes.TOUCH_TARGET)
        .layoutWeight(1)
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(12)
        .onClick((): void => {
          this.setAbA();
        })
        .accessibilityText($r('app.string.player_ab_set_start_a11y'))
      Button($r('app.string.player_ab_set_end'))
        .height(PlayerSizes.TOUCH_TARGET)
        .layoutWeight(1)
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(12)
        .onClick((): void => {
          this.setAbB();
        })
        .accessibilityText($r('app.string.player_ab_set_end_a11y'))
      Button($r('app.string.player_ab_clear'))
        .height(PlayerSizes.TOUCH_TARGET)
        .width(72)
        .fontSize(13)
        .fontColor(this.abAMs >= 0 ? PlayerColors.DANGER : PlayerColors.TEXT_DISABLED)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(12)
        .enabled(this.abAMs >= 0)
        .onClick((): void => {
          this.clearAb(false);
        })
        .accessibilityText($r('app.string.player_ab_clear_a11y'))
    }
    .width('100%')
    Text($r('app.string.player_ab_hint', String(AbLoopState.MIN_GAP_MS / 1000)))
      .fontSize(10)
      .fontColor(PlayerColors.TEXT_TERTIARY)
      .width('100%')
      .maxLines(3)

    Divider().color(PlayerColors.BORDER)

    Text('逐帧')
      .fontSize(14)
      .fontWeight(FontWeight.Medium)
      .fontColor(PlayerColors.TEXT_PRIMARY)
      .width('100%')
    Row({ space: 8 }) {
      Button('上一帧')
        .height(PlayerSizes.TOUCH_TARGET)
        .layoutWeight(1)
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(12)
        .onClick((): void => {
          this.frameStep(-1);
        })
        .accessibilityText('上一帧')
      Button('下一帧')
        .height(PlayerSizes.TOUCH_TARGET)
        .layoutWeight(1)
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(12)
        .onClick((): void => {
          this.frameStep(1);
        })
        .accessibilityText('下一帧')
    }
    .width('100%')
    Text(this.frameCounterLabel)
      .fontSize(12)
      .fontColor(PlayerColors.TEXT_SECONDARY)
      .width('100%')
    Text(this.frameStepHint())
      .fontSize(10)
      .fontColor(PlayerColors.TEXT_TERTIARY)
      .width('100%')
      .maxLines(2)

    Divider().color(PlayerColors.BORDER)

    Text($r('app.string.player_sleep_title'))
      .fontSize(14)
      .fontWeight(FontWeight.Medium)
      .fontColor(PlayerColors.TEXT_PRIMARY)
      .width('100%')
    if (this.sleepActiveFlag) {
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.player_sleep_remaining', this.sleepRemainingLabel()))
            .fontSize(14)
            .fontColor(PlayerColors.ACCENT)
            .fontFeature('"tnum" on')
          Text($r('app.string.player_sleep_fade_hint'))
            .fontSize(10)
            .fontColor(PlayerColors.TEXT_TERTIARY)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Button($r('app.string.player_sleep_cancel'))
          .height(PlayerSizes.TOUCH_TARGET)
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP)
          .borderRadius(12)
          .onClick((): void => {
            this.cancelSleepTimer('user', true);
          })
          .accessibilityText($r('app.string.player_sleep_cancel_a11y'))
      }
      .width('100%')
      .padding({ left: 12, right: 8 })
      .backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE)
      .borderRadius(12)
      .constraintSize({ minHeight: 52 })
    }
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(SLEEP_PRESET_MINUTES, (minutes: number): void => {
        Button($r('app.string.player_sleep_preset', minutes))
          .height(PlayerSizes.TOUCH_TARGET)
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP)
          .borderRadius(12)
          .padding({ left: 14, right: 14 })
          .margin({ right: 8, bottom: 8 })
          .onClick((): void => {
            this.startSleepTimer(minutes, 'preset');
          })
          .accessibilityText($r('app.string.player_sleep_preset_a11y', minutes))
      }, (minutes: number): string => minutes.toString())
    }
    .width('100%')
    Row({ space: 8 }) {
      TextInput({ text: this.sleepCustomText,
        placeholder: $r('app.string.player_sleep_placeholder', SLEEP_MIN_MINUTES, SLEEP_MAX_MINUTES) })
        .height(PlayerSizes.TOUCH_TARGET)
        .layoutWeight(1)
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .placeholderColor(PlayerColors.TEXT_TERTIARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(12)
        .type(InputType.Number)
        .maxLength(3)
        .onFocus((): void => {
          this.sheetInputFocused = true;
        })
        .onBlur((): void => {
          this.sheetInputFocused = false;
        })
        .onChange((value: string): void => {
          this.sleepCustomText = value;
        })
        .accessibilityText($r('app.string.player_sleep_custom_a11y'))
      Button($r('app.string.player_sleep_start'))
        .height(PlayerSizes.TOUCH_TARGET)
        .width(72)
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(12)
        .onClick((): void => {
          this.startSleepTimerFromInput();
        })
        .accessibilityText($r('app.string.player_sleep_start_a11y'))
    }
    .width('100%')
    Text($r('app.string.player_sleep_lifecycle_hint'))
      .fontSize(10)
      .fontColor(PlayerColors.TEXT_TERTIARY)
      .width('100%')
      .maxLines(2)

    Divider().color(PlayerColors.BORDER)

    Row() {
      Column({ space: 2 }) {
        Text($r('app.string.player_keep_screen_title'))
          .fontSize(14)
          .fontColor(PlayerColors.TEXT_PRIMARY)
        Text($r('app.string.player_keep_screen_hint'))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_TERTIARY)
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: this.keepScreenEnabled })
        .width(64)
        .height(PlayerSizes.TOUCH_TARGET)
        .selectedColor(PlayerColors.ACCENT)
        .hitTestBehavior(HitTestMode.None)
        .accessibilityText($r('app.string.player_keep_screen_title'))
        .accessibilityChecked(this.keepScreenEnabled)
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 12, right: 12 })
    .backgroundColor(PlayerColors.SURFACE_CHIP)
    .borderRadius(12)
    .onClick((): void => {
      this.setKeepScreenEnabled(!this.keepScreenEnabled);
    })
    .accessibilityGroup(true)
    .accessibilityText($r('app.string.player_keep_screen_title'))
    .accessibilityChecked(this.keepScreenEnabled)

    Button($r('app.string.more_media_info'))
      .height(PlayerSizes.TOUCH_TARGET)
      .width('100%')
      .fontSize(13)
      .fontColor(PlayerColors.TEXT_PRIMARY)
      .backgroundColor(PlayerColors.SURFACE_CHIP)
      .borderRadius(12)
      .onClick((): void => {
        this.openMediaInfo();
      })
      .accessibilityText($r('app.string.more_media_info'))
  }

  @Builder
  private chapterSection() {
    Row() {
      Column({ space: 2 }) {
        Text('章节')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(PlayerColors.TEXT_PRIMARY)
        Text(this.chapterInfoText)
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_TERTIARY)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Button(this.chapterList.length > 0 ? '刷新' : '检测')
        .height(PlayerSizes.TOUCH_TARGET)
        .width(64)
        .fontSize(12)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(12)
        .onClick((): void => {
          this.showChapterInfo();
        })
        .accessibilityText('检测当前源章节')
    }
    .width('100%')
    .constraintSize({ minHeight: PlayerSizes.TOUCH_TARGET })

    if (this.chapterLoading) {
      Row({ space: 8 }) {
        LoadingProgress().width(20).height(20).color(PlayerColors.TEXT_SECONDARY)
        Text('请稍候…')
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_SECONDARY)
      }
      .width('100%')
      .height(PlayerSizes.TOUCH_TARGET)
      .accessibilityText('正在解析章节')
    } else if (this.chapterList.length > 0) {
      Row({ space: 8 }) {
        Text('共 ' + this.chapterList.length + ' 章 · 当前第 ' +
          (this.currentChapterIndex() + 1) + ' 章')
          .fontSize(11)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .layoutWeight(1)
          .maxLines(1)
        Button('上一章')
          .height(PlayerSizes.TOUCH_TARGET)
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP)
          .borderRadius(10)
          .onClick((): void => {
            this.chapterJump(-1);
          })
          .accessibilityText('上一章')
        Button('下一章')
          .height(PlayerSizes.TOUCH_TARGET)
          .fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP)
          .borderRadius(10)
          .onClick((): void => {
            this.chapterJump(1);
          })
          .accessibilityText('下一章')
      }
      .width('100%')
      ForEach(this.chapterList.slice(0, 200), (chapter: ChapterInfo, index: number): void => {
        this.chapterRow(chapter, index)
      }, (chapter: ChapterInfo, index: number): string => chapter.startMs + '-' + index)
      if (this.chapterList.length > 200) {
        Text('仅显示前 200 章')
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_DISABLED)
          .width('100%')
      }
    }
  }

  @Builder
  private chapterRow(chapter: ChapterInfo, index: number) {
    Row({ space: 8 }) {
      Text(formatTime(chapter.startMs))
        .fontSize(11)
        .fontColor(index === this.currentChapterIndex() ?
          PlayerColors.ACCENT : PlayerColors.TEXT_TERTIARY)
        .fontFeature('"tnum" on')
        .width(52)
      Text(chapter.title.length > 0 ? chapter.title : '章节 ' + (index + 1))
        .fontSize(13)
        .fontColor(index === this.currentChapterIndex() ?
          PlayerColors.ACCENT : PlayerColors.TEXT_PRIMARY)
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (index === this.currentChapterIndex()) {
        Text('当前')
          .fontSize(10)
          .fontColor(PlayerColors.ACCENT)
      }
    }
    .width('100%')
    .constraintSize({ minHeight: PlayerSizes.TOUCH_TARGET })
    .padding({ left: 10, right: 10 })
    .backgroundColor(index === this.currentChapterIndex() ?
      PlayerColors.SURFACE_CHIP_ACTIVE : PlayerColors.SURFACE_CHIP)
    .borderRadius(10)
    .onClick((): void => {
      this.chapterJumpTo(index);
    })
    .accessibilityGroup(true)
    .accessibilityText('章节 ' + (index + 1) + ' ' + chapter.title + ' ' +
      formatTime(chapter.startMs))
    .accessibilitySelected(index === this.currentChapterIndex())
  }

  @Builder
  private mediaInfoSheetBody() {
    if (this.mediaInfoRows.length === 0) {
      Text($r('app.string.player_media_info_empty'))
        .fontSize(12)
        .fontColor(PlayerColors.TEXT_TERTIARY)
        .width('100%')
    } else {
      ForEach(this.mediaInfoRows, (row: MediaInfoRow): void => {
        Row() {
          Text(row.label)
            .width(88)
            .fontSize(12)
            .fontColor(PlayerColors.TEXT_TERTIARY)
            .maxLines(1)
          Text(row.value)
            .layoutWeight(1)
            .fontSize(13)
            .fontColor(PlayerColors.TEXT_PRIMARY)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .copyOption(CopyOptions.LocalDevice)
        }
        .width('100%')
        .constraintSize({ minHeight: PlayerSizes.TOUCH_TARGET })
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(10)
        .alignItems(VerticalAlign.Center)
        .accessibilityGroup(true)
        .accessibilityText($r('app.string.player_media_info_row', row.label, row.value))
      }, (row: MediaInfoRow): string => row.label)
      Button(this.mediaInfoCopyBusy ? $r('app.string.player_media_info_copying') :
        $r('app.string.player_media_info_copy'))
        .height(PlayerSizes.TOUCH_TARGET)
        .width('100%')
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(12)
        .enabled(!this.mediaInfoCopyBusy)
        .onClick((): void => {
          this.copyMediaInfo();
        })
        .accessibilityText($r('app.string.player_media_info_copy'))
    }
    Text($r('app.string.player_media_info_hint'))
      .fontSize(10)
      .fontColor(PlayerColors.TEXT_DISABLED)
      .width('100%')
      .maxLines(3)
  }

  @Builder
  private bookmarkSheetBody() {
    Text(this.bookmarkText($r('app.string.bookmark_here')) + ' ' + formatTime(this.positionMs))
      .fontSize(12)
      .fontColor(PlayerColors.TEXT_TERTIARY)
      .width('100%')
    Row({ space: 8 }) {
      TextInput({ text: this.bookmarkNote, placeholder: $r('app.string.bookmark_placeholder') })
        .layoutWeight(1)
        .height(PlayerSizes.TOUCH_TARGET)
        .fontSize(13)
        .maxLength(200)
        .onFocus((): void => {
          this.sheetInputFocused = true;
        })
        .onBlur((): void => {
          this.sheetInputFocused = false;
        })
        .onChange((value: string): void => {
          this.bookmarkNote = value;
        })
      Button($r('app.string.bookmark_add'))
        .height(PlayerSizes.TOUCH_TARGET)
        .fontSize(13)
        .enabled(!this.bookmarkBusy && !this.bookmarkLoadFailed)
        .onClick((): void => {
          this.addBookmark();
        })
    }
    .width('100%')
    if (this.bookmarkLoadFailed) {
      Text(this.bookmarkText($r('app.string.bookmark_load_failed')))
        .fontSize(12)
        .fontColor(PlayerColors.DANGER)
        .width('100%')
        .padding({ top: 8, bottom: 8 })
    } else if (this.bookmarkList.length === 0) {
      Text($r('app.string.bookmark_empty'))
        .fontSize(12)
        .fontColor(PlayerColors.TEXT_SECONDARY)
        .width('100%')
        .padding({ top: 8, bottom: 8 })
    } else {
      ForEach(this.bookmarkList, (entry: BookmarkEntry): void => {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(formatTime(entry.timeMs))
              .fontSize(13)
              .fontColor(PlayerColors.TEXT_PRIMARY)
              .width('100%')
            Text(entry.note.length > 0 ? entry.note : $r('app.string.bookmark_no_note'))
              .fontSize(11)
              .fontColor(PlayerColors.TEXT_SECONDARY)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          .onClick((): void => {
            this.jumpBookmark(entry);
          })
          Text($r('app.string.bookmark_delete'))
            .fontSize(11)
            .fontColor(PlayerColors.DANGER)
            .height(PlayerSizes.TOUCH_TARGET)
            .padding({ left: 8, right: 8 })
            .textAlign(TextAlign.Center)
            .onClick((): void => {
              this.deleteBookmark(entry);
            })
        }
        .width('100%')
        .padding({ top: 6, bottom: 6, left: 10, right: 4 })
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(10)
      }, (entry: BookmarkEntry): string => entry.id + '|' + entry.timeMs.toString() + '|' + entry.note)
    }
    Button($r('app.string.bookmark_export'))
      .height(PlayerSizes.TOUCH_TARGET)
      .fontSize(13)
      .enabled(!this.bookmarkBusy && !this.bookmarkLoadFailed && this.bookmarkList.length > 0)
      .onClick((): void => {
        this.exportBookmarks();
      })
  }

  @Builder
  private skipSheetBody() {
    Row() {
      Column({ space: 2 }) {
        Text($r('app.string.player_skip_prompt_setting'))
          .fontSize(14)
          .fontColor(PlayerColors.TEXT_PRIMARY)
        Text($r('app.string.player_skip_prompt_setting_hint'))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_TERTIARY)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: this.skipEnabled })
        .width(64)
        .height(PlayerSizes.TOUCH_TARGET)
        .selectedColor(PlayerColors.ACCENT)
        .hitTestBehavior(HitTestMode.None)
        .accessibilityText($r('app.string.player_skip_prompt_setting'))
        .accessibilityChecked(this.skipEnabled)
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 12, right: 12 })
    .backgroundColor(PlayerColors.SURFACE_CHIP)
    .borderRadius(12)
    .onClick((): void => {
      this.toggleSkipEnabled();
    })
    .accessibilityGroup(true)
    .accessibilityText($r('app.string.player_skip_prompt_setting'))
    .accessibilityChecked(this.skipEnabled)

    Text(this.skipStatusText())
      .fontSize(12)
      .fontColor(PlayerColors.TEXT_SECONDARY)
      .width('100%')
      .maxLines(2)

    Text($r('app.string.player_skip_mark_hint'))
      .fontSize(10)
      .fontColor(PlayerColors.TEXT_TERTIARY)
      .width('100%')
      .maxLines(3)

    Row({ space: 8 }) {
      Button($r('app.string.player_skip_intro_start'))
        .height(PlayerSizes.TOUCH_TARGET)
        .layoutWeight(1)
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(this.skipPendingKind === 'intro' ?
          PlayerColors.SURFACE_CHIP_ACTIVE : PlayerColors.SURFACE_CHIP)
        .borderRadius(10)
        .onClick((): void => {
          this.markSkipStart('intro');
        })
        .accessibilityText($r('app.string.player_skip_intro_start_a11y'))
      Button($r('app.string.player_skip_intro_end'))
        .height(PlayerSizes.TOUCH_TARGET)
        .layoutWeight(1)
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(10)
        .enabled(this.skipPendingKind === 'intro' && this.skipPendingStartMs >= 0)
        .opacity(this.skipPendingKind === 'intro' && this.skipPendingStartMs >= 0 ? 1 : 0.45)
        .onClick((): void => {
          this.markSkipEnd('intro');
        })
        .accessibilityText($r('app.string.player_skip_intro_end_a11y'))
    }
    .width('100%')

    Row({ space: 8 }) {
      Button($r('app.string.player_skip_outro_start'))
        .height(PlayerSizes.TOUCH_TARGET)
        .layoutWeight(1)
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(this.skipPendingKind === 'outro' ?
          PlayerColors.SURFACE_CHIP_ACTIVE : PlayerColors.SURFACE_CHIP)
        .borderRadius(10)
        .onClick((): void => {
          this.markSkipStart('outro');
        })
        .accessibilityText($r('app.string.player_skip_outro_start_a11y'))
      Button($r('app.string.player_skip_outro_end'))
        .height(PlayerSizes.TOUCH_TARGET)
        .layoutWeight(1)
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(10)
        .enabled(this.skipPendingKind === 'outro' && this.skipPendingStartMs >= 0)
        .opacity(this.skipPendingKind === 'outro' && this.skipPendingStartMs >= 0 ? 1 : 0.45)
        .onClick((): void => {
          this.markSkipEnd('outro');
        })
        .accessibilityText($r('app.string.player_skip_outro_end_a11y'))
    }
    .width('100%')

    Button($r('app.string.player_skip_clear'))
      .height(PlayerSizes.TOUCH_TARGET)
      .width('100%')
      .fontSize(13)
      .fontColor('#FF8A80')
      .backgroundColor(PlayerColors.SURFACE_CHIP)
      .borderRadius(10)
      .onClick((): void => {
        this.clearSkipMarks();
      })
      .accessibilityText($r('app.string.player_skip_clear'))

    Text($r('app.string.player_skip_undo_hint', SKIP_UNDO_WINDOW_MS / 1000))
      .fontSize(10)
      .fontColor(PlayerColors.TEXT_DISABLED)
      .width('100%')
      .maxLines(3)
  }

  @Builder
  private shortcutsSheetBody() {
    Text($r('app.string.shortcuts_keyboard'))
      .width('100%')
      .fontSize(14)
      .lineHeight(22)
      .fontColor(PlayerColors.TEXT_PRIMARY)
    Text($r('app.string.shortcuts_gamepad'))
      .width('100%')
      .fontSize(14)
      .lineHeight(22)
      .fontColor(PlayerColors.TEXT_PRIMARY)
    Text($r('app.string.shortcuts_focus'))
      .width('100%')
      .fontSize(13)
      .fontColor(PlayerColors.TEXT_SECONDARY)
  }

  @Builder
  private moreSheetBody() {
    if (this.playlistSize > 0) {
      this.settingsEntry($r('app.string.player_queue_title'), $r('app.string.player_queue_hint'), (): void => {
        this.openQueuePanel();
      })
    }
    this.settingsEntry($r('app.string.more_playback_settings'),
      $r('app.string.more_playback_settings_hint'), (): void => {
        this.openSheet(PlayerSheetKind.PLAYBACK);
      })
    this.settingsEntry($r('app.string.more_media_info'),
      $r('app.string.more_media_info_hint'), (): void => {
        this.openMediaInfo();
      })
    this.settingsEntry($r('app.string.bookmark_title'),
      $r('app.string.bookmark_hint'), (): void => {
        this.openBookmarkSheet();
      })
    this.settingsEntry($r('app.string.skip_title'),
      $r('app.string.skip_hint'), (): void => {
        this.openSkipSheet();
      })
    this.settingsEntry($r('app.string.screenshot_title'),
      $r('app.string.screenshot_hint'), (): void => {
        this.captureScreenshot();
      })
    if (this.shortcutDeviceSeen) {
      this.settingsEntry($r('app.string.shortcuts_title'), $r('app.string.shortcuts_hint'), (): void => {
        this.openSheet(PlayerSheetKind.SHORTCUTS);
      })
    }
    if (DEBUG_DIAGNOSTICS_ENABLED) {
      Divider().color(PlayerColors.BORDER)
      Text($r('app.string.more_test_sources'))
        .fontSize(12)
        .fontColor(PlayerColors.TEXT_SECONDARY)
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        this.sourceChip($r('app.string.more_source_local'),
          $r('app.string.more_source_local_a11y'), (): void => {
            this.switchSource(PlayerSources.local(), 'local');
          })
        this.sourceChip($r('app.string.more_source_http'),
          $r('app.string.more_source_http_a11y'), (): void => {
            this.switchSource(PlayerSources.http(), 'http');
          })
        this.sourceChip($r('app.string.more_source_hls'),
          $r('app.string.more_source_hls_a11y'), (): void => {
            this.switchSource(PlayerSources.hls(), 'hls');
          })
        this.sourceChip($r('app.string.more_source_404'),
          $r('app.string.more_source_404_a11y'), (): void => {
            this.switchSource(PlayerSources.bad(), '404');
          })
      }
      .width('100%')
    }

    if (this.canUseOneHand()) {
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.more_one_hand'))
            .fontSize(14)
            .fontColor(PlayerColors.TEXT_PRIMARY)
          Text($r('app.string.more_one_hand_desc'))
            .fontSize(10)
            .fontColor(PlayerColors.TEXT_TERTIARY)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: this.oneHandMode })
          .width(64)
          .height(PlayerSizes.TOUCH_TARGET)
          .selectedColor(PlayerColors.ACCENT)
          .hitTestBehavior(HitTestMode.None)
          .accessibilityText($r('app.string.more_one_hand'))
          .accessibilityChecked(this.oneHandMode)
      }
      .width('100%')
      .height(52)
      .padding({ left: 12, right: 12 })
      .backgroundColor(PlayerColors.SURFACE_CHIP)
      .borderRadius(12)
      .onClick((): void => {
        this.setOneHand(!this.oneHandMode);
      })
      .accessibilityGroup(true)
      .accessibilityText($r('app.string.more_one_hand'))
      .accessibilityChecked(this.oneHandMode)
    }

    Row() {
      Column({ space: 2 }) {
        Text($r('app.string.more_rotate'))
          .fontSize(14)
          .fontColor(PlayerColors.TEXT_PRIMARY)
        Text(this.isLandscape ? $r('app.string.more_rotate_hint_landscape') :
          $r('app.string.more_rotate_hint_portrait'))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_TERTIARY)
          .maxLines(2)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text($r('app.string.more_switch'))
        .fontSize(12)
        .fontColor(PlayerColors.ACCENT)
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE)
        .borderRadius(8)
    }
    .width('100%')
    .height(52)
    .padding({ left: 12, right: 12 })
    .backgroundColor(PlayerColors.SURFACE_CHIP)
    .borderRadius(12)
    .onClick((): void => {
      this.closeSheet();
      setTimeout((): void => {
        if (!this.disposed) {
          this.toggleOrientation();
        }
      }, PlayerMotion.SHEET_LARGE_MS + 40);
    })
    .accessibilityGroup(true)
    .accessibilityText($r('app.string.more_a11y_rotate'))
    .accessibilityDescription(this.isLandscape ? $r('app.string.more_a11y_landscape') :
      $r('app.string.more_a11y_portrait'))

    if (this.videoScale > 1.01) {
      Button($r('app.string.more_reset_zoom', this.videoScale.toFixed(1)))
        .height(PlayerSizes.TOUCH_TARGET)
        .width('100%')
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP)
        .borderRadius(12)
        .onClick((): void => {
          this.resetZoom(true);
        })
        .accessibilityText($r('app.string.more_reset_zoom_a11y'))
    }

    Text($r('app.string.settings_scope_note'))
      .fontSize(10)
      .fontColor(PlayerColors.TEXT_DISABLED)
      .width('100%')
      .maxLines(6)
  }

  @Builder
  private settingsEntry(title: Resource, hint: Resource, action: () => void) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(14)
          .fontColor(PlayerColors.TEXT_PRIMARY)
        Text(hint)
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_TERTIARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('›')
        .fontSize(20)
        .fontColor(PlayerColors.TEXT_SECONDARY)
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 12, right: 12 })
    .backgroundColor(PlayerColors.SURFACE_CHIP)
    .borderRadius(12)
    .focusable(true)
    .onClick((): void => {
      action();
    })
    .accessibilityGroup(true)
    .accessibilityText(title)
    .accessibilityDescription(hint)
  }

  @Builder
  private sourceChip(label: Resource, a11y: Resource, action: () => void) {
    Button(label)
      .height(PlayerSizes.TOUCH_TARGET)
      .fontSize(13)
      .fontColor(PlayerColors.TEXT_PRIMARY)
      .backgroundColor(PlayerColors.SURFACE_CHIP)
      .borderRadius(12)
      .border({ width: 1, color: PlayerColors.BORDER })
      .padding({ left: 14, right: 14 })
      .margin({ right: 8, bottom: 8 })
      .onClick((): void => {
        action();
      })
      .accessibilityText(a11y)
  }

  @Builder
  private trackRow(track: TrackInfo, ordinal: number, selected: boolean, action: () => void) {
    Row({ space: 10 }) {
      Text(selected ? '●' : '○')
        .fontSize(13)
        .fontColor(selected ? PlayerColors.ACCENT : PlayerColors.TEXT_TERTIARY)
        .width(18)
        .textAlign(TextAlign.Center)
      Column({ space: 2 }) {
        Text(track.kind === TrackKind.AUDIO ? audioTrackLabel(track, ordinal) :
          subtitleTrackLabel(track, ordinal))
          .fontSize(14)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('#' + track.index + ' · ' + track.mime +
          (track.language.length > 0 ? ' · ' + track.language : ''))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_TERTIARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (selected) {
        Text('当前')
          .fontSize(10)
          .fontColor(PlayerColors.ACCENT)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE)
          .borderRadius(8)
      }
    }
    .width('100%')
    .height(56)
    .padding({ left: 12, right: 12 })
    .backgroundColor(selected ? '#1F5AA7FF' : '#14FFFFFF')
    .borderRadius(12)
    .border({ width: 1, color: selected ? PlayerColors.ACCENT : PlayerColors.BORDER })
    .onClick((): void => {
      action();
    })
    .accessibilityText((track.kind === TrackKind.AUDIO ? '音轨 ' : '字幕轨 ') +
      ordinal + (selected ? '，当前选中' : ''))
    .accessibilitySelected(selected)
  }

  // ---------------------------------------------------------------------
  // Builders: OSD
  // ---------------------------------------------------------------------

  @Builder
  private topBar() {
    Row({ space: 8 }) {
      Button() {
        SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(22).fontColor([PlayerColors.TEXT_PRIMARY])
      }
        .type(ButtonType.Circle)
        .width(PlayerSizes.TOUCH_TARGET)
        .height(PlayerSizes.TOUCH_TARGET)
        .backgroundColor(PlayerColors.CONTROL_CHIP)
        .onClick((): void => {
          this.goBack();
        })
        .accessibilityText($r('app.string.action_back'))
      Column({ space: 2 }) {
        Text(oneLine(this.titleText))
          .fontSize(this.isLandscape ? 15 : 16)
          .fontWeight(FontWeight.Medium)
          .fontColor(PlayerColors.TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (this.sourceSubtitle().length > 0) {
          Text(this.sourceSubtitle())
            .fontSize(10)
            .fontColor(PlayerColors.TEXT_TERTIARY)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.stateChipVisible()) {
        Text(stateLabel(this.stateText))
          .fontSize(10)
          .fontColor(PlayerColors.TEXT_SECONDARY)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .backgroundColor(PlayerColors.CONTROL_CHIP)
          .borderRadius(8)
          .maxLines(1)
          .maxFontScale(1.2)
      }
      if (this.sleepActiveFlag) {
        Text($r('app.string.player_sleep_chip', this.sleepRemainingLabel()))
          .fontSize(10)
          .fontColor(PlayerColors.ACCENT)
          .fontFeature('"tnum" on')
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .backgroundColor(PlayerColors.CONTROL_CHIP)
          .borderRadius(8)
          .maxLines(1)
          .maxFontScale(1.0)
          .accessibilityText($r('app.string.player_sleep_chip_a11y', this.sleepRemainingLabel()))
      }
      if (this.isLandscape) {
        this.toolRow()
      }
      Button() {
        Text('⋯').fontSize(24).fontColor(PlayerColors.TEXT_PRIMARY)
      }
        .type(ButtonType.Circle)
        .width(PlayerSizes.TOUCH_TARGET)
        .height(PlayerSizes.TOUCH_TARGET)
        .backgroundColor(PlayerColors.CONTROL_CHIP)
        .onClick((): void => {
          this.openSheet(PlayerSheetKind.MORE);
        })
        .accessibilityText($r('app.string.player_sheet_more_title'))
    }
    .width('100%')
    .constraintSize({ maxWidth: this.contentMaxWidth() })
    .height(PlayerSizes.TOP_BAR_HEIGHT)
  }

  @Builder
  private centerButton() {
    if (!this.initialLoadingVisible() && !this.ended && !this.hudVisible) {
      Button() {
        if (this.bufferingUi) {
          LoadingProgress().width(34).height(34).color(PlayerColors.TEXT_PRIMARY)
        } else if (this.playing) {
          Row({ space: 6 }) {
            Column().width(6).height(24).backgroundColor(PlayerColors.TEXT_PRIMARY).borderRadius(2)
            Column().width(6).height(24).backgroundColor(PlayerColors.TEXT_PRIMARY).borderRadius(2)
          }
        } else {
          Polygon({ width: 22, height: 26 })
            .points([[0, 0], [22, 13], [0, 26]])
            .fill(PlayerColors.TEXT_PRIMARY)
            .margin({ left: 4 })
        }
      }
      .type(ButtonType.Circle)
      .width(PlayerSizes.CENTER_BUTTON)
      .height(PlayerSizes.CENTER_BUTTON)
      .backgroundColor('#B3000000')
      .border({ width: 1, color: PlayerColors.BORDER_STRONG })
      .onClick((): void => {
        this.togglePlayPause();
      })
      .accessibilityText(this.playing ? '暂停' : '播放')
      .accessibilityRole(AccessibilityRoleType.BUTTON)
    }
  }

  @Builder
  private dragPreviewCard() {
    if (this.dragging && this.previewVisible) {
      Row() {
        Column({ space: 4 }) {
          if (this.previewPixelMap !== undefined && !this.previewFailed) {
            Image(this.previewPixelMap)
              .width(160)
              .height(90)
              .objectFit(ImageFit.Contain)
              .borderRadius(6)
          } else {
            Column() {
              Text(this.previewFailed ? '预览不可用' : '预览加载中…')
                .fontSize(11)
                .fontColor(PlayerColors.TEXT_SECONDARY)
            }
            .width(160)
            .height(90)
            .justifyContent(FlexAlign.Center)
            .backgroundColor('#66000000')
            .borderRadius(6)
          }
          Text(formatTimeWithDuration(this.previewTimeMs, this.durationMs))
            .fontSize(11)
            .fontColor(PlayerColors.TEXT_PRIMARY)
            .fontFeature('"tnum" on')
        }
        .padding(6)
        .backgroundColor('#CC000000')
        .border({ width: 1, color: PlayerColors.BORDER_STRONG })
        .borderRadius(8)
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .translate({ y: -112 })
      .zIndex(20)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityText('拖动预览 ' + formatTimeWithDuration(this.previewTimeMs, this.durationMs))
    }
  }

  private cancelSliderSeek(): void {
    if (this.sliderSeekItem === undefined) {
      return;
    }
    this.sliderSeekItem = undefined;
    this.dragging = false;
    this.sliderValue = this.durationMs > 0 ? clamp(this.shownPositionMs, 0, this.sliderMax) : 0;
    this.hideDragPreview();
    this.hideHud(0);
  }

  private onProgressSliderChange(value: number, mode: SliderChangeMode): void {
    const controller: PlayerController | undefined = this.controller;
    const item: MediaItem | undefined = controller?.currentItem;
    if (item === undefined || controller?.isSourceTransitioning() === true || this.disposed ||
      this.pageHidden || !this.windowVisible || this.locked || this.livePlayback || this.durationMs <= 0 ||
      this.hasError()) {
      this.cancelSliderSeek();
      return;
    }
    if (mode === SliderChangeMode.Begin) {
      this.sliderSeekItem = item;
      this.sliderSeekMoved = false;
      this.beginSeekHaptics(this.positionMs);
      this.cancelOsdHide();
    } else if (this.sliderSeekItem !== item) {
      this.cancelSliderSeek();
      return;
    }
    if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
      this.sliderValue = value;
      this.dragging = true;
      this.dragPreviewMs = value;
      if (mode === SliderChangeMode.Moving) {
        this.sliderSeekMoved = true;
        this.previewSeekHaptic(value);
      }
      this.scheduleDragPreview(value);
      if (!this.previewVisible) {
        this.showHud(PlayerHudKind.SEEK, '定位',
          formatTimeWithDuration(value, this.durationMs),
          '拖动预览 · 松手跳转', value / Math.max(1, this.durationMs));
      }
      return;
    }
    // A tap emits Click and then End. A drag commits the final value at End.
    if (mode === SliderChangeMode.End || (mode === SliderChangeMode.Click && !this.sliderSeekMoved)) {
      this.sliderSeekItem = undefined;
      this.sliderValue = value;
      this.dragging = false;
      this.dragPreviewMs = value;
      this.hideDragPreview();
      this.shownPositionMs = value;
      this.seekTo(value, 'slider');
      this.hideHud(400);
      this.showOsd(true);
    }
  }

  @Builder
  private progressRow() {
    Row({ space: 8 }) {
      Text(this.timeLabel())
        .fontSize(12)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .fontFeature('"tnum" on')
        .maxLines(1)
        .width(104)
        .accessibilityText('播放进度 ' + this.timeLabel())
      Stack({ alignContent: Alignment.Start }) {
        Slider({
          value: this.sliderValue,
          min: 0,
          max: this.sliderMax,
          step: 1,
          style: SliderStyle.OutSet
        })
          .width('100%')
          .height(PlayerSizes.SLIDER_HEIGHT)
          .selectedColor(PlayerColors.ACCENT)
          .trackColor(PlayerColors.TRACK)
          .blockColor(PlayerColors.TEXT_PRIMARY)
          .trackThickness(3)
          .enabled(this.durationMs > 0)
          .enableHapticFeedback(false)
          .onChange((value: number, mode: SliderChangeMode): void => this.onProgressSliderChange(value, mode))
          .accessibilityText('进度条')
          .accessibilityDescription(this.timeLabel())
          .accessibilityRole(AccessibilityRoleType.SLIDER)
        this.abProgressMarkers()
        this.dragPreviewCard()
      }
      .layoutWeight(1)
      .height(PlayerSizes.SLIDER_HEIGHT)
    }
    .width('100%')
    .height(PlayerSizes.SLIDER_HEIGHT)
  }

  /** A/B ticks and the highlighted loop range drawn over the slider track. */
  @Builder
  private abProgressMarkers() {
    if (this.durationMs > 0 && this.abAMs >= 0) {
      Row() {
        Blank().layoutWeight(this.abSegmentWeight(0, this.abAMs))
        Column()
          .width(2)
          .height(14)
          .backgroundColor(PlayerColors.ACCENT)
          .borderRadius(1)
        if (this.abBMs > this.abAMs) {
          Column()
            .layoutWeight(this.abSegmentWeight(this.abAMs, this.abBMs))
            .height(4)
            .backgroundColor('#665AA7FF')
            .borderRadius(2)
          Column()
            .width(2)
            .height(14)
            .backgroundColor(PlayerColors.ACCENT)
            .borderRadius(1)
          Blank().layoutWeight(this.abSegmentWeight(this.abBMs, this.durationMs))
        } else {
          Blank().layoutWeight(this.abSegmentWeight(this.abAMs, this.durationMs))
        }
      }
      .width('100%')
      .height(PlayerSizes.SLIDER_HEIGHT)
      .alignItems(VerticalAlign.Center)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
    }
  }

  private abSegmentWeight(startMs: number, endMs: number): number {
    if (!(this.durationMs > 0) || endMs <= startMs) {
      return 1;
    }
    return Math.max(1, (endMs - startMs) / this.durationMs * 10000);
  }

  /** Less frequent actions, shown at the top. */
  @Builder
  private toolRow() {
    Row({ space: this.controlGap() }) {
      Button(formatSpeed(this.speedValue))
        .height(PlayerSizes.TOUCH_TARGET)
        .width(50)
        .fontSize(12)
        .fontColor(Math.abs(this.speedValue - 1) > 0.001 ? PlayerColors.ACCENT : PlayerColors.TEXT_PRIMARY)
        .backgroundColor(Math.abs(this.speedValue - 1) > 0.001 ?
          PlayerColors.SURFACE_CHIP_ACTIVE : PlayerColors.CONTROL_CHIP)
        .borderRadius(22)
        .padding({ left: 0, right: 0 })
        .onClick((): void => {
          this.openSheet(PlayerSheetKind.SPEED);
        })
        .accessibilityText('倍速 ' + formatSpeed(this.speedValue))
      OsdIconButton({ icon: $r('sys.symbol.music_note_list'), label: '打开音轨面板', active: false, usable: true, action: (): void => {
        this.openSheet(PlayerSheetKind.AUDIO);
      } })
      OsdIconButton({ icon: $r('sys.symbol.ellipsis_message'), label: '打开字幕面板', active: this.subtitleActive(), usable: true, action: (): void => {
        this.openSheet(PlayerSheetKind.SUBTITLE);
      } })
      OsdIconButton({ icon: $r('sys.symbol.aspectratio'), label: '画面比例 ' + this.videoFitLabel(), active: this.videoFitMode !== VideoFitMode.CONTAIN, usable: true, action: (): void => {
          this.openSheet(PlayerSheetKind.RATIO);
        } })
      OsdIconButton({ icon: $r('sys.symbol.lock'), label: '锁定播放器触摸', active: this.locked, usable: true, action: (): void => {
        this.setLocked(true);
      } })
    }
    .height(PlayerSizes.TOUCH_TARGET)
    .justifyContent(FlexAlign.End)
  }

  /** Frequent actions, shown at the bottom. */
  @Builder
  private actionRow() {
    Row({ space: this.actionSpacing() }) {
      OsdIconButton({ icon: $r('sys.symbol.backward_end_fill'), label: '上一个视频', active: false, usable: this.canMovePlaylist(-1), action: (): void => {
        this.movePlaylist(-1);
      } })
      OsdIconButton({ icon: $r('sys.symbol.gobackward_10'), label: '快退 10 秒', active: false, usable: this.durationMs > 0, action: (): void => {
        this.seekByShortcut(-10000);
      } })
      OsdIconButton({ icon: $r('sys.symbol.goforward_10'), label: '快进 10 秒', active: false, usable: this.durationMs > 0, action: (): void => {
        this.seekByShortcut(10000);
      } })
      OsdIconButton({ icon: $r('sys.symbol.forward_end_fill'), label: '下一个视频', active: false, usable: this.canMovePlaylist(1), action: (): void => {
        this.movePlaylist(1);
      } })
      OsdIconButton({ icon: $r('sys.symbol.screen_rotation'), label: '旋转屏幕', active: false, usable: true, action: (): void => {
        this.toggleOrientation();
      } })
    }
    .width('100%')
    .height(48)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private playlistButtons() {
    Row({ space: 16 }) {
      OsdIconButton({ icon: $r('sys.symbol.backward_end_fill'), label: '上一个视频', active: false, usable: this.canMovePlaylist(-1), action: (): void => {
        this.movePlaylist(-1);
      } })
      OsdIconButton({ icon: $r('sys.symbol.forward_end_fill'), label: '下一个视频', active: false, usable: this.canMovePlaylist(1), action: (): void => {
        this.movePlaylist(1);
      } })
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  private osdLayer() {
    Column() {
      Column({ space: 6 }) {
        this.topBar()
        if (!this.isLandscape) {
          this.toolRow()
        }
      }
      .width('100%')
      .padding({
        left: this.safeLeft + this.sidePadding(),
        right: this.safeRight + this.sidePadding(),
        top: this.topPadding(),
        bottom: 10
      })
      .linearGradient({
        angle: 180,
        colors: [[PlayerColors.SCRIM_TOP, 0], [PlayerColors.SCRIM_MID, 0.6], [PlayerColors.SCRIM_CLEAR, 1]]
      })
      .translate({ y: this.oneHandOffset() })

      Blank()
        .hitTestBehavior(HitTestMode.None)

      Row() {
        this.centerButton()
      }
      .width('100%')
      .height(PlayerSizes.CENTER_BUTTON)
      .justifyContent(FlexAlign.Center)

      Blank()
        .hitTestBehavior(HitTestMode.None)

      Column() {
        Column({ space: 4 }) {
          if (this.livePlayback) {
            Text($r('app.string.player_live'))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(PlayerColors.TEXT_PRIMARY)
              .width('100%')
              .height(PlayerSizes.SLIDER_HEIGHT)
          } else {
            this.progressRow()
          }
          this.actionRow()
        }
        .width('100%')
        .constraintSize({ maxWidth: this.contentMaxWidth() })
        .alignSelf(ItemAlign.Center)
      }
      .width('100%')
      .padding({
        left: this.safeLeft + this.sidePadding(),
        right: this.safeRight + this.sidePadding(),
        top: 10,
        bottom: this.bottomPadding()
      })
      .linearGradient({
        angle: 180,
        colors: [[PlayerColors.SCRIM_CLEAR, 0], [PlayerColors.SCRIM_MID, 0.4], [PlayerColors.SCRIM_BOTTOM, 1]]
      })
      .onAreaChange((_oldArea: Area, area: Area): void => {
        this.updateBottomControlArea(area);
      })
    }
    .width('100%')
    .height('100%')
    .opacity(this.osdOpacity * this.inlineChromeOpacity)
    .translate({ y: this.osdOffset })
    .hitTestBehavior(this.osdInteractive ? HitTestMode.None : HitTestMode.BLOCK_DESCENDANTS)
    .accessibilityLevel(this.osdInteractive ? 'auto' : 'no-hide-descendants')
    .focusable(this.osdInteractive && !this.locked && !this.hasError() && this.activeSheet === PlayerSheetKind.NONE)
    .onFocus((): void => {
      this.osdHasFocus = true;
      this.scheduleOsdHide();
    })
    .onBlur((): void => {
      this.osdHasFocus = false;
      if (this.playerInputActive()) {
        this.scheduleOsdHide();
      }
    })
  }

  @Builder
  private gestureLayer() {
    Column() {
      Text()
        .id(VIDEO_FOCUS_ID)
        .width('100%')
        .height('100%')
        .focusable(!this.locked && !this.hasError() && this.activeSheet === PlayerSheetKind.NONE)
        .defaultFocus(true)
        .focusBox({
          margin: LengthMetrics.vp(-4),
          strokeColor: ColorMetrics.resourceColor(PlayerColors.ACCENT),
          strokeWidth: LengthMetrics.vp(2)
        })
        .hitTestBehavior(HitTestMode.None)
        .accessibilityLevel('no-hide-descendants')
        .onKeyEvent((event: KeyEvent): boolean => this.onPlayerKey(event, true))
    }
      .width('100%')
      .height('100%')
      .backgroundColor(Color.Transparent)
      .hitTestBehavior(this.locked || this.hasError() ||
        this.activeSheet !== PlayerSheetKind.NONE ? HitTestMode.None : HitTestMode.Default)
      .onAreaChange((oldArea: Area, newArea: Area): void => {
        const width: number = parseFloat(newArea.width.toString());
        const height: number = parseFloat(newArea.height.toString());
        if (Number.isFinite(width) && width > 0 && Number.isFinite(height) && height > 0 &&
          (width !== this.viewWidthVp || height !== this.viewHeightVp)) {
          this.viewWidthVp = width;
          this.viewHeightVp = height;
          this.recomputeSubtitleLayout();
        }
      })
      .gesture(
        GestureGroup(GestureMode.Exclusive,
          TapGesture({ count: 2 })
            .onAction((): void => {
              this.onVideoDoubleTap();
            }),
          TapGesture({ count: 1 })
            .onAction((): void => {
              this.onVideoSingleTap();
            }),
          LongPressGesture({ repeat: false, duration: 500 })
            .onAction((): void => {
              this.onLongPressStart();
            })
            .onActionEnd((): void => {
              this.endLongPressSpeed('release');
            })
            .onActionCancel((): void => {
              this.endLongPressSpeed('cancel');
            }),
          PanGesture({ fingers: 1, direction: PanDirection.All, distance: 8 })
            .onActionStart((event: GestureEvent): void => {
              this.onPanStart(event);
            })
            .onActionUpdate((event: GestureEvent): void => {
              this.onPanUpdate(event);
            })
            .onActionEnd((): void => {
              this.onPanEnd();
            })
            .onActionCancel((): void => {
              this.onPanCancel();
            }),
          PinchGesture({ fingers: 2, distance: 5 })
            .onActionStart((): void => {
              this.onPinchStart();
            })
            .onActionUpdate((event: GestureEvent): void => {
              this.onPinchUpdate(event);
            })
            .onActionEnd((): void => {
              this.onPinchEnd();
            })
            .onActionCancel((): void => {
              this.onPinchEnd();
            })
        )
      )
      .accessibilityLevel('no-hide-descendants')
  }

  @Builder
  private subtitleBlock($$: SubtitleBlockProps) {
    if ($$.box.visible && $$.display.hasText()) {
      Column() {
        Text() {
          ForEach($$.display.spans, (span: SubtitleSpanItem, index: number): void => {
            Span(span.text)
              .fontColor(span.color.length > 0 ? span.color : $$.display.color)
              .fontWeight(span.bold ? FontWeight.Bold : FontWeight.Normal)
              .fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
              .fontSize((this.getUIContext().vp2px(
                Math.max(1, $$.box.fontSizeVp * Math.max(0.5, span.fontScale)))) + 'px')
              .decoration({
                type: span.underline ? TextDecorationType.Underline : TextDecorationType.None
              })
          }, (span: SubtitleSpanItem, index: number): string => index + ':' + span.text + ':' + span.fontScale + ':' +
            span.color + ':' + span.bold + ':' + span.italic + ':' + span.underline)
        }
        .width('100%')
        .fontSize(this.subtitleFontSizePx($$.box))
        .fontColor($$.display.color)
        .fontWeight($$.display.bold ? FontWeight.Bold : FontWeight.Normal)
        .fontStyle($$.display.italic ? FontStyle.Italic : FontStyle.Normal)
        .textAlign(this.subtitleTextAlign($$.display))
        .lineHeight(this.subtitleLineHeightPx($$.box))
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textShadow(this.subtitleShadows($$.box))
        .accessibilityLevel('no-hide-descendants')
      }
      .width($$.box.widthVp)
      .alignItems(HorizontalAlign.Center)
      .padding({
        left: $$.box.paddingVp,
        right: $$.box.paddingVp,
        top: $$.box.paddingVp * 0.55,
        bottom: $$.box.paddingVp * 0.55
      })
      .backgroundColor(this.subtitleBackgroundColor($$.box))
      .borderRadius($$.box.backgroundOpacity > 0 ? 8 : 0)
      .position({ x: $$.box.leftVp, y: $$.box.topVp })
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder
  private pgsBitmap(layer: SubtitlePgsLayer, placement: () => SubtitlePgsPlacement) {
    Image(layer.map)
      .width(placement().width)
      .height(placement().height)
      .position({ x: placement().x, y: placement().y })
      .objectFit(ImageFit.Fill)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
  }

  @Builder
  private pgsOverlay() {
    if (this.pgsLayers.length > 0 && !this.pageHidden && !this.surfaceLost &&
      this.activeSheet === PlayerSheetKind.NONE && !this.initialLoadingVisible()) {
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach(this.pgsLayers, (layer: SubtitlePgsLayer): void => {
          this.pgsBitmap(layer, () => placePgsLayer(layer, this.videoFrameWidthVp, this.videoFrameHeightVp,
            this.videoWidthPx, this.videoHeightPx, this.videoFitMode === VideoFitMode.COVER))
        })
      }
      .width(this.videoFrameWidthVp)
      .height(this.videoFrameHeightVp)
      .clip(true)
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder
  private subtitleOverlay() {
    if (this.subtitleOverlayVisible) {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.subtitleDual && this.subtitleSecondary.hasText()) {
          this.subtitleBlock({ display: this.subtitleSecondary, box: this.subtitleSecondaryBoxState })
        }
        if (this.subtitlePrimary.hasText()) {
          this.subtitleBlock({ display: this.subtitlePrimary, box: this.subtitlePrimaryBoxState })
        }
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
      .accessibilityLevel('no-hide-descendants')
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.playbackMounted && !this.privatePlaybackHidden &&
        !(this.privacyLocked && (this.retiringPlayback || this.owner?.inline === true))) {
        this.playbackSurface()
      } else if (!this.privacyLocked) {
        this.errorOverlay()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PlayerColors.PAGE_BG)
  }

  @Builder
  private miniControls() {
    Column({ space: SpacingTokens.XS }) {
      Text(oneLine(this.titleText))
        .width('100%')
        .fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.durationMs > 0) {
        Progress({ value: clamp(this.shownPositionMs, 0, this.durationMs), total: this.durationMs, type: ProgressType.Linear })
          .width('100%')
          .height(2)
          .color(PlayerColors.ACCENT)
          .accessibilityText(formatTimeWithDuration(this.shownPositionMs, this.durationMs))
      }
      Row() {
        this.miniControl(this.playing ? 'Ⅱ' : '▶', this.playing ? $r('app.string.action_pause') : $r('app.string.action_play'),
          'mini-player-play', (): void => this.togglePlayPause(), !this.retiringPlayback)
        this.miniControl('⛶', $r('app.string.player_mini_expand'), 'mini-player-expand',
          (): void => this.onInlineExpand(), !this.retiringPlayback)
        this.miniControl('×', $r('app.string.action_close'), 'mini-player-close', (): void => {
          this.closePlayback().then((closed: boolean): void => {
            if (!closed && !this.privacyLocked) {
              promptAction.showToast({ message: $r('app.string.toast_playback_failed') });
            }
          });
        }, true)
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceBetween)
    }
    .width('64%')
    .height('100%')
    .padding({ left: SpacingTokens.S, right: SpacingTokens.S })
    .justifyContent(FlexAlign.Center)
    .position({ x: '36%', y: 0 })
    .opacity(this.inlineChromeOpacity)
  }

  @Builder
  private miniControl(symbol: string, label: Resource, id: string, action: () => void, enabled: boolean) {
    Button() {
      Text(symbol).fontSize(19).fontColor(PlayerColors.TEXT_PRIMARY)
    }
    .id(id)
    .width(LayoutTokens.MIN_TOUCH)
    .height(LayoutTokens.MIN_TOUCH)
    .backgroundColor(PlayerColors.CONTROL_CHIP)
    .accessibilityText(label)
    .enabled(enabled)
    .onClick(action)
  }

  @Builder
  private playbackSurface() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.Center }) {
        XComponent({ type: XComponentType.SURFACE, controller: this.surfaceController })
          .width(this.inlineFrame?.videoWidth(this.videoFrameWidthVp) ??
            (this.inlineMini ? '100%' : this.videoFrameWidthVp))
          .height(this.inlineFrame?.videoHeight(this.videoFrameHeightVp) ??
            (this.inlineMini ? '100%' : this.videoFrameHeightVp))
          .backgroundColor(PlayerColors.PAGE_BG)
          .focusable(false)
          .onLoad((): void => this.readSurfaceOnLoad())
        if (!this.inlineMini) {
          this.pgsOverlay()
        }
      }
      .width(this.inlineFrame?.videoSlotPercent() ?? (this.inlineMini ? '36%' : '100%'))
      .height('100%')
      .backgroundColor(PlayerColors.PAGE_BG)
      .scale({
        x: this.inlineFrame?.fullEffect(this.videoScale, 1) ?? (this.inlineMini ? 1 : this.videoScale),
        y: this.inlineFrame?.fullEffect(this.videoScale, 1) ?? (this.inlineMini ? 1 : this.videoScale)
      })
      .translate({
        x: this.inlineFrame?.fullEffect(this.videoTranslateX, 0) ?? (this.inlineMini ? 0 : this.videoTranslateX),
        y: this.inlineFrame?.fullEffect(this.videoTranslateY, 0) ?? (this.inlineMini ? 0 : this.videoTranslateY)
      })
      .clip(true)

      if (this.inlineSurfaceUnavailable && !this.hasError()) {
        this.videoUnavailableCover()
      }
      if (this.inlineMini) {
        this.miniControls()
      } else {
        this.gestureLayer()
        this.subtitleOverlay()
        this.loadingOverlay()
        this.surfaceLostOverlay()
        this.bufferingPill()
        this.endedOverlay()
        this.osdLayer()
        this.skipPromptOverlay()
        this.hudOverlay()
        this.errorOverlay()
        this.sheetOverlay()
        this.lockOverlay()
        this.toastOverlay()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(PlayerColors.PAGE_BG)
    .focusable(!this.inlineMini)
    .onKeyEvent((event: KeyEvent): boolean => !this.inlineMini && this.onPlayerKey(event, false))
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.cancelCompletion(true);
        if (this.osdHasFocus) {
          this.scheduleOsdHide();
        }
      }
    })
    .onAreaChange((_oldArea: Area, area: Area): void => {
      this.onPlaybackAreaSize(parseFloat(area.width.toString()), parseFloat(area.height.toString()));
    })
  }

  @Builder
  private videoUnavailableCover() {
    Column() {
      Text($r('app.string.player_video_display_unavailable'))
        .fontSize(this.inlineMini ? 11 : 16)
        .fontColor(PlayerColors.TEXT_SECONDARY)
        .textAlign(TextAlign.Center)
        .maxLines(this.inlineMini ? 3 : 2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width(this.inlineMini ? '36%' : '100%')
    .height('100%')
    .padding({ left: SpacingTokens.S, right: SpacingTokens.S })
    .justifyContent(FlexAlign.Center)
    .backgroundColor(PlayerColors.SURFACE_PANEL)
    .hitTestBehavior(HitTestMode.None)
  }
}
