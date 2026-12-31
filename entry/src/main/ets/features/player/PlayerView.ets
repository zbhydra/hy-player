import { common } from '@kit.AbilityKit';
import { AVCastPicker, AVCastPickerColorMode, AVCastPickerStyle } from '@kit.AVSessionKit';
import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { BusinessError, deviceInfo, pasteboard, systemDateTime } from '@kit.BasicServicesKit';
import { accessibility } from '@kit.AccessibilityKit';
import { ColorMetrics, curves, FrameCallback, LengthMetrics, promptAction, Router, router, window } from '@kit.ArkUI';
import { KeyCode } from '@kit.InputKit';
import { PrivacyConsentService } from '../privacy/PrivacyConsentService';
import { PrivacyLockService } from '../privacy/PrivacyLockService';
import { NetworkConsentError } from '../privacy/NetworkConsentHttp';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { EmbeddedSubtitleSnapshot } from '../../core/player/EmbeddedSubtitleState';
import {
  MediaItem, MediaKind, MediaSpec, ErrorCategory, PlaybackError, PlaybackSnapshot,
  PlayerEvent, PlayerEventKind, PlayerState, StreamHint, TrackInfo, TrackKind
} from '../../core/player/PlayerTypes';
import { PlaybackSessionService } from '../../core/session/PlaybackSessionService';
import { BOOKMARK_LIMIT, BOOKMARK_LOAD, BOOKMARK_OK, BookmarkEntry, BookmarkRepository } from './BookmarkRepository';
import { PlayerController } from '../../engine/PlayerController';
import { PlaybackStartGate } from '../../engine/AvPlayerEngine';
import { FramePreviewService } from './FramePreviewService';
import { PlayerConfirmationSound } from './PlayerConfirmationSound';
import { PLAYBACK_DIAGNOSTICS_PAGE } from './PlaybackDiagnosticExport';
import { PlayerHapticCue, PlayerHaptics } from './PlayerHaptics';
import { PlayerShortcut, PlayerShortcutKeys, PlayerShortcutKind, playerShortcutForKey } from './PlayerShortcuts';
import { ScreenshotResult, ScreenshotService } from './ScreenshotService';
import { OsdIconButton } from './OsdIconButton';
import { isDirectMediaId } from '../folders/DirectMedia';
import { LibraryRepository, MediaEntry, MediaType } from '../../data/LibraryRepository';
import { CompletionBehavior, SettingsRepository } from '../../data/SettingsRepository';
import { COMPLETION_BEHAVIORS, completionOverrideIndex, completionOverrideLabel, completionOverrideOptions } from '../settings/SettingsCatalog';
import { PerformanceTier } from '../../core/performance/AdaptivePolicy';
import { COMPLETION_COUNTDOWN_MS, CompletionPolicy } from './CompletionPolicy';
import { SKIP_INVALID, SKIP_LIMIT, SKIP_LOAD, SKIP_OK, SkipSegment, SkipSegmentRepository } from './SkipSegmentRepository';
import { LibraryPlayback, OpenedPlaybackItem, PlaybackLaunchRequest } from '../library/PlaybackHandoff';
import { SurfaceLease, SurfaceLeaseEvent, SurfaceLeaseEventKind, SurfacePool } from '../../engine/SurfaceLease';
import {
  audioTrackLabel, clamp, formatPercent, formatSeekDelta, formatSpeed, formatTime,
  formatTimeWithDuration, oneLine, stateLabel, subtitleTrackLabel
} from './PlayerFormat';
import { GestureAxis, PlayerGestureMath, SeekSpeedTier, VelocitySeekState } from './PlayerGestureMath';
import {
  AbLoopState, buildMediaInfoRows, chapterSupport, ChapterInfo, ChapterParseResult,
  FdChapterSource, MemoryChapterSource, formatCountdown, frameNumberAt, FrameStepInfo,
  frameStepInfo, MediaInfoInput, MediaInfoRow, parseChaptersFromSource, SleepTimerState
} from './PlaybackExtras';
import { PlayerSurfaceController } from './PlayerSurfaceController';
import { WindowPlaybackAdmission, WindowPlaybackOwner } from './WindowPlaybackAdmission';
import { InlinePlayerFrame } from './InlinePlayerMotion';
import { LayoutTokens, SpacingTokens } from '../../theme/Tokens';
import { PlayerColors, PlayerMotion, PlayerShadows, PlayerSizes, PlayerSpeedPresets, PlayerTiming } from './PlayerUiTokens';
import { SUBTITLE_TARGET_PRIMARY, SUBTITLE_TARGET_SECONDARY, SubtitleController, SubtitleLoadResult } from '../subtitles/SubtitleController';
import { SubtitleEncodings } from '../subtitles/SubtitleEncoding';
import { SubtitleFileLoader, SubtitlePickedFile } from '../subtitles/SubtitleFileLoader';
import { placePgsLayer, SubtitlePgsFile, SubtitlePgsLayer, SubtitlePgsPlacement, SubtitlePgsPresenter } from '../subtitles/SubtitlePgs';
import { SubtitleBoxMetrics, SubtitleLayout, SubtitleLayoutInput, SubtitleLayoutMetrics } from '../subtitles/SubtitleLayout';
import {
  SubtitleAlign, SubtitleLimits, SubtitlePosition, SubtitleSpanItem,
  SubtitleStyleConfig, SubtitleTrackDisplay, SubtitleTrackStatus
} from '../subtitles/SubtitleTypes';
import { SubtitleTime } from '../subtitles/SubtitleTextUtil';
import { CastMediaInput, CastService, CastStatusSnapshot } from '../cast/CastService';
import { DlnaDevice } from '../cast/DlnaCastClient';

const DOMAIN: number = 0x0000;
const TAG: string = 'PlayerPage';
const INITIAL_SURFACE_RETRIES: number = 3;
const FILE_NOT_FOUND: number = 13900002;
const VIDEO_FOCUS_ID: string = 'player-video-focus';
const SHEET_CLOSE_FOCUS_ID: string = 'player-sheet-close';
const UNLOCK_FOCUS_ID: string = 'player-unlock';

interface SubtitleBlockProps { display: SubtitleTrackDisplay; box: SubtitleBoxMetrics; }
interface ToggleCardProps { title: ResourceStr; hint: ResourceStr; a11y: string; isOn: boolean; onToggle: () => void; }
interface StyleToggleProps { label: string; isOn: boolean; a11y: string; onChange: (v: boolean) => void; }

enum PlayerSheetKind {
  NONE = 'none', SPEED = 'speed', AUDIO = 'audio', SUBTITLE = 'subtitle', RATIO = 'ratio',
  MORE = 'more', PLAYBACK = 'playback', MEDIA_INFO = 'mediaInfo', BOOKMARK = 'bookmark',
  SKIP = 'skip', SHORTCUTS = 'shortcuts', CAST = 'cast'
}

enum VideoFitMode { CONTAIN = 'contain', COVER = 'cover', RATIO_16_9 = '16:9', RATIO_4_3 = '4:3', ORIGINAL = 'original' }
enum EmbeddedSubtitleDisplay { FOLLOW_TRACK, HIDDEN, OFF }
enum PlayerHudKind { NONE = 'none', SEEK = 'seek', BRIGHTNESS = 'brightness', VOLUME = 'volume' }

class VideoFitOption {
  value: string; label: string; hint: string;
  constructor(value: string, label: string, hint: string) { this.value = value; this.label = label; this.hint = hint; }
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

interface PlayerRouteParams {
  handoffId?: string; directPlaybackId?: number; networkConsentEpoch?: number;
  rawfile?: string; url?: string; networkMediaId?: string; title?: string; startPositionMs?: number; hls?: boolean;
}

interface OutroCompletion {
  readonly controller: PlayerController; readonly item: MediaItem; readonly intent: number;
  readonly active: () => boolean; token: number; ended: boolean; undoPending: boolean;
}

class PlaybackRetryAction {
  readonly controller: PlayerController; readonly item: MediaItem; readonly error?: PlaybackError;
  constructor(controller: PlayerController, item: MediaItem, error?: PlaybackError) {
    this.controller = controller; this.item = item; this.error = error;
  }
}

export class PlayerViewLifecycle {
  readonly show: () => void; readonly hide: () => void; readonly back: () => boolean;
  readonly close: () => Promise<boolean>;
  readonly captureInlineMotion: () => (() => boolean) | undefined;
  readonly flushInlineImmersive: (frame?: InlinePlayerFrame) => void;
  constructor(show: () => void, hide: () => void, back: () => boolean, close: () => Promise<boolean>,
    captureInlineMotion: () => (() => boolean) | undefined, flushInlineImmersive: (frame?: InlinePlayerFrame) => void) {
    this.show = show; this.hide = hide; this.back = back; this.close = close;
    this.captureInlineMotion = captureInlineMotion; this.flushInlineImmersive = flushInlineImmersive;
  }
}

class SurfaceProbeFrame extends FrameCallback {
  private readonly probe: () => void;
  constructor(probe: () => void) { super(); this.probe = probe; }
  onFrame(_frameTimeInNano: number): void { this.probe(); }
  onIdle(_timeLeftInNano: number): void {}
}

function clearTimer(id: number): number { if (id >= 0) { clearTimeout(id); } return -1; }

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
  inlineFullAreaIsCurrent: (width: number, height: number) => boolean = (): boolean => true;
  onInlineMotionInvalidated: () => void = (): void => {};
  onInlineBack: () => void = (): void => {};
  onInlineExpand: () => void = (): void => {};
  onInlineInsets: (right: number, bottom: number) => void = (): void => {};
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
  private orientationKey: string = '';
  private orientationChoice: window.Orientation = window.Orientation.AUTO_ROTATION;
  private outgoingLibraryFile: OpenedPlaybackItem | undefined = undefined;
  private completionPolicy: CompletionPolicy = new CompletionPolicy();
  private completionRouteIdentity: string = '';
  private completionGeneration: number = 0;
  private completionTimerId: number = -1;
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
  private dragEpoch: number = 0;
  private seekInFlight: boolean = false;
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
  private panStartTimeMs: number = 0;
  private velocitySeek: VelocitySeekState = PlayerGestureMath.beginVelocitySeek(0, 0, 0, 0);
  private pinchStartScale: number = 1;
  private verticalOnLeftHalf: boolean = true;
  private lastBrightnessApplyAt: number = 0;
  private speedBeforeLongPress: number = 1;
  @State private longPressActive: boolean = false;
  private pendingDefaultSpeed: number = 0;
  private brightnessFollowSystem: boolean = true;
  private lastVolumeApplyAt: number = 0;
  private positionMs: number = 0;

