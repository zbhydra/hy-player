import { common } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { promptAction, router } from '@kit.ArkUI';
import { fileIo as fs, picker } from '@kit.CoreFileKit';
import {
  DiagnosticBearer,
  DiagnosticCancellation,
  DiagnosticCheck,
  DiagnosticIssue,
  DiagnosticNetwork,
  DiagnosticNetworkDetails,
  DiagnosticOutcome,
  diagnosticUrl,
  NetworkDiagnosticReport,
  NetworkDiagnostics
} from '../features/network/NetworkDiagnostics';
import { networkErrorText } from '../features/network/NetworkErrorText';
import { NetworkFailureKind } from '../features/network/NetworkTypes';
import { NetworkConsentMode, PrivacyConsentService } from '../features/privacy/PrivacyConsentService';

@Entry
@Component
struct NetworkDiagnosticsPage {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  @StorageProp('privacy.network.mode') @Watch('onConsentChanged') networkMode: number = NetworkConsentMode.UNDECIDED;
  @State private network: DiagnosticNetwork = new DiagnosticNetwork();
  @State private details: DiagnosticNetworkDetails | undefined = undefined;
  @State private report: NetworkDiagnosticReport | undefined = undefined;
  @State private notice: Resource | undefined = undefined;
  @State private targetInput: string = '';
  @State private reading: boolean = false;
  @State private readingDetails: boolean = false;
  @State private running: boolean = false;
  @State private sharing: boolean = false;
  private mounted: boolean = false;
  private visible: boolean = false;
  private probe: DiagnosticCancellation | undefined = undefined;
  private networkRead: DiagnosticCancellation | undefined = undefined;
  private detailsRead: DiagnosticCancellation | undefined = undefined;

  aboutToAppear(): void {
    this.mounted = true;
  }

  onPageShow(): void {
    this.visible = true;
    this.refreshNetwork();
  }

  onPageHide(): void {
    this.visible = false;
    this.targetInput = '';
    this.stopOperations();
  }

  aboutToDisappear(): void {
    this.mounted = false;
    this.onPageHide();
    this.report = undefined;
  }

  onConsentChanged(): void {
    if (this.networkMode !== NetworkConsentMode.NETWORK) {
      this.targetInput = '';
      this.report = undefined;
      this.network = new DiagnosticNetwork();
      this.notice = undefined;
      this.stopOperations();
    } else if (this.visible) {
      this.refreshNetwork();
    }
  }

  private allowsNetwork(): boolean {
    return this.networkMode === NetworkConsentMode.NETWORK && PrivacyConsentService.instance().allowsNetwork();
  }

  private stopOperations(): void {
    this.stopProbe();
    this.networkRead?.cancel();
    this.networkRead = undefined;
    this.reading = false;
    this.hideDetails();
  }

  private hideDetails(): void {
    this.detailsRead?.cancel();
    this.detailsRead = undefined;
    this.readingDetails = false;
    this.details = undefined;
  }

  private refreshNetwork(): void {
    if (!this.visible || !this.allowsNetwork() || this.reading || this.running) {
      return;
    }
    const cancel: DiagnosticCancellation = new DiagnosticCancellation();
    this.networkRead = cancel;
    this.reading = true;
    NetworkDiagnostics.readNetwork(cancel).then((network: DiagnosticNetwork): void => {
      if (this.networkRead === cancel && this.visible && this.allowsNetwork()) {
        this.network = network;
      }
    }).finally((): void => {
      if (this.networkRead === cancel) {
        this.networkRead = undefined;
        this.reading = false;
      }
    });
  }

  private async showDetails(): Promise<void> {
    if (!this.visible || !this.allowsNetwork() || this.readingDetails) {
      return;
    }
    this.notice = undefined;
    const cancel: DiagnosticCancellation = new DiagnosticCancellation();
    this.detailsRead = cancel;
    this.readingDetails = true;
    try {
      const details: DiagnosticNetworkDetails | undefined = await NetworkDiagnostics.readNetworkDetails(cancel);
      if (this.detailsRead === cancel && this.visible && this.allowsNetwork()) {
        this.details = details;
        if (details === undefined) {
          this.notice = $r('app.string.diagnostics_details_unavailable');
        }
      }
    } catch (_) {
      if (this.detailsRead === cancel && this.visible && this.allowsNetwork()) {
        this.notice = $r('app.string.diagnostics_details_unavailable');
      }
    } finally {
      if (this.detailsRead === cancel) {
        this.detailsRead = undefined;
        this.readingDetails = false;
      }
    }
  }

