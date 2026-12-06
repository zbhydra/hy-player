import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { display, window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SettingsRepository } from '../data/SettingsRepository';
import { DirectThumbnailService } from '../features/folders/DirectThumbnailService';
import type { PlaybackPresentation } from '../features/library/PlaybackHandoff';
import { NetworkView } from '../features/network/NetworkView';
import { LayoutTokens, MotionTokens, ShellClass, shellClassFor } from '../theme/Tokens';
import { LibraryPage } from './LibraryPage';
import { SettingsContent } from './SettingsPage';

const DOMAIN: number = 0x0000;
const TAG: string = 'HomePage';

/** Adaptive shell: phone bottom tabs (<840vp or foldable) vs tablet/2in1 side rail (>=840vp). */
@Component
export struct HomeContent {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  presentRootPlayback: PlaybackPresentation | undefined = undefined;
  @Prop @Watch('onCoveredChanged') credentialActionsVisible: boolean = true;
  @State private currentTab: number = 0;
  @State private visitedNetwork: boolean = false;
  @State private visitedSettings: boolean = false;
  @State private expanded: boolean = false;
  @State private reduceMotion: boolean = false;
  private foldable: boolean = false;
  private tabsController: TabsController = new TabsController();
  private win: window.Window | undefined = undefined;
  private windowListener: ((size: window.Size) => void) | undefined = undefined;
  private settings: SettingsRepository = SettingsRepository.instance();
  private settingsListener: (() => void) | undefined = undefined;
  private lastWidthVp: number = 0;
  private lastHeightVp: number = 0;

  private onCoveredChanged(): void {
    DirectThumbnailService.instance().setCovered(!this.credentialActionsVisible);
  }

  aboutToAppear(): void {
    this.onCoveredChanged();
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.settings.initSync(context);
    this.reduceMotion = this.settings.settings.reduceMotion;
    const settingsListener = (): void => {
      this.reduceMotion = this.settings.settings.reduceMotion;
    };
    this.settingsListener = settingsListener;
    this.settings.addListener(settingsListener);

    try {
      const defaultDisplay: display.Display = display.getDefaultDisplaySync();
      this.foldable = display.isFoldable();
      this.applyWindowSize(defaultDisplay.width, defaultDisplay.height);
    } catch (_err) {
      hilog.warn(DOMAIN, TAG, 'default display read failed');
    }

    window.getLastWindow(context).then((win: window.Window): void => {
      this.win = win;
      const props: window.WindowProperties = win.getWindowProperties();
      this.applyWindowSize(props.windowRect.width, props.windowRect.height);
      const sizeListener = (size: window.Size): void => {
        this.applyWindowSize(size.width, size.height);
      };
      this.windowListener = sizeListener;
      win.on('windowSizeChange', sizeListener);
    }).catch((err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'window observe failed code=%{public}d', err.code);
    });
  }

  aboutToDisappear(): void {
    if (this.settingsListener !== undefined) {
      this.settings.removeListener(this.settingsListener);
      this.settingsListener = undefined;
    }
    if (this.win !== undefined && this.windowListener !== undefined) {
      try {
        this.win.off('windowSizeChange', this.windowListener);
      } catch (_err) {
        hilog.warn(DOMAIN, TAG, 'window unobserve failed');
      }
    }
    this.win = undefined;
    this.windowListener = undefined;
  }

  private applyWindowSize(widthPx: number, heightPx: number): void {
    if (widthPx <= 0 || heightPx <= 0) {
      return;
    }
    const widthVp: number = px2vp(widthPx);
    const heightVp: number = px2vp(heightPx);
    if (widthVp <= 0 || heightVp <= 0 || (widthVp === this.lastWidthVp && heightVp === this.lastHeightVp)) {
      return;
    }
    this.lastWidthVp = widthVp;
    this.lastHeightVp = heightVp;
    this.expanded = shellClassFor(widthVp, this.foldable) === ShellClass.EXPANDED;
    AppStorage.setOrCreate('windowWidthVp', widthVp);
    AppStorage.setOrCreate('windowHeightVp', heightVp);
  }

  @Builder
  private tabItem(index: number, label: Resource, icon: Resource) {
    Column() {
      Column({ space: 2 }) {
        SymbolGlyph(icon)
          .fontSize(22)
          .fontColor([this.currentTab === index ? $r('app.color.tab_selected') : $r('app.color.tab_unselected')])
        Text(label)
          .fontSize($r('app.float.tab_font_size'))
          .fontColor(this.currentTab === index ? $r('app.color.tab_selected') : $r('app.color.tab_unselected'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width(this.expanded ? 80 : '100%')
      .height(this.expanded ? 64 : 56)
      .justifyContent(FlexAlign.Center)
      .borderRadius(14)
      .backgroundColor(this.currentTab === index ? $r('app.color.chip_selected_background') : Color.Transparent)
    }
    .width('100%')
    .height(this.expanded ? 72 : LayoutTokens.TAB_BAR_HEIGHT)
    .justifyContent(FlexAlign.Center)
    .accessibilityText(label)
    .accessibilityLevel('yes')
  }

  build() {
    Tabs({
      barPosition: this.expanded ? BarPosition.Start : BarPosition.End,
      controller: this.tabsController
    }) {
      TabContent() {
        LibraryPage({
          tabActive: this.currentTab === 0,
          presentRootPlayback: this.presentRootPlayback
        })
      }
      .tabBar(this.tabItem(0, $r('app.string.nav_library'), $r('sys.symbol.film')))

      TabContent() {
        if (this.visitedNetwork || this.currentTab === 1) {
          NetworkView({ credentialActionsVisible: this.credentialActionsVisible && this.currentTab === 1 })
        }
      }
      .tabBar(this.tabItem(1, $r('app.string.nav_network'), $r('sys.symbol.worldclock')))

      TabContent() {
        if (this.visitedSettings || this.currentTab === 2) {
          SettingsContent({ credentialActionsVisible: this.credentialActionsVisible && this.currentTab === 2 })
        }
      }
      .tabBar(this.tabItem(2, $r('app.string.nav_me'), $r('sys.symbol.person')))
    }
    .vertical(this.expanded)
    .barMode(this.expanded ? BarMode.Scrollable : BarMode.Fixed)
    .barWidth(this.expanded ? LayoutTokens.RAIL_WIDTH : '100%')
    .barHeight(this.expanded ? '100%' : LayoutTokens.TAB_BAR_HEIGHT)
    .barBackgroundColor($r('app.color.tab_bar'))
    .fadingEdge(false)
    .scrollable(false)
    .animationDuration(this.reduceMotion ? 0 : MotionTokens.NORMAL)
    .onChange((index: number): void => {
      this.currentTab = index;
      if (index === 1) {
        this.visitedNetwork = true;
      } else if (index === 2) {
        this.visitedSettings = true;
      }
    })
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
