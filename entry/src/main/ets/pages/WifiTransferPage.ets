import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { promptAction, router } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ImportService } from '../features/library/ImportService';
import { NetworkConsentMode } from '../features/privacy/PrivacyConsentService';
import {
  WifiFailure,
  WifiTransferFile,
  WifiTransferInfo,
  WifiTransferService
} from '../features/wifi/WifiTransferService';

const DOMAIN: number = 0x0000;
const TAG: string = 'WifiTransferPage';

/**
 * L-18 Wi-Fi transfer page. The HTTP listener runs only while this page is
 * visible; leaving or switching the toggle off closes the socket and
 * invalidates the URL token.
 */
@Entry
@Component
struct WifiTransferPage {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @State private running: boolean = false;
  @State private busy: boolean = false;
  @State private url: string = '';
  @State private code: string = '';
  @State private errorText: string = '';
  @State private files: WifiTransferFile[] = [];
  @StorageProp('privacy.network.mode') networkMode: number = NetworkConsentMode.UNDECIDED;

  private service: WifiTransferService = WifiTransferService.instance();
  private importService: ImportService = ImportService.instance();
  private listener: () => void = (): void => {
    this.sync();
  };

  aboutToAppear(): void {
    this.service.addListener(this.listener);
    this.sync();
  }

  onPageShow(): void {
    const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.importService.setContext(context);
    this.service.loadInbox(context).catch((err: BusinessError): void => {
      this.errorText = this.resourceText($r('app.string.wifi_error_storage'));
      hilog.warn(DOMAIN, TAG, 'inbox initialization failed code=%{public}d', err.code);
    });
  }

  aboutToDisappear(): void {
    this.service.removeListener(this.listener);
    this.service.stop().catch((): void => {});
  }

  onPageHide(): void {
    this.service.stop().catch((): void => {});
    this.sync();
  }

  private sync(): void {
    const info: WifiTransferInfo = this.service.info();
    this.running = info.running;
    this.url = info.url;
    this.code = info.code;
    this.files = info.files;
  }

  private errorForKey(key: string): Resource {
    if (key === 'networkDisabled') {
      return $r('app.string.privacy_network_off');
    }
    if (key === 'bind') {
      return $r('app.string.wifi_error_bind');
    }
    if (key === 'storage') {
      return $r('app.string.wifi_error_storage');
    }
    return $r('app.string.wifi_error_wifi');
  }

  private toggle(on: boolean): void {
    hilog.info(DOMAIN, TAG, 'toggle on=%{public}d busy=%{public}d running=%{public}d',
      on ? 1 : 0, this.busy ? 1 : 0, this.running ? 1 : 0);
    if (this.busy || on === this.running) {
      return;
    }
    this.errorText = '';
    if (!on) {
      this.service.stop().then((): void => {
        this.sync();
      }).catch((): void => {
        this.sync();
      });
      return;
    }
    this.busy = true;
    this.service.start().then((): void => {
      this.busy = false;
      this.sync();
    }).catch((err: BusinessError): void => {
      this.busy = false;
      const key: string = err instanceof WifiFailure ? (err as WifiFailure).key : 'wifi';
      this.errorText = this.resourceText(this.errorForKey(key));
      hilog.warn(DOMAIN, TAG, 'wifi transfer start failed key set');
      this.sync();
    });
  }