  private async runProbe(): Promise<void> {
    if (!this.visible || !this.allowsNetwork() || this.running || this.sharing) {
      return;
    }
    const source: string = this.targetInput.trim();
    if (diagnosticUrl(source) === undefined) {
      this.notice = $r('app.string.diagnostics_invalid_url');
      return;
    }
    this.targetInput = '';
    this.notice = undefined;
    this.report = undefined;
    this.networkRead?.cancel();
    this.networkRead = undefined;
    this.reading = false;
    const cancel: DiagnosticCancellation = new DiagnosticCancellation();
    this.probe = cancel;
    this.running = true;
    try {
      const report: NetworkDiagnosticReport | undefined = await NetworkDiagnostics.run(source, cancel);
      if (this.probe === cancel && this.visible && this.allowsNetwork() && report !== undefined) {
        this.network = report.network;
        this.report = report;
      }
    } catch (_) {
      if (this.probe === cancel && this.visible && this.allowsNetwork()) {
        this.notice = $r('app.string.network_error_unknown');
      }
    } finally {
      if (this.probe === cancel) {
        this.probe = undefined;
        this.running = false;
      }
    }
  }

  private stopProbe(): void {
    this.probe?.cancel();
    this.probe = undefined;
    this.running = false;
  }

  private async copyReport(): Promise<void> {
    const report: NetworkDiagnosticReport | undefined = this.report;
    if (report === undefined || !this.allowsNetwork() || !this.visible || this.sharing) {
      return;
    }
    this.sharing = true;
    try {
      const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN,
        JSON.stringify(report, undefined, 2));
      await pasteboard.getSystemPasteboard().setData(data);
      this.showToast($r('app.string.diagnostics_copied'));
    } catch (_) {
      this.showToast($r('app.string.diagnostics_copy_failed'));
    } finally {
      this.sharing = false;
    }
  }

  private async exportReport(): Promise<void> {
    const report: NetworkDiagnosticReport | undefined = this.report;
    if (report === undefined || !this.allowsNetwork() || !this.visible || this.sharing) {
      return;
    }
    this.sharing = true;
    let file: fs.File | undefined = undefined;
    try {
      const context: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const dialog: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      const options: picker.DocumentSaveOptions = new picker.DocumentSaveOptions();
      options.newFileNames = ['hyplayer-network-diagnostics.json'];
      const selected: string[] = await dialog.save(options);
      if (selected.length === 0 || !this.mounted || !this.allowsNetwork() || this.report !== report) {
        return;
      }
      file = await fs.open(selected[0], fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
      const text: string = JSON.stringify(report, undefined, 2);
      if (fs.writeSync(file.fd, text) !== text.length) {
        this.showToast($r('app.string.diagnostics_save_failed'));
        return;
      }
      fs.fsyncSync(file.fd);
      this.showToast($r('app.string.diagnostics_saved'));
    } catch (_) {
      this.showToast($r('app.string.diagnostics_save_failed'));
    } finally {
      if (file !== undefined) {
        try {
          await fs.close(file);
        } catch (_) {
        }
      }
      this.sharing = false;
    }
  }

  private showToast(message: Resource): void {
    if (this.mounted && this.allowsNetwork()) {
      promptAction.showToast({ message: message, duration: 2200 });
    }
  }

  private bearerText(bearer: DiagnosticBearer): Resource {
    switch (bearer) {
      case DiagnosticBearer.WIFI:
        return $r('app.string.diagnostics_wifi');
      case DiagnosticBearer.CELLULAR:
        return $r('app.string.diagnostics_cellular');
      case DiagnosticBearer.ETHERNET:
        return $r('app.string.diagnostics_ethernet');
      case DiagnosticBearer.VPN:
        return $r('app.string.diagnostics_vpn');
      case DiagnosticBearer.OTHER:
        return $r('app.string.diagnostics_other');
      case DiagnosticBearer.NONE:
        return $r('app.string.diagnostics_offline');
      default:
        return $r('app.string.capability_unknown');
    }
  }

  private outcomeText(outcome: DiagnosticOutcome): Resource {
    switch (outcome) {
      case DiagnosticOutcome.NORMAL:
        return $r('app.string.diagnostics_normal');
      case DiagnosticOutcome.SLOW:
        return $r('app.string.diagnostics_slow');
      case DiagnosticOutcome.FAILED:
        return $r('app.string.diagnostics_failed');
      case DiagnosticOutcome.SKIPPED:
        return $r('app.string.diagnostics_dns_skipped');
      default:
        return $r('app.string.diagnostics_not_tested');
    }
  }

  private boolText(value: boolean | undefined): Resource {
    if (value === undefined) {
      return $r('app.string.capability_unknown');
    }
    return value ? $r('app.string.capability_yes') : $r('app.string.capability_no');
  }

  private issueText(issue: DiagnosticIssue, status?: number): Resource {
    switch (issue) {
      case DiagnosticIssue.DNS:
        return $r('app.string.diagnostics_dns_failed');
      case DiagnosticIssue.TLS:
        return $r('app.string.diagnostics_tls_failed');
      case DiagnosticIssue.TIMEOUT:
        return networkErrorText(NetworkFailureKind.TIMEOUT);
      case DiagnosticIssue.REDIRECT:
        return $r('app.string.network_error_redirect');
      case DiagnosticIssue.FORBIDDEN:
        return networkErrorText(NetworkFailureKind.FORBIDDEN);
      case DiagnosticIssue.NOT_FOUND:
        return networkErrorText(NetworkFailureKind.NOT_FOUND);
      case DiagnosticIssue.HTTP:
        return networkErrorText(NetworkFailureKind.NETWORK, status);
      case DiagnosticIssue.AUTH:
        return $r('app.string.diagnostics_auth_required');
      case DiagnosticIssue.HEAD_UNSUPPORTED:
        return $r('app.string.diagnostics_head_unsupported');
      case DiagnosticIssue.PERMISSION:
        return $r('app.string.diagnostics_permission');
      case DiagnosticIssue.CONNECT:
        return networkErrorText(NetworkFailureKind.NETWORK);
      case DiagnosticIssue.UNAVAILABLE:
        return $r('app.string.diagnostics_unsupported');
      default:
        return networkErrorText(NetworkFailureKind.NETWORK);
    }
  }

  @Builder
  private metric(label: Resource, value: Resource | string) {
    Row({ space: 8 }) {
      Text(label)
        .layoutWeight(1)
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
      Text(value)
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_primary'))
        .textAlign(TextAlign.End)
    }
    .width('100%')
  }

  @Builder
  private networkCard() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text($r('app.string.diagnostics_current_network'))
          .fontSize($r('app.float.body_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Button($r('app.string.network_action_refresh'))
          .height(44)
          .enabled(this.allowsNetwork() && !this.reading && !this.running)
          .onClick((): void => this.refreshNetwork())
      }
      .width('100%')
      this.metric($r('app.string.diagnostics_connection_type'), this.bearerText(this.network.bearer))
      this.metric($r('app.string.diagnostics_internet'), this.boolText(this.network.internet))
      this.metric($r('app.string.diagnostics_validated'), this.boolText(this.network.validated))
      this.metric($r('app.string.diagnostics_metered'), this.boolText(this.network.metered))
      if (this.network.issue !== undefined) {
        Text(this.issueText(this.network.issue))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
      Button(this.details !== undefined || this.readingDetails ? $r('app.string.diagnostics_hide_details') :
        $r('app.string.diagnostics_show_details'))
        .height(44)
        .enabled(this.allowsNetwork())
        .onClick((): void => {
          if (this.details !== undefined || this.readingDetails) {
            this.hideDetails();
          } else {
            this.showDetails();
          }
        })
      if (this.details !== undefined) {
        Text($r('app.string.diagnostics_device_addresses'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
        Text(this.details.addresses.length > 0 ? this.details.addresses.join('\n') :
          $r('app.string.capability_unknown'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_primary'))
        Text($r('app.string.diagnostics_dns_servers'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
        Text(this.details.dns.length > 0 ? this.details.dns.join('\n') : $r('app.string.capability_unknown'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_primary'))
      }
    }
    .width('100%')
    .padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private inputCard() {
    Column({ space: 10 }) {
      Text($r('app.string.diagnostics_url_prompt'))
        .width('100%')
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
      if (this.network.metered === true) {
        Text($r('app.string.diagnostics_metered_hint'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
      TextInput({ text: this.targetInput, placeholder: $r('app.string.diagnostics_url_placeholder') })
        .width('100%')
        .height(44)
        .maxLength(8192)
        .enableAutoFill(false)
        .enterKeyType(EnterKeyType.Go)
        .accessibilityText($r('app.string.diagnostics_url_label'))
        .enabled(!this.running && !this.sharing)
        .onChange((value: string): void => {
          this.targetInput = value;
          this.notice = undefined;
        })
        .onSubmit((): void => {
          this.runProbe();
        })
      Button(this.running ? $r('app.string.network_action_cancel') : $r('app.string.diagnostics_start'))
        .height(44)
        .enabled(!this.sharing)
        .onClick((): void => {
          if (this.running) {
            this.stopProbe();
            this.notice = $r('app.string.network_error_cancelled');
          } else {
            this.runProbe();
          }
        })
      if (this.running) {
        Row({ space: 8 }) {
          LoadingProgress().width(20).height(20)
          Text($r('app.string.diagnostics_running'))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
        }
      }
    }
    .width('100%')
    .padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private check(label: Resource, check: DiagnosticCheck) {
    this.metric(label, this.outcomeText(check.outcome))
    if (check.durationMs !== undefined) {
      this.metric($r('app.string.diagnostics_elapsed'), $r('app.string.diagnostics_ms', check.durationMs))
    }
    if (check.status !== undefined) {
      this.metric($r('app.string.diagnostics_http_status'), check.status.toString())
    }
    if (check.issue !== undefined) {
      Text(this.issueText(check.issue, check.status))
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.danger'))
    }
    if (check.code !== undefined) {
      this.metric($r('app.string.diagnostics_error_code'), check.code.toString())
    }
  }

  @Builder
  private resultCard(report: NetworkDiagnosticReport) {
    Column({ space: 8 }) {
      this.check($r('app.string.diagnostics_dns_lookup'), report.dns)
      Divider().color($r('app.color.chip_background'))
      this.check($r('app.string.diagnostics_head'), report.head)
      if (report.head.timings !== undefined) {
        if (report.head.timings.tcpConnectedMs !== undefined) {
          this.metric($r('app.string.diagnostics_tcp_connected'),
            $r('app.string.diagnostics_ms', report.head.timings.tcpConnectedMs))
        }
        if (report.head.timings.tlsConnectedMs !== undefined) {
          this.metric($r('app.string.diagnostics_tls_connected'),
            $r('app.string.diagnostics_ms', report.head.timings.tlsConnectedMs))
        }
        if (report.head.timings.firstByteMs !== undefined) {
          this.metric($r('app.string.diagnostics_first_byte'),
            $r('app.string.diagnostics_ms', report.head.timings.firstByteMs))
        }
        if (report.head.timings.completeMs !== undefined) {
          this.metric($r('app.string.diagnostics_request_complete'),
            $r('app.string.diagnostics_ms', report.head.timings.completeMs))
        }
      }
      Text($r('app.string.diagnostics_report_scope'))
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
      Row({ space: 8 }) {
        Button($r('app.string.diagnostics_copy'))
          .height(44)
          .layoutWeight(1)
          .enabled(!this.sharing)
          .onClick((): void => {
            this.copyReport();
          })
        Button($r('app.string.diagnostics_save'))
          .height(44)
          .layoutWeight(1)
          .enabled(!this.sharing)
          .onClick((): void => {
            this.exportReport();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Button($r('app.string.network_action_back'))
          .height(44)
          .onClick((): void => router.back())
        Text($r('app.string.diagnostics_title'))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      Scroll() {
        Column({ space: 12 }) {
          if (this.allowsNetwork()) {
            this.networkCard()
            this.inputCard()
            if (this.notice !== undefined) {
              Text(this.notice)
                .width('100%')
                .fontSize($r('app.float.caption_font_size'))
                .fontColor($r('app.color.text_secondary'))
            }
            if (this.report !== undefined) {
              this.resultCard(this.report)
            }
          } else {
            Text($r('app.string.privacy_network_off'))
              .width('100%')
              .fontSize($r('app.float.body_font_size'))
              .fontColor($r('app.color.text_primary'))
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 760 })
        .padding({ left: 16, right: 16, bottom: 18 })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}