  @State private titleText: string = 'HyPlayer';
  @State private stateText: string = 'idle';
  @State private avStateText: string = 'none';
  @State private sourceText: string = 'none';
  @State private livePlayback: boolean = false;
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
  private castService: CastService | undefined = undefined;
  @State private castActive: boolean = false;
  @State private castConnecting: boolean = false;
  @State private castDeviceName: string = '';
  @State private castDeviceDetail: string = '';
  @State private castRemotePlaying: boolean = false;
  @State private castRemotePositionMs: number = 0;
  @State private castRemoteDurationMs: number = 0;
  @State private castScanningDlna: boolean = false;
  @State private castDlnaDevices: DlnaDevice[] = [];
  @State private castShareUrl: string = '';
  @State private castErrorText: string = '';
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
    const route: Record<string, Object> | undefined = params === undefined ? undefined : params as Object as Record<string, Object>;
    const canStart = (): boolean => !this.privacyLocked && PrivacyLockService.instance().foregroundSession() >= 0;
    const owner: WindowPlaybackOwner | undefined = admission?.claim(route, this.inlineRoute !== undefined, canStart, (): Promise<void> => this.releasePlayback());
    if (admission === undefined || owner === undefined) {
      this.launchError = this.resourceText($r('app.string.player_no_source'));
      if (this.inlineRoute !== undefined) { this.onReleased(); }
      return;
    }
    this.admission = admission; this.owner = owner; this.playbackMounted = true;
    if (owner.inline) {
      this.inlineLibraryListener = (): void => this.checkInlineLibrarySource();
      LibraryRepository.instance().addListener(this.inlineLibraryListener);
    }
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.context = context;
    this.settingsRepo.initSync(context);
    this.settingsRepo.addListener(this.confirmationSettingListener);
    this.unsubscribeCompletionConsent = PrivacyConsentService.instance().onRevoked((): void => { this.cancelCompletion(true); });
    this.skipEnabled = this.settingsRepo.settings.skipSegmentsEnabled;
    this.subtitleController = new SubtitleController(context);
    this.pool = new SurfacePool((event: SurfaceLeaseEvent): void => { this.onLeaseEvent(event); });
    this.surfaceController.onCreated = (id: string): void => { this.handleSurfaceCreated(id); };
    this.surfaceController.onChanged = (id: string, rect: SurfaceRect): void => { this.handleSurfaceChanged(id, rect); };
    this.surfaceController.onDestroyed = (id: string): void => { this.handleSurfaceDestroyed(id); };
    this.controller = new PlayerController(context);
    this.listener = (event: PlayerEvent): void => {
      this.retrySurfaceOnBound?.(event); this.retrySurfaceOnOpen?.(event); this.onPlayerEvent(event);
    };
    this.controller.addListener(this.listener);
    PlaybackSessionService.getInstance().bindController(this.controller);
    this.castService = new CastService({
      readMediaInput: (): CastMediaInput | undefined => this.buildCastMediaInput(),
      pauseLocalForCast: (): void => { this.controller?.pause().catch((): void => {}); },
      onCastStatusChanged: (st: CastStatusSnapshot): void => this.applyCastStatus(st),
      onCastEnded: (resumeMs: number, message: string): void => this.handleCastEnded(resumeMs, message)
    });
    this.keepScreenEnabled = AppStorage.get<boolean>('player.keepScreenOn.enabled') ?? true;
    this.refreshFrameInfo();
    this.showOsd(true);
    this.openInitialSource(params);
    this.setupWindow(context);
    this.onLifecycle(new PlayerViewLifecycle(
      (): void => this.showPage(), (): void => this.hidePage(), (): boolean => this.handleBackPress(),
      (): Promise<boolean> => this.closePlayback(), (): (() => boolean) | undefined => this.captureInlineMotion(),
      (frame?: InlinePlayerFrame): void => this.flushInlineImmersive(frame)));
  }

  aboutToDisappear(): void { this.onLifecycle(undefined); this.closePlayback(); }
  private closePlayback(): Promise<boolean> { return this.admission?.retire(this.owner) ?? Promise.resolve(true); }

  private checkInlineLibrarySource(): void {
    const opened: OpenedPlaybackItem | undefined = this.libraryOpened;
    if (opened === undefined) { return; }
    const current: MediaEntry | undefined = LibraryRepository.instance().peekEntry(opened.mediaItem.id);
    if (current === undefined || current.missing || current.sandboxPath !== opened.path) {
      this.privatePlaybackHidden = true; this.onInlineMotionInvalidated(); this.closePlayback();
    }
  }

  private beginRelease(): void {
    this.disposed = true; this.retiringPlayback = true; this.onInlineMotionInvalidated();
    this.inlineInitialSource = undefined; this.retrySurfaceOnOpen = undefined; this.retrySurfaceOnBound = undefined;
    if (this.inlineLibraryListener !== undefined) {
      LibraryRepository.instance().removeListener(this.inlineLibraryListener); this.inlineLibraryListener = undefined;
    }
    this.closePgsSubtitle();
    this.castService?.dispose(); this.castService = undefined;
    this.unsubscribeCompletionConsent?.(); this.unsubscribeCompletionConsent = undefined;
    this.settingsRepo.removeListener(this.confirmationSettingListener);
    this.updateConfirmationSound(); this.shortcutKeys.reset(); this.closePreviewSource();
    this.skipSeekToken++; this.chapterGeneration++;
    this.cancelAllTimers(); this.cancelSleepTimer('page-disappear', false); this.abLoop.clear();
    this.detachWindowObservers();
    const win: window.Window | undefined = this.win; this.win = undefined;
    if (win !== undefined) {
      win.setWindowKeepScreenOn(false).catch((): void => {});
      win.setWindowBrightness(-1).catch((): void => {});
      this.restorePlayerWindow(win);
      win.setPreferredOrientation(window.Orientation.AUTO_ROTATION).catch((): void => {});
    }
    const listener = this.listener; const controller = this.controller;
    this.controller = undefined; this.listener = undefined; this.subtitleController = undefined; this.retiringController = controller;
    if (controller !== undefined) {
      if (listener !== undefined) { controller.removeListener(listener); }
      PlaybackSessionService.getInstance().unbindController(controller);
      controller.saveProgress();
      if (controller.canReportProgress() && !controller.isSourceTransitioning()) { LibraryPlayback.saveNow(controller.snapshot()); }
    }
  }

  private async releasePlayback(): Promise<void> {
    if (!this.disposed) { this.beginRelease(); }
    const controller: PlayerController | undefined = this.retiringController;
    if (controller !== undefined) {
      try { await controller.release(); } catch (err) {
        this.closeUnusedLibraryFile(controller); this.closeUnusedOutgoingFile(controller);
        this.logError('release failed', err as BusinessError); throw err as Error;
      }
      this.retiringController = undefined;
    }
    const current = this.libraryOpened; const outgoing = this.outgoingLibraryFile;
    this.libraryOpened = undefined; this.outgoingLibraryFile = undefined;
    if (current !== undefined) { await current.closeVerified(); }
    if (outgoing !== undefined) { await outgoing.closeVerified(); }
    this.disposePool(); this.playbackMounted = false; this.onReleased();
  }

  private showPage(): void {
    this.pageHidden = false; this.refreshPgsSubtitle(this.positionMs);
    this.windowVisible = true; this.updateConfirmationSound();
    if (this.win !== undefined) {
      this.inlineImmersiveDeferred = false; this.applyImmersive(this.win);
      this.updateAvoidAreas(); this.updateKeepScreenOn();
    }
    this.resumeSleepTick(); this.checkSleepDeadline(); this.showOsd(true);
  }

  private hidePage(): void {
    this.pageHidden = true; this.onInlineMotionInvalidated(); this.pgsPresenter.suspend();
    this.updateConfirmationSound(); this.shortcutKeys.reset(); this.closePreviewSource();
    this.skipSeekToken++; this.hideSkipPrompt(); this.hideSkipUndo(); this.endLongPressSpeed('page-hide');
    this.hudVisible = false; this.hudOpacity = 0; this.hudKind = PlayerHudKind.NONE;
    if (this.sheetCloseTimerId >= 0) { this.activeSheet = PlayerSheetKind.NONE; this.sheetInputFocused = false; }
    this.cancelAllTimers(); this.stopSleepTick();
    if (this.controller !== undefined) {
      this.controller.saveProgress();
      if (this.controller.canReportProgress() && !this.controller.isSourceTransitioning()) {
        LibraryPlayback.saveNow(this.controller.snapshot());
      }
    }
    if (this.win !== undefined && this.keepScreenOnApplied) {
      this.keepScreenOnApplied = false; this.win.setWindowKeepScreenOn(false).catch((): void => {});
    }
  }

  private handleBackPress(): boolean {
    this.cancelCompletion(true);
    if (this.locked) { this.setLocked(false); return true; }
    if (this.activeSheet !== PlayerSheetKind.NONE) { this.closeSheet(); return true; }
    return false;
  }

  private log(line: string): void { hilog.info(DOMAIN, TAG, '%{public}s', line); }
  private logError(prefix: string, err: BusinessError): void { hilog.error(DOMAIN, TAG, '%{public}s code=%{public}d', prefix, err.code); }

  private cancelAllTimers(): void {
    this.cancelCompletion(); this.cancelOsdHide(); this.cancelHudHide();
    this.toastTimerId = clearTimer(this.toastTimerId);
    this.bufferingTimerId = clearTimer(this.bufferingTimerId);
    this.sheetCloseTimerId = clearTimer(this.sheetCloseTimerId);
    this.sheetScrollResetTimerId = clearTimer(this.sheetScrollResetTimerId);
    this.skipPromptTimerId = clearTimer(this.skipPromptTimerId);
    this.skipUndoTimerId = clearTimer(this.skipUndoTimerId);
    this.longPressTimerId = clearTimer(this.longPressTimerId);
  }

  private openInitialSource(params: PlayerRouteParams | undefined): void {
    let request: PlaybackLaunchRequest | undefined = undefined;
    try {
      if (typeof params?.handoffId === 'string') {
        request = LibraryPlayback.consume(params.handoffId);
        if (request === undefined) { this.launchError = this.resourceText($r('app.string.player_no_source')); return; }
      }
      this.completionRouteIdentity = this.playbackRouteIdentity(params);
    } catch {}
    if (this.owner?.inline === true) {
      this.inlineInitialSource = (): void => this.dispatchInitialSource(params, request);
      this.probeInitialSurface(this.owner, INITIAL_SURFACE_RETRIES);
    } else {
      this.dispatchInitialSource(params, request);
    }
  }

  private dispatchInitialSource(params: PlayerRouteParams | undefined, request: PlaybackLaunchRequest | undefined): void {
    if (request?.liveItem !== undefined) { this.openLiveSource(request, request.liveItem); return; }
    if (request?.urlSource !== undefined) {
      this.openRouteSource({
        url: request.urlSource.url, title: request.urlSource.title,
        startPositionMs: request.urlSource.startPositionMs, hls: request.urlSource.hls
      });
      return;
    }
    if (request !== undefined && request.items.length > 0) {
      if (request.canOpenIndex !== undefined) {
        this.directRequest = request; this.directIndex = request.index;
        this.directCount = request.items.length; this.directSwitching = true;
      }
      this.openLibraryRequest(request).catch((err: BusinessError) => {
        if (request?.canStart?.() === false || this.disposed) { return; }
        this.logError('library open failed', err);
        if (this.currentItemId.length === 0) {
          this.launchError = this.resourceText(err.code === FILE_NOT_FOUND ? $r('app.string.toast_file_missing') : $r('app.string.player_error_io'));
        }
      }).finally((): void => { this.directSwitching = false; });
      return;
    }
    this.openRouteSource(params);
  }

  private canMovePlaylist(dir: number): boolean {
    return this.directCount > 0 && !this.directSwitching && this.openableDirect(this.directIndex + dir, dir) >= 0;
  }

  private movePlaylist(dir: number): void {
    if (this.directCount > 0) {
      this.cancelCompletion(true);
      this.openDirectIndex(this.openableDirect(this.directIndex + dir, dir));
    }
  }

  private openableDirect(index: number, direction: number, wrap: boolean = false): number {
    const req: PlaybackLaunchRequest | undefined = this.directRequest;
    for (let tried = 0; req !== undefined && tried < this.directCount; tried++) {
      const next: number = index + direction * tried;
      const target: number = wrap ? (next + this.directCount) % this.directCount : next;
      if (target < 0 || target >= this.directCount) { return -1; }
      if (req.canOpenIndex?.(target) === true) { return target; }
    }
    return -1;
  }

  private async openDirectIndex(index: number): Promise<void> {
    const req = this.directRequest; const controller = this.controller; const owner = this.owner;
    const session: number = PrivacyLockService.instance().foregroundSession();
    if (owner === undefined || req === undefined || controller === undefined || this.directSwitching || this.disposed ||
      session < 0 || index < 0 || index >= this.directCount) { return; }
    if (req.canOpenIndex?.(index) !== true) { this.showToast(this.resourceText($r('app.string.toast_playback_failed'))); return; }
    const active = (): boolean => !this.disposed && !this.pageHidden && this.controller === controller &&
      PrivacyLockService.instance().foregroundSession() === session && this.admission?.isCurrent(owner) === true;
    this.directSwitching = true;
    try {
      if (controller.canReportProgress() && !controller.isSourceTransitioning()) { LibraryPlayback.saveNow(controller.snapshot()); }
      await controller.reset();
      if (this.disposed) { return; }
      if (this.libraryOpened !== undefined && controller.ownsFileDescriptor(this.libraryOpened.file.fd)) {
        throw new Error('previous direct source is still in use');
      }
      this.closePreviewSource(); this.resetZoom(false); this.closeLibraryFile();
      this.launchError = ''; this.directIndex = index;
      const next: PlaybackLaunchRequest = new PlaybackLaunchRequest();
      req.items[index].startPositionMs = LibraryPlayback.savedPosition(req.items[index].id);
      next.items = req.items; next.index = index; next.defaultSpeed = req.defaultSpeed;
      next.canStart = (): boolean => active() && req.canOpenIndex?.(index) === true;
      await this.openLibraryRequest(next);
      if (this.libraryOpened === undefined && !this.disposed) {
        this.launchError = this.resourceText($r('app.string.toast_playback_failed'));
      }
    } catch (err) {
      this.logError('direct switch failed', err as BusinessError);
      if (!this.disposed) {
        this.launchError = this.resourceText((err as BusinessError).code === FILE_NOT_FOUND ?
          $r('app.string.toast_file_missing') : $r('app.string.player_error_io'));
      }
    } finally { this.directSwitching = false; }
  }

  private openLiveSource(request: PlaybackLaunchRequest, item: MediaItem): void {
    const controller: PlayerController | undefined = this.controller;
    if (controller === undefined || this.disposed) { return; }
    const active = (): boolean => !this.disposed && !this.pageHidden && controller === this.controller && request.canStart?.() === true;
    const blocked = (): void => {
      if (!this.disposed && this.controller === controller) {
        this.launchError = this.resourceText(PrivacyConsentService.instance().allowsNetwork() ?
          $r('app.string.player_no_source') : $r('app.string.privacy_network_off'));
      }
    };
    const startup: PlaybackStartGate = new PlaybackStartGate(active, (): void => {}, blocked);
    controller.openItem(item, 0, (): boolean => {
      this.prepareSourceSwitch(item); controller.setQueue([item], 0); return true;
    }, startup).then((): void => { if (startup.denied) { blocked(); } }).catch((err: BusinessError): void => {
      if (err instanceof NetworkConsentError) { blocked(); }
    });
  }

  private openRouteSource(routeParams?: PlayerRouteParams): void {
    if (this.disposed) { return; }
    const params = routeParams ?? this.readPlayerRoute();
    const item = this.resolveInitialItem(params);
    if (item === undefined) { this.launchError = this.resourceText($r('app.string.player_no_source')); return; }
    const consent = PrivacyConsentService.instance();
    if (item.spec.kind === MediaKind.URL && !consent.isCurrent(params?.networkConsentEpoch ?? consent.networkEpoch())) {
      promptAction.showToast({ message: $r('app.string.privacy_network_off') }); return;
    }
    const controller = this.controller;
    if (controller === undefined) { return; }
    this.pendingDefaultSpeed = 0; this.clearAb(true); this.mediaInfoRows = [];
    this.startChapterLoadForItem(item);
    controller.setQueue([item], 0);
    this.titleText = item.title; this.currentItemId = item.id;
    this.refreshSkipMarks(item.id); this.applyVideoFit(this.savedVideoFit(item.id), false);
    this.bindSubtitleFile(item.id); this.showOsd(true);
    controller.openItem(item).catch((): void => {});
  }

  private async openLibraryRequest(request: PlaybackLaunchRequest): Promise<void> {
    const index: number = Math.max(0, Math.min(request.index, request.items.length - 1));
    const active = (): boolean => request.canStart?.() !== false && !this.disposed;
    const opened: OpenedPlaybackItem | undefined = await LibraryPlayback.openItem(request.items[index], active);
    if (opened === undefined) { return; }
    let handedOff: boolean = false;
    try {
      const controller: PlayerController | undefined = this.controller;
      if (!active() || controller === undefined) { return; }
      const chapterGen: number = this.resetChapterStateFor(opened.mediaItem);
      const start = (): boolean => {
        if (!active() || this.controller !== controller) { return false; }
        this.prepareLibraryPlayback(controller, opened.mediaItem, request.defaultSpeed);
        this.closeLibraryFile(); this.libraryOpened = opened; handedOff = true;
        request.onStarted?.();
        return true;
      };
      if (request.canStart !== undefined) { await controller.openItem(opened.mediaItem, -1, start); }
      else if (start()) { await controller.openItem(opened.mediaItem); }
      // Parse chapters asynchronously on an independent read-only fd so playback startup is never blocked.
      if (handedOff && opened.path.length > 0 && active()) {
        this.loadChaptersForPath(opened.path, opened.size, chapterGen, active);
      }
    } finally {
      if (!handedOff) { active(); await opened.close(); }
    }
  }

  private prepareLibraryPlayback(controller: PlayerController, item: MediaItem, requestedSpeed: number): void {
    this.clearAb(true); this.mediaInfoRows = []; controller.setQueue([item], 0);
    this.seekHoldMs = -1; this.titleText = item.title; this.currentItemId = item.id;
    this.refreshSkipMarks(item.id); this.applyVideoFit(this.savedVideoFit(item.id), false);
    this.bindSubtitleFile(item.id); this.showOsd(true);
    this.pendingDefaultSpeed = typeof requestedSpeed === 'number' && Number.isFinite(requestedSpeed) &&
      requestedSpeed > 0 && Math.abs(requestedSpeed - 1.0) > 0.001 ? requestedSpeed : 0;
  }

  private applyPendingDefaultSpeed(): void {
    const rate: number = this.pendingDefaultSpeed;
    if (rate <= 0 || this.controller === undefined) { return; }
    this.pendingDefaultSpeed = 0; this.speedValue = rate;
    this.controller.setSpeed(rate).catch((err: BusinessError) => { this.logError('default speed failed', err); });
  }

  private savedVideoFit(itemId: string): string { return this.videoFitByItem.get(itemId) ?? VideoFitMode.CONTAIN; }

  private applyVideoFit(mode: string, persist: boolean): void {
    const found: VideoFitOption | undefined = VIDEO_FIT_OPTIONS.find((o: VideoFitOption): boolean => o.value === mode);
    const next: string = found !== undefined ? mode : VideoFitMode.CONTAIN;
    this.videoFitMode = next;
    this.controller?.setVideoScaleType(next === VideoFitMode.COVER ?
      media.VideoScaleType.VIDEO_SCALE_TYPE_FIT_CROP : media.VideoScaleType.VIDEO_SCALE_TYPE_SCALED_ASPECT);
    this.updateVideoFrame();
    if (persist && this.currentItemId.length > 0) { this.videoFitByItem.set(this.currentItemId, next); }
  }

  private updateVideoFrame(): void {
    const w: number = this.windowWidthVp; const h: number = this.windowHeightVp;
    if (!(w > 0) || !(h > 0)) { return; }
    let aspect: number = 0;
    if (this.videoFitMode === VideoFitMode.RATIO_16_9) { aspect = 16 / 9; }
    else if (this.videoFitMode === VideoFitMode.RATIO_4_3) { aspect = 4 / 3; }
    else if (this.videoFitMode === VideoFitMode.ORIGINAL && this.videoWidthPx > 0 && this.videoHeightPx > 0) {
      aspect = this.videoWidthPx / this.videoHeightPx;
    }
    if (aspect <= 0) { this.videoFrameWidthVp = w; this.videoFrameHeightVp = h; return; }
    if (w / h > aspect) { this.videoFrameHeightVp = h; this.videoFrameWidthVp = h * aspect; }
    else { this.videoFrameWidthVp = w; this.videoFrameHeightVp = w / aspect; }
  }

  private videoFitLabel(): string {
    return VIDEO_FIT_OPTIONS.find((o: VideoFitOption): boolean => o.value === this.videoFitMode)?.label ?? '适应';
  }

  private closeLibraryFile(): void {
    const o = this.libraryOpened; this.libraryOpened = undefined; o?.close().catch((): void => {});
  }
  private async closeUnusedOutgoingFile(c: PlayerController): Promise<void> {
    const o = this.outgoingLibraryFile;
    if (o !== undefined && !c.ownsFileDescriptor(o.file.fd)) { this.outgoingLibraryFile = undefined; await o.close(); }
  }
  private closeUnusedLibraryFile(c: PlayerController): void {
    if (this.libraryOpened !== undefined && !c.ownsFileDescriptor(this.libraryOpened.file.fd)) { this.closeLibraryFile(); }
  }

  private static urlKey(url: string): string {
    let a: number = 0x811c9dc5; let b: number = 0x9e3779b9;
    for (let i = 0; i < url.length; i++) {
      const c: number = url.charCodeAt(i);
      a = Math.imul(a ^ c, 0x01000193); b = Math.imul(b ^ c, 0x85ebca6b);
    }
    return ('00000000' + (a >>> 0).toString(16)).slice(-8) + ('00000000' + (b >>> 0).toString(16)).slice(-8);
  }

  private readPlayerRoute(): PlayerRouteParams | undefined {
    if (this.inlineRoute !== undefined) { return this.inlineRoute as Object as PlayerRouteParams; }
    try { return this.getUIContext().getRouter().getParams() as PlayerRouteParams; } catch { return undefined; }
  }

  private playbackRouteIdentity(params?: PlayerRouteParams): string {
    if (typeof params?.handoffId === 'string' && params.handoffId.length > 0) { return 'handoff:' + params.handoffId; }
    return typeof params?.directPlaybackId === 'number' && params.directPlaybackId > 0 ? 'direct:' + params.directPlaybackId : '';
  }

  private resolveInitialItem(params?: PlayerRouteParams): MediaItem | undefined {
    if (params === undefined || params === null || params.url === undefined || params.url.length === 0) { return undefined; }
    const startMs: number = params.startPositionMs ?? 0;
    const title: string = params.title !== undefined && params.title.length > 0 ? params.title : params.url;
    const hint: StreamHint = params.hls === true ? StreamHint.HLS : StreamHint.AUTO;
    const nid: string | undefined = params.networkMediaId;
    const id: string = typeof nid === 'string' && /^webdav:[0-9a-f]{64}$/.test(nid) ? nid : 'url-' + PlayerView.urlKey(params.url);
    return new MediaItem(id, title, MediaSpec.url(params.url, title, undefined, hint), startMs);
  }

  private disposePool(): void {
    const p = this.pool; this.pool = undefined;
    if (p !== undefined) { p.startDraining(); p.dispose(); }
  }

  private setupWindow(context: common.UIAbilityContext): void {
    window.getLastWindow(context).then((win: window.Window): void => {
      if (this.disposed) { return; }
      this.win = win; this.readWindowProperties(win);
      this.windowSizeListener = (size: window.Size): void => {
        const ctx = this.getUIContext();
        this.onNativeWindowSize(ctx.px2vp(size.width), ctx.px2vp(size.height));
        this.updateAvoidAreas();
      };
      win.on('windowSizeChange', this.windowSizeListener);
      this.avoidAreaListener = (): void => { this.updateAvoidAreas(); };
      win.on('avoidAreaChange', this.avoidAreaListener);
      this.windowVisibilityListener = (visible: boolean): void => {
        this.windowVisible = visible; this.updateConfirmationSound();
        if (!visible) { this.onInlineMotionInvalidated(); this.cancelSliderSeek(); this.cancelCompletion(); this.shortcutKeys.reset(); }
        else { this.flushInlineImmersive(); }
        this.updateKeepScreenOn();
      };
      win.on('windowVisibilityChange', this.windowVisibilityListener);
      this.windowFocused = win.isFocused(); this.updateConfirmationSound();
      this.windowFocusListener = (event: window.WindowEventType): void => {
        if (event === window.WindowEventType.WINDOW_ACTIVE) {
          this.windowFocused = true; this.flushInlineImmersive(); this.updateConfirmationSound();
        } else if (event === window.WindowEventType.WINDOW_INACTIVE) {
          this.windowFocused = false; this.onInlineMotionInvalidated(); this.cancelCompletion();
          this.updateConfirmationSound(); this.shortcutKeys.reset();
        }
      };
      win.on('windowEvent', this.windowFocusListener);
      this.updateAvoidAreas(); this.applyImmersive(win);
    }).catch((err: BusinessError) => { this.logError('getLastWindow failed', err); });
  }

  private readWindowProperties(win: window.Window): void {
    try {
      const props = win.getWindowProperties();
      const ctx = this.getUIContext();
      this.applyWindowSize(ctx.px2vp(props.windowRect.width), ctx.px2vp(props.windowRect.height));
      this.brightnessFollowSystem = props.brightness < 0;
      this.brightnessValue = props.brightness >= 0 ? clamp(props.brightness, 0, 1) : 0.5;
    } catch {}
  }

  private applyImmersive(win: window.Window): void {
    if (!this.fullscreenPending && !this.usesDesktopWindow(win)) {
      this.setImmersiveLayout(win, this.playerImmersive && !this.inlineMini).catch((): void => {});
    }
    this.applyOrientationChoice(win);
  }

  onInlineMiniChanged(): void {
    if (this.owner?.inline === true) { this.inlineImmersiveDeferred = true; this.flushInlineImmersive(); }
  }

  private flushInlineImmersive(frame?: InlinePlayerFrame): void {
    const win = this.win; const owner = this.owner;
    if (this.inlineMotionPending() || win === undefined || owner?.inline !== true ||
      this.admission?.isCurrent(owner) !== true || !this.playerInputActive() || this.privacyLocked ||
      PrivacyLockService.instance().foregroundSession() < 0) { return; }
    if (frame !== undefined) { this.applyWindowSize(frame.width, frame.height); }
    if (this.inlineImmersiveDeferred) { this.inlineImmersiveDeferred = false; this.applyImmersive(win); }
  }

  private setImmersiveLayout(win: window.Window, enabled: boolean): Promise<void> {
    const layout: Promise<void> = win.setWindowLayoutFullScreen(enabled);
    win.setSpecificSystemBarEnabled('status', !enabled).catch((): void => {});
    win.setSpecificSystemBarEnabled('navigation', !enabled).catch((): void => {});
    win.setSpecificSystemBarEnabled('navigationIndicator', !enabled).catch((): void => {});
    return layout;
  }

  private usesDesktopWindow(win: window.Window): boolean {
    if (deviceInfo.deviceType === '2in1' || this.desktopRestoreMode !== undefined) { return true; }
    if (deviceInfo.deviceType === 'tablet') {
      try {
        const mode = win.getWindowStatus();
        return mode === window.WindowStatusType.MAXIMIZE || mode === window.WindowStatusType.FLOATING;
      } catch { return false; }
    }
    return false;
  }

  private exitDesktopFullscreen(win: window.Window, previousMode: window.WindowStatusType | undefined): Promise<void> {
    return previousMode === window.WindowStatusType.FLOATING ?
      win.recover() : win.maximize(window.MaximizePresentation.EXIT_IMMERSIVE);
  }

  private restorePlayerWindow(win: window.Window): void {
    const prev = this.desktopRestoreMode;
    if (this.usesDesktopWindow(win)) {
      if (prev === undefined || this.fullscreenPending) { return; }
      this.desktopRestoreMode = undefined;
      try {
        if (win.getWindowStatus() === window.WindowStatusType.FULL_SCREEN) {
          this.exitDesktopFullscreen(win, prev).catch((): void => {});
        }
      } catch {}
    } else {
      this.setImmersiveLayout(win, false).catch((): void => {});
    }
  }

  private detachWindowObservers(): void {
    const win = this.win;
    if (win !== undefined) {
      try {
        if (this.windowSizeListener !== undefined) { win.off('windowSizeChange', this.windowSizeListener); }
        if (this.avoidAreaListener !== undefined) { win.off('avoidAreaChange', this.avoidAreaListener); }
        if (this.windowVisibilityListener !== undefined) { win.off('windowVisibilityChange', this.windowVisibilityListener); }
        if (this.windowFocusListener !== undefined) { win.off('windowEvent', this.windowFocusListener); }
      } catch {}
    }
    this.windowSizeListener = undefined; this.avoidAreaListener = undefined;
    this.windowVisibilityListener = undefined; this.windowFocusListener = undefined;
  }

  private applyWindowSize(width: number, height: number): void {
    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) { return; }
    this.windowWidthVp = width; this.windowHeightVp = height; this.isLandscape = width > height;
    this.updateVideoFrame();
    const compactPortrait: boolean = width < 600 && height >= width;
    if (this.isCompactPortrait !== compactPortrait) { this.isCompactPortrait = compactPortrait; }
    if (!compactPortrait && this.oneHandMode) { this.oneHandMode = false; }
    if (this.videoScale > 1.01) { this.videoScale = 1; this.videoTranslateX = 0; this.videoTranslateY = 0; }
    this.recomputeSubtitleLayout();
  }

  private onNativeWindowSize(width: number, height: number): void {
    if (width !== this.windowWidthVp || height !== this.windowHeightVp) { this.onInlineMotionInvalidated(); }
    else if (this.inlineMotionPending()) { return; }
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
    const win = this.win;
    if (win === undefined) { return; }
    try {
      const sys = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const cut = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const gest = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM_GESTURE);
      const nav = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      const ctx = this.getUIContext();
      this.systemTopVp = ctx.px2vp(Math.max(sys.visible ? sys.topRect.height : 0, cut.visible ? cut.topRect.height : 0));
      this.safeTop = Math.max(PlayerSizes.SAFE_TOP_FALLBACK, this.systemTopVp);
      this.safeBottom = Math.max(PlayerSizes.SAFE_BOTTOM_FALLBACK, ctx.px2vp(Math.max(
        sys.visible ? sys.bottomRect.height : 0, nav.visible ? nav.bottomRect.height : 0, gest.visible ? gest.bottomRect.height : 0)));
      this.safeLeft = Math.max(PlayerSizes.SAFE_SIDE_FALLBACK, ctx.px2vp(Math.max(cut.visible ? cut.leftRect.width : 0, gest.visible ? gest.leftRect.width : 0)));
      this.safeRight = Math.max(PlayerSizes.SAFE_SIDE_FALLBACK, ctx.px2vp(Math.max(cut.visible ? cut.rightRect.width : 0, gest.visible ? gest.rightRect.width : 0)));
    } catch {
      this.systemTopVp = PlayerSizes.SAFE_TOP_FALLBACK; this.safeTop = PlayerSizes.SAFE_TOP_FALLBACK;
      this.safeBottom = PlayerSizes.SAFE_BOTTOM_FALLBACK; this.safeLeft = PlayerSizes.SAFE_SIDE_FALLBACK;
      this.safeRight = PlayerSizes.SAFE_SIDE_FALLBACK;
    }
    this.recomputeSubtitleLayout();
    if (this.owner?.inline === true) { this.onInlineInsets(this.safeRight, this.safeBottom); }
  }

  private updateKeepScreenOn(): void {
    const win = this.win;
    if (win === undefined) { return; }
    const want: boolean = this.keepScreenEnabled && this.playing && !this.pageHidden && this.windowVisible && this.hasVideoTrack();
    if (want === this.keepScreenOnApplied) { return; }
    this.keepScreenOnApplied = want;
    win.setWindowKeepScreenOn(want).catch((): void => { this.keepScreenOnApplied = !want; });
  }

  private hasVideoTrack(): boolean {
    return (this.videoWidthPx > 0 && this.videoHeightPx > 0) || this.tracks.some((t: TrackInfo): boolean => t.kind === TrackKind.VIDEO);
  }

  private setKeepScreenEnabled(enabled: boolean): void {
    this.keepScreenEnabled = enabled;
    try { AppStorage.setOrCreate('player.keepScreenOn.enabled', enabled); } catch {}
    this.updateKeepScreenOn();
    this.showToast(this.resourceText(enabled ? $r('app.string.player_keep_screen_enabled') : $r('app.string.player_keep_screen_disabled')));
  }

  private followVideoOrientation(snap: PlaybackSnapshot): void {
    if (snap.itemId.length === 0) { return; }
    const sized: boolean = snap.videoWidth > 0 && snap.videoHeight > 0;
    if (!sized && snap.state !== PlayerState.ENDED && (snap.state !== PlayerState.PLAYING || snap.positionMs < 1500)) { return; }
    const key: string = snap.itemId + '|' + snap.videoWidth + 'x' + snap.videoHeight;
    if (key === this.orientationKey) { return; }
    this.orientationKey = key;
    this.orientationChoice = snap.videoWidth > snap.videoHeight ? window.Orientation.AUTO_ROTATION_LANDSCAPE :
      (snap.videoWidth < snap.videoHeight ? window.Orientation.PORTRAIT : window.Orientation.AUTO_ROTATION);
    if (this.win !== undefined) { this.applyOrientationChoice(this.win); }
  }

  private mayTurnWindow(): boolean {
    if (this.disposed || this.pageHidden || this.privacyLocked) { return false; }
    if (this.inlineMotionPending()) { this.inlineImmersiveDeferred = true; return false; }
    return true;
  }

  private applyOrientationChoice(win: window.Window): void {
    if (!this.mayTurnWindow()) { return; }
    const choice: window.Orientation = this.inlineMini || this.usesDesktopWindow(win) ?
      window.Orientation.AUTO_ROTATION : this.orientationChoice;
    win.setPreferredOrientation(choice).catch((): void => {});
  }

  private applyOrientation(landscape: boolean): void {
    if (this.win !== undefined) { this.applyOrientationTo(this.win, landscape); return; }
    window.getLastWindow(getContext(this) as common.UIAbilityContext).then((created: window.Window): void => {
      if (!this.disposed) { this.win = created; this.applyOrientationTo(created, landscape); }
    }).catch((): void => { this.showToast('方向切换失败'); });
  }

  private applyOrientationTo(win: window.Window, landscape: boolean): void {
    if (this.inlineMini || this.usesDesktopWindow(win)) { return; }
    const target: window.Orientation = landscape ? window.Orientation.AUTO_ROTATION_LANDSCAPE : window.Orientation.PORTRAIT;
    this.orientationChoice = target;
    if (!this.mayTurnWindow()) { return; }
    win.setPreferredOrientation(target).then((): void => { this.showToast(landscape ? '已切换横屏' : '已切换竖屏'); })
      .catch((): void => { this.showToast('方向切换失败'); });
  }

  private currentLease(): SurfaceLease | undefined { return this.pool?.getRootLease(); }

  private captureInlineMotion(): (() => boolean) | undefined {
    const owner = this.owner; const controller = this.controller; const item = controller?.currentItem;
    const opened = this.libraryOpened; const lease = this.currentLease();
    const session: number = PrivacyLockService.instance().foregroundSession();
    if (owner?.inline !== true || controller === undefined || item?.spec.kind !== MediaKind.FD ||
      opened === undefined || opened.mediaItem !== item || lease === undefined || session < 0 || this.win === undefined) { return undefined; }
    const surfaceId = lease.surfaceId; const epoch = lease.epoch;
    const current = (): boolean => this.playerInputActive() && !this.fullscreenPending && !this.privatePlaybackHidden &&
      !this.privacyLocked && !this.inlineSurfaceUnavailable && !this.surfaceLost &&
      PrivacyLockService.instance().foregroundSession() === session && this.owner === owner &&
      this.admission?.isCurrent(owner) === true && this.controller === controller && controller.currentItem === item &&
      !controller.isSourceTransitioning() && this.libraryOpened === opened && this.currentLease() === lease &&
      this.surfaceId === surfaceId && surfaceId.length > 0 && lease.surfaceId === surfaceId && lease.epoch === epoch;
    if (!current() || !this.hasVideoTrack()) { return undefined; }
    const snap = controller.snapshot();
    return snap.firstFrameRendered && snap.surfaceBound && snap.surfaceLeaseId === lease.id && snap.surfaceEpoch === epoch ? current : undefined;
  }

  private canReceiveSurface(): boolean {
    const owner = this.owner;
    return !this.disposed && (owner?.inline !== true || (!this.privacyLocked && !this.inlineSurfaceUnavailable &&
      this.admission?.isCurrent(owner) === true && (this.inlineInitialSource === undefined || owner.canStart())));
  }

  private readSurfaceOnLoad(): void {
    if (this.owner?.inline === true && (!this.canReceiveSurface() || this.surfaceId.length > 0)) { return; }
    const id: string = this.surfaceController.getXComponentSurfaceId();
    if (this.surfaceId.length === 0 && id.length > 0) { this.handleSurfaceCreated(id); }
  }

  private probeInitialSurface(owner: WindowPlaybackOwner, remaining: number): void {
    this.getUIContext().postFrameCallback(new SurfaceProbeFrame((): void => {
      if (this.inlineInitialSource === undefined || this.owner !== owner || this.disposed || this.admission?.isCurrent(owner) !== true) { return; }
      if (!this.canReceiveSurface()) { this.closePlayback(); return; }
      this.readSurfaceOnLoad();
      if (this.inlineInitialSource === undefined) { return; }
      if (remaining > 1) { this.probeInitialSurface(owner, remaining - 1); }
      else { this.inlineSurfaceUnavailable = true; this.startInlineSource(); }
    }));
  }

  private startInlineSource(): void {
    const dispatch = this.inlineInitialSource; this.inlineInitialSource = undefined; dispatch?.();
  }

  private handleSurfaceCreated(surfaceId: string): void {
    const pool = this.pool;
    if (!this.canReceiveSurface() || surfaceId.length === 0 || pool === undefined) { return; }
    const existing = pool.getRootLease();
    if (existing !== undefined && existing.surfaceId === surfaceId && existing.state !== 'lost') { return; }
    if (this.attachCreatedSurface(pool, surfaceId)) { this.startInlineSource(); }
  }

  private attachCreatedSurface(pool: SurfacePool, surfaceId: string): boolean {
    this.surfaceId = surfaceId;
    const lease: SurfaceLease = pool.onSurfaceCreated(surfaceId);
    return this.controller?.attachSurface(surfaceId, lease.epoch, lease.id) === true;
  }

  private handleSurfaceChanged(surfaceId: string, _rect: SurfaceRect): void {
    if (!this.canReceiveSurface() || surfaceId.length === 0) { return; }
    if (surfaceId !== this.surfaceId) { this.handleSurfaceCreated(surfaceId); return; }
    const pool = this.pool; const controller = this.controller;
    if (pool === undefined || controller === undefined) { return; }
    const lease: SurfaceLease = pool.onSurfaceChanged(surfaceId);
    if (this.inlineMotionPending()) {
      const snap = controller.snapshot();
      if (snap.surfaceBound && snap.surfaceLeaseId === lease.id && snap.surfaceEpoch === lease.epoch) { return; }
    }
    controller.attachSurface(surfaceId, lease.epoch, lease.id);
  }

  private handleSurfaceDestroyed(surfaceId: string): void {
    if (this.disposed || surfaceId.length === 0 || surfaceId !== this.surfaceId) { return; }
    this.retrySurfaceOnBound = undefined;
    const lease = this.currentLease();
    const leaseId: string = lease?.id ?? '';
    this.pool?.onSurfaceDestroyed(surfaceId);
    const epoch: number = lease?.epoch ?? 0;
    this.surfaceLost = true; this.onInlineMotionInvalidated(); this.pgsPresenter.suspend(); this.surfaceId = '';
    this.controller?.detachSurface(surfaceId, epoch, leaseId, 'xcomponent-destroyed');
  }

  private onLeaseEvent(event: SurfaceLeaseEvent): void {
    if (event.kind === SurfaceLeaseEventKind.LOST) { this.surfaceLost = true; this.pgsPresenter.suspend(); }
  }

  private onPlayerEvent(event: PlayerEvent): void {
    const snap: PlaybackSnapshot = event.snapshot;
    if (event.kind === PlayerEventKind.STATE && this.controller?.isSourceTransitioning() === true) { this.onInlineMotionInvalidated(); }
    this.notePlaybackClock(event);
    const emb = snap.embeddedSubtitle;
    const subtitleChanged: boolean = emb.trackIndex !== this.embeddedSubtitle.trackIndex || emb.selecting !== this.embeddedSubtitle.selecting ||
      emb.waitingForText !== this.embeddedSubtitle.waitingForText || emb.hasTimedText !== this.embeddedSubtitle.hasTimedText ||
      emb.blocksExternal !== this.embeddedSubtitle.blocksExternal || emb.cue !== this.embeddedSubtitle.cue;
    if (subtitleChanged) { this.embeddedSubtitle = emb; }
    const previousState: string = this.stateText;
    if (this.stateText !== snap.state) { this.stateText = snap.state; }
    if (this.avStateText !== snap.avState) { this.avStateText = snap.avState; }
    if (snap.title.length > 0 && this.titleText !== snap.title) { this.titleText = snap.title; }
    if (this.sourceText !== snap.sourceLabel) { this.sourceText = snap.sourceLabel; }
    if (this.livePlayback !== snap.live) { this.livePlayback = snap.live; }
    if (this.durationMs !== snap.durationMs) {
      this.durationMs = snap.durationMs; this.sliderMax = snap.durationMs > 0 ? snap.durationMs : 1;
      if (this.activeSheet === PlayerSheetKind.PLAYBACK || this.stateText === PlayerState.PAUSED) { this.refreshFrameCounter(); }
    }
    if (this.speedValue !== snap.speed) { this.speedValue = snap.speed; }
    if (this.videoWidthPx !== snap.videoWidth || this.videoHeightPx !== snap.videoHeight) {
      this.videoWidthPx = snap.videoWidth; this.videoHeightPx = snap.videoHeight; this.updateVideoFrame();
    }
    this.followVideoOrientation(snap);
    if (snap.itemId.length > 0 && snap.itemId !== this.currentItemId) {
      this.currentItemId = snap.itemId; this.seekHoldMs = -1; this.closePreviewSource();
      if (this.activeSheet === PlayerSheetKind.BOOKMARK) { this.refreshBookmarks(); }
      this.refreshSkipMarks(snap.itemId); this.applyVideoFit(this.savedVideoFit(snap.itemId), false);
    }
    if (this.firstFrame !== snap.firstFrameRendered) { this.firstFrame = snap.firstFrameRendered; }
    if (this.buffering !== snap.buffering) { this.buffering = snap.buffering; }
    if (this.surfaceLost !== snap.surfaceLost) { this.surfaceLost = snap.surfaceLost; }
    this.updateSurfaceInfo(snap); this.updateTracks(event, snap); this.applyPosition(snap);
    if (event.kind === PlayerEventKind.ERROR && event.error !== undefined && event.error.code !== 5400102) {
      this.concreteError = event.error;
    }
    this.updateError(snap);
    const nextPlaying: boolean = snap.state === PlayerState.PLAYING || snap.state === PlayerState.BUFFERING;
    if (this.playing !== nextPlaying) { this.playing = nextPlaying; }
    const nextEnded: boolean = snap.state === PlayerState.ENDED;
    if (this.ended !== nextEnded) { this.ended = nextEnded; }
    this.pgsSeekInFlight = snap.seekInFlight || snap.state === PlayerState.SEEKING;
    if (this.pgsPresenter.selected() !== undefined) { this.refreshPgsSubtitle(snap.positionMs); }
    this.updateBufferingUi(); this.updateKeepScreenOn();
    if (event.kind === PlayerEventKind.TIME || event.kind === PlayerEventKind.STATE) {
      this.checkAbLoop(snap); this.checkSkipPrompt(snap); this.checkSleepDeadline();
      if (this.activeSheet === PlayerSheetKind.PLAYBACK || (event.kind === PlayerEventKind.STATE && snap.state === PlayerState.PAUSED)) {
        this.refreshFrameCounter();
      }
      this.refreshMediaInfoIfOpen();
    }
    if (event.kind === PlayerEventKind.TIME || event.kind === PlayerEventKind.STATE ||
      event.kind === PlayerEventKind.ENDED || event.kind === PlayerEventKind.SUBTITLE || subtitleChanged) {
      this.refreshSubtitles(snap.positionMs, event.kind !== PlayerEventKind.TIME || subtitleChanged);
    }
    if (this.controller?.canReportProgress() === true) {
      LibraryPlayback.reportProgress(snap, event.kind === PlayerEventKind.ENDED || snap.state === PlayerState.PAUSED);
    }
    this.onCompletionEvent(event);
    if (event.kind === PlayerEventKind.FIRST_FRAME) { this.showOsd(true); }
    else if (event.kind === PlayerEventKind.ENDED) {
      this.ended = true; this.endLongPressSpeed('ended'); this.showOsd(true); this.cancelOsdHide();
    } else if (event.kind === PlayerEventKind.SURFACE) { this.recomputeSubtitleLayout(); }
    if (snap.state === PlayerState.ERROR && previousState !== PlayerState.ERROR) { this.onEnteredError(); }
    else if (previousState === PlayerState.ERROR && snap.state !== PlayerState.ERROR) { this.restoreVideoFocus(); }
    if ((snap.state === PlayerState.PLAYING && previousState !== PlayerState.PLAYING) ||
      (snap.state === PlayerState.PAUSED && previousState !== PlayerState.PAUSED)) { this.scheduleOsdHide(); }
    if (snap.state === PlayerState.READY && previousState !== PlayerState.READY) {
      PlaybackSessionService.getInstance().notifyUserVolume(this.appVolume);
      this.applyPendingDefaultSpeed();
    }
  }

  private cancelCompletion(announce: boolean = false): void {
    this.completionGeneration++; this.outroCompletion = undefined;
    this.completionTimerId = clearTimer(this.completionTimerId);
    if (!announce || this.completionSeconds > 0) { this.completionCancelled = announce && this.completionSeconds > 0; }
    this.completionSeconds = 0;
  }

  private onCompletionEvent(event: PlayerEvent): void {
    const controller = this.controller;
    if (controller === undefined || event.snapshot.live) { return; }
    if (event.kind === PlayerEventKind.STATE && event.snapshot.state !== PlayerState.ENDED && this.completionSeconds > 0) {
      this.cancelCompletion();
    }
    if (event.kind === PlayerEventKind.ENDED && controller.engineState !== 'completed') { return; }
    const item = this.completionPolicy.completedItem(event, controller.currentItem);
    if (item === undefined) { return; }
    if (this.abLoop.isActive()) { this.runAbLoop(true); return; }
    const outro = this.outroCompletion;
    if (outro !== undefined && outro.item === item && outro.controller === controller &&
      outro.token === this.skipSeekToken && outro.intent === controller.playbackIntent) {
      outro.ended = outro.active(); return;
    }
    this.dispatchCompletion(controller, item);
  }

  private dispatchCompletion(controller: PlayerController, item: MediaItem): void {
    const entry = this.completionEntry(item);
    const behavior: CompletionBehavior = CompletionPolicy.resolve(entry?.completionBehavior, undefined, this.settingsRepo.settings.completionBehavior);
    const followsQueue: boolean = behavior === CompletionBehavior.ASK || behavior === CompletionBehavior.NEXT || behavior === CompletionBehavior.REPEAT_PLAYLIST;
    const planned: number = CompletionPolicy.nextIndex(behavior, this.directIndex, this.directCount);
    const target: number = followsQueue && this.directCount > 0 && planned >= 0 ?
      this.openableDirect(planned, 1, behavior === CompletionBehavior.REPEAT_PLAYLIST) : planned;
    if (behavior !== CompletionBehavior.REPEAT_ITEM && behavior !== CompletionBehavior.EXIT && target < 0) { return; }
    this.cancelCompletion();
    const allowed = this.completionAuthorization(controller, item, behavior, entry);
    const intent = controller.playbackIntent;
    const samePlayback = (): boolean => allowed() && controller.currentItem === item && controller.playbackIntent === intent;
    const atEnd = (): boolean => samePlayback() && controller.state === PlayerState.ENDED && controller.engineState === 'completed' && !controller.isSourceTransitioning();
    const next = (): void => {
      if (atEnd() && this.directCount > 0) {
        this.openDirectIndex(followsQueue ? this.openableDirect(target, 1, behavior === CompletionBehavior.REPEAT_PLAYLIST) : target);
      }
    };
    if (!atEnd()) { return; }
    if (behavior === CompletionBehavior.REPEAT_ITEM) { this.repeatCompletedItem(controller, samePlayback); }
    else if (behavior === CompletionBehavior.EXIT) { this.exitCompletedItem(atEnd); }
    else if (behavior === CompletionBehavior.ASK) { this.tickCompletionCountdown(this.uptimeMs() + COMPLETION_COUNTDOWN_MS, atEnd, next); }
    else { next(); }
  }

  private completionEntry(item: MediaItem): MediaEntry | undefined {
    const entry = LibraryRepository.instance().findEntry(item.id);
    const opened = this.libraryOpened;
    return entry !== undefined && !entry.missing && item.spec.kind === MediaKind.FD && opened !== undefined &&
      opened.mediaItem === item && opened.file.fd === item.spec.fd && opened.path.length > 0 && opened.path === entry.sandboxPath ? entry : undefined;
  }

  private refreshFileCompletion(item: MediaItem | undefined): void {
    const entry = item === undefined ? undefined : this.completionEntry(item);
    this.fileCompletionIndex = entry === undefined ? -1 : completionOverrideIndex(entry.completionBehavior);
  }

  private async setFileCompletion(index: number): Promise<void> {
    const controller = this.controller; const item = controller?.currentItem;
    if (item === undefined || this.fileCompletionSaving || index < 0 || index > COMPLETION_BEHAVIORS.length) { return; }
    const entry = this.completionEntry(item);
    if (entry === undefined) { this.refreshFileCompletion(item); return; }
    const lock = PrivacyLockService.instance(); const session = lock.foregroundSession();
    const active = (): boolean => this.playerInputActive() && !this.locked && this.sheetOpen &&
      this.activeSheet === PlayerSheetKind.PLAYBACK && this.controller === controller && controller?.currentItem === item &&
      session >= 0 && lock.foregroundSession() === session && this.completionEntry(item) !== undefined;
    if (!active()) { return; }
    this.cancelCompletion(true); this.fileCompletionSaving = true;
    try {
      const saved: boolean = await LibraryRepository.instance().setItemCompletionBehavior(
        entry, index === 0 ? undefined : COMPLETION_BEHAVIORS[index - 1], active);
      if (active()) {
        this.refreshFileCompletion(item);
        if (!saved) { this.showToast(this.resourceText($r('app.string.library_save_failed'))); }
      }
    } finally { this.fileCompletionSaving = false; }
  }

  private completionScope(controller: PlayerController, item: MediaItem): () => boolean {
    const gen = this.completionGeneration; const lock = PrivacyLockService.instance(); const session = lock.foregroundSession();
    const consent = PrivacyConsentService.instance(); const epoch = consent.networkEpoch();
    return (): boolean => this.playerInputActive() && this.controller === controller && !this.locked &&
      this.activeSheet === PlayerSheetKind.NONE && !this.sleepExpiring && !this.abLoop.isActive() &&
      gen === this.completionGeneration && session >= 0 && lock.foregroundSession() === session &&
      consent.networkEpoch() === epoch && (item.spec.kind !== MediaKind.URL || consent.isCurrent(epoch));
  }

  private completionAuthorization(controller: PlayerController, item: MediaItem, behavior: CompletionBehavior, entry: MediaEntry | undefined): () => boolean {
    const active = this.completionScope(controller, item);
    const repo = LibraryRepository.instance();
    const fromLib: boolean = (this.libraryOpened?.mediaItem === item && !isDirectMediaId(item.id)) ||
      (item.spec.kind === MediaKind.URL && item.spec.stableKey === item.id);
    return (): boolean => {
      if (!active()) { return false; }
      const latest = repo.peekEntry(item.id);
      if (CompletionPolicy.resolve(latest?.completionBehavior, undefined, this.settingsRepo.settings.completionBehavior) !== behavior) { return false; }
      if (entry === undefined) { return !fromLib && (latest === undefined || isDirectMediaId(item.id)); }
      return latest !== undefined && !latest.missing && latest.sandboxPath === entry.sandboxPath &&
        latest.fingerprint === entry.fingerprint && latest.completionBehavior === entry.completionBehavior &&
        (controller.currentItem !== item || this.completionEntry(item) !== undefined);
    };
  }

  private tickCompletionCountdown(deadline: number, active: () => boolean, next: () => void): void {
    this.completionTimerId = -1;
    if (!active()) { this.cancelCompletion(true); return; }
    const rem: number = deadline - this.uptimeMs();
    this.completionSeconds = Math.max(0, Math.ceil(rem / 1000));
    if (rem <= 0) { next(); return; }
    this.completionTimerId = setTimeout((): void => { this.tickCompletionCountdown(deadline, active, next); }, Math.min(1000, rem));
  }

  private async repeatCompletedItem(controller: PlayerController, active: () => boolean): Promise<void> {
    try {
      const ok: boolean = await controller.replayVerified(0, 2500, (): boolean => !active(), false);
      if (!ok && active() && !this.hasError()) { this.showToast(this.resourceText($r('app.string.player_completion_repeat_failed'))); }
    } catch {
      if (active() && !this.hasError()) { this.showToast(this.resourceText($r('app.string.player_completion_repeat_failed'))); }
    }
  }

  private currentPlayerRouteIndex(navigation: Router): number {
    if (this.completionRouteIdentity.length === 0) { return -1; }
    const top = navigation.getState();
    if (this.owner?.inline === true) {
      return top?.name === 'Index' && this.admission?.isCurrent(this.owner) === true ? top.index : -1;
    }
    const index: number | undefined = this.queryRouterPageInfo()?.index;
    if (top?.name !== 'PlayerPage' || index === undefined || index < 1 || top.index !== index) { return -1; }
    const indexed = navigation.getStateByIndex(index);
    if (indexed?.index !== index || indexed.name !== top.name ||
      this.playbackRouteIdentity(indexed.params as PlayerRouteParams) !== this.completionRouteIdentity ||
      this.playbackRouteIdentity(navigation.getParams() as PlayerRouteParams) !== this.completionRouteIdentity) { return -1; }
    return index;
  }

  private exitCompletedItem(active: () => boolean): void {
    if (!active() || this.completionRouteIdentity.length === 0) { return; }
    try {
      const nav = this.getUIContext().getRouter();
      const idx = this.currentPlayerRouteIndex(nav);
      if (idx < 1 || !active()) { return; }
      if (this.owner?.inline === true) { this.closePlayback(); return; }
      if (idx > 1) { this.goBack(nav); return; }
    } catch {}
    if (active()) { this.showToast(this.resourceText($r('app.string.player_completion_exit_failed'))); }
  }

  private updateSurfaceInfo(snap: PlaybackSnapshot): void {
    const next: string = 'lease=' + (snap.surfaceLeaseId.length > 0 ? snap.surfaceLeaseId : '-') +
      ' epoch=' + snap.surfaceEpoch + ' bound=' + (snap.surfaceBound ? 'yes' : 'no');
    if (this.surfaceInfo !== next) { this.surfaceInfo = next; }
  }

  private updateTracks(event: PlayerEvent, snap: PlaybackSnapshot): void {
    if (event.kind === PlayerEventKind.TRACKS || this.tracks.length !== snap.tracks.length ||
      (snap.state === PlayerState.READY && this.tracks.length === 0)) {
      this.tracks = snap.tracks.slice(); this.refreshFrameInfo(); this.refreshMediaInfoIfOpen();
    }
  }

  private effectivePlaybackError(snap: PlaybackSnapshot): PlaybackError | undefined {
    return snap.error?.code === 5400102 ? this.concreteError ?? snap.error : snap.error;
  }

  private updateRetryAction(error: PlaybackError | undefined): void {
    const c = this.controller; const item = c?.currentItem;
    if (c === undefined || item === undefined || this.completionRouteIdentity.length === 0 ||
      !(error?.category === ErrorCategory.RETRY && error.retryable)) { this.retryAction = undefined; return; }
    const cur = this.retryAction;
    if (cur?.controller !== c || cur.item !== item || cur.error !== error) { this.retryAction = new PlaybackRetryAction(c, item, error); }
  }

  private updateError(snap: PlaybackSnapshot): void {
    if (snap.state === PlayerState.ERROR) {
      const shown = this.effectivePlaybackError(snap);
      this.updateRetryAction(shown);
      const reason = shown !== undefined ? this.userErrorResource(shown.userMessageKey) : undefined;
      const nextText = reason === undefined ? '' : this.resourceText(reason);
      const nextDetail = this.resourceText(shown !== undefined && this.retryAction !== undefined ?
        $r('app.string.player_error_hint_retry') : $r('app.string.player_error_hint_check_source'));
      if (this.errorText !== nextText) { this.errorText = nextText; }
      if (this.errorDetail !== nextDetail) { this.errorDetail = nextDetail; }
    } else {
      this.concreteError = undefined; this.retryAction = undefined;
      if (this.errorText.length > 0 || this.errorDetail.length > 0) { this.errorText = ''; this.errorDetail = ''; }
    }
  }

  private userErrorResource(key: string): Resource | undefined {
    if (this.livePlayback && (key === 'player.error.unsupported' || key === 'player.error.format')) { return $r('app.string.player_flv_unsupported'); }
    switch (key) {
      case 'player.error.surface': return $r('app.string.player_error_surface');
      case 'player.error.permission': return $r('app.string.player_error_permission');
      case 'player.error.badParameter': return $r('app.string.player_error_bad_parameter');
      case 'player.error.unsupported': return $r('app.string.player_error_unsupported');
      case 'player.error.memory': return $r('app.string.player_error_memory');
      case 'player.error.state': return $r('app.string.player_error_state');
      case 'player.error.io': return $r('app.string.player_error_io');
      case 'player.error.timeout': return $r('app.string.player_error_timeout');
      case 'player.error.service': return $r('app.string.player_error_service');
      case 'player.error.format': return $r('app.string.player_error_format');
      case 'player.error.audioInterrupt': return $r('app.string.player_error_audio_interrupt');
      case 'player.error.seekMode': return $r('app.string.player_error_seek_mode');
      case 'player.error.retryLater': return $r('app.string.player_error_stream_changed');
      case 'player.error.dns': return $r('app.string.player_error_dns');
      case 'player.error.network': return $r('app.string.player_error_network');
      case 'player.error.networkPermission': return $r('app.string.player_error_network_permission');
      case 'player.error.serverRejected': return $r('app.string.player_error_server_rejected');
      case 'player.error.notFound': return $r('app.string.player_error_not_found');
      case 'player.error.certificate': return $r('app.string.player_error_certificate');
      case 'player.error.requestUnsupported': return $r('app.string.player_error_request_unsupported');
      case 'player.error.cleartext': return $r('app.string.player_error_cleartext');
      default: return undefined;
    }
  }

  private onEnteredError(): void {
    this.cancelSliderSeek(); this.endLongPressSpeed('error'); this.cancelHudHide();
    this.hudVisible = false; this.hudOpacity = 0; this.sheetOpen = false;
    this.activeSheet = PlayerSheetKind.NONE; this.sheetInputFocused = false;
    this.sheetOffset = 1000; this.sheetScrimOpacity = 0; this.locked = false;
    this.osdInteractive = false; this.osdOpacity = 0; this.osdOffset = 4; this.osdHideFinish = undefined;
    this.recomputeSubtitleLayout();
  }

  private updateBufferingUi(): void {
    const eligible: boolean = this.buffering && this.firstFrame && !this.hasError() && !this.surfaceLost;
    if (!eligible) {
      this.bufferingTimerId = clearTimer(this.bufferingTimerId);
      if (this.bufferingUi) { this.bufferingUi = false; }
      return;
    }
    if (this.bufferingUi || this.bufferingTimerId >= 0) { return; }
    this.bufferingTimerId = setTimeout((): void => {
      this.bufferingTimerId = -1;
      if (this.buffering && this.firstFrame && !this.hasError() && !this.surfaceLost) { this.bufferingUi = true; }
    }, PlayerTiming.BUFFERING_SPINNER_DELAY_MS);
  }

  private hasError(): boolean { return this.stateText === PlayerState.ERROR || this.launchError.length > 0; }

  private initialLoadingVisible(): boolean {
    if (this.hasError() || this.surfaceLost || this.firstFrame) { return false; }
    const s = this.stateText;
    return s === PlayerState.IDLE || s === PlayerState.PREPARING || s === PlayerState.BUFFERING || s === PlayerState.SEEKING ||
      (!this.inlineSurfaceUnavailable && (s === PlayerState.READY || (s === PlayerState.PAUSED && !this.playbackClockAdvanced)));
  }

  private notePlaybackClock(event: PlayerEvent): void {
    const snap = event.snapshot;
    if (snap.state === PlayerState.IDLE || snap.state === PlayerState.PREPARING || snap.state === PlayerState.RELEASING) {
      this.playbackClockAdvanced = false;
    } else if (event.kind === PlayerEventKind.TIME && event.message.startsWith('position=') &&
      snap.avState === 'playing' && !snap.seekInFlight && Number.isFinite(snap.positionMs) && snap.positionMs > 0) {
      this.playbackClockAdvanced = true;
    }
  }

  private motionMs(duration: number): number { return this.useReducedMotion() ? 0 : duration; }
  private useReducedMotion(): boolean { return this.performanceTier === PerformanceTier.LOW || this.prefersReducedMotion(); }
  private prefersReducedMotion(): boolean {
    if (this.settingsRepo.settings.reduceMotion) { return true; }
    try { return deviceInfo.sdkApiVersion >= 23 && accessibility.isAnimationReduceEnabledSync(); } catch { return false; }
  }
  private screenReaderOpen(): boolean { try { return accessibility.isScreenReaderOpenSync(); } catch { return false; } }

  private showOsd(interactive: boolean): void {
    this.cancelOsdHide(); this.osdHideFinish = undefined;
    if (this.locked || this.activeSheet !== PlayerSheetKind.NONE) {
      this.osdInteractive = false; this.osdOpacity = 0; this.osdOffset = 4; return;
    }
    if (interactive) { this.osdInteractive = true; }
    animateTo({ duration: this.motionMs(PlayerMotion.OSD_SHOW_MS), curve: curves.cubicBezierCurve(0.2, 0, 0, 1) }, (): void => {
      this.osdOpacity = 1; this.osdOffset = 0;
    });
    this.recomputeSubtitleLayout(); this.scheduleOsdHide();
  }

  private hideOsd(force: boolean): void {
    this.cancelOsdHide();
    if (!force && (this.locked || this.hasError() || this.ended || this.activeSheet !== PlayerSheetKind.NONE ||
      this.dragging || this.hudVisible || this.osdHasActiveFocus())) { return; }
    this.osdInteractive = false;
    if (this.osdOpacity <= 0.05) { return; }
    const finish = (): void => {
      if (this.osdHideFinish === finish && !this.disposed) { this.osdHideFinish = undefined; this.recomputeSubtitleLayout(); }
    };
    this.osdHideFinish = finish;
    animateTo({ duration: this.motionMs(PlayerMotion.OSD_HIDE_MS), curve: curves.cubicBezierCurve(0.4, 0, 1, 1), onFinish: finish },
      (): void => { this.osdOpacity = 0; this.osdOffset = 4; });
    this.recomputeSubtitleLayout();
  }

  private toggleOsd(): void {
    if (this.osdInteractive && this.osdOpacity > 0.5) { this.hideOsd(true); } else { this.showOsd(true); }
  }

  private scheduleOsdHide(): void {
    this.cancelOsdHide();
    if (!this.osdInteractive || this.locked || this.hasError() || this.ended || this.activeSheet !== PlayerSheetKind.NONE ||
      this.dragging || this.hudVisible || this.osdHasActiveFocus() || this.screenReaderOpen()) { return; }
    this.osdTimerId = setTimeout((): void => { this.osdTimerId = -1; this.hideOsd(false); },
      this.playing ? PlayerTiming.OSD_HIDE_WHILE_PLAYING_MS : PlayerTiming.OSD_HIDE_WHILE_PAUSED_MS);
  }

  private osdHasActiveFocus(): boolean { return this.osdHasFocus && this.getUIContext().getFocusController().isActive(); }
  private cancelOsdHide(): void { this.osdTimerId = clearTimer(this.osdTimerId); }
  private cancelHudHide(): void { this.hudTimerId = clearTimer(this.hudTimerId); }

  private showHud(kind: PlayerHudKind, title: string, value: string, detail: string, progress: number): void {
    this.cancelHudHide(); this.cancelOsdHide();
    this.hudKind = kind; this.hudTitle = title; this.hudValue = value; this.hudDetail = detail;
    this.hudProgress = clamp(progress, 0, 1);
    if (!this.hudVisible) {
      this.hudVisible = true; this.hudOpacity = 0;
      animateTo({ duration: this.motionMs(PlayerMotion.HUD_IN_MS), curve: curves.cubicBezierCurve(0.2, 0, 0, 1) },
        (): void => { this.hudOpacity = 1; });
    } else { this.hudOpacity = 1; }
  }

  private hideHud(delayMs: number): void {
    this.cancelHudHide();
    this.hudTimerId = setTimeout((): void => {
      this.hudTimerId = -1;
      animateTo({ duration: this.motionMs(PlayerMotion.HUD_OUT_MS), curve: curves.cubicBezierCurve(0.4, 0, 1, 1) },
        (): void => { this.hudOpacity = 0; });
      setTimeout((): void => {
        if (!this.disposed && this.hudOpacity <= 0.01) {
          this.hudVisible = false; this.hudKind = PlayerHudKind.NONE; this.scheduleOsdHide();
        }
      }, this.motionMs(PlayerMotion.HUD_OUT_MS) + 20);
    }, delayMs);
  }

  private showToast(text: string): void {
    this.toastText = text; this.toastVisible = true;
    this.toastTimerId = clearTimer(this.toastTimerId);
    this.toastTimerId = setTimeout((): void => { this.toastTimerId = -1; this.toastVisible = false; this.toastText = ''; }, PlayerTiming.TOAST_MS);
  }

  private syncAbState(): void { this.abAMs = this.abLoop.aMs; this.abBMs = this.abLoop.bMs; }
  private abTime(posMs: number): string { return formatTime(posMs) + '.' + Math.floor(posMs / 100) % 10; }
  private canUseAb(): boolean {
    return this.durationMs > 0 && this.stateText !== PlayerState.ERROR && this.stateText !== PlayerState.IDLE && this.stateText !== PlayerState.PREPARING;
  }

  private abStatusText(): Resource {
    if (this.abAMs < 0) { return $r('app.string.player_ab_status_empty'); }
    if (this.abBMs <= this.abAMs) { return $r('app.string.player_ab_status_start', this.abTime(this.abAMs)); }
    return $r('app.string.player_ab_status_active', this.abTime(this.abAMs), this.abTime(this.abBMs));
  }

  private setAbA(): void {
    if (!this.canUseAb() || this.abLoop.setA(this.dragging ? this.dragPreviewMs : this.positionMs, this.durationMs).length > 0) {
      this.showToast(this.resourceText($r('app.string.player_ab_unavailable'))); return;
    }
    this.abLoopRevision++; this.syncAbState(); this.playHaptic(PlayerHapticCue.CONFIRM);
    this.showToast(this.resourceText($r('app.string.player_ab_saved_start'), this.abTime(this.abLoop.aMs)));
  }

  private setAbB(): void {
    if (!this.canUseAb()) { this.showToast(this.resourceText($r('app.string.player_ab_unavailable'))); return; }
    if (this.abLoop.setB(this.dragging ? this.dragPreviewMs : this.positionMs, this.durationMs).length > 0) {
      this.showToast(this.abLoop.hasA() ? this.resourceText($r('app.string.player_ab_gap'), String(AbLoopState.MIN_GAP_MS / 1000)) :
        this.resourceText($r('app.string.player_ab_start_required')));
      return;
    }
    this.abLoopRevision++; this.syncAbState(); this.playHaptic(PlayerHapticCue.CONFIRM);
    this.showToast(this.resourceText($r('app.string.player_ab_saved_end'), this.abTime(this.abLoop.bMs)));
  }

  private clearAb(silent: boolean = false): void {
    const had: boolean = this.abLoop.hasA();
    this.abLoop.clear(); this.abLoopRevision++; this.syncAbState();
    if (had && !silent) { this.showToast(this.resourceText($r('app.string.player_ab_cleared'))); }
  }

  private checkAbLoop(snap: PlaybackSnapshot): void {
    if (snap.state === PlayerState.PLAYING && !snap.seekInFlight && this.abLoop.shouldLoop(snap.positionMs)) { this.runAbLoop(false); }
  }

  private runAbLoop(fromEnded: boolean): void {
    const c = this.controller;
    if (c === undefined || this.abSeekInFlight || this.seekInFlight || this.dragging || !this.abLoop.isActive()) { return; }
    this.abSeekInFlight = true;
    const rev = this.abLoopRevision; const itemId = this.currentItemId;
    const cancelled = (): boolean => this.disposed || this.controller !== c || this.currentItemId !== itemId || rev !== this.abLoopRevision;
    const target = this.abLoop.aMs;
    const p = fromEnded ? c.replayVerified(target, 2500, cancelled, false) : c.seekVerified(target, 2500, cancelled, false);
    p.then((ok: boolean): void => {
      this.abSeekInFlight = false;
      if (cancelled()) { return; }
      if (!ok) { this.clearAb(true); this.showToast('定位失败'); }
      else if (!fromEnded && c.state === PlayerState.ENDED) { this.runAbLoop(true); }
    }).catch((): void => {
      this.abSeekInFlight = false;
      if (!cancelled()) { this.clearAb(true); this.showToast('定位失败'); }
    });
  }

  private refreshFrameInfo(): void {
    const info: FrameStepInfo = frameStepInfo(this.tracks);
    this.frameInfoLabel = info.label; this.refreshFrameCounter();
  }

  private refreshFrameCounter(): void {
    const info: FrameStepInfo = frameStepInfo(this.tracks);
    this.frameCounterLabel = this.stateText === PlayerState.PAUSED && this.durationMs > 0 ?
      '≈ 第 ' + frameNumberAt(this.positionMs, info.stepMs) + ' 帧 · ' + info.label : info.label;
  }

  private canFrameStep(): boolean { return this.stateText === PlayerState.PAUSED && this.durationMs > 0 && !this.hasError(); }

  private frameStepHint(): string {
    if (this.stateText === PlayerState.SEEKING || this.frameSeekInFlight) { return '定位中… · 系统 seek 最近帧，帧号为估算'; }
    if (this.canFrameStep()) { return '暂停中可用 · 系统 seek 最近帧，帧号为估算'; }
    return this.stateText === PlayerState.PLAYING || this.stateText === PlayerState.BUFFERING ? '请先暂停再逐帧' : '当前源不支持逐帧';
  }

  private frameStep(direction: number): void {
    if (this.stateText === PlayerState.SEEKING || this.frameSeekInFlight) { this.showToast('逐帧定位中，请稍候'); return; }
    if (!this.canFrameStep()) { this.showToast(this.stateText === PlayerState.PLAYING ? '请先暂停再逐帧' : '当前源不支持逐帧'); return; }
    const now: number = Date.now();
    if (now - this.lastFrameStepAtMs < 120) { return; }
    this.lastFrameStepAtMs = now;
    const target: number = clamp(this.positionMs + direction * frameStepInfo(this.tracks).stepMs, 0, this.durationMs);
    this.frameSeekInFlight = true;
    this.seekTo(target, 'frame-step').then((): void => {
      this.frameSeekInFlight = false;
      if (!this.disposed) { this.refreshFrameCounter(); }
    });
  }

  private resetChapterStateFor(item: MediaItem): number {
    const gen: number = ++this.chapterGeneration;
    this.chapterParsed = false; this.chapterLoading = true; this.chapterList = []; this.chapterInfoText = '正在解析章节…';
    if (item.spec.kind === MediaKind.URL) {
      this.chapterParsed = true; this.chapterLoading = false;
      this.chapterInfoText = chapterSupport(item.spec, this.durationMs).reason;
    }
    return gen;
  }

  private startChapterLoadForItem(item: MediaItem): void {
    const gen: number = this.resetChapterStateFor(item);
    if (item.spec.kind === MediaKind.RAWFILE) { this.loadChaptersForRawfile(item.spec.rawfileName, gen); }
    else if (item.spec.kind === MediaKind.FD && !this.chapterParsed) {
      const opened = this.libraryOpened;
      if (opened !== undefined && opened.path.length > 0) {
        this.loadChaptersForPath(opened.path, opened.size, gen, (): boolean => !this.disposed);
      } else {
        this.chapterParsed = true; this.chapterLoading = false;
        this.chapterInfoText = chapterSupport(item.spec, this.durationMs).reason;
      }
    }
  }

  private async loadChaptersForRawfile(rawfileName: string, generation: number): Promise<void> {
    if (this.context === undefined) { this.failChapterLoad(generation, '章节解析不可用'); return; }
    try {
      const content = await this.context.resourceManager.getRawFileContent(rawfileName);
      this.applyChapterResult(await parseChaptersFromSource(new MemoryChapterSource(content), Math.max(0, this.durationMs)), generation);
    } catch { this.failChapterLoad(generation, '章节解析失败，已降级'); }
  }

  private async loadChaptersForPath(path: string, size: number, generation: number, active: () => boolean): Promise<void> {
    let file: fs.File | undefined = undefined;
    try {
      file = await fs.open(path, fs.OpenMode.READ_ONLY);
      const res = await parseChaptersFromSource(new FdChapterSource(file.fd, 0, size), Math.max(0, this.durationMs));
      if (active()) { this.applyChapterResult(res, generation); }
    } catch {
      if (active()) { this.failChapterLoad(generation, '章节解析失败，已降级'); }
    } finally {
      if (file !== undefined) { await fs.close(file).catch((): void => {}); }
    }
  }

  private applyChapterResult(result: ChapterParseResult, generation: number): void {
    if (this.disposed || generation !== this.chapterGeneration) { return; }
    this.chapterParsed = true; this.chapterLoading = false; this.chapterList = result.chapters.slice();
    this.chapterInfoText = result.supported ? '已解析 ' + result.chapters.length + ' 个章节' : result.reason;
  }

  private failChapterLoad(generation: number, reason: string): void {
    if (this.disposed || generation !== this.chapterGeneration) { return; }
    this.chapterParsed = true; this.chapterLoading = false; this.chapterList = []; this.chapterInfoText = reason;
  }

  private currentChapterIndex(): number {
    if (this.chapterList.length === 0) { return -1; }
    let idx: number = 0;
    for (let i = 0; i < this.chapterList.length; i++) {
      if (this.shownPositionMs >= this.chapterList[i].startMs) { idx = i; } else { break; }
    }
    return idx;
  }

  private chapterJump(delta: number): void {
    if (this.chapterList.length === 0) { this.showToast(this.chapterInfoText); return; }
    const target: number = clamp(this.currentChapterIndex() + delta, 0, this.chapterList.length - 1);
    this.seekTo(this.chapterList[target].startMs, 'chapter');
  }

  private chapterJumpTo(index: number): void {
    if (index >= 0 && index < this.chapterList.length) { this.seekTo(this.chapterList[index].startMs, 'chapter'); }
  }

  private showChapterInfo(): void {
    this.showToast(this.chapterList.length > 0 ? '已解析 ' + this.chapterList.length + ' 个章节，可在下方点选' : this.chapterInfoText);
  }

  private uptimeMs(): number {
    try { return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false); } catch { return Date.now(); }
  }
  private sleepRemainingLabel(): string { return this.sleepRemainingSec < 0 ? '--:--' : formatCountdown(this.sleepRemainingSec * 1000); }

  private startSleepTimer(minutes: number, _source: string): void {
    if (!(minutes >= SLEEP_MIN_MINUTES) || minutes > SLEEP_MAX_MINUTES) {
      this.showToast(this.resourceText($r('app.string.player_sleep_input_range'), SLEEP_MIN_MINUTES, SLEEP_MAX_MINUTES)); return;
    }
    this.stopSleepFade(true);
    this.sleepTimer.start(minutes, this.uptimeMs());
    this.sleepActiveFlag = true; this.sleepWarn60 = false; this.sleepWarn10 = false;
    this.sleepRemainingSec = Math.ceil(this.sleepTimer.remainingMs(this.uptimeMs()) / 1000);
    this.startSleepTick();
    this.showToast(this.resourceText($r('app.string.player_sleep_started'), Math.round(minutes)));
  }

  private startSleepTimerFromInput(): void {
    const text: string = this.sleepCustomText.trim();
    if (text.length === 0) { this.showToast(this.resourceText($r('app.string.player_sleep_input_empty'))); return; }
    const m: number = Number(text);
    this.startSleepTimer(Number.isFinite(m) && m > 0 ? Math.round(m) : -1, 'custom');
  }

  private cancelSleepTimer(_reason: string, notify: boolean): void {
    const was: boolean = this.sleepTimer.isActive() || this.sleepExpiring;
    this.stopSleepTick(); this.stopSleepFade(true); this.sleepTimer.cancel();
    this.sleepActiveFlag = false; this.sleepRemainingSec = -1; this.sleepWarn60 = false; this.sleepWarn10 = false;
    if (was && notify) { this.showToast(this.resourceText($r('app.string.player_sleep_cancelled'))); }
  }

  private startSleepTick(): void {
    this.stopSleepTick();
    this.sleepTickTimerId = setInterval((): void => { this.tickSleepTimer(); }, 1000);
  }
  private stopSleepTick(): void { if (this.sleepTickTimerId >= 0) { clearInterval(this.sleepTickTimerId); this.sleepTickTimerId = -1; } }
  private resumeSleepTick(): void { if (!this.disposed && this.sleepTimer.isActive()) { this.startSleepTick(); } }

  private tickSleepTimer(): void {
    if (!this.sleepTimer.isActive()) { this.stopSleepTick(); return; }
    const sec: number = Math.ceil(this.sleepTimer.remainingMs(this.uptimeMs()) / 1000);
    this.sleepRemainingSec = sec;
    if (sec <= 0) { this.expireSleepTimer(); return; }
    if (!this.sleepWarn60 && sec <= 60 && sec > 10) {
      this.sleepWarn60 = true; this.showToast(this.resourceText($r('app.string.player_sleep_minute_warning')));
    }
    if (!this.sleepWarn10 && sec <= 10) {
      this.sleepWarn10 = true; this.showToast(this.resourceText($r('app.string.player_sleep_seconds_warning'), sec));
    }
  }

  private checkSleepDeadline(): void {
    if (this.sleepTimer.isActive() && !this.sleepExpiring && this.sleepTimer.remainingMs(this.uptimeMs()) <= 0) { this.expireSleepTimer(); }
  }

  private expireSleepTimer(): void {
    if (!this.sleepTimer.isActive() || this.sleepExpiring) { return; }
    this.sleepExpiring = true; this.stopSleepTick(); this.sleepTimer.cancel();
    this.sleepActiveFlag = false; this.sleepRemainingSec = 0; this.sleepFadeStartVolume = this.appVolume;
    let step: number = 0; const totalSteps: number = 30;
    this.sleepFadeTimerId = setInterval((): void => {
      step++;
      this.controller?.setVolume(this.sleepFadeStartVolume * Math.max(0, 1 - step / totalSteps));
      if (step >= totalSteps) {
        if (this.sleepFadeTimerId >= 0) { clearInterval(this.sleepFadeTimerId); this.sleepFadeTimerId = -1; }
        const c = this.controller;
        if (c !== undefined) {
          c.pause().catch((): void => {}); c.setVolume(this.sleepFadeStartVolume);
          PlaybackSessionService.getInstance().notifyUserVolume(this.sleepFadeStartVolume);
        }
        this.sleepExpiring = false; this.sleepRemainingSec = -1;
        this.showToast(this.resourceText($r('app.string.player_sleep_expired')));
      }
    }, 100);
  }

  private stopSleepFade(restore: boolean): void {
    if (this.sleepFadeTimerId >= 0) { clearInterval(this.sleepFadeTimerId); this.sleepFadeTimerId = -1; }
    if (restore && this.sleepExpiring) {
      this.controller?.setVolume(this.sleepFadeStartVolume);
      PlaybackSessionService.getInstance().notifyUserVolume(this.sleepFadeStartVolume);
    }
    this.sleepExpiring = false;
  }

  private refreshMediaInfoIfOpen(): void {
    if (this.activeSheet !== PlayerSheetKind.MEDIA_INFO) { return; }
    const now: number = Date.now();
    if (now - this.lastMediaInfoRefreshAt < 1000) { return; }
    this.lastMediaInfoRefreshAt = now; this.refreshMediaInfo();
  }

  private refreshMediaInfo(): void {
    if (this.controller === undefined) { this.mediaInfoRows = []; return; }
    const snap = this.controller.snapshot(); const item = this.controller.currentItem;
    const resources = getContext(this).resourceManager;
    this.mediaInfoRows = buildMediaInfoRows(
      new MediaInfoInput(snap, item?.spec, item?.title ?? this.titleText, this.subtitlePrimaryLabel),
      (name: string, fallback: string, ...args: Array<string | number>): string => {
        try { return resources.getStringByNameSync(name, ...args); } catch { return fallback; }
      });
  }

  private openMediaInfo(): void {
    this.lastMediaInfoRefreshAt = 0; this.refreshMediaInfo(); this.openSheet(PlayerSheetKind.MEDIA_INFO);
  }

  private copyMediaInfo(): void {
    if (this.mediaInfoCopyBusy || this.mediaInfoRows.length === 0) { return; }
    this.mediaInfoCopyBusy = true;
    const text: string = this.mediaInfoRows.map((r: MediaInfoRow): string => {
      const l = this.resourceText($r('app.string.player_media_info_row'), r.label, r.value);
      return l.length > 0 ? l : r.label + '：' + r.value;
    }).join('\n');
    try {
      pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text)).then((): void => {
        this.mediaInfoCopyBusy = false; this.showToast(this.resourceText($r('app.string.player_media_info_copied')));
      }).catch((): void => {
        this.mediaInfoCopyBusy = false; this.showToast(this.resourceText($r('app.string.player_media_info_copy_failed')));
      });
    } catch {
      this.mediaInfoCopyBusy = false; this.showToast(this.resourceText($r('app.string.player_media_info_copy_failed')));
    }
  }

  private openSheet(kind: PlayerSheetKind): void {
    this.hideSkipPrompt(); this.hideSkipUndo(); this.skipSeekToken++;
    if (this.locked || this.hasError()) { return; }
    if (kind === PlayerSheetKind.PLAYBACK) {
      const item = this.controller?.currentItem;
      this.refreshFileCompletion(item); this.refreshFrameCounter();
      if (item !== undefined && !this.chapterParsed && !this.chapterLoading) { this.startChapterLoadForItem(item); }
    } else if (kind === PlayerSheetKind.CAST) {
      this.castService?.prepareSystemCast().catch((): void => {});
      this.castService?.scanDlnaDevices().catch((): void => {});
    }
    this.endLongPressSpeed('sheet-open');
    this.sheetCloseTimerId = clearTimer(this.sheetCloseTimerId);
    this.activeSheet = kind; this.sheetInputFocused = false; this.sheetOpen = false;
    this.sheetOffset = 1000; this.sheetScrimOpacity = 0; this.hudVisible = false; this.hudOpacity = 0;
    this.cancelOsdHide(); this.osdInteractive = false; this.osdOpacity = 0; this.osdOffset = 4; this.osdHideFinish = undefined;
    const duration: number = this.sheetDuration(kind);
    setTimeout((): void => {
      if (this.activeSheet !== kind || this.disposed) { return; }
      this.sheetOpen = true;
      animateTo({ duration: this.motionMs(duration), curve: curves.cubicBezierCurve(0.2, 0, 0, 1) },
        (): void => { this.sheetOffset = 0; this.sheetScrimOpacity = 0.62; });
    }, 0);
    this.recomputeSubtitleLayout();
    this.sheetScrollResetTimerId = clearTimer(this.sheetScrollResetTimerId);
    this.sheetScrollResetTimerId = setTimeout((): void => {
      this.sheetScrollResetTimerId = -1;
      if (this.disposed || this.activeSheet !== kind) { return; }
      this.sheetScroller.scrollTo({ xOffset: 0, yOffset: 0 });
      if (this.sheetOpen && !this.sheetInputFocused) { this.focusPlayerNode(SHEET_CLOSE_FOCUS_ID); }
    }, 30);
  }

  private closeSheet(_sourceSwitch: boolean = false): void {
    if (this.activeSheet === PlayerSheetKind.NONE) { return; }
    const duration: number = this.sheetDuration(this.activeSheet);
    this.sheetScrollResetTimerId = clearTimer(this.sheetScrollResetTimerId);
    this.sheetOpen = false; this.osdInteractive = true;
    animateTo({ duration: this.motionMs(duration), curve: curves.cubicBezierCurve(0.4, 0, 1, 1) },
      (): void => { this.sheetOffset = 1000; this.sheetScrimOpacity = 0; });
    this.sheetCloseTimerId = clearTimer(this.sheetCloseTimerId);
    this.sheetCloseTimerId = setTimeout((): void => {
      this.sheetCloseTimerId = -1; this.activeSheet = PlayerSheetKind.NONE; this.sheetInputFocused = false;
      this.sheetOffset = 1000; this.sheetScrimOpacity = 0; this.showOsd(true); this.restoreVideoFocus();
    }, this.motionMs(duration) + 30);
  }

  private sheetDuration(kind: PlayerSheetKind): number {
    return kind === PlayerSheetKind.MORE || kind === PlayerSheetKind.PLAYBACK || kind === PlayerSheetKind.MEDIA_INFO ||
      kind === PlayerSheetKind.BOOKMARK || kind === PlayerSheetKind.SKIP || kind === PlayerSheetKind.SHORTCUTS ||
      kind === PlayerSheetKind.CAST ?
      PlayerMotion.SHEET_LARGE_MS : PlayerMotion.SHEET_MS;
  }

  private resourceText(resource: Resource, ...args: Array<string | number>): string {
    try { return getContext(this).resourceManager.getStringSync(resource.id, ...args); } catch { return ''; }
  }

  private refreshSkipMarks(itemId: string, preservePending: boolean = false): void {
    if (!preservePending) { this.skipPendingKind = ''; this.skipPendingStartMs = -1; this.skipSeekToken++; }
    this.skipIntroShown = false; this.skipOutroShown = false; this.hideSkipPrompt(); this.hideSkipUndo();
    this.skipIntroStartMs = -1; this.skipIntroEndMs = -1; this.skipOutroStartMs = -1; this.skipOutroEndMs = -1;
    const seg: SkipSegment | undefined = itemId.length > 0 ? this.skipRepo.get(itemId) : undefined;
    if (seg !== undefined) {
      this.skipIntroStartMs = seg.introStartMs; this.skipIntroEndMs = seg.introEndMs;
      this.skipOutroStartMs = seg.outroStartMs; this.skipOutroEndMs = seg.outroEndMs;
    }
  }

  private introMarked(): boolean { return this.skipIntroStartMs >= 0 && this.skipIntroEndMs > this.skipIntroStartMs; }
  private outroMarked(): boolean { return this.skipOutroStartMs >= 0 && this.skipOutroEndMs > this.skipOutroStartMs; }

  private checkSkipPrompt(snap: PlaybackSnapshot): void {
    const pos: number = snap.positionMs;
    if (this.introMarked() && (pos < this.skipIntroStartMs || pos >= this.skipIntroEndMs)) { this.skipIntroShown = false; }
    if (this.outroMarked() && (pos < this.skipOutroStartMs || pos >= this.skipOutroEndMs)) { this.skipOutroShown = false; }
    if (this.skipPromptVisible) {
      const s = this.skipPromptKind === 'intro' ? this.skipIntroStartMs : this.skipOutroStartMs;
      const e = this.skipPromptKind === 'intro' ? this.skipIntroEndMs : this.skipOutroEndMs;
      if (pos < s || pos >= e) { this.hideSkipPrompt(); }
      return;
    }
    if (!this.skipEnabled || this.locked || this.dragging || this.pageHidden || this.activeSheet !== PlayerSheetKind.NONE) {
      this.hideSkipPrompt(); return;
    }
    if ((snap.state !== PlayerState.PLAYING && snap.state !== PlayerState.BUFFERING) || this.skipUndoVisible) { return; }
    if (this.introMarked() && !this.skipIntroShown && pos >= this.skipIntroStartMs && pos < this.skipIntroEndMs && this.showSkipPrompt('intro')) {
      this.skipIntroShown = true; return;
    }
    if (this.outroMarked() && !this.skipOutroShown && pos >= this.skipOutroStartMs && pos < this.skipOutroEndMs && this.showSkipPrompt('outro')) {
      this.skipOutroShown = true;
    }
  }

  private showSkipPrompt(kind: string): boolean {
    if (this.skipUndoVisible) { return false; }
    this.skipPromptTimerId = clearTimer(this.skipPromptTimerId);
    this.skipPromptKind = kind; this.skipPromptVisible = true;
    this.skipPromptTimerId = setTimeout((): void => {
      this.skipPromptTimerId = -1; if (!this.disposed) { this.hideSkipPrompt(); }
    }, 5000);
    return true;
  }

  private hideSkipPrompt(): void {
    this.skipPromptTimerId = clearTimer(this.skipPromptTimerId); this.skipPromptVisible = false; this.skipPromptKind = '';
  }

  private hideSkipUndo(preserveCompletion: boolean = false): void {
    if (!preserveCompletion) { this.outroCompletion = undefined; }
    this.skipUndoTimerId = clearTimer(this.skipUndoTimerId); this.skipUndoVisible = false; this.skipUndoFromMs = -1;
  }

  private dispatchOutroCompletion(outro: OutroCompletion | undefined): void {
    if (outro === undefined || this.outroCompletion !== outro || outro.undoPending) { return; }
    const c = outro.controller;
    const current: boolean = outro.token === this.skipSeekToken && c.currentItem === outro.item &&
      c.playbackIntent === outro.intent && !c.isSourceTransitioning() && outro.active();
    const completed: boolean = outro.ended && c.state === PlayerState.ENDED && c.engineState === 'completed';
    if (current && this.skipUndoTimerId >= 0 && (!outro.ended || completed)) { return; }
    this.outroCompletion = undefined;
    if (current && completed) { this.dispatchCompletion(c, outro.item); }
  }

  private skipNow(): void {
    if (this.abLoop.isActive()) { this.showToast(this.resourceText($r('app.string.player_ab_blocks_skip'))); this.hideSkipPrompt(); return; }
    const c = this.controller;
    if (c === undefined || this.pageHidden || this.disposed) { return; }
    const kind = this.skipPromptKind; const from = Math.max(0, Math.round(this.positionMs));
    const target: number = kind === 'intro' && this.introMarked() ? this.skipIntroEndMs :
      (kind === 'outro' && this.outroMarked() ? (this.durationMs > 0 ? this.durationMs : this.skipOutroEndMs) : -1);
    if (target < 0) { this.hideSkipPrompt(); return; }
    const seekTarget = clamp(target, 0, this.durationMs > 0 ? this.durationMs : target);
    const token = ++this.skipSeekToken; const itemId = this.currentItemId;
    const cancelled = (): boolean => this.disposed || this.pageHidden || token !== this.skipSeekToken || this.currentItemId !== itemId;
    const item = c.currentItem;
    const outro: OutroCompletion | undefined = kind === 'outro' && item !== undefined ?
      { controller: c, item, token, intent: c.playbackIntent, active: this.completionScope(c, item), ended: false, undoPending: false } : undefined;
    this.outroCompletion = outro;
    c.seekVerified(seekTarget, 2500, cancelled).then((ok: boolean): void => {
      if (cancelled()) { return; }
      if (!ok || this.hasError()) {
        this.showToast(this.resourceText($r('app.string.player_skip_failed'))); this.dispatchOutroCompletion(outro); return;
      }
      this.skipUndoFromMs = from; this.hideSkipPrompt();
      if (kind === 'intro') { this.skipIntroShown = false; } else { this.skipOutroShown = false; }
      this.skipUndoTimerId = clearTimer(this.skipUndoTimerId);
      this.skipUndoVisible = true;
      const tid = setTimeout((): void => {
        if (this.skipUndoTimerId !== tid) { return; }
        this.skipUndoTimerId = -1;
        if (!this.disposed) { this.hideSkipUndo(true); this.dispatchOutroCompletion(outro); }
      }, SKIP_UNDO_WINDOW_MS);
      this.skipUndoTimerId = tid;
    });
  }

  private undoSkip(): void {
    const c = this.controller; const from = this.skipUndoFromMs;
    if (c === undefined || from < 0 || this.pageHidden || this.disposed) { return; }
    const token = ++this.skipSeekToken; const outro = this.outroCompletion;
    if (outro !== undefined) { outro.token = token; outro.undoPending = true; }
    const itemId = this.currentItemId;
    const cancelled = (): boolean => this.disposed || this.pageHidden || token !== this.skipSeekToken || this.currentItemId !== itemId;
    const settle = (ok: boolean): void => {
      if (cancelled()) { return; }
      if (!ok || this.stateText === PlayerState.ENDED || this.hasError()) {
        this.showToast(this.resourceText($r('app.string.player_skip_undo_failed')));
        if (outro !== undefined) { outro.undoPending = false; this.dispatchOutroCompletion(outro); }
        return;
      }
      this.hideSkipUndo(); this.showToast(this.resourceText($r('app.string.player_skip_undone')));
    };
    (this.ended || this.stateText === PlayerState.ENDED ? c.replayVerified(from, 5000, cancelled) : c.seekVerified(from, 2500, cancelled))
      .then(settle, (): void => settle(false));
  }

  private markSkipStart(kind: string): void {
    if (this.currentItemId.length === 0) { return; }
    this.skipPendingKind = kind; this.skipPendingStartMs = Math.max(0, Math.round(this.positionMs));
    this.showToast(this.resourceText(kind === 'intro' ? $r('app.string.player_skip_intro_started') : $r('app.string.player_skip_outro_started')));
  }

  private markSkipEnd(kind: string): void {
    if (this.currentItemId.length === 0) { return; }
    if (this.skipPendingKind !== kind || this.skipPendingStartMs < 0) {
      this.showToast(this.resourceText(kind === 'intro' ? $r('app.string.player_skip_intro_start_required') : $r('app.string.player_skip_outro_start_required')));
      return;
    }
    const start = this.skipPendingStartMs; const end = Math.max(0, Math.round(this.positionMs));
    if (end < start + SKIP_MIN_DURATION_MS) {
      this.showToast(this.resourceText($r('app.string.player_skip_range_min'), String(SKIP_MIN_DURATION_MS / 1000))); return;
    }
    const res = this.skipRepo.save(this.currentItemId, kind === 'intro' ? start : this.skipIntroStartMs,
      kind === 'intro' ? end : this.skipIntroEndMs, kind === 'outro' ? start : this.skipOutroStartMs, kind === 'outro' ? end : this.skipOutroEndMs);
    if (res !== SKIP_OK) { this.showToast(this.skipSaveError(res)); return; }
    this.skipPendingKind = ''; this.skipPendingStartMs = -1; this.refreshSkipMarks(this.currentItemId);
    this.showToast(this.resourceText(kind === 'intro' ? $r('app.string.player_skip_intro_saved') : $r('app.string.player_skip_outro_saved')));
  }

  private clearSkipMarks(): void {
    if (this.currentItemId.length === 0) { return; }
    const res = this.skipRepo.clear(this.currentItemId);
    if (res !== SKIP_OK) { this.showToast(this.skipSaveError(res)); return; }
    this.refreshSkipMarks(this.currentItemId); this.showToast(this.resourceText($r('app.string.player_skip_cleared')));
  }

  private toggleSkipEnabled(): void {
    this.skipEnabled = !this.skipEnabled; this.settingsRepo.setSkipSegmentsEnabled(this.skipEnabled);
    if (!this.skipEnabled) { this.hideSkipPrompt(); this.hideSkipUndo(); }
    this.showToast(this.resourceText(this.skipEnabled ? $r('app.string.player_skip_enabled') : $r('app.string.player_skip_disabled')));
  }

  private skipSaveError(r: string): string {
    return this.resourceText(r === SKIP_LOAD ? $r('app.string.player_skip_save_load_failed') :
      (r === SKIP_INVALID ? $r('app.string.player_skip_save_invalid') :
        (r === SKIP_LIMIT ? $r('app.string.player_skip_save_limit') : $r('app.string.player_skip_save_failed'))));
  }

  private skipStatusText(): string {
    if (this.skipRepo.hasLoadFailure()) { return this.resourceText($r('app.string.player_skip_status_load_failed')); }
    const iPart: string = this.introMarked() ?
      this.resourceText($r('app.string.player_skip_intro_range'), formatTime(this.skipIntroStartMs), formatTime(this.skipIntroEndMs)) :
      (this.skipPendingKind === 'intro' && this.skipPendingStartMs >= 0 ?
        this.resourceText($r('app.string.player_skip_intro_pending'), formatTime(this.skipPendingStartMs)) :
        this.resourceText($r('app.string.player_skip_intro_unset')));
    const oPart: string = this.outroMarked() ?
      this.resourceText($r('app.string.player_skip_outro_range'), formatTime(this.skipOutroStartMs), formatTime(this.skipOutroEndMs)) :
      (this.skipPendingKind === 'outro' && this.skipPendingStartMs >= 0 ?
        this.resourceText($r('app.string.player_skip_outro_pending'), formatTime(this.skipPendingStartMs)) :
        this.resourceText($r('app.string.player_skip_outro_unset')));
    return iPart + ' · ' + oPart;
  }

  private openSkipSheet(): void { this.refreshSkipMarks(this.currentItemId, true); this.openSheet(PlayerSheetKind.SKIP); }
  private openBookmarkSheet(): void { this.bookmarkNote = ''; this.refreshBookmarks(); this.openSheet(PlayerSheetKind.BOOKMARK); }
  private refreshBookmarks(): void {
    this.bookmarkList = this.bookmarks.list(this.currentItemId);
    this.bookmarkLoadFailed = this.bookmarks.hasLoadFailure();
  }

  private addBookmark(): void {
    if (this.currentItemId.length === 0 || this.bookmarkBusy) { return; }
    const res = this.bookmarks.add(this.currentItemId, Math.max(0, Math.round(this.positionMs)), this.bookmarkNote);
    if (res !== BOOKMARK_OK) {
      this.showToast(this.resourceText(res === BOOKMARK_LIMIT ? $r('app.string.bookmark_limit') :
        (res === BOOKMARK_LOAD ? $r('app.string.bookmark_load_failed') : $r('app.string.bookmark_save_failed'))));
      return;
    }
    this.bookmarkNote = ''; this.refreshBookmarks(); this.playHaptic(PlayerHapticCue.BOOKMARK);
    this.showToast(this.resourceText($r('app.string.bookmark_added')));
  }

  private deleteBookmark(entry: BookmarkEntry): void {
    AlertDialog.show({
      title: $r('app.string.bookmark_delete_title'), message: $r('app.string.bookmark_delete_body'),
      primaryButton: { value: $r('app.string.action_cancel'), action: (): void => {} },
      secondaryButton: {
        value: $r('app.string.bookmark_delete'), fontColor: PlayerColors.DANGER,
        action: (): void => {
          const res = this.bookmarks.remove(entry.id, entry.itemId);
          if (res === BOOKMARK_OK) { this.refreshBookmarks(); this.showToast(this.resourceText($r('app.string.bookmark_deleted'))); }
          else { this.showToast(this.resourceText(res === BOOKMARK_LOAD ? $r('app.string.bookmark_load_failed') : $r('app.string.bookmark_save_failed'))); }
        }
      }
    });
  }

  private jumpBookmark(entry: BookmarkEntry): void {
    if (entry.itemId !== this.currentItemId) { return; }
    this.seekTo(entry.timeMs, 'bookmark').then((ok: boolean): void => {
      if (ok) {
        if (this.activeSheet === PlayerSheetKind.BOOKMARK) { this.closeSheet(); }
        this.showToast(this.resourceText($r('app.string.bookmark_jump')) + ' ' + formatTime(this.positionMs));
      }
    });
  }

  private async exportBookmarks(): Promise<void> {
    if (this.bookmarkBusy || this.currentItemId.length === 0 || this.context === undefined) { return; }
    if (this.bookmarkLoadFailed || this.bookmarks.hasLoadFailure()) { this.showToast(this.resourceText($r('app.string.bookmark_load_failed'))); return; }
    if (this.bookmarks.list(this.currentItemId).length === 0) { this.showToast(this.resourceText($r('app.string.bookmark_empty'))); return; }
    this.bookmarkBusy = true;
    try {
      const text = this.bookmarks.exportJson(this.currentItemId);
      if (text === undefined) { this.showToast(this.resourceText($r('app.string.bookmark_load_failed'))); return; }
      const opts = new picker.DocumentSaveOptions();
      opts.newFileNames = ['HyPlayer-bookmarks.json']; opts.fileSuffixChoices = ['JSON|.json'];
      const uris = await new picker.DocumentViewPicker(this.context).save(opts);
      if (uris.length === 0) { return; }
      let file: fs.File | undefined = undefined;
      try {
        file = await fs.open(uris[0], fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
        const enc = new util.TextEncoder().encodeInto(text);
        if (fs.writeSync(file.fd, enc.buffer.slice(enc.byteOffset, enc.byteOffset + enc.byteLength)) !== enc.byteLength) { throw new Error('short write'); }
        fs.fsyncSync(file.fd);
      } finally { if (file !== undefined) { await fs.close(file); } }
      this.showToast(this.resourceText($r('app.string.bookmark_export_done')));
    } catch { this.showToast(this.resourceText($r('app.string.bookmark_export_failed'))); }
    finally { this.bookmarkBusy = false; }
  }

  private openSheetTitle(): ResourceStr {
    switch (this.activeSheet) {
      case PlayerSheetKind.SPEED: return $r('app.string.player_sheet_speed_title');
      case PlayerSheetKind.AUDIO: return $r('app.string.player_sheet_audio_title');
      case PlayerSheetKind.SUBTITLE: return $r('app.string.subtitle_settings');
      case PlayerSheetKind.RATIO: return $r('app.string.player_sheet_ratio_title');
      case PlayerSheetKind.PLAYBACK: return $r('app.string.more_playback_settings');
      case PlayerSheetKind.MEDIA_INFO: return $r('app.string.more_media_info');
      case PlayerSheetKind.BOOKMARK: return $r('app.string.bookmark_title');
      case PlayerSheetKind.SKIP: return $r('app.string.skip_title');
      case PlayerSheetKind.SHORTCUTS: return $r('app.string.shortcuts_title');
      case PlayerSheetKind.CAST: return '投屏';
      default: return $r('app.string.player_sheet_more_title');
    }
  }

  private buildCastMediaInput(): CastMediaInput | undefined {
    const item: MediaItem | undefined = this.controller?.currentItem;
    if (item === undefined) { return undefined; }
    const input: CastMediaInput = new CastMediaInput();
    input.itemId = item.id;
    input.title = item.title.length > 0 ? item.title : this.titleText;
    input.fileName = item.spec.fileName.length > 0 ? item.spec.fileName : input.title;
    input.durationMs = this.durationMs > 0 ? this.durationMs : 0;
    input.positionMs = this.positionMs > 0 ? this.positionMs : 0;
    input.isLive = this.livePlayback;
    input.isAudio = this.videoWidthPx <= 0 && this.videoHeightPx <= 0 &&
      /\.(mp3|flac|m4a|aac|wav|ogg|opus)$/i.test(input.fileName);
    if (item.spec.kind === MediaKind.URL) {
      input.url = item.spec.url;
      input.hasAuthHeaders = item.spec.headers !== undefined && Object.keys(item.spec.headers).length > 0;
    } else if (item.spec.kind === MediaKind.FD) {
      const opened: OpenedPlaybackItem | undefined = this.libraryOpened;
      input.path = opened !== undefined && opened.path.length > 0 ? opened.path : '';
      input.fd = item.spec.fd >= 0 ? item.spec.fd : (opened !== undefined ? opened.file.fd : -1);
      input.offset = item.spec.offset;
      input.size = item.spec.length > 0 ? item.spec.length : (opened !== undefined ? opened.size : 0);
    }
    return input;
  }

  private applyCastStatus(st: CastStatusSnapshot): void {
    this.castActive = st.active;
    this.castConnecting = st.connecting;
    this.castDeviceName = st.deviceName;
    this.castDeviceDetail = st.deviceDetail;
    this.castRemotePlaying = st.remotePlaying;
    this.castRemotePositionMs = st.remotePositionMs;
    this.castRemoteDurationMs = st.remoteDurationMs;
    this.castScanningDlna = st.scanningDlna;
    this.castDlnaDevices = st.dlnaDevices;
    this.castShareUrl = st.shareUrl;
    this.castErrorText = st.errorText;
  }

  private handleCastEnded(resumePositionMs: number, message: string): void {
    if (resumePositionMs > 0 && !this.livePlayback && this.durationMs > 0) {
      this.seekTo(clamp(resumePositionMs, 0, this.durationMs), 'cast-return');
    }
    if (message.length > 0) { this.showToast(message); }
  }

  private copyCastShareUrl(): void {
    const svc: CastService | undefined = this.castService;
    if (svc === undefined) { return; }
    svc.generateShareUrl().then((uri: string): void => {
      pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, uri)).then((): void => {
        this.showToast('已复制局域网播放链接');
      }).catch((): void => { this.showToast('复制链接失败'); });
    }).catch((err: Error): void => {
      this.castErrorText = err.message;
      this.showToast(err.message);
    });
  }

  private togglePlayPause(): void {
    this.cancelCompletion(true);
    const c = this.controller;
    if (c === undefined || this.hasError()) { return; }
    this.showOsd(true);
    if (!c.isSourceTransitioning() && (this.playing || this.ended || this.stateText === PlayerState.READY || this.stateText === PlayerState.PAUSED)) {
      this.playConfirmation(PlayerHapticCue.CONFIRM);
    }
    c.togglePlayPause().catch((): void => { this.showToast('播放控制失败'); });
  }

  private applyPosition(snap: PlaybackSnapshot): void {
    if (this.dragging) { return; }
    this.positionMs = snap.positionMs;
    this.shownPositionMs = this.seekHoldMs >= 0 && snap.state !== PlayerState.ERROR && snap.state !== PlayerState.IDLE ?
      this.seekHoldMs : snap.displayPositionMs;
    this.sliderValue = this.durationMs > 0 ? clamp(this.shownPositionMs, 0, this.sliderMax) : 0;
  }

  private async seekTo(targetMs: number, _reason: string): Promise<boolean> {
    const c = this.controller;
    if (c === undefined || this.disposed || this.livePlayback) { return false; }
    const target: number = clamp(targetMs, 0, this.durationMs > 0 ? this.durationMs : targetMs);
    const itemId = this.currentItemId; const req = ++this.seekRequestSeq; const drag = this.dragEpoch;
    this.seekInFlight = true; this.seekHoldMs = target;
    this.applyPosition(c.snapshot()); this.pgsPresenter.suspend();
    // A newer seek or a new drag supersedes this one: it is skipped if not sent yet and never reports failure.
    const cancelled = (): boolean => this.disposed || this.controller !== c || this.currentItemId !== itemId ||
      req !== this.seekRequestSeq || drag !== this.dragEpoch;
    let ok: boolean = false;
    try { ok = await c.seek(target, cancelled); } catch {}
    if (req === this.seekRequestSeq) { this.seekInFlight = false; this.seekHoldMs = -1; }
    if (cancelled()) { return false; }
    this.applyPosition(c.snapshot()); this.refreshPgsSubtitle(this.positionMs);
    if (!ok) { this.showToast('定位失败'); }
    return ok;
  }

  private changeSpeed(rate: number): void {
    if (this.controller === undefined) { return; }
    this.pendingDefaultSpeed = 0; this.speedValue = rate;
    this.controller.setSpeed(rate).catch((): void => { this.showToast('倍速设置失败'); });
  }

  private selectAudioTrack(track: TrackInfo): void {
    if (this.controller === undefined) { return; }
    if (this.stateText === PlayerState.ENDED) {
      this.showToast(this.livePlayback ? this.resourceText($r('app.string.player_live_reconnect_before_track')) : '请先重播再切换音轨');
      return;
    }
    this.controller.selectTrack(track.index).then((): void => { this.showToast('已切换音轨'); })
      .catch((): void => { this.showToast('音轨切换失败'); });
  }

  private async retry(action: PlaybackRetryAction): Promise<void> {
    const c = action.controller;
    if (this.retryAction !== action || this.retrying || this.launchError.length > 0 || this.locked ||
      !this.playerInputActive() || this.controller !== c || c.currentItem !== action.item ||
      PrivacyLockService.instance().foregroundSession() < 0 ||
      (action.item.spec.kind === MediaKind.URL && !PrivacyConsentService.instance().allowsNetwork())) { return; }
    const routeActive = (): boolean => {
      try { return this.playerInputActive() && !this.locked && this.currentPlayerRouteIndex(this.getUIContext().getRouter()) > 0; }
      catch { return false; }
    };
    const snap = c.snapshot(); const err = this.effectivePlaybackError(snap);
    if (!routeActive() || snap.state !== PlayerState.ERROR || err !== action.error ||
      err?.category !== ErrorCategory.RETRY || !err.retryable) { return; }
    this.cancelCompletion(true); this.retrying = true;
    try {
      this.concreteError = undefined; this.firstFrame = false; this.playbackClockAdvanced = false;
      await this.retrySingleItem(action, routeActive);
    } catch {
      if (this.controller === c && this.playerInputActive()) { this.showToast(this.resourceText($r('app.string.player_error_retry_failed'))); }
    } finally { this.retrying = false; }
  }

  private async retrySingleItem(action: PlaybackRetryAction, routeActive: () => boolean): Promise<void> {
    const c = action.controller; const owner = this.owner; const opened = this.libraryOpened;
    const repo = LibraryRepository.instance();
    if (!this.inlineSurfaceUnavailable || owner === undefined || !owner.inline || opened === undefined ||
      opened.mediaItem !== action.item || action.item.spec.kind !== MediaKind.FD ||
      repo.peekEntry(action.item.id)?.mediaType !== MediaType.VIDEO) { await c.retry(); return; }
    const lock = PrivacyLockService.instance(); const session = lock.foregroundSession();
    const current = (): boolean => {
      if (!this.inlineSurfaceUnavailable || this.privacyLocked || this.privatePlaybackHidden || session < 0 ||
        lock.foregroundSession() !== session || this.owner !== owner || this.admission?.isCurrent(owner) !== true ||
        this.controller !== c || c.currentItem !== action.item || this.libraryOpened !== opened) { return false; }
      const entry = repo.peekEntry(action.item.id);
      return entry !== undefined && entry.mediaType === MediaType.VIDEO && !entry.missing && entry.sandboxPath === opened.path;
    };
    const restoreSurface = (event: PlayerEvent): void => {
      const snap = event.snapshot;
      if (event.kind !== PlayerEventKind.STATE || snap.state !== PlayerState.PREPARING || snap.avState !== 'idle' ||
        snap.sourceLabel !== MediaKind.FD || snap.itemId !== action.item.id || !c.isSourceTransitioning()) { return; }
      this.retrySurfaceOnOpen = undefined;
      const pool = this.pool;
      if (pool === undefined || !routeActive() || !current()) { return; }
      const id = this.surfaceController.getXComponentSurfaceId();
      if (id.length > 0 && this.attachCreatedSurface(pool, id)) {
        const lease = pool.getRootLease();
        if (lease !== undefined) { this.waitForRetrySurface(c, lease, current); }
      }
    };
    try {
      await c.openItem(action.item, c.retryPositionMs(), (): boolean => {
        if (this.retryAction !== action || !routeActive() || !current()) { return false; }
        this.retrySurfaceOnBound = undefined; this.retrySurfaceOnOpen = restoreSurface; return true;
      });
    } finally { if (this.retrySurfaceOnOpen === restoreSurface) { this.retrySurfaceOnOpen = undefined; } }
  }

  private waitForRetrySurface(controller: PlayerController, lease: SurfaceLease, current: () => boolean): void {
    const binding = lease.binding();
    this.retrySurfaceOnBound = (event: PlayerEvent): void => {
      if (event.kind !== PlayerEventKind.SURFACE && event.kind !== PlayerEventKind.STATE) { return; }
      if (!current() || this.currentLease() !== lease || lease.epoch !== binding.epoch || lease.surfaceId !== binding.surfaceId) {
        this.retrySurfaceOnBound = undefined; return;
      }
      const snap = event.snapshot;
      if (snap.itemId !== controller.currentItem?.id || snap.sourceLabel !== MediaKind.FD) { return; }
      if (event.kind === PlayerEventKind.STATE) {
        if (snap.state === PlayerState.READY || snap.state === PlayerState.ERROR ||
          (snap.state === PlayerState.PREPARING && snap.avState === 'idle')) { this.retrySurfaceOnBound = undefined; }
        return;
      }
      if (controller.isSourceTransitioning() || !snap.surfaceBound ||
        snap.surfaceLeaseId !== binding.leaseId || snap.surfaceEpoch !== binding.epoch) { return; }
      const applied = controller.snapshot();
      if (applied.surfaceBound && applied.surfaceLeaseId === binding.leaseId && applied.surfaceEpoch === binding.epoch) {
        this.retrySurfaceOnBound = undefined; this.inlineSurfaceUnavailable = false;
      }
    };
  }

  private prepareSourceSwitch(item: MediaItem): void {
    this.completionCancelled = false; this.closePreviewSource(); this.closeSheet(true); this.locked = false;
    this.endLongPressSpeed('source-switch'); this.clearAb(true); this.mediaInfoRows = [];
    this.refreshFrameInfo(); this.resetZoom(false);
    this.errorText = ''; this.errorDetail = ''; this.concreteError = undefined; this.retryAction = undefined;
    this.ended = false; this.firstFrame = false; this.playbackClockAdvanced = false; this.bufferingUi = false;
    this.pendingDefaultSpeed = 0; this.tracks = []; this.seekHoldMs = -1;
    this.positionMs = 0; this.shownPositionMs = 0; this.sliderValue = 0; this.durationMs = -1;
    this.livePlayback = item.spec.isLive(); this.sliderMax = 1; this.speedValue = 1;
    this.titleText = item.title; this.currentItemId = item.id;
    this.refreshSkipMarks(item.id); this.startChapterLoadForItem(item);
    this.applyVideoFit(this.savedVideoFit(item.id), false); this.bindSubtitleFile(item.id); this.showOsd(true);
  }

  private toggleOrientation(): void {
    if (this.inlineMini || (this.win !== undefined && this.usesDesktopWindow(this.win))) { return; }
    const wantLandscape: boolean = !this.isLandscape;
    this.hideOsd(true); this.showToast(wantLandscape ? '正在切换横屏…' : '正在切换竖屏…');
    setTimeout((): void => { if (!this.disposed) { this.applyOrientation(wantLandscape); } }, 100);
    setTimeout((): void => { if (!this.disposed) { this.showOsd(true); } }, 420);
  }

  private async captureScreenshot(): Promise<void> {
    if (this.screenshotBusy || this.disposed) { return; }
    const surfaceId = this.surfaceController.getXComponentSurfaceId();
    if (surfaceId.length === 0 || this.surfaceId.length === 0) { this.showToast(this.resourceText($r('app.string.screenshot_not_ready'))); return; }
    if (this.context === undefined) { this.showToast(this.resourceText($r('app.string.screenshot_failed'))); return; }
    this.screenshotBusy = true; this.closeSheet();
    try {
      const res = await ScreenshotService.captureToFile(this.context, surfaceId, (): boolean => this.disposed || this.pageHidden);
      if (this.disposed || this.pageHidden) { return; }
      this.showToast(this.resourceText(res === ScreenshotResult.SAVED ? $r('app.string.screenshot_saved') :
        (res === ScreenshotResult.CANCELLED ? $r('app.string.screenshot_cancelled') :
          (res === ScreenshotResult.NOT_READY ? $r('app.string.screenshot_not_ready') : $r('app.string.screenshot_failed')))));
    } finally { if (!this.disposed) { this.screenshotBusy = false; } }
  }

  private scheduleDragPreview(targetMs: number): void {
    if (!this.dragging || this.locked || this.pageHidden || this.disposed) { return; }
    this.previewVisible = true; this.previewTimeMs = Math.max(0, Math.round(targetMs));
    if (this.hudVisible) {
      this.cancelHudHide(); this.hudVisible = false; this.hudOpacity = 0; this.hudKind = PlayerHudKind.NONE; this.scheduleOsdHide();
    }
    this.previewTimer = clearTimer(this.previewTimer);
    const token = ++this.previewToken;
    this.previewTimer = setTimeout((): void => { this.previewTimer = -1; this.requestDragPreview(targetMs, token); }, 150);
  }

  private requestDragPreview(targetMs: number, token: number): void {
    if (!this.dragging || this.locked || this.pageHidden || this.disposed || token !== this.previewToken) { return; }
    const opened = this.libraryOpened;
    if (opened === undefined || opened.path.length === 0) { this.previewFailed = true; return; }
    const service = this.previewService ?? (this.previewService = new FramePreviewService());
    if (service.isReady()) {
      service.request(targetMs, token, (f: image.PixelMap | undefined, at: number, t: number): boolean => this.onPreviewFrame(f, at, t));
      return;
    }
    service.open(opened.path).then((ok: boolean): void => {
      if (!ok) { if (token === this.previewToken) { this.previewFailed = true; } return; }
      if (this.dragging && !this.pageHidden && !this.disposed) {
        // Request directly without a second 150ms debounce sleep.
        this.requestDragPreview(this.dragPreviewMs, ++this.previewToken);
      }
    }).catch((): void => { if (token === this.previewToken) { this.previewFailed = true; } });
  }

  private onPreviewFrame(frame: image.PixelMap | undefined, atMs: number, token: number): boolean {
    if (this.disposed || this.pageHidden || !this.dragging || token !== this.previewToken) { return false; }
    this.previewTimeMs = Math.max(0, Math.round(atMs));
    if (frame === undefined) { this.previewFailed = true; return false; }
    this.previewPixelMap = frame; this.previewFailed = false; this.previewVisible = true; return true;
  }

  private hideDragPreview(): void {
    this.previewToken++; this.previewTimer = clearTimer(this.previewTimer);
    this.previewVisible = false; this.previewFailed = false; this.previewPixelMap = undefined;
  }

  private closePreviewSource(): void {
    if (this.sliderSeekItem === undefined) { this.hideDragPreview(); } else { this.cancelSliderSeek(); }
    const s = this.previewService; this.previewService = undefined; s?.release();
  }

  private setLocked(locked: boolean): void {
    const changed = this.locked !== locked;
    if (locked) {
      this.cancelSliderSeek(); this.hideDragPreview(); this.skipSeekToken++;
      this.hideSkipPrompt(); this.hideSkipUndo(); this.endLongPressSpeed('lock'); this.closeSheet();
      this.cancelHudHide(); this.hudVisible = false; this.hudOpacity = 0;
      this.cancelOsdHide(); this.osdInteractive = false; this.osdOpacity = 0; this.osdOffset = 4; this.osdHideFinish = undefined;
      this.locked = true;
      setTimeout((): void => { if (this.locked) { this.focusPlayerNode(UNLOCK_FOCUS_ID); } }, 30);
      this.showToast('播放器已锁定 · 点锁图标解锁');
    } else {
      this.locked = false; this.showOsd(true); this.restoreVideoFocus(); this.showToast('已解锁');
    }
    this.recomputeSubtitleLayout();
    if (changed) { this.playConfirmation(PlayerHapticCue.LOCK); }
  }

  private setOneHand(enabled: boolean): void {
    if (!this.isCompactPortrait) { this.showToast('仅手机竖屏支持单手模式'); return; }
    animateTo({ duration: this.motionMs(PlayerMotion.SHEET_MS), curve: curves.cubicBezierCurve(0.2, 0, 0, 1) },
      (): void => { this.oneHandMode = enabled; });
  }

  private resetZoom(animated: boolean): void {
    if (!animated || this.motionMs(10) === 0) { this.videoScale = 1; this.videoTranslateX = 0; this.videoTranslateY = 0; return; }
    animateTo({ curve: curves.springMotion(0.35, 0.86, 0) }, (): void => {
      this.videoScale = 1; this.videoTranslateX = 0; this.videoTranslateY = 0;
    });
  }

  private goBack(navigation: Router = this.getUIContext().getRouter()): void {
    this.controller?.saveProgress();
    if (this.owner?.inline === true) { if (!this.handleBackPress()) { this.onInlineBack(); } return; }
    navigation.back();
  }

  private playerInputActive(): boolean { return !this.disposed && !this.pageHidden && this.windowVisible && this.windowFocused; }
  private confirmationSoundEnabled(): boolean { return this.playerInputActive() && this.settingsRepo.settings.playbackSoundsEnabled; }
  private updateConfirmationSound(): void {
    this.confirmationSound.setActiveResources(this.confirmationSoundEnabled() ? this.context?.resourceManager : undefined);
  }

  private playConfirmation(cue: PlayerHapticCue): void {
    this.playHaptic(cue);
    if (!this.confirmationSoundEnabled()) { return; }
    const itemId = this.currentItemId;
    this.confirmationSound.play((): number => this.confirmationSoundEnabled() && this.currentItemId === itemId ? this.appVolume : 0);
  }

  private playHaptic(cue: PlayerHapticCue): void {
    if (!this.playerInputActive() || !this.settingsRepo.settings.playbackHapticsEnabled) { return; }
    const itemId = this.currentItemId;
    PlayerHaptics.instance().play(cue, (): boolean => {
      if (!this.playerInputActive() || !this.settingsRepo.settings.playbackHapticsEnabled || this.currentItemId !== itemId) { return false; }
      return (cue !== PlayerHapticCue.SEEK && cue !== PlayerHapticCue.BOUNDARY) ||
        (!this.locked && this.activeSheet === PlayerSheetKind.NONE && !this.prefersReducedMotion());
    }, (): void => {
      this.settingsRepo.setPlaybackHapticsEnabled(false);
      if (this.playerInputActive()) { this.showToast(this.resourceText($r('app.string.playback_haptics_permission_denied'))); }
    });
  }

  private beginSeekHaptics(posMs: number): void { this.seekHapticAnchorMs = posMs; this.seekHapticPulses = 0; }
  private previewSeekHaptic(posMs: number): void {
    if (!Number.isFinite(posMs) || this.seekHapticAnchorMs < 0 || this.seekHapticPulses >= SEEK_HAPTIC_MAX_PULSES ||
      Math.abs(posMs - this.seekHapticAnchorMs) < SEEK_HAPTIC_STEP_MS) { return; }
    this.seekHapticAnchorMs = posMs; this.seekHapticPulses++; this.playHaptic(PlayerHapticCue.SEEK);
  }
  private playBoundaryHaptic(prev: number, next: number): void {
    if (!this.boundaryHapticDone && prev !== next && (next === 0 || next === 1)) {
      this.boundaryHapticDone = true; this.playHaptic(PlayerHapticCue.BOUNDARY);
    }
  }

  private focusPlayerNode(id: string): void {
    if (this.playerInputActive()) { try { this.getUIContext().getFocusController().requestFocus(id); } catch {} }
  }
  private restoreVideoFocus(): void {
    setTimeout((): void => {
      if (!this.locked && !this.hasError() && this.activeSheet === PlayerSheetKind.NONE) { this.focusPlayerNode(VIDEO_FOCUS_ID); }
    }, 30);
  }
  private activatePlayerFocus(): void {
    const focus = this.getUIContext().getFocusController();
    if (!focus.isActive()) { focus.activate(true); }
  }

  private onSheetCloseKey(event: KeyEvent): boolean {
    const key = event.keyCode;
    if (key !== KeyCode.KEYCODE_ENTER && key !== KeyCode.KEYCODE_NUMPAD_ENTER && key !== KeyCode.KEYCODE_SPACE) { return false; }
    const id = `${event.deviceId}:${key}`;
    if (event.type !== KeyType.Down) {
      const pressed = this.sheetCloseKeys.delete(id); const handled = this.shortcutKeys.release(event.deviceId, key);
      if (pressed && handled && event.type === KeyType.Up && this.sheetOpen && this.playerInputActive()) { this.closeSheet(); }
      return handled || pressed;
    }
    if (!this.sheetOpen || !this.playerInputActive() || event.metaKey !== 0 ||
      event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Alt']) || event.getModifierKeyState?.(['Shift'])) { return false; }
    if (this.shortcutKeys.press(event.deviceId, key, PlayerShortcutKind.BACK, this.uptimeMs())) { this.sheetCloseKeys.add(id); }
    return true;
  }

  private onPlayerKey(event: KeyEvent, videoFocused: boolean): boolean {
    const key = event.keyCode;
    if (event.type !== KeyType.Down) { return this.shortcutKeys.release(event.deviceId, key); }
    this.cancelCompletion(true);
    if (!this.playerInputActive() || this.sheetInputFocused) { return false; }
    if (!this.shortcutDeviceSeen && (event.keySource === KeySource.Keyboard || event.keySource === KeySource.JOYSTICK)) { this.shortcutDeviceSeen = true; }
    if (event.metaKey !== 0 || event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Alt'])) { return false; }
    const shift = event.getModifierKeyState?.(['Shift']) === true;
    const joystick = event.keySource === KeySource.JOYSTICK;
    const shortcut = playerShortcutForKey(key, shift, videoFocused, joystick);
    if (shortcut === undefined) {
      const dpad = joystick && (key === KeyCode.KEYCODE_DPAD_UP || key === KeyCode.KEYCODE_DPAD_DOWN ||
        key === KeyCode.KEYCODE_DPAD_LEFT || key === KeyCode.KEYCODE_DPAD_RIGHT);
      if (dpad) { this.activatePlayerFocus(); }
      if ((key === KeyCode.KEYCODE_TAB || dpad) && !this.osdInteractive && !this.locked && !this.hasError() &&
        this.activeSheet === PlayerSheetKind.NONE) { this.showOsd(true); }
      return false;
    }
    if (shortcut.kind !== PlayerShortcutKind.BACK && (this.activeSheet !== PlayerSheetKind.NONE ||
      (this.locked && shortcut.kind !== PlayerShortcutKind.LOCK) || (this.hasError() && shortcut.kind !== PlayerShortcutKind.FULLSCREEN))) { return false; }
    if (this.shortcutKeys.press(event.deviceId, key, shortcut.kind, this.uptimeMs())) {
      this.activatePlayerFocus(); this.performPlayerShortcut(shortcut);
    }
    return true;
  }

  private performPlayerShortcut(shortcut: PlayerShortcut): void {
    if (shortcut.kind === PlayerShortcutKind.BACK) { if (!this.handleBackPress()) { this.shortcutFullscreen(true); } return; }
    if (shortcut.kind === PlayerShortcutKind.LOCK) { this.setLocked(!this.locked); return; }
    if (this.osdInteractive) { this.scheduleOsdHide(); } else { this.showOsd(true); }
    if (shortcut.kind === PlayerShortcutKind.FULLSCREEN) { this.shortcutFullscreen(false); return; }
    if (this.controller === undefined || this.controller.isSourceTransitioning()) { return; }
    switch (shortcut.kind) {
      case PlayerShortcutKind.PLAY_PAUSE: this.togglePlayPause(); break;
      case PlayerShortcutKind.SEEK: this.seekByShortcut(shortcut.value); break;
      case PlayerShortcutKind.VOLUME: this.volumeByShortcut(shortcut.value); break;
      case PlayerShortcutKind.MUTE: this.toggleShortcutMute(); break;
      case PlayerShortcutKind.FRAME: if (!this.dragging && !this.seekInFlight && !this.abSeekInFlight) { this.frameStep(shortcut.value); } break;
      case PlayerShortcutKind.SPEED: this.speedByShortcut(shortcut.value); break;
    }
  }

  private seekByShortcut(deltaMs: number): void {
    if (this.durationMs <= 0 || this.dragging || this.seekInFlight || this.abSeekInFlight || this.stateText === PlayerState.SEEKING) { return; }
    const target = clamp(this.positionMs + deltaMs, 0, this.durationMs);
    if (target !== this.positionMs) { this.seekTo(target, 'shortcut'); }
  }

  private setAppVolumeValue(gain: number): void { this.appVolume = gain; if (gain > 0) { this.volumeBeforeMute = gain; } }

  private volumeByShortcut(delta: number): void {
    if (this.sleepExpiring || this.gestureAxis === GestureAxis.VERTICAL) { return; }
    const gain = clamp(Math.round((this.appVolume + delta) * 100) / 100, 0, 1);
    if (gain !== this.appVolume) { this.setAppVolumeValue(gain); PlaybackSessionService.getInstance().notifyUserVolume(gain); }
    this.showHud(PlayerHudKind.VOLUME, this.resourceText($r('app.string.shortcuts_app_volume')), formatPercent(gain), '', gain);
    this.hideHud(PlayerTiming.HUD_LINGER_MS);
  }

  private toggleShortcutMute(): void {
    if (this.sleepExpiring || this.gestureAxis === GestureAxis.VERTICAL) { return; }
    const muted = this.appVolume > 0;
    this.setAppVolumeValue(muted ? 0 : this.volumeBeforeMute);
    PlaybackSessionService.getInstance().notifyUserVolume(this.appVolume);
    this.showToast(this.resourceText(muted ? $r('app.string.shortcuts_muted') : $r('app.string.shortcuts_unmuted')));
  }

  private speedByShortcut(direction: number): void {
    if (this.longPressActive) { return; }
    let next = this.speedValue;
    for (const rate of PlayerSpeedPresets.VALUES) {
      if (direction > 0 && rate > this.speedValue + 0.001) { next = rate; break; }
      if (direction < 0 && rate < this.speedValue - 0.001) { next = rate; }
    }
    if (next !== this.speedValue) { this.changeSpeed(next); }
  }

  private async shortcutFullscreen(exitOnly: boolean): Promise<void> {
    if (this.fullscreenPending) { return; }
    const win = this.win;
    if (win === undefined) { if (exitOnly) { this.goBack(); } return; }
    this.fullscreenPending = true;
    try {
      if (this.usesDesktopWindow(win)) {
        const mode = win.getWindowStatus();
        if (mode === window.WindowStatusType.FULL_SCREEN) {
          await this.exitDesktopFullscreen(win, this.desktopRestoreMode); this.desktopRestoreMode = undefined;
        } else if (exitOnly) { this.goBack(); }
        else if (mode !== window.WindowStatusType.FLOATING && mode !== window.WindowStatusType.MAXIMIZE) {
          this.showToast(this.resourceText(mode === window.WindowStatusType.SPLIT_SCREEN ?
            $r('app.string.shortcuts_fullscreen_split') : $r('app.string.shortcuts_fullscreen_failed')));
        } else {
          await win.maximize(window.MaximizePresentation.ENTER_IMMERSIVE);
          if (this.disposed) { await this.exitDesktopFullscreen(win, mode); } else { this.desktopRestoreMode = mode; }
        }
      } else if (!this.playerImmersive && exitOnly) { this.goBack(); }
      else { const en = !this.playerImmersive; await this.setImmersiveLayout(win, en); this.playerImmersive = en; }
    } catch {
      if (this.playerInputActive()) { this.showToast(this.resourceText($r('app.string.shortcuts_fullscreen_failed'))); }
    } finally {
      this.fullscreenPending = false;
      if (this.disposed && this.desktopRestoreMode !== undefined) { this.restorePlayerWindow(win); }
      if (this.inlineMini && this.win === win && this.owner !== undefined && this.admission?.isCurrent(this.owner) === true) {
        this.onInlineMiniChanged();
      }
    }
  }

  private fingerX(e: GestureEvent): number { return e.fingerList !== undefined && e.fingerList.length > 0 ? e.fingerList[0].localX : this.viewWidthVp / 2; }
  private fingerY(e: GestureEvent): number { return e.fingerList !== undefined && e.fingerList.length > 0 ? e.fingerList[0].localY : this.viewHeightVp / 2; }

  private onVideoSingleTap(): void {
    if (!this.locked && !this.hasError()) { this.focusPlayerNode(VIDEO_FOCUS_ID); this.toggleOsd(); }
  }
  private onVideoDoubleTap(): void {
    if (!this.locked && !this.hasError()) { this.focusPlayerNode(VIDEO_FOCUS_ID); this.showOsd(true); this.togglePlayPause(); }
  }

  private onLongPressStart(): void {
    if (this.locked || this.hasError() || this.activeSheet !== PlayerSheetKind.NONE) { return; }
    if (!this.playing || this.longPressActive) { if (!this.playing) { this.showToast('播放中长按可临时加速'); } return; }
    this.longPressActive = true; this.speedBeforeLongPress = this.speedValue > 0 ? this.speedValue : 1;
    this.changeSpeed(PlayerTiming.LONG_PRESS_SPEED); this.hideOsd(true);
    this.longPressTimerId = setTimeout((): void => { this.longPressTimerId = -1; this.endLongPressSpeed('safety-timeout'); }, PlayerTiming.LONG_PRESS_SAFETY_MS);
  }

  private endLongPressSpeed(_reason: string): void {
    if (!this.longPressActive) { return; }
    this.longPressActive = false; this.longPressTimerId = clearTimer(this.longPressTimerId);
    this.changeSpeed(this.speedBeforeLongPress);
  }

  private onPanStart(event: GestureEvent): void {
    this.panIgnored = false; this.gestureAxis = GestureAxis.NONE;
    this.panStartX = this.fingerX(event); this.panStartY = this.fingerY(event);
    this.panStartTimeMs = this.panEventTimeMs(event);
    this.panStartPositionMs = this.seekHoldMs >= 0 ? this.seekHoldMs : this.positionMs;
    this.beginSeekHaptics(this.panStartPositionMs); this.boundaryHapticDone = false;
    this.panStartBrightness = this.brightnessValue; this.panStartVolume = this.appVolume;
    this.panStartTranslateX = this.videoTranslateX; this.panStartTranslateY = this.videoTranslateY;
    this.verticalOnLeftHalf = this.panStartX < this.viewWidthVp / 2;
    this.cancelOsdHide(); this.endLongPressSpeed('pan-start');
    if (this.locked || this.hasError() || this.activeSheet !== PlayerSheetKind.NONE) { this.panIgnored = true; return; }
    if (this.panStartX < 8 || this.panStartX > this.viewWidthVp - 8) { this.panIgnored = true; this.scheduleOsdHide(); }
  }

  private onPanUpdate(event: GestureEvent): void {
    if (this.panIgnored) { return; }
    const dx = event.offsetX; const dy = event.offsetY;
    if (this.videoScale > 1.01) {
      const mx = PlayerGestureMath.maxTranslate(this.videoScale, this.viewWidthVp);
      const my = PlayerGestureMath.maxTranslate(this.videoScale, this.viewHeightVp);
      this.videoTranslateX = clamp(this.panStartTranslateX + dx, -mx, mx);
      this.videoTranslateY = clamp(this.panStartTranslateY + dy, -my, my);
      return;
    }
    if (this.gestureAxis === GestureAxis.NONE) {
      const axis = PlayerGestureMath.axisFor(dx, dy);
      if (axis === GestureAxis.NONE) { return; }
      if (axis === GestureAxis.HORIZONTAL && (this.livePlayback || this.durationMs <= 0 || this.stateText === PlayerState.ERROR)) { return; }
      this.gestureAxis = axis;
      if (axis === GestureAxis.HORIZONTAL) {
        this.hideDragPreview(); this.dragging = true; this.dragEpoch++;
        this.velocitySeek = PlayerGestureMath.beginVelocitySeek(this.panStartPositionMs, this.durationMs, this.panStartTimeMs, 0);
        this.dragPreviewMs = this.velocitySeek.positionMs;
      }
    }
    if (this.gestureAxis === GestureAxis.HORIZONTAL) { this.onHorizontalPanSeek(event, dx); return; }
    if (this.gestureAxis === GestureAxis.VERTICAL) {
      const now = Date.now();
      if (this.verticalOnLeftHalf) {
        const nextB = PlayerGestureMath.brightnessFor(this.panStartBrightness, dy, this.viewHeightVp);
        this.playBoundaryHaptic(this.brightnessValue, nextB); this.brightnessValue = nextB;
        if (now - this.lastBrightnessApplyAt >= 50) { this.lastBrightnessApplyAt = now; this.applyBrightness(nextB); }
        this.showHud(PlayerHudKind.BRIGHTNESS, '亮度', formatPercent(nextB), '左半屏竖滑 · 退出播放器恢复系统亮度', nextB);
      } else {
        const nextV = PlayerGestureMath.volumeGainFor(this.panStartVolume, dy, this.viewHeightVp);
        this.playBoundaryHaptic(this.appVolume, nextV); this.setAppVolumeValue(nextV);
        if (now - this.lastVolumeApplyAt >= 80) { this.lastVolumeApplyAt = now; PlaybackSessionService.getInstance().notifyUserVolume(nextV); }
        this.showHud(PlayerHudKind.VOLUME, '音量', formatPercent(nextV), '应用音量 · 右半屏竖滑', nextV);
      }
    }
  }

  private onPanEnd(): void {
    if (this.panIgnored) { this.scheduleOsdHide(); this.resetPanState(); return; }
    if (this.gestureAxis === GestureAxis.HORIZONTAL && this.dragging) {
      const target = this.dragPreviewMs;
      this.dragging = false; this.controller?.endScrub();
      this.seekTo(target, 'gesture-horizontal');
      if (this.osdInteractive) { this.scheduleOsdHide(); }
      this.hideHud(600);
    } else if (this.gestureAxis === GestureAxis.VERTICAL) {
      this.hideHud(900); PlaybackSessionService.getInstance().notifyUserVolume(this.appVolume);
    }
    this.resetPanState();
  }

  private onPanCancel(): void {
    if (this.dragging) {
      if (this.gestureAxis === GestureAxis.HORIZONTAL) { this.controller?.endScrub(); this.hideDragPreview(); }
      this.dragging = false;
      if (this.controller !== undefined) { this.applyPosition(this.controller.snapshot()); }
      else { this.sliderValue = this.durationMs > 0 ? clamp(this.shownPositionMs, 0, this.sliderMax) : 0; }
      this.hideHud(0);
    } else if (this.gestureAxis === GestureAxis.VERTICAL) {
      this.hideHud(0); PlaybackSessionService.getInstance().notifyUserVolume(this.appVolume);
    }
    this.scheduleOsdHide(); this.resetPanState();
  }

  private resetPanState(): void {
    this.gestureAxis = GestureAxis.NONE; this.panIgnored = false;
    this.velocitySeek = PlayerGestureMath.beginVelocitySeek(0, 0, 0, 0);
  }

  private panEventTimeMs(event: GestureEvent): number {
    return Number.isFinite(event.timestamp) && event.timestamp > 0 ? event.timestamp / 1000000 : Date.now();
  }

  private seekSpeedTierLabel(tier: SeekSpeedTier): string {
    return tier === SeekSpeedTier.FINE ? '精细' : (tier === SeekSpeedTier.FAST ? '快速' : '正常');
  }

  private onHorizontalPanSeek(event: GestureEvent, dx: number): void {
    if (this.livePlayback || this.durationMs <= 0) {
      this.dragging = false; this.controller?.endScrub(); this.hideDragPreview();
      this.sliderValue = this.durationMs > 0 ? clamp(this.shownPositionMs, 0, this.sliderMax) : 0;
      this.hideHud(0); this.gestureAxis = GestureAxis.NONE; this.panIgnored = true; return;
    }
    this.velocitySeek = PlayerGestureMath.stepVelocitySeek(this.velocitySeek, dx, this.panEventTimeMs(event),
      event.velocityX, this.viewWidthVp, this.durationMs);
    const target = this.velocitySeek.positionMs;
    this.dragPreviewMs = target; this.shownPositionMs = target; this.sliderValue = target;
    this.previewSeekHaptic(target);
    this.controller?.scrubSeek(target);
    this.refreshSubtitles(target, false);
    const delta = this.velocitySeek.deltaMs();
    const tierLabel = this.seekSpeedTierLabel(PlayerGestureMath.speedTierFor(this.velocitySeek.gain));
    this.showHud(PlayerHudKind.SEEK, delta >= 0 ? '快进' : '快退',
      formatTimeWithDuration(target, this.durationMs),
      formatSeekDelta(delta) + ' · ' + tierLabel, target / Math.max(1, this.durationMs));
  }

  private onPinchStart(): void {
    this.pinchIgnored = this.locked || this.hasError() || this.activeSheet !== PlayerSheetKind.NONE;
    if (!this.pinchIgnored) { this.pinchStartScale = this.videoScale; this.cancelOsdHide(); }
  }

  private onPinchUpdate(event: GestureEvent): void {
    if (this.pinchIgnored) { return; }
    const s = PlayerGestureMath.zoomScale(this.pinchStartScale, event.scale);
    this.videoScale = s;
    const mx = PlayerGestureMath.maxTranslate(s, this.viewWidthVp); const my = PlayerGestureMath.maxTranslate(s, this.viewHeightVp);
    this.videoTranslateX = clamp(this.videoTranslateX, -mx, mx); this.videoTranslateY = clamp(this.videoTranslateY, -my, my);
  }

  private onPinchEnd(): void {
    if (!this.pinchIgnored && this.videoScale <= 1.03) { this.resetZoom(true); }
  }

  private applyBrightness(v: number): void { this.win?.setWindowBrightness(clamp(v, 0, 1)).catch((): void => {}); }

  private bindSubtitleFile(fileKey: string): void {
    this.closePgsSubtitle(); this.pgsSeekInFlight = false;
    if (fileKey !== this.subtitleMediaKey) {
      this.subtitleMediaKey = fileKey; this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.FOLLOW_TRACK;
    }
    this.embeddedSubtitleRequest++; this.embeddedSubtitle = new EmbeddedSubtitleSnapshot();
    this.embeddedSubtitleSelectionFailed = false; this.subtitleFilePreferred = false;
    const sub = this.subtitleController;
    if (sub === undefined) { return; }
    sub.setFileKey(fileKey); this.syncSubtitleSettingsFromController(); this.updateSubtitleStatuses(); this.forceSubtitleRefresh();
    sub.restoreSavedTracks().then((): void => {
      if (!this.disposed) { this.updateSubtitleStatuses(); this.forceSubtitleRefresh(); }
    }).catch((): void => {});
  }

  private syncSubtitleSettingsFromController(): void {
    const sub = this.subtitleController;
    if (sub === undefined) { return; }
    const style = sub.getStyle();
    this.subtitleDual = sub.isDual();
    this.subtitleOffsetPrimary = sub.offsetOf(SUBTITLE_TARGET_PRIMARY);
    this.subtitleOffsetSecondary = sub.offsetOf(SUBTITLE_TARGET_SECONDARY);
    this.subtitlePrimaryEncoding = sub.encodingChoiceOf(SUBTITLE_TARGET_PRIMARY);
    this.subtitleSecondaryEncoding = sub.encodingChoiceOf(SUBTITLE_TARGET_SECONDARY);
    this.subtitleFontPct = style.fontScalePct; this.subtitleColor = style.color;
    this.subtitleOutline = style.outline; this.subtitleShadow = style.shadow;
    this.subtitleBackground = style.background; this.subtitlePosition = style.position;
  }

  private updateSubtitleStatuses(): void {
    const sub = this.subtitleController;
    if (sub === undefined) { return; }
    const p: SubtitleTrackStatus = sub.status(SUBTITLE_TARGET_PRIMARY);
    const s: SubtitleTrackStatus = sub.status(SUBTITLE_TARGET_SECONDARY);
    this.subtitlePrimaryLabel = this.pgsLabel.length > 0 ? this.pgsLabel : (p.ready ? p.label : '');
    this.subtitlePrimaryMeta = this.pgsPresenter.selected()?.format ?? p.meta;
    this.subtitlePrimaryDetected = this.pgsLabel.length > 0 ? '' : p.encoding;
    this.subtitleSecondaryLabel = s.ready ? s.label : ''; this.subtitleSecondaryMeta = s.meta; this.subtitleSecondaryDetected = s.encoding;
  }

  private refreshSubtitles(timeMs: number, force: boolean): void {
    const sub = this.subtitleController;
    if (sub === undefined) { return; }
    const now = Date.now();
    if (!force && now - this.lastSubtitleRefreshAt < 80) { return; }
    this.lastSubtitleRefreshAt = now;
    const frame = sub.refresh(timeMs, this.embeddedSubtitle, this.preferSubtitleFiles());
    if (force || frame.signature !== this.lastSubtitleSignature) {
      this.lastSubtitleSignature = frame.signature;
      this.subtitlePrimary = frame.primary; this.subtitleSecondary = frame.secondary;
      this.recomputeSubtitleLayout();
    }
  }

  private recomputeSubtitleLayout(): void {
    const m: SubtitleLayoutMetrics = SubtitleLayout.compute(this.subtitleLayoutInput());
    if (!this.sameSubtitleBox(this.subtitlePrimaryBoxState, m.primary)) { this.subtitlePrimaryBoxState = m.primary; }
    if (!this.sameSubtitleBox(this.subtitleSecondaryBoxState, m.secondary)) { this.subtitleSecondaryBoxState = m.secondary; }
    const vis = this.subtitleVisible();
    if (this.subtitleOverlayVisible !== vis) { this.subtitleOverlayVisible = vis; }
  }

  private sameSubtitleBox(a: SubtitleBoxMetrics, b: SubtitleBoxMetrics): boolean {
    return a.visible === b.visible && Math.abs(a.topVp - b.topVp) < 0.1 && Math.abs(a.leftVp - b.leftVp) < 0.1 &&
      Math.abs(a.widthVp - b.widthVp) < 0.1 && Math.abs(a.heightVp - b.heightVp) < 0.1 &&
      Math.abs(a.fontSizeVp - b.fontSizeVp) < 0.1 && Math.abs(a.lineHeightVp - b.lineHeightVp) < 0.1 &&
      a.align === b.align && Math.abs(a.outlineVp - b.outlineVp) < 0.1 &&
      Math.abs(a.shadowVp - b.shadowVp) < 0.1 && Math.abs(a.backgroundOpacity - b.backgroundOpacity) < 0.01;
  }

  private forceSubtitleRefresh(): void {
    this.lastSubtitleRefreshAt = 0; this.lastSubtitleSignature = '';
    this.refreshSubtitles(this.positionMs, true); this.refreshPgsSubtitle(this.positionMs);
  }

  private canPickPgs(target: number): boolean {
    return target === SUBTITLE_TARGET_PRIMARY && this.controller?.currentItem?.spec.kind === MediaKind.FD &&
      this.videoWidthPx > 0 && this.videoHeightPx > 0 && !this.livePlayback;
  }

  private refreshPgsSubtitle(timeMs: number): void {
    if (this.pgsPresenter.selected() === undefined) { return; }
    const adj = timeMs - this.subtitleOffsetPrimary;
    if (this.disposed || this.pageHidden || this.surfaceLost || this.seekInFlight || this.pgsSeekInFlight ||
      this.ended || this.hasError() || adj < 0 || !this.preferSubtitleFiles()) {
      this.pgsPresenter.suspend(); return;
    }
    this.pgsPresenter.refresh(adj);
  }

  private closePgsSubtitle(): void {
    this.pgsSelection++; this.closeVobSubIndex(); this.pendingPgsFile?.close(); this.pendingPgsFile = undefined;
    this.pgsPresenter.setFile(); this.pgsLabel = '';
  }

  private closeVobSubIndex(): void {
    const idx = this.pendingVobSubIndex; this.pendingVobSubIndex = undefined;
    if (idx !== undefined) { SubtitlePgsFile.closeLocal(idx); }
  }

  private handlePgsFailure(file: SubtitlePgsFile): void {
    if (this.pgsPresenter.selected() !== file || this.disposed) { return; }
    this.closePgsSubtitle(); this.updateSubtitleStatuses();
    if (!this.subtitleHasAnyTrack()) { this.subtitleFilePreferred = false; }
    this.forceSubtitleRefresh();
    this.showToast(this.resourceText(file.format === 'VobSub' ?
      $r('app.string.player_subtitle_vobsub_unavailable') : $r('app.string.player_subtitle_pgs_unavailable')));
  }

  private async pickVobSub(context: common.UIAbilityContext, picked: SubtitlePickedFile, current: () => boolean): Promise<SubtitlePgsFile | undefined> {
    let index: fs.File | undefined = undefined; let data: fs.File | undefined = undefined;
    try {
      index = SubtitlePgsFile.openLocal(picked.vobSubIndexUri); this.pendingVobSubIndex = index;
      const partner = await SubtitleFileLoader.pickVobSubPartner(context, this.resourceText($r('app.string.player_subtitle_vobsub_partner')));
      if (partner === undefined || !current() || this.pendingVobSubIndex !== index || this.controller?.isSourceTransitioning() !== false) {
        return undefined;
      }
      data = SubtitlePgsFile.openLocal(partner);
      return SubtitlePgsFile.openPair(index, data, context.cacheDir, picked.name);
    } catch {
      if (current()) { this.showToast(this.resourceText($r('app.string.player_subtitle_vobsub_unavailable'))); }
      return undefined;
    } finally {
      if (data !== undefined) { SubtitlePgsFile.closeLocal(data); }
      if (index !== undefined && this.pendingVobSubIndex === index) { this.closeVobSubIndex(); }
    }
  }

  private async loadPgsSubtitle(sub: SubtitleController, picked: SubtitlePickedFile, current: () => boolean, prepared?: SubtitlePgsFile): Promise<void> {
    if (!current() || this.controller?.isSourceTransitioning() !== false) { prepared?.close(); return; }
    let file: SubtitlePgsFile | undefined = undefined; let committed = false;
    try {
      file = prepared ?? SubtitlePgsFile.open(picked.pgsUri, picked.name); this.pendingPgsFile = file;
      const initial = await file.frame(Math.max(0, Math.floor(this.positionMs - this.subtitleOffsetPrimary)));
      if (!current() || this.controller?.isSourceTransitioning() !== false) { return; }
      sub.clear(SUBTITLE_TARGET_PRIMARY); this.embeddedSubtitleRequest++;
      this.embeddedSubtitleSelectionFailed = false; this.subtitleFilePreferred = true;
      this.pgsPresenter.setFile(file, initial); this.pgsLabel = file.label; committed = true;
      this.updateSubtitleStatuses(); this.forceSubtitleRefresh();
      this.showToast(this.resourceText($r('app.string.player_subtitle_file_loaded'), picked.name));
    } catch {
      if (current()) {
        this.showToast(this.resourceText(picked.vobSubIndexUri.length > 0 ?
          $r('app.string.player_subtitle_vobsub_unavailable') : $r('app.string.player_subtitle_pgs_unavailable')));
      }
    } finally {
      if (this.pendingPgsFile === file) { this.pendingPgsFile = undefined; }
      if (!committed) { file?.close(); }
    }
  }

  private subtitleStyleConfig(): SubtitleStyleConfig {
    const s = new SubtitleStyleConfig();
    s.fontScalePct = this.subtitleFontPct; s.color = this.subtitleColor; s.outline = this.subtitleOutline;
    s.shadow = this.subtitleShadow; s.background = this.subtitleBackground; s.position = this.subtitlePosition;
    return s;
  }

  private commitSubtitleStyle(): void {
    this.subtitleController?.setStyle(this.subtitleStyleConfig()); this.forceSubtitleRefresh();
  }

  private subtitleLayoutInput(): SubtitleLayoutInput {
    const i = new SubtitleLayoutInput();
    i.viewWidthVp = this.viewWidthVp; i.viewHeightVp = this.viewHeightVp;
    i.safeTop = this.safeTop; i.safeBottom = this.safeBottom; i.safeLeft = this.safeLeft; i.safeRight = this.safeRight;
    i.osdVisible = this.hasSubtitleControlInset(); i.bottomInsetVp = this.subtitleBottomInset();
    i.primary = this.subtitlePrimary; i.secondary = this.subtitleSecondary;
    i.style = this.subtitleStyleConfig(); i.dual = this.subtitleDual;
    return i;
  }

  private subtitleBottomInset(): number {
    const safe = this.safeBottom + 18;
    if (!this.hasSubtitleControlInset()) { return safe; }
    return this.bottomControlsHeightVp > 0 ? Math.max(safe, this.bottomControlsHeightVp) : this.viewHeightVp;
  }

  private hasSubtitleControlInset(): boolean { return !this.locked && (this.osdOpacity > 0.05 || this.osdHideFinish !== undefined); }

  private updateBottomControlArea(area: Area): void {
    const h = parseFloat(area.height.toString());
    if (Number.isFinite(h) && h > 0 && h !== this.bottomControlsHeightVp) {
      this.bottomControlsHeightVp = h; this.recomputeSubtitleLayout();
    }
  }

  private subtitleVisible(): boolean {
    if (this.hasError() || this.surfaceLost || this.initialLoadingVisible() || this.activeSheet !== PlayerSheetKind.NONE) { return false; }
    return this.subtitlePrimaryBoxState.visible || (this.subtitleDual && this.subtitleSecondaryBoxState.visible);
  }

  private subtitleActive(): boolean { return this.embeddedSubtitleEnabled() || (!this.blocksSubtitleFiles() && this.subtitleHasAnyTrack()); }
  private subtitleFontSizePx(box: SubtitleBoxMetrics): string { return this.getUIContext().vp2px(Math.max(1, box.fontSizeVp)) + 'px'; }
  private subtitleLineHeightPx(box: SubtitleBoxMetrics): string { return this.getUIContext().vp2px(Math.max(1, box.lineHeightVp)) + 'px'; }

  private subtitleShadows(box: SubtitleBoxMetrics): ShadowOptions[] {
    const out: ShadowOptions[] = []; const o = Math.max(0, box.outlineVp);
    if (o > 0.05) {
      out.push({ radius: 0, color: '#000000', offsetX: o, offsetY: 0 }, { radius: 0, color: '#000000', offsetX: -o, offsetY: 0 },
        { radius: 0, color: '#000000', offsetX: 0, offsetY: o }, { radius: 0, color: '#000000', offsetX: 0, offsetY: -o });
    }
    if (box.shadowVp > 0.05) { out.push({ radius: box.shadowVp * 1.6, color: '#B3000000', offsetX: 0, offsetY: box.shadowVp * 0.7 }); }
    return out;
  }

  private subtitleBackgroundColor(box: SubtitleBoxMetrics): string {
    if (box.backgroundOpacity <= 0) { return '#00000000'; }
    const hex = Math.max(0, Math.min(255, Math.round(box.backgroundOpacity * 255))).toString(16).toUpperCase();
    return '#' + (hex.length === 1 ? '0' + hex : hex) + '000000';
  }

  private subtitleTextAlign(d: SubtitleTrackDisplay): TextAlign {
    return d.align === SubtitleAlign.START ? TextAlign.Start : (d.align === SubtitleAlign.END ? TextAlign.End : TextAlign.Center);
  }

  private async pickSubtitle(target: number): Promise<void> {
    const ctx = this.context; const sub = this.subtitleController;
    if (ctx === undefined || sub === undefined || this.subtitlePickerBusy || !this.canUseExternalSubtitle(target)) { return; }
    const itemId = this.currentItemId; const c = this.controller; const item = c?.currentItem;
    const dash = item?.spec.isDash() === true; const pgsSel = this.pgsSelection;
    let req = this.embeddedSubtitleRequest;
    const current = (): boolean => !this.disposed && itemId === this.currentItemId && c === this.controller &&
      item === c?.currentItem && sub === this.subtitleController && req === this.embeddedSubtitleRequest && pgsSel === this.pgsSelection;
    this.subtitlePickerBusy = true;
    try {
      const picked = await SubtitleFileLoader.pick(ctx, this.canPickPgs(target));
      if (picked === undefined || !current()) { return; }
      if (picked.pgsUri.length > 0) { await this.loadPgsSubtitle(sub, picked, current); return; }
      if (picked.vobSubIndexUri.length > 0) {
        const paired = await this.pickVobSub(ctx, picked, current);
        if (paired !== undefined) { await this.loadPgsSubtitle(sub, picked, current, paired); }
        return;
      }
      const res = await sub.loadPicked(target, picked);
      if (!current()) { return; }
      if (res.status.ready) {
        if (target === SUBTITLE_TARGET_PRIMARY && this.pgsLabel.length > 0) { this.closePgsSubtitle(); }
        req = ++this.embeddedSubtitleRequest; this.embeddedSubtitleSelectionFailed = false;
        if (dash || target === SUBTITLE_TARGET_PRIMARY || !this.displaysEmbeddedSubtitle()) { this.subtitleFilePreferred = true; }
      }
      this.applySubtitleLoadResult(target, res);
      if (res.status.ready) { this.showToast(this.resourceText($r('app.string.player_subtitle_file_loaded'), picked.name)); }
    } catch (err) { if (current()) { this.showToast(this.subtitleErrorText(err as Error)); } }
    finally { this.subtitlePickerBusy = false; }
  }

  private applySubtitleLoadResult(target: number, res: SubtitleLoadResult): void {
    const sub = this.subtitleController;
    if (target === SUBTITLE_TARGET_PRIMARY) {
      this.subtitlePrimaryLabel = res.status.label; this.subtitlePrimaryMeta = res.status.meta; this.subtitlePrimaryDetected = res.encoding;
      if (sub !== undefined) { this.subtitlePrimaryEncoding = sub.encodingChoiceOf(SUBTITLE_TARGET_PRIMARY); }
    } else {
      this.subtitleSecondaryLabel = res.status.label; this.subtitleSecondaryMeta = res.status.meta; this.subtitleSecondaryDetected = res.encoding;
      if (sub !== undefined) { this.subtitleSecondaryEncoding = sub.encodingChoiceOf(SUBTITLE_TARGET_SECONDARY); }
      if (!this.subtitleDual) { this.subtitleDual = true; sub?.setDual(true); }
    }
    this.subtitleNote = res.warning; this.forceSubtitleRefresh();
  }

  private async setSubtitleEncoding(target: number, choice: string): Promise<void> {
    const sub = this.subtitleController;
    if (sub === undefined || this.subtitlePickerBusy || !this.canUseExternalSubtitle(target)) { return; }
    this.subtitlePickerBusy = true;
    try {
      this.applySubtitleLoadResult(target, await sub.setEncoding(target, choice));
      this.showToast('字幕编码已切换为 ' + SubtitleEncodings.label(choice));
    } catch (err) { this.showToast(this.subtitleErrorText(err as Error)); }
    finally { this.subtitlePickerBusy = false; }
  }

  private clearSubtitle(target: number): void {
    const sub = this.subtitleController;
    if (sub === undefined) { return; }
    if (target === SUBTITLE_TARGET_PRIMARY) { this.closePgsSubtitle(); }
    sub.clear(target);
    if (this.pgsPresenter.selected() === undefined && !sub.hasAny()) { this.subtitleFilePreferred = false; }
    if (target === SUBTITLE_TARGET_PRIMARY) {
      this.subtitlePrimaryLabel = ''; this.subtitlePrimaryMeta = ''; this.subtitlePrimaryDetected = '';
      this.subtitlePrimaryEncoding = SubtitleEncodings.AUTO;
    } else {
      this.subtitleSecondaryLabel = ''; this.subtitleSecondaryMeta = ''; this.subtitleSecondaryDetected = '';
      this.subtitleSecondaryEncoding = SubtitleEncodings.AUTO; this.subtitleDual = false; sub.setDual(false);
    }
    this.subtitleNote = ''; this.forceSubtitleRefresh(); this.showToast('已关闭字幕');
  }

  private async clearAllSubtitles(): Promise<void> {
    const sub = this.subtitleController;
    if (sub === undefined) { return; }
    const itemId = this.currentItemId; const c = this.controller; const item = c?.currentItem;
    const consent = PrivacyConsentService.instance(); const network = item?.spec.kind === MediaKind.URL;
    const local = item?.spec.kind === MediaKind.FD; const epoch = consent.networkEpoch();
    const req = ++this.embeddedSubtitleRequest;
    const needsDeselect = this.embeddedSubtitle.selecting || this.embeddedSubtitle.trackIndex >= 0 ||
      this.embeddedSubtitleDisplay === EmbeddedSubtitleDisplay.HIDDEN;
    const current = (): boolean => !this.disposed && !this.pageHidden && itemId === this.currentItemId &&
      c === this.controller && item === c?.currentItem && sub === this.subtitleController &&
      req === this.embeddedSubtitleRequest && (!network || consent.isCurrent(epoch));
    this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.HIDDEN;
    this.closePgsSubtitle(); sub.clearAll();
    this.subtitleFilePreferred = false; this.embeddedSubtitleSelectionFailed = false;
    this.subtitlePrimaryLabel = ''; this.subtitlePrimaryMeta = ''; this.subtitleSecondaryLabel = ''; this.subtitleSecondaryMeta = '';
    this.subtitlePrimaryDetected = ''; this.subtitleSecondaryDetected = '';
    this.subtitlePrimaryEncoding = SubtitleEncodings.AUTO; this.subtitleSecondaryEncoding = SubtitleEncodings.AUTO;
    this.subtitleDual = false; this.subtitleNote = ''; this.forceSubtitleRefresh();
    let embeddedClosed = !needsDeselect;
    if (needsDeselect && !local && c !== undefined && current() && !c.isSourceTransitioning()) {
      try {
        await c.selectEmbeddedSubtitle(-1);
        embeddedClosed = !c.isSourceTransitioning() && this.embeddedSubtitle.trackIndex < 0 && !this.embeddedSubtitle.selecting;
      } catch {}
    }
    if (current()) {
      if (embeddedClosed) { this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.OFF; }
      this.showToast(this.resourceText(embeddedClosed ? $r('app.string.player_subtitle_all_cleared') :
        (local ? $r('app.string.player_subtitle_files_cleared_embedded_hidden') : $r('app.string.player_subtitle_files_cleared_native_unconfirmed'))));
    }
  }

  private setSubtitleDual(enabled: boolean): void {
    if (this.subtitleController === undefined) { return; }
    this.subtitleDual = enabled; this.subtitleController.setDual(enabled); this.forceSubtitleRefresh();
  }
  private adjustSubtitleOffset(target: number, deltaMs: number): void {
    if (this.subtitleController === undefined) { return; }
    const v = this.subtitleController.adjustOffset(target, deltaMs);
    if (target === SUBTITLE_TARGET_PRIMARY) { this.subtitleOffsetPrimary = v; } else { this.subtitleOffsetSecondary = v; }
    this.forceSubtitleRefresh();
  }
  private resetSubtitleOffset(target: number): void {
    if (this.subtitleController === undefined) { return; }
    this.subtitleController.resetOffset(target);
    if (target === SUBTITLE_TARGET_PRIMARY) { this.subtitleOffsetPrimary = 0; } else { this.subtitleOffsetSecondary = 0; }
    this.forceSubtitleRefresh();
  }

  private preferSubtitleFiles(): boolean { return this.subtitleFilePreferred || this.embeddedSubtitleDisplay !== EmbeddedSubtitleDisplay.FOLLOW_TRACK; }
  private embeddedSubtitleEnabled(): boolean {
    return this.embeddedSubtitleDisplay === EmbeddedSubtitleDisplay.FOLLOW_TRACK && (this.embeddedSubtitle.selecting || this.embeddedSubtitle.trackIndex >= 0);
  }
  private displaysEmbeddedSubtitle(): boolean { return this.embeddedSubtitle.hasTimedText && !this.preferSubtitleFiles(); }
  private blocksSubtitleFiles(): boolean { return this.embeddedSubtitle.blocksExternal && this.displaysEmbeddedSubtitle(); }
  private canUseExternalSubtitle(t: number): boolean { return !this.blocksSubtitleFiles() && (t !== SUBTITLE_TARGET_PRIMARY || !this.displaysEmbeddedSubtitle()); }

  private async chooseEmbeddedSubtitle(trackIndex: number): Promise<boolean> {
    const c = this.controller; const item = c?.currentItem; const hide = trackIndex < 0;
    if (c === undefined || item === undefined || (!hide && this.subtitlePickerBusy)) { return false; }
    if (!hide && this.stateText === PlayerState.ENDED) {
      this.showToast(this.resourceText(this.livePlayback ? $r('app.string.player_live_reconnect_before_track') : $r('app.string.player_subtitle_replay_to_select')));
      return false;
    }
    const req = ++this.embeddedSubtitleRequest; const itemId = this.currentItemId;
    const consent = PrivacyConsentService.instance(); const epoch = consent.networkEpoch();
    const current = (): boolean => !this.disposed && !this.pageHidden && req === this.embeddedSubtitleRequest &&
      c === this.controller && item === c.currentItem && itemId === this.currentItemId && (item.spec.kind !== MediaKind.URL || consent.isCurrent(epoch));
    this.embeddedSubtitleSelectionFailed = false;
    if (hide) { this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.HIDDEN; this.forceSubtitleRefresh(); }
    if (!current()) { return false; }
    if (hide && item.spec.kind === MediaKind.FD) { this.showToast(this.resourceText($r('app.string.player_subtitle_embedded_hidden_local'))); return true; }
    if (!hide && this.embeddedSubtitleDisplay === EmbeddedSubtitleDisplay.OFF) { this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.HIDDEN; }
    try {
      await c.selectEmbeddedSubtitle(trackIndex);
      if (!current() || c.isSourceTransitioning()) { return false; }
      if (hide) {
        const confirmed = this.embeddedSubtitle.trackIndex < 0 && !this.embeddedSubtitle.selecting;
        if (confirmed) { this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.OFF; }
        this.showToast(this.resourceText(confirmed ? $r('app.string.player_subtitle_embedded_off_confirmed') : $r('app.string.player_subtitle_embedded_hidden')));
        return true;
      }
      if (this.embeddedSubtitle.trackIndex !== trackIndex || this.embeddedSubtitle.selecting) { return false; }
      this.embeddedSubtitleDisplay = EmbeddedSubtitleDisplay.FOLLOW_TRACK; this.subtitleFilePreferred = false;
      if (this.pgsLabel.length > 0) { this.closePgsSubtitle(); this.updateSubtitleStatuses(); }
      this.forceSubtitleRefresh(); return true;
    } catch {
      if (current()) {
        if (hide) { this.showToast(this.resourceText($r('app.string.player_subtitle_embedded_hidden'))); return true; }
        this.embeddedSubtitleSelectionFailed = true;
        this.showToast(this.resourceText(this.displaysEmbeddedSubtitle() ? $r('app.string.player_subtitle_switch_failed') : $r('app.string.player_subtitle_unconfirmed_file')));
      }
      return false;
    }
  }

  private subtitleErrorText(err: Error): string {
    const b = err as BusinessError;
    if (b.code === 13900012 || b.code === 201) { return '没有读取该文件的权限，请重新选择字幕文件'; }
    return b.code !== undefined ? '字幕加载失败（' + b.code + '）' : '字幕加载失败，请检查文件格式';
  }
  private subtitleHasTrack(t: number): boolean { return (t === SUBTITLE_TARGET_PRIMARY ? this.subtitlePrimaryLabel : this.subtitleSecondaryLabel).length > 0; }
  private subtitleHasAnyTrack(): boolean { return this.subtitlePrimaryLabel.length > 0 || this.subtitleSecondaryLabel.length > 0; }
  private subtitleTrackTitle(t: number): string {
    const l = t === SUBTITLE_TARGET_PRIMARY ? this.subtitlePrimaryLabel : this.subtitleSecondaryLabel;
    return l.length > 0 ? l : '未加载';
  }
  private subtitleTrackMeta(t: number): string {
    if (t === SUBTITLE_TARGET_PRIMARY) {
      if (this.subtitlePrimaryMeta.length === 0 && this.canPickPgs(t)) { return this.resourceText($r('app.string.player_subtitle_local_formats')); }
      return this.subtitlePrimaryMeta.length > 0 ? this.subtitlePrimaryMeta : '选择示例或从文件中选择 SRT、VTT、ASS、SSA、SMI、SUB、TTML';
    }
    return this.subtitleSecondaryMeta.length > 0 ? this.subtitleSecondaryMeta : '为第二语言加载一个字幕文件';
  }
  private subtitleEncodingText(t: number): string {
    const d = t === SUBTITLE_TARGET_PRIMARY ? this.subtitlePrimaryDetected : this.subtitleSecondaryDetected;
    const c = t === SUBTITLE_TARGET_PRIMARY ? this.subtitlePrimaryEncoding : this.subtitleSecondaryEncoding;
    return d.length === 0 ? '未识别' : SubtitleEncodings.label(d) + (c === SubtitleEncodings.AUTO ? '（自动）' : '（手动）');
  }
  private subtitleEncodingChoice(t: number): string { return t === SUBTITLE_TARGET_PRIMARY ? this.subtitlePrimaryEncoding : this.subtitleSecondaryEncoding; }
  private subtitleOffsetValue(t: number): number { return t === SUBTITLE_TARGET_PRIMARY ? this.subtitleOffsetPrimary : this.subtitleOffsetSecondary; }

  private audioTracks(): TrackInfo[] { return this.tracks.filter((t: TrackInfo): boolean => t.kind === TrackKind.AUDIO); }
  private subtitleTracks(): TrackInfo[] { return this.tracks.filter((t: TrackInfo): boolean => t.kind === TrackKind.SUBTITLE); }
  private timeLabel(): string {
    return formatTimeWithDuration(this.dragging ? this.dragPreviewMs : this.shownPositionMs, this.durationMs) + ' / ' + formatTime(this.durationMs);
  }
  private stateChipVisible(): boolean { return this.stateText !== PlayerState.PLAYING && !this.hasError() && !this.ended; }
  private sourceSubtitle(): string {
    const s = oneLine(this.sourceText);
    return s.length === 0 || s === oneLine(this.titleText) || s === MediaKind.FD ? '' : s;
  }
  private oneHandOffset(): number { return this.oneHandMode && this.isCompactPortrait ? Math.min(140, this.windowHeightVp * 0.18) : 0; }
  private bottomPadding(): number { return this.safeBottom + (this.isLandscape ? 6 : 10); }
  private topPadding(): number { return this.isLandscape ? Math.max(6, this.systemTopVp) : this.safeTop + 8; }
  private sidePadding(): number { return this.isLandscape ? 16 : 12; }
  private controlGap(): number { return this.isLandscape ? 10 : 8; }
  private actionSpacing(): number {
    const avail = this.windowWidthVp - this.safeLeft - this.safeRight - 2 * this.sidePadding();
    const sideAvail = (avail - 48) / 2;
    return Math.max(0, Math.min(this.isLandscape ? 12 : 8, Math.floor((sideAvail - 3 * PlayerSizes.TOUCH_TARGET) / 2)));
  }
  private rightSeekInset(): number {
    const avail = this.windowWidthVp - this.safeLeft - this.safeRight - 2 * this.sidePadding();
    const sideAvail = (avail - 48) / 2;
    const spare = sideAvail - 2 * PlayerSizes.TOUCH_TARGET - this.actionSpacing();
    if (spare <= 0) { return 0; }
    return this.isLandscape ? Math.min(190, Math.floor(spare * 0.72)) : Math.min(28, Math.floor(spare * 0.45));
  }
  private contentMaxWidth(): number { return this.windowWidthVp >= 900 ? PlayerSizes.CONTROLS_MAX_WIDTH : this.windowWidthVp; }

  @Builder private toggleCard($$: ToggleCardProps) {
    Row() {
      Column({ space: 2 }) {
        Text($$.title).fontSize(14).fontColor(PlayerColors.TEXT_PRIMARY)
        Text($$.hint).fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).maxLines(2)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: $$.isOn }).width(64).height(PlayerSizes.TOUCH_TARGET)
        .selectedColor(PlayerColors.ACCENT).hitTestBehavior(HitTestMode.None)
        .accessibilityText($$.a11y).accessibilityChecked($$.isOn)
    }
    .width('100%').constraintSize({ minHeight: 52 }).padding({ left: 12, right: 12 })
    .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
    .onClick((): void => { $$.onToggle(); })
    .accessibilityGroup(true).accessibilityText($$.a11y).accessibilityChecked($$.isOn)
  }

  @Builder private styleToggle($$: StyleToggleProps) {
    Row() {
      Text($$.label).fontSize(12).fontColor(PlayerColors.TEXT_PRIMARY).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: $$.isOn }).width(64).height(PlayerSizes.TOUCH_TARGET)
        .selectedColor(PlayerColors.ACCENT).onChange((v: boolean): void => { $$.onChange(v); }).accessibilityText($$.a11y)
    }.width('100%').height(PlayerSizes.TOUCH_TARGET)
  }

  @Builder private loadingOverlay() {
    if (this.initialLoadingVisible() && this.activeSheet === PlayerSheetKind.NONE) {
      Column({ space: 12 }) {
        LoadingProgress().width(40).height(40).color(PlayerColors.TEXT_PRIMARY)
        Text(this.stateText === PlayerState.PREPARING ? '正在打开…' : (this.stateText === PlayerState.READY ? '准备播放…' : '加载中…'))
          .fontSize(15).fontColor(PlayerColors.TEXT_PRIMARY)
        Text(this.sourceSubtitle()).fontSize(11).fontColor(PlayerColors.TEXT_TERTIARY)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).padding({ left: 24, right: 24 })
      }
      .width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor(PlayerColors.PAGE_BG)
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder private surfaceLostOverlay() {
    if (this.surfaceLost && !this.inlineSurfaceUnavailable && !this.hasError() && this.activeSheet === PlayerSheetKind.NONE) {
      Column({ space: 10 }) {
        LoadingProgress().width(34).height(34).color(PlayerColors.TEXT_PRIMARY)
        Text('画面恢复中…').fontSize(15).fontColor(PlayerColors.TEXT_PRIMARY)
        Text(this.surfaceInfo).fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).padding({ left: 20, right: 20 })
      }
      .width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor(PlayerColors.PAGE_BG)
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder private bufferingPill() {
    if (this.bufferingUi && !this.hasError() && !this.surfaceLost && this.activeSheet === PlayerSheetKind.NONE) {
      Row({ space: 8 }) {
        LoadingProgress().width(18).height(18).color(PlayerColors.TEXT_PRIMARY)
        Text('缓冲中').fontSize(12).fontColor(PlayerColors.TEXT_PRIMARY).textShadow(PlayerShadows.TEXT)
      }
      .position({ x: this.viewWidthVp / 2 - 30, y: this.topPadding() + 66 })
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder private endedOverlay() {
    if (this.ended && !this.hasError() && !this.locked && this.activeSheet === PlayerSheetKind.NONE) {
      Column({ space: 12 }) {
        Text(this.livePlayback ? $r('app.string.player_live_ended') : '播放结束')
          .fontSize(20).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY)
        Text(oneLine(this.titleText)).fontSize(12).fontColor(PlayerColors.TEXT_SECONDARY)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).padding({ left: 32, right: 32 })
        Button(this.livePlayback ? $r('app.string.player_live_reconnect') : '重播')
          .height(48).width(120).fontSize(15).fontColor(PlayerColors.ACCENT_ON).backgroundColor(PlayerColors.ACCENT).borderRadius(24)
          .onClick((): void => { this.togglePlayPause(); })
          .accessibilityText(this.livePlayback ? this.resourceText($r('app.string.player_live_reconnect_a11y')) : '从头重播')
        if (this.directCount > 1) { this.playlistButtons() }
        if (this.completionSeconds > 0 || this.completionCancelled) {
          Row({ space: 8 }) {
            if (this.completionSeconds > 0) {
              Text($r('app.string.player_completion_countdown', this.completionSeconds)).fontSize(13).fontColor(PlayerColors.TEXT_SECONDARY)
              Button($r('app.string.player_completion_cancel')).height(44).fontColor(PlayerColors.ACCENT)
                .backgroundColor(Color.Transparent).onClick((): void => this.cancelCompletion(true))
            } else {
              Text($r('app.string.player_completion_cancelled')).fontSize(13).fontColor(PlayerColors.TEXT_SECONDARY)
            }
          }.height(44).justifyContent(FlexAlign.Center)
        }
      }
      .width('100%').height('100%').justifyContent(FlexAlign.Center).backgroundColor('#66000000').hitTestBehavior(HitTestMode.Default)
    }
  }

  @Builder private errorRetryButton(action: PlaybackRetryAction) {
    Button($r('app.string.action_retry')).height(48).width(108).fontSize(15).fontColor(PlayerColors.ACCENT_ON)
      .backgroundColor(PlayerColors.ACCENT).borderRadius(24).enabled(!this.retrying)
      .onClick((): void => { this.retry(action); }).accessibilityText($r('app.string.player_error_retry_a11y'))
  }

  @Builder private errorOverlay() {
    if (this.hasError()) {
      Column({ space: 12 }) {
        Text($r('app.string.network_play_failed')).fontSize(22).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY)
        if (this.launchError.length > 0 || this.errorText.length > 0) {
          Text(this.launchError.length > 0 ? this.launchError : this.errorText).fontSize(15).fontColor(PlayerColors.TEXT_PRIMARY)
            .textAlign(TextAlign.Center).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.errorDetail.length > 0) {
          Text(this.errorDetail).fontSize(11).fontColor(PlayerColors.TEXT_TERTIARY).textAlign(TextAlign.Center).maxLines(2)
        }
        Row({ space: 12 }) {
          if (this.launchError.length === 0 && this.retryAction !== undefined) { this.errorRetryButton(this.retryAction) }
          Button($r('app.string.action_back')).height(48).width(108).fontSize(15).fontColor(PlayerColors.TEXT_PRIMARY)
            .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(24).border({ width: 1, color: PlayerColors.BORDER_STRONG })
            .onClick((): void => { if (this.owner?.inline === true) { this.closePlayback(); } else { this.goBack(); } })
            .accessibilityText($r('app.string.action_back'))
        }.margin({ top: 6 })
        Button($r('app.string.playback_diagnostics_export')).height(48).fontSize(15).fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(24).border({ width: 1, color: PlayerColors.BORDER_STRONG })
          .onClick((): void => {
            router.pushUrl({ url: PLAYBACK_DIAGNOSTICS_PAGE }).catch((): void => {
              this.showToast(this.resourceText($r('app.string.playback_diagnostics_open_failed')));
            });
          })
        if (this.directCount > 1) { this.playlistButtons() }
      }
      .width('100%').height('100%').justifyContent(FlexAlign.Center).padding({ left: 28, right: 28 })
      .backgroundColor(PlayerColors.SCRIM_ERROR).hitTestBehavior(HitTestMode.Default)
    }
  }

  @Builder private hudOverlay() {
    if (this.hudVisible) {
      Column({ space: 4 }) {
        Text(this.hudTitle + '  ' + this.hudValue).fontSize(20).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY)
          .fontFeature('"tnum" on').maxLines(1).textShadow(PlayerShadows.TEXT)
        if (this.hudDetail.length > 0) {
          Text(this.hudDetail).fontSize(11).fontColor(PlayerColors.TEXT_SECONDARY).maxLines(1).textShadow(PlayerShadows.TEXT)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).padding({ left: 16, right: 16 })
        }
        Stack({ alignContent: Alignment.Start }) {
          Row().width('100%').height(3).backgroundColor(PlayerColors.TRACK).borderRadius(2).shadow(PlayerShadows.GLYPH)
          Row().width((this.hudProgress * 100) + '%').height(3).backgroundColor(PlayerColors.ACCENT).borderRadius(2)
        }.width(160).height(3).margin({ top: 2 })
      }
      .width('100%').opacity(this.hudOpacity)
      .padding({ top: this.topPadding() + PlayerSizes.TOP_BAR_HEIGHT + (this.isLandscape ? 0 : PlayerSizes.TOUCH_TARGET + 6) })
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder private longPressSpeedBadge() {
    if (this.longPressActive) {
      Row({ space: 4 }) {
        SymbolGlyph($r('sys.symbol.fast_forward')).fontSize(18).fontColor([PlayerColors.TEXT_PRIMARY]).symbolShadow(PlayerShadows.GLYPH)
        Text('×' + PlayerTiming.LONG_PRESS_SPEED).fontSize(16).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY)
          .textShadow(PlayerShadows.TEXT)
      }
      .width('100%').justifyContent(FlexAlign.Center).padding({ top: this.topPadding() + 8 }).opacity(0.92)
      .transition(TransitionEffect.OPACITY.animation({ duration: PlayerMotion.HUD_IN_MS }))
      .hitTestBehavior(HitTestMode.None).accessibilityText('临时 ' + PlayerTiming.LONG_PRESS_SPEED + ' 倍速')
    }
  }

  @Builder private castStatusBanner() {
    if ((this.castActive || this.castConnecting) && !this.sheetOpen) {
      Row({ space: 10 }) {
        SymbolGlyph($r('sys.symbol.wireless_projection_fill')).fontSize(16).fontColor([PlayerColors.ACCENT]).symbolShadow(PlayerShadows.GLYPH)
        Text(this.castConnecting ? ('正在连接 ' + this.castDeviceName + '…') : ('投屏中 · ' + this.castDeviceName))
          .fontSize(12).fontColor(PlayerColors.TEXT_PRIMARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .textShadow(PlayerShadows.TEXT).layoutWeight(1)
        Text('控制').fontSize(12).fontWeight(FontWeight.Medium).fontColor(PlayerColors.ACCENT).textShadow(PlayerShadows.TEXT)
          .padding({ left: 8, right: 8, top: 6, bottom: 6 }).onClick((): void => { this.openSheet(PlayerSheetKind.CAST); })
        Text('退出').fontSize(12).fontColor(PlayerColors.DANGER).textShadow(PlayerShadows.TEXT)
          .padding({ left: 8, right: 8, top: 6, bottom: 6 }).onClick((): void => { this.castService?.stopCast().catch((): void => {}); })
      }
      .width('100%').padding({ left: this.safeLeft + this.sidePadding() + 8, right: this.safeRight + this.sidePadding() + 8, top: this.topPadding() + PlayerSizes.TOP_BAR_HEIGHT + 4 })
      .hitTestBehavior(HitTestMode.Transparent)
    }
  }

  @Builder private lockOverlay() {
    if (this.locked) {
      Stack({ alignContent: Alignment.End }) {
        Column().width('100%').height('100%').hitTestBehavior(HitTestMode.Block)
        Button() { SymbolGlyph($r('sys.symbol.lock')).fontSize(22).fontColor([PlayerColors.TEXT_PRIMARY]).symbolShadow(PlayerShadows.GLYPH) }
          .id(UNLOCK_FOCUS_ID).type(ButtonType.Circle).width(PlayerSizes.TOUCH_TARGET).height(PlayerSizes.TOUCH_TARGET)
          .backgroundColor(Color.Transparent).margin({ right: this.safeRight + this.sidePadding() })
          .onClick((): void => { this.setLocked(false); }).accessibilityText('播放器已锁定，点按解锁')
      }.width('100%').height('100%').hitTestBehavior(HitTestMode.Default)
    }
  }

  @Builder private skipPromptOverlay() {
    if (this.skipPromptVisible || this.skipUndoVisible) {
      Column() {
        if (this.skipUndoVisible) {
          Row({ space: 10 }) {
            Text($r('app.string.player_skip_done')).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
            Text($r('app.string.player_skip_undo')).fontSize(13).fontColor(PlayerColors.ACCENT)
              .height(PlayerSizes.TOUCH_TARGET).padding({ left: 12, right: 12 }).textAlign(TextAlign.Center)
              .onClick((): void => { this.undoSkip(); }).accessibilityText($r('app.string.player_skip_undo_a11y'))
          }
          .height(PlayerSizes.TOUCH_TARGET).padding({ left: 14, right: 4 }).backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE)
          .borderRadius(22).backdropBlur(this.amoled ? 0 : 12)
        } else {
          Row({ space: 8 }) {
            Text(this.skipPromptKind === 'intro' ? $r('app.string.player_skip_intro_action') : $r('app.string.player_skip_outro_action'))
              .fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
            Text(formatTime(this.skipPromptKind === 'intro' ? this.skipIntroEndMs : this.skipOutroEndMs))
              .fontSize(11).fontColor(PlayerColors.TEXT_TERTIARY).fontFeature('"tnum" on')
          }
          .height(PlayerSizes.TOUCH_TARGET).padding({ left: 14, right: 14 }).backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE)
          .borderRadius(22).backdropBlur(this.amoled ? 0 : 12).onClick((): void => { this.skipNow(); })
          .accessibilityText(this.skipPromptKind === 'intro' ? $r('app.string.player_skip_intro_action') : $r('app.string.player_skip_outro_action'))
        }
      }
      .width('100%').height('100%').padding({ top: this.isLandscape ? 72 : 160, left: 16, right: 16 })
      .justifyContent(FlexAlign.Start).alignItems(HorizontalAlign.End).hitTestBehavior(HitTestMode.Transparent)
    }
  }

  @Builder private toastOverlay() {
    if (this.toastVisible && this.toastText.length > 0) {
      Column() {
        Text(this.toastText).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center).textShadow(PlayerShadows.TEXT)
      }
      .width('100%').height('100%').justifyContent(FlexAlign.End).padding({ left: 32, right: 32, bottom: this.safeBottom + 150 })
      .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder private sheetPanel() {
    Column() {
      Row() {
        Text(this.openSheetTitle()).fontSize(17).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Button($r('app.string.action_close')).id(SHEET_CLOSE_FOCUS_ID).height(PlayerSizes.TOUCH_TARGET).fontSize(13)
          .fontColor(PlayerColors.TEXT_SECONDARY).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
          .onClick((): void => { this.closeSheet(); })
          .onKeyPreIme((e: KeyEvent): boolean => this.onSheetCloseKey(e))
          .onBlur((): void => { this.sheetCloseKeys.clear(); }).accessibilityText($r('app.string.action_close'))
      }.width('100%').height(52)

      Scroll(this.sheetScroller) {
        Column({ space: 12 }) {
          if (this.activeSheet === PlayerSheetKind.SPEED) { this.speedSheetBody() }
          else if (this.activeSheet === PlayerSheetKind.AUDIO) { this.audioSheetBody() }
          else if (this.activeSheet === PlayerSheetKind.SUBTITLE) { this.subtitleSheetBody() }
          else if (this.activeSheet === PlayerSheetKind.RATIO) { this.ratioSheetBody() }
          else if (this.activeSheet === PlayerSheetKind.PLAYBACK) { this.playbackSheetBody() }
          else if (this.activeSheet === PlayerSheetKind.MEDIA_INFO) { this.mediaInfoSheetBody() }
          else if (this.activeSheet === PlayerSheetKind.BOOKMARK) { this.bookmarkSheetBody() }
          else if (this.activeSheet === PlayerSheetKind.SKIP) { this.skipSheetBody() }
          else if (this.activeSheet === PlayerSheetKind.MORE) { this.moreSheetBody() }
          else if (this.activeSheet === PlayerSheetKind.SHORTCUTS) { this.shortcutsSheetBody() }
          else if (this.activeSheet === PlayerSheetKind.CAST) { this.castSheetBody() }
        }.width('100%').padding({ top: 10, bottom: 8 })
      }
      .width('100%').constraintSize({ maxHeight: this.isLandscape ? 280 : 440 }).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.Spring)
    }
    .width('100%').constraintSize({ maxWidth: PlayerSizes.SHEET_MAX_WIDTH })
    .padding({ left: 16, right: 16, top: 8, bottom: this.safeBottom + 12 })
    .backgroundColor(PlayerColors.SURFACE_PANEL).borderRadius({ topLeft: 20, topRight: 20 })
    .border({ width: 1, color: PlayerColors.BORDER }).translate({ y: this.sheetOffset })
    .hitTestBehavior(HitTestMode.Default).focusable(this.sheetOpen && !this.locked)
  }

  @Builder private sheetOverlay() {
    if (this.activeSheet !== PlayerSheetKind.NONE) {
      Stack({ alignContent: Alignment.Bottom }) {
        Column().width('100%').height('100%').backgroundColor('#000000').opacity(this.sheetScrimOpacity)
          .hitTestBehavior(this.sheetOpen ? HitTestMode.Block : HitTestMode.None)
          .onClick((): void => { this.closeSheet(); }).focusable(false).accessibilityLevel('no-hide-descendants')
        Row() { this.sheetPanel() }.width('100%').justifyContent(FlexAlign.Center)
      }.width('100%').height('100%').hitTestBehavior(HitTestMode.Default)
    }
  }

  @Builder private speedSheetBody() {
    Text('当前 ' + formatSpeed(this.speedValue) + ' · 长按画面可临时 2x').fontSize(12).fontColor(PlayerColors.TEXT_TERTIARY).width('100%')
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(PlayerSpeedPresets.VALUES, (rate: number): void => {
        Button(formatSpeed(rate)).width(84).height(PlayerSizes.TOUCH_TARGET).fontSize(13)
          .fontColor(Math.abs(this.speedValue - rate) < 0.001 ? PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
          .backgroundColor(Math.abs(this.speedValue - rate) < 0.001 ? PlayerColors.ACCENT : PlayerColors.SURFACE_CHIP)
          .borderRadius(12).margin({ right: 8, bottom: 8 }).onClick((): void => { this.changeSpeed(rate); })
          .accessibilityText('设置倍速 ' + formatSpeed(rate)).accessibilitySelected(Math.abs(this.speedValue - rate) < 0.001)
      }, (rate: number): string => rate.toString())
    }.width('100%')
    Text('0.5x–4.0x · 长按画面可临时加速').fontSize(10).fontColor(PlayerColors.TEXT_DISABLED).width('100%').maxLines(2)
  }

  @Builder private audioSheetBody() {
    Text('内封音轨 ' + this.audioTracks().length + ' 条 · 点击切换').fontSize(12).fontColor(PlayerColors.TEXT_TERTIARY).width('100%')
    if (this.audioTracks().length === 0) {
      Text('此片源没有可切换音轨').fontSize(14).fontColor(PlayerColors.TEXT_SECONDARY).width('100%').padding({ top: 12, bottom: 12 })
    } else {
      ForEach(this.audioTracks(), (track: TrackInfo, index: number): void => {
        this.trackRow(track, index + 1, track.selected, (): void => { this.selectAudioTrack(track); })
      }, (track: TrackInfo): string => 'audio-' + track.index)
    }
  }

  @Builder private subtitleSheetBody() {
    if (this.blocksSubtitleFiles()) {
      Text($r('app.string.player_subtitle_dash_embedded_active')).fontSize(11).fontColor(PlayerColors.TEXT_TERTIARY).width('100%')
    } else if (this.canUseExternalSubtitle(SUBTITLE_TARGET_PRIMARY)) {
      this.subtitleTrackSection(SUBTITLE_TARGET_PRIMARY)
    }
    if (!this.blocksSubtitleFiles()) {
      this.toggleCard({
        title: '双字幕', hint: '主字幕在下方，副字幕在上方；每条字幕最多 2 行', a11y: '双字幕',
        isOn: this.subtitleDual, onToggle: (): void => { this.setSubtitleDual(!this.subtitleDual); }
      })
    }
    if (this.subtitleDual && this.canUseExternalSubtitle(SUBTITLE_TARGET_SECONDARY)) { this.subtitleTrackSection(SUBTITLE_TARGET_SECONDARY) }
    if (!this.blocksSubtitleFiles() && (this.canUseExternalSubtitle(SUBTITLE_TARGET_PRIMARY) || this.subtitleDual)) {
      Text('字幕延迟').fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY).fontWeight(FontWeight.Medium).width('100%')
      Text('正值字幕更晚、负值更早；每轨范围 ±60 秒，可按 10/50/100ms 调整。').fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).width('100%').maxLines(2)
      if (this.canUseExternalSubtitle(SUBTITLE_TARGET_PRIMARY)) { this.subtitleOffsetRow(SUBTITLE_TARGET_PRIMARY) }
      if (this.subtitleDual && this.canUseExternalSubtitle(SUBTITLE_TARGET_SECONDARY)) { this.subtitleOffsetRow(SUBTITLE_TARGET_SECONDARY) }
    }
    this.subtitleStyleSection()
    Text(this.resourceText($r('app.string.player_subtitle_embedded_count'), this.subtitleTracks().length))
      .fontSize(12).fontColor(PlayerColors.TEXT_SECONDARY).width('100%')
    if (this.subtitleTracks().length === 0) {
      Text($r('app.string.player_subtitle_embedded_none')).fontSize(11).fontColor(PlayerColors.TEXT_DISABLED).width('100%').maxLines(2)
    } else {
      ForEach(this.subtitleTracks(), (track: TrackInfo, index: number): void => {
        this.trackRow(track, index + 1, !this.preferSubtitleFiles() && this.embeddedSubtitle.trackIndex === track.index,
          (): void => { this.chooseEmbeddedSubtitle(track.index); })
      }, (track: TrackInfo): string => 'subtitle-' + track.index)
      if (this.embeddedSubtitleDisplay !== EmbeddedSubtitleDisplay.FOLLOW_TRACK) {
        Text(this.embeddedSubtitleDisplay === EmbeddedSubtitleDisplay.OFF ? $r('app.string.player_subtitle_embedded_off_confirmed') :
          (this.controller?.currentItem?.spec.kind === MediaKind.FD ? $r('app.string.player_subtitle_embedded_hidden_local') : $r('app.string.player_subtitle_embedded_hidden')))
          .fontSize(10).fontColor(PlayerColors.TEXT_SECONDARY).width('100%')
      } else if (this.embeddedSubtitle.selecting) {
        Text($r('app.string.player_subtitle_embedded_switching')).fontSize(10).fontColor(PlayerColors.TEXT_SECONDARY).width('100%')
      } else if (this.displaysEmbeddedSubtitle()) {
        Text($r('app.string.player_subtitle_embedded_active')).fontSize(10).fontColor(PlayerColors.TEXT_SECONDARY).width('100%')
      } else if (!this.subtitleFilePreferred && this.embeddedSubtitle.waitingForText) {
        Text($r('app.string.player_subtitle_no_cue_file')).fontSize(10).fontColor(PlayerColors.TEXT_SECONDARY).width('100%')
      } else if (this.embeddedSubtitleSelectionFailed && this.embeddedSubtitle.trackIndex < 0) {
        Text($r('app.string.player_subtitle_unconfirmed_file')).fontSize(10).fontColor(PlayerColors.TEXT_SECONDARY).width('100%')
      }
      if (this.embeddedSubtitleEnabled()) {
        Button(this.controller?.currentItem?.spec.kind === MediaKind.FD ?
          $r('app.string.player_subtitle_embedded_hide') : $r('app.string.player_subtitle_embedded_off'))
          .height(PlayerSizes.TOUCH_TARGET).onClick((): void => { this.chooseEmbeddedSubtitle(-1); })
      }
    }
    if (this.subtitleNote.length > 0) {
      Text(this.subtitleNote).fontSize(10).fontColor(PlayerColors.TEXT_SECONDARY).width('100%')
        .maxLines(4).padding(10).backgroundColor('#1A5AA7FF').borderRadius(10)
    }
    Button('关闭全部字幕').height(PlayerSizes.TOUCH_TARGET).width('100%').fontSize(13)
      .fontColor(this.subtitleActive() ? PlayerColors.TEXT_PRIMARY : PlayerColors.TEXT_DISABLED)
      .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12).enabled(this.subtitleActive())
      .onClick((): void => { this.clearAllSubtitles(); }).accessibilityText('关闭全部字幕')
  }

  @Builder private subtitleTrackSection(target: number) {
    Column({ space: 6 }) {
      Row() {
        Text(target === SUBTITLE_TARGET_PRIMARY ? '主字幕' : '副字幕').fontSize(13).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY).layoutWeight(1)
        if (this.subtitleHasTrack(target)) {
          Text('已加载').fontSize(10).fontColor(PlayerColors.ACCENT).padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE).borderRadius(8)
        }
      }.width('100%')
      Text(this.subtitleTrackTitle(target)).fontSize(14).fontColor(PlayerColors.TEXT_PRIMARY).width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.subtitleTrackMeta(target)).fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).width('100%').maxLines(2)
      if (this.subtitleHasTrack(target)) {
        Text('编码：' + this.subtitleEncodingText(target)).fontSize(10).fontColor(PlayerColors.TEXT_SECONDARY).width('100%').maxLines(1)
      }
      Row({ space: 8 }) {
        Button(this.subtitleHasTrack(target) ? $r('app.string.player_subtitle_replace_file') : $r('app.string.player_subtitle_pick_file'))
          .height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(12).fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.CONTROL_CHIP).borderRadius(10).border({ width: 1, color: PlayerColors.BORDER })
          .enabled(!this.subtitlePickerBusy).onClick((): void => { this.pickSubtitle(target); })
          .accessibilityText(this.resourceText($r('app.string.player_subtitle_pick_file')))
        Button('关闭').height(PlayerSizes.TOUCH_TARGET).width(68).fontSize(12)
          .fontColor(this.subtitleHasTrack(target) ? PlayerColors.TEXT_PRIMARY : PlayerColors.TEXT_DISABLED)
          .backgroundColor(PlayerColors.CONTROL_CHIP).borderRadius(10).border({ width: 1, color: PlayerColors.BORDER })
          .enabled(this.subtitleHasTrack(target)).onClick((): void => { this.clearSubtitle(target); }).accessibilityText('关闭该字幕')
      }.width('100%')
      if (this.subtitleHasTrack(target) && (target !== SUBTITLE_TARGET_PRIMARY || this.pgsLabel.length === 0)) {
        Column({ space: 4 }) {
          Text('手动编码（识别错误时使用）').fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(SubtitleEncodings.MANUAL_CHOICES, (choice: string): void => {
              Button(SubtitleEncodings.label(choice)).height(PlayerSizes.TOUCH_TARGET).fontSize(11)
                .fontColor(choice === this.subtitleEncodingChoice(target) ? PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
                .backgroundColor(choice === this.subtitleEncodingChoice(target) ? PlayerColors.ACCENT : PlayerColors.CONTROL_CHIP)
                .borderRadius(9).padding({ left: 10, right: 10 }).margin({ right: 6, bottom: 6 })
                .enabled(!this.subtitlePickerBusy).onClick((): void => { this.setSubtitleEncoding(target, choice); })
                .accessibilityText('字幕编码 ' + SubtitleEncodings.label(choice))
            }, (choice: string): string => choice)
          }.width('100%')
        }.width('100%')
      }
    }.width('100%').padding(10).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
  }

  @Builder private subtitleOffsetRow(target: number) {
    Column({ space: 6 }) {
      Row() {
        Text(target === SUBTITLE_TARGET_PRIMARY ? '主字幕延迟' : '副字幕延迟').fontSize(12).fontColor(PlayerColors.TEXT_SECONDARY).layoutWeight(1)
        Text(SubtitleTime.formatOffset(this.subtitleOffsetValue(target))).fontSize(13).fontColor(PlayerColors.ACCENT).fontFeature('"tnum" on')
      }.width('100%')
      Row({ space: 6 }) {
        ForEach(SubtitleLimits.OFFSET_STEPS, (step: number): void => {
          Button(step + 'ms').height(PlayerSizes.TOUCH_TARGET).fontSize(11)
            .fontColor(this.subtitleOffsetStep === step ? PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
            .backgroundColor(this.subtitleOffsetStep === step ? PlayerColors.ACCENT : PlayerColors.CONTROL_CHIP)
            .borderRadius(9).padding({ left: 10, right: 10 }).onClick((): void => { this.subtitleOffsetStep = step; })
            .accessibilityText('延迟步进 ' + step + ' 毫秒')
        }, (step: number): string => step.toString())
      }.width('100%')
      Row({ space: 6 }) {
        Button('-' + this.subtitleOffsetStep + 'ms').height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(11)
          .fontColor(PlayerColors.TEXT_PRIMARY).backgroundColor(PlayerColors.CONTROL_CHIP).borderRadius(9)
          .onClick((): void => { this.adjustSubtitleOffset(target, -this.subtitleOffsetStep); })
          .accessibilityText('字幕提前 ' + this.subtitleOffsetStep + ' 毫秒')
        Button('归零').height(PlayerSizes.TOUCH_TARGET).width(58).fontSize(11)
          .fontColor(PlayerColors.TEXT_PRIMARY).backgroundColor(PlayerColors.CONTROL_CHIP).borderRadius(9)
          .onClick((): void => { this.resetSubtitleOffset(target); }).accessibilityText('字幕延迟归零')
        Button('+' + this.subtitleOffsetStep + 'ms').height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(11)
          .fontColor(PlayerColors.TEXT_PRIMARY).backgroundColor(PlayerColors.CONTROL_CHIP).borderRadius(9)
          .onClick((): void => { this.adjustSubtitleOffset(target, this.subtitleOffsetStep); })
          .accessibilityText('字幕延后 ' + this.subtitleOffsetStep + ' 毫秒')
      }.width('100%')
    }.width('100%').padding(10).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
  }

  @Builder private subtitleStyleSection() {
    Column({ space: 8 }) {
      Text('字幕样式').fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY).fontWeight(FontWeight.Medium).width('100%')
      Row({ space: 6 }) {
        Text('字号').fontSize(11).fontColor(PlayerColors.TEXT_SECONDARY).width(48)
        this.subtitleFontChip('小', 2.4)
        this.subtitleFontChip('标准', 3.2)
        this.subtitleFontChip('大', 4.2)
      }.width('100%')
      Row({ space: 6 }) {
        Text('颜色').fontSize(11).fontColor(PlayerColors.TEXT_SECONDARY).width(48)
        this.subtitleColorChip('白', '#FFFFFF')
        this.subtitleColorChip('黄', '#FFE066')
        this.subtitleColorChip('青', '#66E0FF')
        this.subtitleColorChip('绿', '#8CFF9E')
      }.width('100%')
      this.styleToggle({ label: '描边', isOn: this.subtitleOutline, a11y: '字幕描边', onChange: (v: boolean): void => { this.subtitleOutline = v; this.commitSubtitleStyle(); } })
      this.styleToggle({ label: '阴影', isOn: this.subtitleShadow, a11y: '字幕阴影', onChange: (v: boolean): void => { this.subtitleShadow = v; this.commitSubtitleStyle(); } })
      this.styleToggle({ label: '背景', isOn: this.subtitleBackground, a11y: '字幕背景', onChange: (v: boolean): void => { this.subtitleBackground = v; this.commitSubtitleStyle(); } })
      Row({ space: 6 }) {
        Text('位置').fontSize(11).fontColor(PlayerColors.TEXT_SECONDARY).width(48)
        this.subtitlePosChip('底部', SubtitlePosition.BOTTOM)
        this.subtitlePosChip('居中', SubtitlePosition.MIDDLE)
        this.subtitlePosChip('顶部', SubtitlePosition.TOP)
      }.width('100%')
    }.width('100%').padding(10).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
  }

  @Builder private subtitleFontChip(label: string, pct: number) {
    Button(label).height(PlayerSizes.TOUCH_TARGET).fontSize(11)
      .fontColor(Math.abs(this.subtitleFontPct - pct) < 0.01 ? PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
      .backgroundColor(Math.abs(this.subtitleFontPct - pct) < 0.01 ? PlayerColors.ACCENT : PlayerColors.CONTROL_CHIP).borderRadius(9)
      .padding({ left: 10, right: 10 }).onClick((): void => { this.subtitleFontPct = pct; this.commitSubtitleStyle(); })
      .accessibilityText(label).accessibilitySelected(Math.abs(this.subtitleFontPct - pct) < 0.01)
  }

  @Builder private subtitlePosChip(label: string, pos: SubtitlePosition) {
    Button(label).height(PlayerSizes.TOUCH_TARGET).fontSize(11)
      .fontColor(this.subtitlePosition === pos ? PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
      .backgroundColor(this.subtitlePosition === pos ? PlayerColors.ACCENT : PlayerColors.CONTROL_CHIP).borderRadius(9)
      .padding({ left: 10, right: 10 }).onClick((): void => { this.subtitlePosition = pos; this.commitSubtitleStyle(); })
      .accessibilityText(label).accessibilitySelected(this.subtitlePosition === pos)
  }

  @Builder private subtitleColorChip(label: string, color: string) {
    Button(label).height(PlayerSizes.TOUCH_TARGET).fontSize(11).fontColor('#000000').backgroundColor(color).borderRadius(9)
      .border({ width: this.subtitleColor === color ? 2 : 1, color: this.subtitleColor === color ? PlayerColors.ACCENT : PlayerColors.BORDER })
      .padding({ left: 10, right: 10 }).onClick((): void => { this.subtitleColor = color; this.commitSubtitleStyle(); })
      .accessibilityText('字幕颜色 ' + label).accessibilitySelected(this.subtitleColor === color)
  }

  @Builder private ratioSheetBody() {
    Text('当前 ' + this.videoFitLabel() + ' · 默认适应，保持比例留黑边').fontSize(12).fontColor(PlayerColors.TEXT_TERTIARY).width('100%')
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(VIDEO_FIT_OPTIONS, (opt: VideoFitOption): void => {
        Button(opt.label).height(PlayerSizes.TOUCH_TARGET).fontSize(13)
          .fontColor(this.videoFitMode === opt.value ? PlayerColors.ACCENT_ON : PlayerColors.TEXT_PRIMARY)
          .backgroundColor(this.videoFitMode === opt.value ? PlayerColors.ACCENT : PlayerColors.SURFACE_CHIP)
          .borderRadius(12).padding({ left: 16, right: 16 }).margin({ right: 8, bottom: 8 })
          .onClick((): void => { this.applyVideoFit(opt.value, true); })
          .accessibilityText('画面比例 ' + opt.label).accessibilitySelected(this.videoFitMode === opt.value)
      }, (opt: VideoFitOption): string => opt.value)
    }.width('100%')
    Text('适应/填充只改变渲染方式；16:9、4:3、原始会调整画面窗口，其余区域留黑。按文件记忆本次会话内的选择。')
      .fontSize(10).fontColor(PlayerColors.TEXT_DISABLED).width('100%').maxLines(3)
  }

  @Builder private playbackSheetBody() {
    if (this.fileCompletionIndex >= 0) {
      Text($r('app.string.playback_completion_file')).width('100%').fontSize(14).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY)
      Select(completionOverrideOptions($r('app.string.playback_completion_file_inherit')))
        .selected(this.fileCompletionIndex)
        .value(completionOverrideLabel(this.fileCompletionIndex, $r('app.string.playback_completion_file_inherit')))
        .height(PlayerSizes.TOUCH_TARGET).width('100%').enabled(!this.fileCompletionSaving)
        .accessibilityText($r('app.string.playback_completion_file')).onSelect((i: number): void => { this.setFileCompletion(i); })
      Divider().color(PlayerColors.BORDER)
    }
    this.chapterSection()
    Divider().color(PlayerColors.BORDER)
    Text($r('app.string.player_ab_title')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY).width('100%')
    Text(this.abStatusText()).fontSize(12).fontColor(PlayerColors.TEXT_SECONDARY).width('100%')
    Row({ space: 8 }) {
      Button($r('app.string.player_ab_set_start')).height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
        .onClick((): void => { this.setAbA(); }).accessibilityText($r('app.string.player_ab_set_start_a11y'))
      Button($r('app.string.player_ab_set_end')).height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
        .onClick((): void => { this.setAbB(); }).accessibilityText($r('app.string.player_ab_set_end_a11y'))
      Button($r('app.string.player_ab_clear')).height(PlayerSizes.TOUCH_TARGET).width(72).fontSize(13)
        .fontColor(this.abAMs >= 0 ? PlayerColors.DANGER : PlayerColors.TEXT_DISABLED)
        .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12).enabled(this.abAMs >= 0)
        .onClick((): void => { this.clearAb(false); }).accessibilityText($r('app.string.player_ab_clear_a11y'))
    }.width('100%')
    Text($r('app.string.player_ab_hint', String(AbLoopState.MIN_GAP_MS / 1000))).fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).width('100%').maxLines(3)
    Divider().color(PlayerColors.BORDER)
    Text('逐帧').fontSize(14).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY).width('100%')
    Row({ space: 8 }) {
      Button('上一帧').height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12).onClick((): void => { this.frameStep(-1); }).accessibilityText('上一帧')
      Button('下一帧').height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12).onClick((): void => { this.frameStep(1); }).accessibilityText('下一帧')
    }.width('100%')
    Text(this.frameCounterLabel).fontSize(12).fontColor(PlayerColors.TEXT_SECONDARY).width('100%')
    Text(this.frameStepHint()).fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).width('100%').maxLines(2)
    Divider().color(PlayerColors.BORDER)
    Text($r('app.string.player_sleep_title')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY).width('100%')
    if (this.sleepActiveFlag) {
      Row() {
        Column({ space: 2 }) {
          Text($r('app.string.player_sleep_remaining', this.sleepRemainingLabel())).fontSize(14).fontColor(PlayerColors.ACCENT).fontFeature('"tnum" on')
          Text($r('app.string.player_sleep_fade_hint')).fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Button($r('app.string.player_sleep_cancel')).height(PlayerSizes.TOUCH_TARGET).fontSize(12).fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12).onClick((): void => { this.cancelSleepTimer('user', true); })
          .accessibilityText($r('app.string.player_sleep_cancel_a11y'))
      }.width('100%').padding({ left: 12, right: 8 }).backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE).borderRadius(12).constraintSize({ minHeight: 52 })
    }
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(SLEEP_PRESET_MINUTES, (minutes: number): void => {
        Button($r('app.string.player_sleep_preset', minutes)).height(PlayerSizes.TOUCH_TARGET).fontSize(12)
          .fontColor(PlayerColors.TEXT_PRIMARY).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
          .padding({ left: 14, right: 14 }).margin({ right: 8, bottom: 8 }).onClick((): void => { this.startSleepTimer(minutes, 'preset'); })
          .accessibilityText($r('app.string.player_sleep_preset_a11y', minutes))
      }, (m: number): string => m.toString())
    }.width('100%')
    Row({ space: 8 }) {
      TextInput({ text: this.sleepCustomText, placeholder: $r('app.string.player_sleep_placeholder', SLEEP_MIN_MINUTES, SLEEP_MAX_MINUTES) })
        .height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
        .placeholderColor(PlayerColors.TEXT_TERTIARY).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
        .type(InputType.Number).maxLength(3)
        .onFocus((): void => { this.sheetInputFocused = true; }).onBlur((): void => { this.sheetInputFocused = false; })
        .onChange((v: string): void => { this.sleepCustomText = v; }).accessibilityText($r('app.string.player_sleep_custom_a11y'))
      Button($r('app.string.player_sleep_start')).height(PlayerSizes.TOUCH_TARGET).width(72).fontSize(13)
        .fontColor(PlayerColors.TEXT_PRIMARY).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
        .onClick((): void => { this.startSleepTimerFromInput(); }).accessibilityText($r('app.string.player_sleep_start_a11y'))
    }.width('100%')
    Text($r('app.string.player_sleep_lifecycle_hint')).fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).width('100%').maxLines(2)
    Divider().color(PlayerColors.BORDER)
    this.toggleCard({
      title: $r('app.string.player_keep_screen_title'), hint: $r('app.string.player_keep_screen_hint'),
      a11y: this.resourceText($r('app.string.player_keep_screen_title')),
      isOn: this.keepScreenEnabled, onToggle: (): void => { this.setKeepScreenEnabled(!this.keepScreenEnabled); }
    })
    Button($r('app.string.more_media_info')).height(PlayerSizes.TOUCH_TARGET).width('100%').fontSize(13)
      .fontColor(PlayerColors.TEXT_PRIMARY).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
      .onClick((): void => { this.openMediaInfo(); }).accessibilityText($r('app.string.more_media_info'))
  }

  @Builder private chapterSection() {
    Row() {
      Column({ space: 2 }) {
        Text('章节').fontSize(14).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY)
        Text(this.chapterInfoText).fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Button(this.chapterList.length > 0 ? '刷新' : '检测').height(PlayerSizes.TOUCH_TARGET).width(64).fontSize(12)
        .fontColor(PlayerColors.TEXT_PRIMARY).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
        .onClick((): void => { this.showChapterInfo(); }).accessibilityText('检测当前源章节')
    }.width('100%').constraintSize({ minHeight: PlayerSizes.TOUCH_TARGET })
    if (this.chapterLoading) {
      Row({ space: 8 }) {
        LoadingProgress().width(20).height(20).color(PlayerColors.TEXT_SECONDARY)
        Text('请稍候…').fontSize(12).fontColor(PlayerColors.TEXT_SECONDARY)
      }.width('100%').height(PlayerSizes.TOUCH_TARGET).accessibilityText('正在解析章节')
    } else if (this.chapterList.length > 0) {
      Row({ space: 8 }) {
        Text('共 ' + this.chapterList.length + ' 章 · 当前第 ' + (this.currentChapterIndex() + 1) + ' 章')
          .fontSize(11).fontColor(PlayerColors.TEXT_SECONDARY).layoutWeight(1).maxLines(1)
        Button('上一章').height(PlayerSizes.TOUCH_TARGET).fontSize(12).fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(10).onClick((): void => { this.chapterJump(-1); }).accessibilityText('上一章')
        Button('下一章').height(PlayerSizes.TOUCH_TARGET).fontSize(12).fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(10).onClick((): void => { this.chapterJump(1); }).accessibilityText('下一章')
      }.width('100%')
      ForEach(this.chapterList.slice(0, 200), (chapter: ChapterInfo, index: number): void => {
        Row({ space: 8 }) {
          Text(formatTime(chapter.startMs)).fontSize(11).fontFeature('"tnum" on').width(52)
            .fontColor(index === this.currentChapterIndex() ? PlayerColors.ACCENT : PlayerColors.TEXT_TERTIARY)
          Text(chapter.title.length > 0 ? chapter.title : '章节 ' + (index + 1)).fontSize(13).layoutWeight(1).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .fontColor(index === this.currentChapterIndex() ? PlayerColors.ACCENT : PlayerColors.TEXT_PRIMARY)
          if (index === this.currentChapterIndex()) { Text('当前').fontSize(10).fontColor(PlayerColors.ACCENT) }
        }
        .width('100%').constraintSize({ minHeight: PlayerSizes.TOUCH_TARGET }).padding({ left: 10, right: 10 }).borderRadius(10)
        .backgroundColor(index === this.currentChapterIndex() ? PlayerColors.SURFACE_CHIP_ACTIVE : PlayerColors.SURFACE_CHIP)
        .onClick((): void => { this.chapterJumpTo(index); }).accessibilityGroup(true)
        .accessibilityText('章节 ' + (index + 1) + ' ' + chapter.title + ' ' + formatTime(chapter.startMs))
        .accessibilitySelected(index === this.currentChapterIndex())
      }, (chapter: ChapterInfo, index: number): string => chapter.startMs + '-' + index)
      if (this.chapterList.length > 200) { Text('仅显示前 200 章').fontSize(10).fontColor(PlayerColors.TEXT_DISABLED).width('100%') }
    }
  }

  @Builder private mediaInfoSheetBody() {
    if (this.mediaInfoRows.length === 0) {
      Text($r('app.string.player_media_info_empty')).fontSize(12).fontColor(PlayerColors.TEXT_TERTIARY).width('100%')
    } else {
      ForEach(this.mediaInfoRows, (row: MediaInfoRow): void => {
        Row() {
          Text(row.label).width(88).fontSize(12).fontColor(PlayerColors.TEXT_TERTIARY).maxLines(1)
          Text(row.value).layoutWeight(1).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
            .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis }).copyOption(CopyOptions.LocalDevice)
        }
        .width('100%').constraintSize({ minHeight: PlayerSizes.TOUCH_TARGET }).padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(10).alignItems(VerticalAlign.Center)
        .accessibilityGroup(true).accessibilityText($r('app.string.player_media_info_row', row.label, row.value))
      }, (row: MediaInfoRow): string => row.label)
      Button(this.mediaInfoCopyBusy ? $r('app.string.player_media_info_copying') : $r('app.string.player_media_info_copy'))
        .height(PlayerSizes.TOUCH_TARGET).width('100%').fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12).enabled(!this.mediaInfoCopyBusy)
        .onClick((): void => { this.copyMediaInfo(); }).accessibilityText($r('app.string.player_media_info_copy'))
    }
    Text($r('app.string.player_media_info_hint')).fontSize(10).fontColor(PlayerColors.TEXT_DISABLED).width('100%').maxLines(3)
  }

  @Builder private bookmarkSheetBody() {
    Text(this.resourceText($r('app.string.bookmark_here')) + ' ' + formatTime(this.shownPositionMs))
      .fontSize(12).fontColor(PlayerColors.TEXT_TERTIARY).width('100%')
    Row({ space: 8 }) {
      TextInput({ text: this.bookmarkNote, placeholder: $r('app.string.bookmark_placeholder') })
        .layoutWeight(1).height(PlayerSizes.TOUCH_TARGET).fontSize(13).maxLength(200)
        .onFocus((): void => { this.sheetInputFocused = true; }).onBlur((): void => { this.sheetInputFocused = false; })
        .onChange((v: string): void => { this.bookmarkNote = v; })
      Button($r('app.string.bookmark_add')).height(PlayerSizes.TOUCH_TARGET).fontSize(13)
        .enabled(!this.bookmarkBusy && !this.bookmarkLoadFailed).onClick((): void => { this.addBookmark(); })
    }.width('100%')
    if (this.bookmarkLoadFailed) {
      Text($r('app.string.bookmark_load_failed')).fontSize(12).fontColor(PlayerColors.DANGER).width('100%').padding({ top: 8, bottom: 8 })
    } else if (this.bookmarkList.length === 0) {
      Text($r('app.string.bookmark_empty')).fontSize(12).fontColor(PlayerColors.TEXT_SECONDARY).width('100%').padding({ top: 8, bottom: 8 })
    } else {
      ForEach(this.bookmarkList, (entry: BookmarkEntry): void => {
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(formatTime(entry.timeMs)).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY).width('100%')
            Text(entry.note.length > 0 ? entry.note : $r('app.string.bookmark_no_note'))
              .fontSize(11).fontColor(PlayerColors.TEXT_SECONDARY).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start).onClick((): void => { this.jumpBookmark(entry); })
          Text($r('app.string.bookmark_delete')).fontSize(11).fontColor(PlayerColors.DANGER).height(PlayerSizes.TOUCH_TARGET)
            .padding({ left: 8, right: 8 }).textAlign(TextAlign.Center).onClick((): void => { this.deleteBookmark(entry); })
        }.width('100%').padding({ top: 6, bottom: 6, left: 10, right: 4 }).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(10)
      }, (e: BookmarkEntry): string => e.id + '|' + e.timeMs + '|' + e.note)
    }
    Button($r('app.string.bookmark_export')).height(PlayerSizes.TOUCH_TARGET).fontSize(13)
      .enabled(!this.bookmarkBusy && !this.bookmarkLoadFailed && this.bookmarkList.length > 0)
      .onClick((): void => { this.exportBookmarks(); })
  }

  @Builder private skipSheetBody() {
    this.toggleCard({
      title: $r('app.string.player_skip_prompt_setting'), hint: $r('app.string.player_skip_prompt_setting_hint'),
      a11y: this.resourceText($r('app.string.player_skip_prompt_setting')),
      isOn: this.skipEnabled, onToggle: (): void => { this.toggleSkipEnabled(); }
    })
    Text(this.skipStatusText()).fontSize(12).fontColor(PlayerColors.TEXT_SECONDARY).width('100%').maxLines(2)
    Text($r('app.string.player_skip_mark_hint')).fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).width('100%').maxLines(3)
    Row({ space: 8 }) {
      Button($r('app.string.player_skip_intro_start')).height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(this.skipPendingKind === 'intro' ? PlayerColors.SURFACE_CHIP_ACTIVE : PlayerColors.SURFACE_CHIP)
        .borderRadius(10).onClick((): void => { this.markSkipStart('intro'); }).accessibilityText($r('app.string.player_skip_intro_start_a11y'))
      Button($r('app.string.player_skip_intro_end')).height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(10)
        .enabled(this.skipPendingKind === 'intro' && this.skipPendingStartMs >= 0)
        .opacity(this.skipPendingKind === 'intro' && this.skipPendingStartMs >= 0 ? 1 : 0.45)
        .onClick((): void => { this.markSkipEnd('intro'); }).accessibilityText($r('app.string.player_skip_intro_end_a11y'))
    }.width('100%')
    Row({ space: 8 }) {
      Button($r('app.string.player_skip_outro_start')).height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(this.skipPendingKind === 'outro' ? PlayerColors.SURFACE_CHIP_ACTIVE : PlayerColors.SURFACE_CHIP)
        .borderRadius(10).onClick((): void => { this.markSkipStart('outro'); }).accessibilityText($r('app.string.player_skip_outro_start_a11y'))
      Button($r('app.string.player_skip_outro_end')).height(PlayerSizes.TOUCH_TARGET).layoutWeight(1).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
        .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(10)
        .enabled(this.skipPendingKind === 'outro' && this.skipPendingStartMs >= 0)
        .opacity(this.skipPendingKind === 'outro' && this.skipPendingStartMs >= 0 ? 1 : 0.45)
        .onClick((): void => { this.markSkipEnd('outro'); }).accessibilityText($r('app.string.player_skip_outro_end_a11y'))
    }.width('100%')
    Button($r('app.string.player_skip_clear')).height(PlayerSizes.TOUCH_TARGET).width('100%').fontSize(13).fontColor('#FF8A80')
      .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(10).onClick((): void => { this.clearSkipMarks(); })
      .accessibilityText($r('app.string.player_skip_clear'))
    Text($r('app.string.player_skip_undo_hint', SKIP_UNDO_WINDOW_MS / 1000)).fontSize(10).fontColor(PlayerColors.TEXT_DISABLED).width('100%').maxLines(3)
  }

  @Builder private shortcutsSheetBody() {
    Text($r('app.string.shortcuts_keyboard')).width('100%').fontSize(14).lineHeight(22).fontColor(PlayerColors.TEXT_PRIMARY)
    Text($r('app.string.shortcuts_gamepad')).width('100%').fontSize(14).lineHeight(22).fontColor(PlayerColors.TEXT_PRIMARY)
    Text($r('app.string.shortcuts_focus')).width('100%').fontSize(13).fontColor(PlayerColors.TEXT_SECONDARY)
  }

  @Builder private moreSheetBody() {
    this.settingsEntry($r('app.string.more_playback_settings'), $r('app.string.more_playback_settings_hint'), (): void => { this.openSheet(PlayerSheetKind.PLAYBACK); })
    this.settingsEntry($r('app.string.more_media_info'), $r('app.string.more_media_info_hint'), (): void => { this.openMediaInfo(); })
    this.settingsEntry($r('app.string.bookmark_title'), $r('app.string.bookmark_hint'), (): void => { this.openBookmarkSheet(); })
    this.settingsEntry($r('app.string.skip_title'), $r('app.string.skip_hint'), (): void => { this.openSkipSheet(); })
    this.settingsEntry($r('app.string.screenshot_title'), $r('app.string.screenshot_hint'), (): void => { this.captureScreenshot(); })
    if (this.shortcutDeviceSeen) {
      this.settingsEntry($r('app.string.shortcuts_title'), $r('app.string.shortcuts_hint'), (): void => { this.openSheet(PlayerSheetKind.SHORTCUTS); })
    }
    if (this.isCompactPortrait) {
      this.toggleCard({
        title: $r('app.string.more_one_hand'), hint: $r('app.string.more_one_hand_desc'),
        a11y: this.resourceText($r('app.string.more_one_hand')),
        isOn: this.oneHandMode, onToggle: (): void => { this.setOneHand(!this.oneHandMode); }
      })
    }
    Row() {
      Column({ space: 2 }) {
        Text($r('app.string.more_rotate')).fontSize(14).fontColor(PlayerColors.TEXT_PRIMARY)
        Text(this.isLandscape ? $r('app.string.more_rotate_hint_landscape') : $r('app.string.more_rotate_hint_portrait'))
          .fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).maxLines(2)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text($r('app.string.more_switch')).fontSize(12).fontColor(PlayerColors.ACCENT).padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE).borderRadius(8)
    }
    .width('100%').height(52).padding({ left: 12, right: 12 }).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
    .onClick((): void => {
      this.closeSheet();
      setTimeout((): void => { if (!this.disposed) { this.toggleOrientation(); } }, PlayerMotion.SHEET_LARGE_MS + 40);
    })
    .accessibilityGroup(true).accessibilityText($r('app.string.more_a11y_rotate'))
    .accessibilityDescription(this.isLandscape ? $r('app.string.more_a11y_landscape') : $r('app.string.more_a11y_portrait'))
    if (this.videoScale > 1.01) {
      Button($r('app.string.more_reset_zoom', this.videoScale.toFixed(1))).height(PlayerSizes.TOUCH_TARGET).width('100%')
        .fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY).backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
        .onClick((): void => { this.resetZoom(true); }).accessibilityText($r('app.string.more_reset_zoom_a11y'))
    }
    Text($r('app.string.settings_scope_note')).fontSize(10).fontColor(PlayerColors.TEXT_DISABLED).width('100%').maxLines(6)
  }

  @Builder private settingsEntry(title: Resource, hint: Resource, action: () => void) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(title).fontSize(14).fontColor(PlayerColors.TEXT_PRIMARY)
        Text(hint).fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('›').fontSize(20).fontColor(PlayerColors.TEXT_SECONDARY)
    }
    .width('100%').constraintSize({ minHeight: 52 }).padding({ left: 12, right: 12 })
    .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12).focusable(true).onClick(action)
    .accessibilityGroup(true).accessibilityText(title).accessibilityDescription(hint)
  }

  @Builder private trackRow(track: TrackInfo, ordinal: number, selected: boolean, action: () => void) {
    Row({ space: 10 }) {
      Text(selected ? '●' : '○').fontSize(13).fontColor(selected ? PlayerColors.ACCENT : PlayerColors.TEXT_TERTIARY).width(18).textAlign(TextAlign.Center)
      Column({ space: 2 }) {
        Text(track.kind === TrackKind.AUDIO ? audioTrackLabel(track, ordinal) : subtitleTrackLabel(track, ordinal))
          .fontSize(14).fontColor(PlayerColors.TEXT_PRIMARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('#' + track.index + ' · ' + track.mime + (track.language.length > 0 ? ' · ' + track.language : ''))
          .fontSize(10).fontColor(PlayerColors.TEXT_TERTIARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (selected) {
        Text('当前').fontSize(10).fontColor(PlayerColors.ACCENT).padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(PlayerColors.SURFACE_CHIP_ACTIVE).borderRadius(8)
      }
    }
    .width('100%').height(56).padding({ left: 12, right: 12 }).backgroundColor(selected ? '#1F5AA7FF' : '#14FFFFFF')
    .borderRadius(12).border({ width: 1, color: selected ? PlayerColors.ACCENT : PlayerColors.BORDER }).onClick(action)
    .accessibilityText((track.kind === TrackKind.AUDIO ? '音轨 ' : '字幕轨 ') + ordinal + (selected ? '，当前选中' : ''))
    .accessibilitySelected(selected)
  }

  @Builder private castSheetBody() {
    Column({ space: 12 }) {
      if (this.castActive || this.castConnecting) {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            SymbolGlyph($r('sys.symbol.wireless_projection_fill')).fontSize(20).fontColor([PlayerColors.ACCENT])
            Column({ space: 2 }) {
              Text(this.castDeviceName.length > 0 ? this.castDeviceName : '远端设备').fontSize(14).fontWeight(FontWeight.Medium).fontColor(PlayerColors.TEXT_PRIMARY)
              Text(this.castConnecting ? '正在连接并推送媒体…' :
                (this.castDeviceDetail + (this.castRemoteDurationMs > 0 ? (' · ' + formatTimeWithDuration(this.castRemotePositionMs, this.castRemoteDurationMs)) : '')))
                .fontSize(11).fontColor(PlayerColors.TEXT_SECONDARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Button('退出投屏').height(34).fontSize(12).fontColor(PlayerColors.DANGER).backgroundColor('#26FF6B6B').borderRadius(10)
              .onClick((): void => { this.castService?.stopCast().catch((): void => {}); })
          }.width('100%')
          if (this.castActive) {
            Row({ space: 12 }) {
              Button('快退 15s').layoutWeight(1).height(40).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
                .backgroundColor(PlayerColors.CONTROL_CHIP).borderRadius(10)
                .onClick((): void => { this.castService?.seekRemoteBy(-15000).catch((): void => {}); })
              Button(this.castRemotePlaying ? '暂停' : '播放').layoutWeight(1).height(40).fontSize(13).fontWeight(FontWeight.Medium)
                .fontColor(PlayerColors.ACCENT_ON).backgroundColor(PlayerColors.ACCENT).borderRadius(10)
                .onClick((): void => { this.castService?.toggleRemotePlayPause().catch((): void => {}); })
              Button('快进 15s').layoutWeight(1).height(40).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
                .backgroundColor(PlayerColors.CONTROL_CHIP).borderRadius(10)
                .onClick((): void => { this.castService?.seekRemoteBy(15000).catch((): void => {}); })
            }.width('100%')
          }
        }.width('100%').padding(12).backgroundColor('#1F5AA7FF').borderRadius(12).border({ width: 1, color: PlayerColors.ACCENT })
      }

      Column({ space: 6 }) {
        Text('华为 Cast+ / 鸿蒙系统投播').fontSize(12).fontColor(PlayerColors.TEXT_TERTIARY).width('100%')
        Row({ space: 12 }) {
          Column({ space: 2 }) {
            Text('选择鸿蒙智慧屏、平板或音箱').fontSize(14).fontColor(PlayerColors.TEXT_PRIMARY)
            Text('点击右侧系统投播按钮，支持 Cast+ 与系统已发现设备').fontSize(11).fontColor(PlayerColors.TEXT_TERTIARY).maxLines(2)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          AVCastPicker({
            normalColor: PlayerColors.TEXT_PRIMARY,
            activeColor: PlayerColors.ACCENT,
            colorMode: AVCastPickerColorMode.DARK,
            pickerStyle: AVCastPickerStyle.STYLE_PANEL,
            sessionType: 'video'
          }).width(36).height(36)
        }
        .width('100%').padding({ left: 12, right: 12, top: 10, bottom: 10 })
        .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
      }.width('100%')

      Column({ space: 8 }) {
        Row() {
          Text('DLNA 局域网电视 / 投影仪').fontSize(12).fontColor(PlayerColors.TEXT_TERTIARY).layoutWeight(1)
          if (this.castScanningDlna) {
            Row({ space: 6 }) {
              LoadingProgress().width(16).height(16).color(PlayerColors.ACCENT)
              Text('搜索中…').fontSize(11).fontColor(PlayerColors.TEXT_SECONDARY)
            }
          } else {
            Button('刷新').height(32).fontSize(12).fontColor(PlayerColors.ACCENT).backgroundColor(PlayerColors.CONTROL_CHIP)
              .borderRadius(8).onClick((): void => { this.castService?.scanDlnaDevices().catch((): void => {}); })
          }
        }.width('100%')

        if (this.castDlnaDevices.length > 0) {
          ForEach(this.castDlnaDevices, (dev: DlnaDevice): void => {
            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.TV_tv')).fontSize(20).fontColor([PlayerColors.TEXT_PRIMARY])
              Column({ space: 2 }) {
                Text(dev.name).fontSize(14).fontColor(PlayerColors.TEXT_PRIMARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text((dev.model.length > 0 ? (dev.model + ' · ') : '') + dev.host).fontSize(11).fontColor(PlayerColors.TEXT_TERTIARY).maxLines(1)
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Text(this.castActive && this.castDeviceName === dev.name ? '已连接' : '投屏')
                .fontSize(12).fontColor(PlayerColors.ACCENT)
            }
            .width('100%').constraintSize({ minHeight: 52 }).padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .backgroundColor(this.castActive && this.castDeviceName === dev.name ? '#1F5AA7FF' : PlayerColors.CONTROL_CHIP)
            .borderRadius(12).onClick((): void => { this.castService?.castToDlna(dev).catch((): void => {}); })
          }, (dev: DlnaDevice): string => dev.id)
        } else if (!this.castScanningDlna) {
          Text('暂未发现 DLNA 设备（支持小米 / 索尼 / 海信 / 投影仪 / 乐播 / Kodi）。请确保设备与手机处于同一 Wi-Fi。')
            .fontSize(11).fontColor(PlayerColors.TEXT_TERTIARY).width('100%').padding({ left: 4, right: 4 })
        }
      }.width('100%')

      Column({ space: 6 }) {
        Text('通用局域网流媒体链接').fontSize(12).fontColor(PlayerColors.TEXT_TERTIARY).width('100%')
        Button('生成并复制局域网播放链接').width('100%').height(44).fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY)
          .backgroundColor(PlayerColors.SURFACE_CHIP).borderRadius(12)
          .onClick((): void => { this.copyCastShareUrl(); })
        if (this.castShareUrl.length > 0) {
          Text(this.castShareUrl).fontSize(10).fontColor(PlayerColors.TEXT_SECONDARY).maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').padding({ left: 4, right: 4 })
        }
      }.width('100%')

      if (this.castErrorText.length > 0) {
        Text(this.castErrorText).fontSize(12).fontColor(PlayerColors.DANGER).width('100%')
      }
    }.width('100%')
  }

  @Builder private topBar() {
    Row({ space: 8 }) {
      OsdIconButton({ icon: $r('sys.symbol.chevron_left'), label: this.resourceText($r('app.string.action_back')), active: false, usable: true, action: (): void => { this.goBack(); } })
      Column({ space: 2 }) {
        Text(oneLine(this.titleText)).fontSize(this.isLandscape ? 15 : 16).fontWeight(FontWeight.Medium)
          .fontColor(PlayerColors.TEXT_PRIMARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').textShadow(PlayerShadows.TEXT)
        if (this.sourceSubtitle().length > 0) {
          Text(this.sourceSubtitle()).fontSize(10).fontColor(PlayerColors.TEXT_SECONDARY).textShadow(PlayerShadows.TEXT)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.stateChipVisible()) {
        Text(stateLabel(this.stateText)).fontSize(11).fontColor(PlayerColors.TEXT_SECONDARY)
          .textShadow(PlayerShadows.TEXT).maxLines(1).maxFontScale(1.2)
      }
      if (this.sleepActiveFlag) {
        Text($r('app.string.player_sleep_chip', this.sleepRemainingLabel())).fontSize(10).fontColor(PlayerColors.ACCENT)
          .fontFeature('"tnum" on').textShadow(PlayerShadows.TEXT).maxLines(1).maxFontScale(1.0).accessibilityText($r('app.string.player_sleep_chip_a11y', this.sleepRemainingLabel()))
      }
      if (this.isLandscape) { this.toolRow() }
      OsdIconButton({
        icon: this.castActive ? $r('sys.symbol.wireless_projection_fill') : $r('sys.symbol.wireless_projection'),
        label: this.castActive ? '投屏控制' : '投屏',
        active: this.castActive,
        usable: true,
        action: (): void => { this.openSheet(PlayerSheetKind.CAST); }
      })
      OsdIconButton({ icon: $r('sys.symbol.more'), label: this.resourceText($r('app.string.player_sheet_more_title')), active: false, usable: true, action: (): void => { this.openSheet(PlayerSheetKind.MORE); } })
    }.width('100%').constraintSize({ maxWidth: this.contentMaxWidth() }).height(PlayerSizes.TOP_BAR_HEIGHT)
  }

  @Builder private playPauseButton() {
    Button() {
      SymbolGlyph(this.playing ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill')).fontSize(28)
        .fontColor([PlayerColors.TEXT_PRIMARY]).symbolShadow(PlayerShadows.GLYPH)
    }
    .type(ButtonType.Circle).width(48).height(48).backgroundColor(Color.Transparent)
    .onClick((): void => { this.togglePlayPause(); }).accessibilityText(this.playing ? '暂停' : '播放')
    .accessibilityRole(AccessibilityRoleType.BUTTON)
  }

  @Builder private rightEdgeControls() {
    Column({ space: 10 }) {
      Button() {
        Text(formatSpeed(this.speedValue)).fontSize(13).fontWeight(FontWeight.Medium).textShadow(PlayerShadows.TEXT)
          .fontColor(Math.abs(this.speedValue - 1) > 0.001 ? PlayerColors.ACCENT : PlayerColors.TEXT_PRIMARY)
      }
      .width(PlayerSizes.TOUCH_TARGET).height(PlayerSizes.TOUCH_TARGET).backgroundColor(Color.Transparent).borderRadius(22)
      .onClick((): void => { this.openSheet(PlayerSheetKind.SPEED); })
      .accessibilityText('倍速 ' + formatSpeed(this.speedValue))
      OsdIconButton({ icon: $r('sys.symbol.lock'), label: '锁定播放器触摸', active: this.locked, usable: true, action: (): void => { this.setLocked(true); } })
    }.alignItems(HorizontalAlign.Center)
  }

  @Builder private dragPreviewCard() {
    if (this.dragging && this.previewVisible) {
      Row() {
        Column({ space: 4 }) {
          if (this.previewPixelMap !== undefined && !this.previewFailed) {
            Image(this.previewPixelMap).width(160).height(90).objectFit(ImageFit.Contain).borderRadius(6)
          } else {
            Column() {
              Text(this.previewFailed ? '预览不可用' : '预览加载中…').fontSize(11).fontColor(PlayerColors.TEXT_SECONDARY)
            }.width(160).height(90).justifyContent(FlexAlign.Center).backgroundColor('#66000000').borderRadius(6)
          }
          Text(formatTimeWithDuration(this.previewTimeMs, this.durationMs)).fontSize(11).fontColor(PlayerColors.TEXT_PRIMARY).fontFeature('"tnum" on')
        }.padding(6).backgroundColor('#B3000000').borderRadius(8)
      }
      .width('100%').justifyContent(FlexAlign.Center).translate({ y: -112 }).zIndex(20)
      .hitTestBehavior(HitTestMode.None).accessibilityText('拖动预览 ' + formatTimeWithDuration(this.previewTimeMs, this.durationMs))
    }
  }

  private cancelSliderSeek(): void {
    if (this.sliderSeekItem === undefined) { return; }
    this.sliderSeekItem = undefined; this.dragging = false;
    this.sliderValue = this.durationMs > 0 ? clamp(this.shownPositionMs, 0, this.sliderMax) : 0;
    this.hideDragPreview(); this.hideHud(0);
  }

  private onProgressSliderChange(value: number, mode: SliderChangeMode): void {
    const c = this.controller; const item = c?.currentItem;
    if (item === undefined || c?.isSourceTransitioning() === true || this.disposed || this.pageHidden ||
      !this.windowVisible || this.locked || this.livePlayback || this.durationMs <= 0 || this.hasError()) {
      this.cancelSliderSeek(); return;
    }
    if (mode === SliderChangeMode.Begin) {
      this.sliderSeekItem = item; this.sliderSeekMoved = false; this.beginSeekHaptics(this.positionMs); this.cancelOsdHide();
    } else if (this.sliderSeekItem !== item) { this.cancelSliderSeek(); return; }
    if (mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving) {
      this.sliderValue = value; this.dragging = true; this.dragPreviewMs = value;
      if (mode === SliderChangeMode.Moving) { this.sliderSeekMoved = true; this.previewSeekHaptic(value); }
      this.scheduleDragPreview(value);
      if (!this.previewVisible) {
        this.showHud(PlayerHudKind.SEEK, '定位', formatTimeWithDuration(value, this.durationMs),
          '拖动预览 · 松手跳转', value / Math.max(1, this.durationMs));
      }
      return;
    }
    if (mode === SliderChangeMode.End || (mode === SliderChangeMode.Click && !this.sliderSeekMoved)) {
      this.sliderSeekItem = undefined; this.sliderValue = value; this.dragging = false; this.dragPreviewMs = value;
      this.hideDragPreview(); this.shownPositionMs = value; this.seekTo(value, 'slider');
      this.hideHud(400); this.showOsd(true);
    }
  }

  private abSegmentWeight(startMs: number, endMs: number): number {
    return !(this.durationMs > 0) || endMs <= startMs ? 1 : Math.max(1, (endMs - startMs) / this.durationMs * 10000);
  }

  @Builder private progressRow() {
    Row({ space: 8 }) {
      Text(this.timeLabel()).fontSize(12).fontColor(PlayerColors.TEXT_PRIMARY).fontFeature('"tnum" on')
        .maxLines(1).width(104).accessibilityText('播放进度 ' + this.timeLabel())
      Stack({ alignContent: Alignment.Start }) {
        Slider({ value: this.sliderValue, min: 0, max: this.sliderMax, step: 1, style: SliderStyle.OutSet })
          .width('100%').height(PlayerSizes.SLIDER_HEIGHT).selectedColor(PlayerColors.ACCENT).trackColor(PlayerColors.TRACK)
          .blockColor(PlayerColors.TEXT_PRIMARY).trackThickness(3).enabled(this.durationMs > 0).enableHapticFeedback(false)
          .onChange((v: number, m: SliderChangeMode): void => this.onProgressSliderChange(v, m))
          .accessibilityText('进度条').accessibilityDescription(this.timeLabel()).accessibilityRole(AccessibilityRoleType.SLIDER)
        if (this.durationMs > 0 && this.abAMs >= 0) {
          Row() {
            Blank().layoutWeight(this.abSegmentWeight(0, this.abAMs))
            Column().width(2).height(14).backgroundColor(PlayerColors.ACCENT).borderRadius(1)
            if (this.abBMs > this.abAMs) {
              Column().layoutWeight(this.abSegmentWeight(this.abAMs, this.abBMs)).height(4).backgroundColor('#665AA7FF').borderRadius(2)
              Column().width(2).height(14).backgroundColor(PlayerColors.ACCENT).borderRadius(1)
              Blank().layoutWeight(this.abSegmentWeight(this.abBMs, this.durationMs))
            } else { Blank().layoutWeight(this.abSegmentWeight(this.abAMs, this.durationMs)) }
          }.width('100%').height(PlayerSizes.SLIDER_HEIGHT).alignItems(VerticalAlign.Center)
            .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
        }
        this.dragPreviewCard()
      }.layoutWeight(1).height(PlayerSizes.SLIDER_HEIGHT)
    }.width('100%').height(PlayerSizes.SLIDER_HEIGHT)
  }

  @Builder private toolRow() {
    Row({ space: this.controlGap() }) {
      OsdIconButton({ icon: $r('sys.symbol.music_note_list'), label: '打开音轨面板', active: false, usable: true, action: (): void => { this.openSheet(PlayerSheetKind.AUDIO); } })
      OsdIconButton({ icon: $r('sys.symbol.ellipsis_message'), label: '打开字幕面板', active: this.subtitleActive(), usable: true, action: (): void => { this.openSheet(PlayerSheetKind.SUBTITLE); } })
      OsdIconButton({ icon: $r('sys.symbol.aspectratio'), label: '画面比例 ' + this.videoFitLabel(), active: this.videoFitMode !== VideoFitMode.CONTAIN, usable: true, action: (): void => { this.openSheet(PlayerSheetKind.RATIO); } })
    }.height(PlayerSizes.TOUCH_TARGET).justifyContent(FlexAlign.End)
  }

  @Builder private actionRow() {
    Row() {
      Row({ space: this.actionSpacing() }) {
        OsdIconButton({ icon: $r('sys.symbol.backward_end_fill'), label: '上一个视频', active: false, usable: this.canMovePlaylist(-1), action: (): void => { this.movePlaylist(-1); } })
        OsdIconButton({ icon: $r('sys.symbol.forward_end_fill'), label: '下一个视频', active: false, usable: this.canMovePlaylist(1), action: (): void => { this.movePlaylist(1); } })
        OsdIconButton({ icon: $r('sys.symbol.screen_rotation'), label: '旋转屏幕', active: false, usable: true, action: (): void => { this.toggleOrientation(); } })
      }.layoutWeight(1).justifyContent(FlexAlign.Start)
      this.playPauseButton()
      Row({ space: this.actionSpacing() }) {
        OsdIconButton({ icon: $r('sys.symbol.gobackward_10'), label: '快退 10 秒', active: false, usable: this.durationMs > 0, action: (): void => { this.seekByShortcut(-10000); } })
        OsdIconButton({ icon: $r('sys.symbol.goforward_10'), label: '快进 10 秒', active: false, usable: this.durationMs > 0, action: (): void => { this.seekByShortcut(10000); } })
      }.layoutWeight(1).justifyContent(FlexAlign.End).padding({ right: this.rightSeekInset() })
    }.width('100%').height(48).alignItems(VerticalAlign.Center)
  }

  @Builder private playlistButtons() {
    Row({ space: 16 }) {
      OsdIconButton({ icon: $r('sys.symbol.backward_end_fill'), label: '上一个视频', active: false, usable: this.canMovePlaylist(-1), action: (): void => { this.movePlaylist(-1); } })
      OsdIconButton({ icon: $r('sys.symbol.forward_end_fill'), label: '下一个视频', active: false, usable: this.canMovePlaylist(1), action: (): void => { this.movePlaylist(1); } })
    }.width('100%').justifyContent(FlexAlign.Center)
  }

  @Builder private osdLayer() {
    Column() {
      Column({ space: 6 }) {
        this.topBar()
        if (!this.isLandscape) { Row() { Blank(); this.toolRow() }.width('100%') }
      }
      .width('100%').padding({ left: this.safeLeft + this.sidePadding(), right: this.safeRight + this.sidePadding(), top: this.topPadding(), bottom: 10 })
      .linearGradient({ angle: 180, colors: [[PlayerColors.SCRIM_TOP, 0], [PlayerColors.SCRIM_MID, 0.6], [PlayerColors.SCRIM_CLEAR, 1]] })
      .translate({ y: this.oneHandOffset() })
      Blank().hitTestBehavior(HitTestMode.None)
      Row() {
        Blank().hitTestBehavior(HitTestMode.None)
        this.rightEdgeControls()
      }.width('100%').padding({ left: this.safeLeft + this.sidePadding(), right: this.safeRight + this.sidePadding() }).hitTestBehavior(HitTestMode.None)
      Blank().hitTestBehavior(HitTestMode.None)
      Column() {
        Column({ space: 4 }) {
          if (this.livePlayback) {
            Text($r('app.string.player_live')).fontSize(12).fontWeight(FontWeight.Medium)
              .fontColor(PlayerColors.TEXT_PRIMARY).width('100%').height(PlayerSizes.SLIDER_HEIGHT)
          } else { this.progressRow() }
          this.actionRow()
        }.width('100%').constraintSize({ maxWidth: this.contentMaxWidth() }).alignSelf(ItemAlign.Center)
      }
      .width('100%').padding({ left: this.safeLeft + this.sidePadding(), right: this.safeRight + this.sidePadding(), top: 10, bottom: this.bottomPadding() })
      .linearGradient({ angle: 180, colors: [[PlayerColors.SCRIM_CLEAR, 0], [PlayerColors.SCRIM_MID, 0.4], [PlayerColors.SCRIM_BOTTOM, 1]] })
      .onAreaChange((_old: Area, area: Area): void => { this.updateBottomControlArea(area); })
    }
    .width('100%').height('100%').opacity(this.osdOpacity * this.inlineChromeOpacity).translate({ y: this.osdOffset })
    .hitTestBehavior(this.osdInteractive ? HitTestMode.None : HitTestMode.BLOCK_DESCENDANTS)
    .accessibilityLevel(this.osdInteractive ? 'auto' : 'no-hide-descendants')
    .focusable(this.osdInteractive && !this.locked && !this.hasError() && this.activeSheet === PlayerSheetKind.NONE)
    .onFocus((): void => { this.osdHasFocus = true; this.scheduleOsdHide(); })
    .onBlur((): void => { this.osdHasFocus = false; if (this.playerInputActive()) { this.scheduleOsdHide(); } })
  }

  @Builder private gestureLayer() {
    Column() {
      Text().id(VIDEO_FOCUS_ID).width('100%').height('100%')
        .focusable(!this.locked && !this.hasError() && this.activeSheet === PlayerSheetKind.NONE).defaultFocus(true)
        .focusBox({ margin: LengthMetrics.vp(-4), strokeColor: ColorMetrics.resourceColor(PlayerColors.ACCENT), strokeWidth: LengthMetrics.vp(2) })
        .hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
        .onKeyEvent((e: KeyEvent): boolean => this.onPlayerKey(e, true))
    }
    .width('100%').height('100%').backgroundColor(Color.Transparent)
    .hitTestBehavior(this.locked || this.hasError() || this.activeSheet !== PlayerSheetKind.NONE ? HitTestMode.None : HitTestMode.Default)
    .onAreaChange((_o: Area, n: Area): void => {
      const w = parseFloat(n.width.toString()); const h = parseFloat(n.height.toString());
      if (Number.isFinite(w) && w > 0 && Number.isFinite(h) && h > 0 && (w !== this.viewWidthVp || h !== this.viewHeightVp)) {
        this.viewWidthVp = w; this.viewHeightVp = h; this.recomputeSubtitleLayout();
      }
    })
    .gesture(GestureGroup(GestureMode.Exclusive,
      TapGesture({ count: 2 }).onAction((): void => { this.onVideoDoubleTap(); }),
      TapGesture({ count: 1 }).onAction((): void => { this.onVideoSingleTap(); }),
      LongPressGesture({ repeat: false, duration: 500 }).onAction((): void => { this.onLongPressStart(); })
        .onActionEnd((): void => { this.endLongPressSpeed('release'); }).onActionCancel((): void => { this.endLongPressSpeed('cancel'); }),
      PanGesture({ fingers: 1, direction: PanDirection.All, distance: 8 })
        .onActionStart((e: GestureEvent): void => { this.onPanStart(e); })
        .onActionUpdate((e: GestureEvent): void => { this.onPanUpdate(e); })
        .onActionEnd((): void => { this.onPanEnd(); }).onActionCancel((): void => { this.onPanCancel(); }),
      PinchGesture({ fingers: 2, distance: 5 }).onActionStart((): void => { this.onPinchStart(); })
        .onActionUpdate((e: GestureEvent): void => { this.onPinchUpdate(e); })
        .onActionEnd((): void => { this.onPinchEnd(); }).onActionCancel((): void => { this.onPinchEnd(); })
    ))
    .accessibilityLevel('no-hide-descendants')
  }

  @Builder private subtitleBlock($$: SubtitleBlockProps) {
    if ($$.box.visible && $$.display.hasText()) {
      Column() {
        Text() {
          ForEach($$.display.spans, (span: SubtitleSpanItem, _index: number): void => {
            Span(span.text).fontColor(span.color.length > 0 ? span.color : $$.display.color)
              .fontWeight(span.bold ? FontWeight.Bold : FontWeight.Normal)
              .fontStyle(span.italic ? FontStyle.Italic : FontStyle.Normal)
              .fontSize(this.getUIContext().vp2px(Math.max(1, $$.box.fontSizeVp * Math.max(0.5, span.fontScale))) + 'px')
              .decoration({ type: span.underline ? TextDecorationType.Underline : TextDecorationType.None })
          }, (s: SubtitleSpanItem, i: number): string => i + ':' + s.text + ':' + s.fontScale + ':' + s.color + ':' + s.bold + ':' + s.italic + ':' + s.underline)
        }
        .width('100%').fontSize(this.subtitleFontSizePx($$.box)).fontColor($$.display.color)
        .fontWeight($$.display.bold ? FontWeight.Bold : FontWeight.Normal)
        .fontStyle($$.display.italic ? FontStyle.Italic : FontStyle.Normal)
        .textAlign(this.subtitleTextAlign($$.display)).lineHeight(this.subtitleLineHeightPx($$.box))
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        .textShadow(this.subtitleShadows($$.box)).accessibilityLevel('no-hide-descendants')
      }
      .width($$.box.widthVp).alignItems(HorizontalAlign.Center)
      .padding({ left: $$.box.paddingVp, right: $$.box.paddingVp, top: $$.box.paddingVp * 0.55, bottom: $$.box.paddingVp * 0.55 })
      .backgroundColor(this.subtitleBackgroundColor($$.box)).borderRadius($$.box.backgroundOpacity > 0 ? 8 : 0)
      .position({ x: $$.box.leftVp, y: $$.box.topVp }).hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder private pgsBitmap(layer: SubtitlePgsLayer, placement: () => SubtitlePgsPlacement) {
    Image(layer.map).width(placement().width).height(placement().height).position({ x: placement().x, y: placement().y })
      .objectFit(ImageFit.Fill).hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
  }

  @Builder private pgsOverlay() {
    if (this.pgsLayers.length > 0 && !this.pageHidden && !this.surfaceLost && this.activeSheet === PlayerSheetKind.NONE && !this.initialLoadingVisible()) {
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach(this.pgsLayers, (layer: SubtitlePgsLayer): void => {
          this.pgsBitmap(layer, () => placePgsLayer(layer, this.videoFrameWidthVp, this.videoFrameHeightVp,
            this.videoWidthPx, this.videoHeightPx, this.videoFitMode === VideoFitMode.COVER))
        })
      }.width(this.videoFrameWidthVp).height(this.videoFrameHeightVp).clip(true).hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    }
  }

  @Builder private subtitleOverlay() {
    if (this.subtitleOverlayVisible) {
      Stack({ alignContent: Alignment.TopStart }) {
        if (this.subtitleDual && this.subtitleSecondary.hasText()) { this.subtitleBlock({ display: this.subtitleSecondary, box: this.subtitleSecondaryBoxState }) }
        if (this.subtitlePrimary.hasText()) { this.subtitleBlock({ display: this.subtitlePrimary, box: this.subtitlePrimaryBoxState }) }
      }.width('100%').height('100%').hitTestBehavior(HitTestMode.None).accessibilityLevel('no-hide-descendants')
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.playbackMounted && !this.privatePlaybackHidden && !(this.privacyLocked && (this.retiringPlayback || this.owner?.inline === true))) {
        this.playbackSurface()
      } else if (!this.privacyLocked) { this.errorOverlay() }
    }.width('100%').height('100%').backgroundColor(PlayerColors.PAGE_BG)
  }

  @Builder private miniControls() {
    Column({ space: SpacingTokens.XS }) {
      Text(oneLine(this.titleText)).width('100%').fontSize(13).fontColor(PlayerColors.TEXT_PRIMARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.durationMs > 0) {
        Progress({ value: clamp(this.shownPositionMs, 0, this.durationMs), total: this.durationMs, type: ProgressType.Linear })
          .width('100%').height(2).color(PlayerColors.ACCENT).accessibilityText(formatTimeWithDuration(this.shownPositionMs, this.durationMs))
      }
      Row() {
        this.miniControl(this.playing ? 'Ⅱ' : '▶', this.playing ? $r('app.string.action_pause') : $r('app.string.action_play'),
          'mini-player-play', (): void => this.togglePlayPause(), !this.retiringPlayback)
        this.miniControl('⛶', $r('app.string.player_mini_expand'), 'mini-player-expand', (): void => this.onInlineExpand(), !this.retiringPlayback)
        this.miniControl('×', $r('app.string.action_close'), 'mini-player-close', (): void => {
          this.closePlayback().then((closed: boolean): void => {
            if (!closed && !this.privacyLocked) { promptAction.showToast({ message: $r('app.string.toast_playback_failed') }); }
          });
        }, true)
      }.width('100%').justifyContent(FlexAlign.SpaceBetween)
    }
    .width('64%').height('100%').padding({ left: SpacingTokens.S, right: SpacingTokens.S }).justifyContent(FlexAlign.Center)
    .position({ x: '36%', y: 0 }).opacity(this.inlineChromeOpacity)
  }

  @Builder private miniControl(symbol: string, label: Resource, id: string, action: () => void, enabled: boolean) {
    Button() { Text(symbol).fontSize(19).fontColor(PlayerColors.TEXT_PRIMARY) }
      .id(id).width(LayoutTokens.MIN_TOUCH).height(LayoutTokens.MIN_TOUCH).backgroundColor(Color.Transparent)
      .accessibilityText(label).enabled(enabled).onClick(action)
  }

  @Builder private playbackSurface() {
    Stack({ alignContent: Alignment.TopStart }) {
      Stack({ alignContent: Alignment.Center }) {
        XComponent({ type: XComponentType.SURFACE, controller: this.surfaceController })
          .width(this.inlineFrame?.videoWidth(this.videoFrameWidthVp) ?? (this.inlineMini ? '100%' : this.videoFrameWidthVp))
          .height(this.inlineFrame?.videoHeight(this.videoFrameHeightVp) ?? (this.inlineMini ? '100%' : this.videoFrameHeightVp))
          .backgroundColor(PlayerColors.PAGE_BG).focusable(false).onLoad((): void => this.readSurfaceOnLoad())
        if (!this.inlineMini) { this.pgsOverlay() }
      }
      .width(this.inlineFrame?.videoSlotPercent() ?? (this.inlineMini ? '36%' : '100%')).height('100%').backgroundColor(PlayerColors.PAGE_BG)
      .scale({ x: this.inlineFrame?.fullEffect(this.videoScale, 1) ?? (this.inlineMini ? 1 : this.videoScale), y: this.inlineFrame?.fullEffect(this.videoScale, 1) ?? (this.inlineMini ? 1 : this.videoScale) })
      .translate({ x: this.inlineFrame?.fullEffect(this.videoTranslateX, 0) ?? (this.inlineMini ? 0 : this.videoTranslateX), y: this.inlineFrame?.fullEffect(this.videoTranslateY, 0) ?? (this.inlineMini ? 0 : this.videoTranslateY) })
      .clip(true)

      if (this.inlineSurfaceUnavailable && !this.hasError()) {
        Column() {
          Text($r('app.string.player_video_display_unavailable')).fontSize(this.inlineMini ? 11 : 16)
            .fontColor(PlayerColors.TEXT_SECONDARY).textAlign(TextAlign.Center).maxLines(this.inlineMini ? 3 : 2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width(this.inlineMini ? '36%' : '100%').height('100%').padding({ left: SpacingTokens.S, right: SpacingTokens.S })
          .justifyContent(FlexAlign.Center).backgroundColor(PlayerColors.SURFACE_PANEL).hitTestBehavior(HitTestMode.None)
      }
      if (this.inlineMini) { this.miniControls() } else {
        this.gestureLayer(); this.subtitleOverlay(); this.loadingOverlay(); this.surfaceLostOverlay(); this.bufferingPill()
        this.endedOverlay(); this.osdLayer(); this.skipPromptOverlay(); this.hudOverlay(); this.longPressSpeedBadge(); this.castStatusBanner()
        this.errorOverlay(); this.sheetOverlay(); this.lockOverlay(); this.toastOverlay()
      }
    }
    .width('100%').height('100%').backgroundColor(PlayerColors.PAGE_BG).focusable(!this.inlineMini)
    .onKeyEvent((e: KeyEvent): boolean => !this.inlineMini && this.onPlayerKey(e, false))
    .onTouch((e: TouchEvent): void => {
      if (e.type === TouchType.Down) { this.cancelCompletion(true); if (this.osdHasFocus) { this.scheduleOsdHide(); } }
    })
    .onAreaChange((_o: Area, area: Area): void => {
      this.onPlaybackAreaSize(parseFloat(area.width.toString()), parseFloat(area.height.toString()));
    })
  }
}