  private resourceText(value: Resource): string {
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      return context.resourceManager.getStringSync(value.id);
    } catch (err) {
      return '';
    }
  }

  private sizeText(bytes: number): string {
    if (bytes >= 1024 * 1024 * 1024) {
      return (bytes / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
    }
    if (bytes >= 1024 * 1024) {
      return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
    }
    if (bytes >= 1024) {
      return (bytes / 1024).toFixed(1) + ' KB';
    }
    return bytes.toString() + ' B';
  }

  private async importFiles(files: WifiTransferFile[]): Promise<void> {
    if (this.busy || files.length === 0) {
      return;
    }
    this.busy = true;
    const paths: string[] = files.map((file: WifiTransferFile) => file.path);
    try {
      const imported: string[] = await this.importService.importPaths(paths);
      for (let i = 0; i < imported.length; i++) {
        await this.service.removeFile(imported[i]);
      }
      if (imported.length < paths.length) {
        promptAction.showToast({ message: $r('app.string.wifi_import_failed') });
      }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'inbox import failed code=%{public}d', e.code);
      promptAction.showToast({ message: $r('app.string.wifi_import_failed') });
    } finally {
      this.busy = false;
      this.sync();
    }
  }

  @Builder
  private topBar() {
    Row({ space: 8 }) {
      Text('‹')
        .fontSize(28)
        .fontColor($r('app.color.text_primary'))
        .width(44)
        .height(44)
        .textAlign(TextAlign.Center)
        .accessibilityText($r('app.string.wifi_a11y_back'))
        .accessibilityLevel('yes')
        .onClick((): void => {
          router.back();
        })
      Column({ space: 2 }) {
        Text($r('app.string.wifi_title'))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        Text($r('app.string.wifi_subtitle'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 8, right: 16, top: 8, bottom: 8 })
  }

  @Builder
  private runningCard() {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        Column({ space: 2 }) {
          Text($r('app.string.wifi_toggle'))
            .fontSize($r('app.float.body_font_size'))
            .fontColor($r('app.color.text_primary'))
            .width('100%')
          Text(this.networkMode !== NetworkConsentMode.NETWORK ? $r('app.string.privacy_network_off') :
            (this.running ? $r('app.string.wifi_running') : $r('app.string.wifi_stopped')))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor(this.running ? $r('app.color.success') : $r('app.color.text_secondary'))
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Toggle({ type: ToggleType.Switch, isOn: this.running })
          .enabled(!this.busy && this.networkMode === NetworkConsentMode.NETWORK)
          .onChange((on: boolean): void => {
            this.toggle(on);
          })
      }
      .width('100%')

      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.favorite'))
          .width('100%')
      }

      if (this.running) {
        Column({ space: 10 }) {
          QRCode(this.url)
            .width(200)
            .height(200)
            .color($r('app.color.text_primary'))
            .backgroundColor(Color.White)
          Text(this.url)
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_primary'))
            .textAlign(TextAlign.Center)
            .copyOption(CopyOptions.LocalDevice)
            .width('100%')
          Text($r('app.string.wifi_code_label'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
          Text(this.code)
            .fontSize(32)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.accent'))
            .letterSpacing(6)
          Text($r('app.string.wifi_warning'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .textAlign(TextAlign.Center)
            .width('100%')
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding({ top: 4, bottom: 4 })
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private inboxCard() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text($r('app.string.wifi_inbox'))
          .fontSize($r('app.float.body_font_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        if (this.files.length > 0) {
          Text($r('app.string.wifi_import_all'))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.accent'))
            .height(40)
            .padding({ left: 10, right: 10 })
            .textAlign(TextAlign.Center)
            .opacity(this.busy ? 0.5 : 1)
            .onClick((): void => {
              this.importFiles(this.files);
            })
        }
      }
      .width('100%')

      if (this.files.length === 0) {
        Text($r('app.string.wifi_empty'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
          .padding({ top: 6, bottom: 6 })
      } else {
        ForEach(this.files, (file: WifiTransferFile): void => {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(file.name)
                .fontSize($r('app.float.body_font_size'))
                .fontColor($r('app.color.text_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%')
              Text(this.sizeText(file.size))
                .fontSize($r('app.float.micro_font_size'))
                .fontColor($r('app.color.text_secondary'))
                .width('100%')
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            Text($r('app.string.wifi_import'))
              .fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.accent'))
              .height(40)
              .padding({ left: 10, right: 10 })
              .opacity(this.busy ? 0.5 : 1)
              .onClick((): void => {
                this.importFiles([file]);
              })
            Text('✕')
              .fontSize(18)
              .fontColor($r('app.color.text_secondary'))
              .width(36)
              .height(40)
              .textAlign(TextAlign.Center)
              .enabled(!this.busy)
              .accessibilityText($r('app.string.wifi_remove'))
              .accessibilityLevel('yes')
              .onClick((): void => {
                if (!this.busy) {
                  this.service.removeFile(file.path);
                }
              })
          }
          .width('100%')
          .padding({ top: 6, bottom: 6 })
        }, (file: WifiTransferFile): string => file.path)
      }
    }
    .width('100%')
    .padding(16)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
  }

  build() {
    Column() {
      this.topBar()
      Scroll() {
        Column({ space: 12 }) {
          this.runningCard()
          this.inboxCard()
          Text($r('app.string.wifi_hint'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
