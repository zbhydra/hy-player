import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { display, window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SettingsRepository } from '../data/SettingsRepository';
import { FilesView } from '../features/library/FilesView';
import type { PlaybackPresentation } from '../features/library/PlaybackHandoff';
import { NetworkView } from '../features/network/NetworkView';
import { LayoutTokens, MotionTokens, ShellClass, shellClassFor } from '../theme/Tokens';
import { LibraryPage } from './LibraryPage';
import { SettingsContent } from './SettingsPage';

const DOMAIN: number = 0x0000;
const TAG: string = 'HomePage';

/**
 * Adaptive shell.
 *
 * - window width < 600vp: phone bottom tabs
 * - 600..840vp: bottom tabs with a wider content column
 * - >= 840vp: tablet/2in1 side rail + content area
 * - foldables always stay in the phone (bottom tab) class
 *
 * The library and file tabs render the F4 media library and import views;
 * the network tab renders WebDAV/DLNA browsing/playback (experimental).
 */
@Component
export struct HomeContent {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  presentRootPlayback: PlaybackPresentation | undefined = undefined;
  @Prop credentialActionsVisible: boolean = true;
  @State private currentTab: number = 0;
  @State private expanded: boolean = false;
  @State private medium: boolean = false;
  @State private compactHeight: boolean = false;
  @State private reduceMotion: boolean = false;
  private foldable: boolean = false;
  private tabsController: TabsController = new TabsController();
  private win: window.Window | undefined = undefined;
  private windowListener: ((size: window.Size) => void) | undefined = undefined;
  private settings: SettingsRepository = SettingsRepository.instance();
  private settingsListener: (() => void) | undefined = undefined;

  aboutToAppear(): void {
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
    } catch (err) {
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
    const listener: (() => void) | undefined = this.settingsListener;
    if (listener !== undefined) {
      this.settings.removeListener(listener);
    }
    this.settingsListener = undefined;

    const win: window.Window | undefined = this.win;
    const windowListener: ((size: window.Size) => void) | undefined = this.windowListener;
    if (win !== undefined && windowListener !== undefined) {
      try {
        win.off('windowSizeChange', windowListener);
      } catch (err) {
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
    if (widthVp <= 0 || heightVp <= 0) {
      return;
    }
    this.medium = widthVp >= LayoutTokens.BREAKPOINT_MEDIUM;
    this.compactHeight = heightVp < 520;
    this.expanded = shellClassFor(widthVp, this.foldable) === ShellClass.EXPANDED;
    AppStorage.setOrCreate('windowWidthVp', widthVp);
    AppStorage.setOrCreate('windowHeightVp', heightVp);
  }

  @Builder
  private tabItem(index: number, label: Resource, glyph: string) {
    Column() {
      Column({ space: 2 }) {
        Text(glyph)
          .fontSize(18)
          .fontColor(this.currentTab === index ? $r('app.color.tab_selected') : $r('app.color.tab_unselected'))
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

  @Builder
  private pageHeader(title: Resource, subtitle: Resource) {
    Column({ space: 3 }) {
      Text(title)
        .fontSize($r('app.float.h1_font_size'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      Text(subtitle)
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
    }
    .width('100%')
    .padding({ top: 4 })
    .alignItems(HorizontalAlign.Start)
  }

  private switchTab(index: number): void {
    if (this.currentTab === index) {
      return;
    }
    this.currentTab = index;
    this.tabsController.changeIndex(index);
  }

  @Builder
  private networkTab() {
    NetworkView({ credentialActionsVisible: this.credentialActionsVisible && this.currentTab === 2 })
  }

  build() {
    Tabs({
      barPosition: this.expanded ? BarPosition.Start : BarPosition.End,
      controller: this.tabsController
    }) {
      TabContent() {
        LibraryPage({
          presentRootPlayback: this.presentRootPlayback,
          onOpenFiles: (): void => {
            this.switchTab(1);
          }
        })
      }
      .tabBar(this.tabItem(0, $r('app.string.nav_library'), '▤'))

      TabContent() {
        FilesView({
          onOpenLibrary: (): void => {
            this.switchTab(0);
          }
        })
      }
      .tabBar(this.tabItem(1, $r('app.string.nav_files'), '▣'))

      TabContent() {
        this.networkTab()
      }
      .tabBar(this.tabItem(2, $r('app.string.nav_network'), '◎'))

      TabContent() {
        SettingsContent({ credentialActionsVisible: this.credentialActionsVisible && this.currentTab === 3 })
      }
      .tabBar(this.tabItem(3, $r('app.string.nav_me'), '◉'))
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
    })
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}

/** Standalone home route; Index embeds the same content as the app entry. */
@Entry
@Component
struct HomePage {
  @State private credentialActionsVisible: boolean = false;

  onPageShow(): void {
    this.credentialActionsVisible = true;
  }

  onPageHide(): void {
    this.credentialActionsVisible = false;
  }

  build() {
    Column() {
      HomeContent({ credentialActionsVisible: this.credentialActionsVisible })
    }
    .width('100%')
    .height('100%')
  }
}
