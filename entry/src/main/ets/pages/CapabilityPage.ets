import { BusinessError } from '@kit.BasicServicesKit';
import { router } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { CodecCapabilityService } from '../core/capability/CodecCapability';
import { CapabilityReport, CodecCapability, ProfileLevels, VideoCapabilitySlot } from 'libcapability.so';

const DOMAIN: number = 0x0000;
const TAG: string = 'CapabilityPage';
const UNKNOWN_TEXT: string = 'unknown';
const CONTENT_MAX_WIDTH: number = 920;

/**
 * F12 codec capability page.
 *
 * Read-only: it displays what OH_AVCodec_GetCapability /
 * OH_AVCodec_GetCapabilityByCategory / OH_AVCodec_GetCapabilityList returned
 * on this device. It does not touch PlayerPage, the playback engine, network,
 * media library, subtitles, or F11.
 */
@Component
export struct CapabilityContent {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  onBack: () => void = (): void => {};
  @Prop rightToLeft: boolean = false;
  @State private report: CapabilityReport = {
    apiVersion: 0,
    queryMode: 'none',
    capabilityListAvailable: false,
    secureApiAvailable: false,
    decoderCount: 0,
    decoderMimes: [],
    codecs: [],
    error: ''
  };
  @State private loading: boolean = true;
  @State private errorText: string = '';

  aboutToAppear(): void {
    this.refresh();
  }

  private refresh(): void {
    this.loading = true;
    this.errorText = '';
    try {
      const report: CapabilityReport = CodecCapabilityService.query(true);
      this.report = report;
      if (report.error.length > 0) {
        this.errorText = report.error;
      }
    } catch (err) {
      const error: BusinessError = err as BusinessError;
      this.errorText = 'code=' + error.code + ' ' + error.message;
      hilog.warn(DOMAIN, TAG, 'capability query failed code=%{public}d', error.code);
    }
    this.loading = false;
  }

  private triResource(value: string): Resource {
    if (value === 'yes') {
      return $r('app.string.capability_yes');
    }
    if (value === 'no') {
      return $r('app.string.capability_no');
    }
    return $r('app.string.capability_unknown');
  }

  private triColor(value: string): Resource {
    if (value === 'yes') {
      return $r('app.color.success');
    }
    if (value === 'no') {
      return $r('app.color.text_secondary');
    }
    return $r('app.color.favorite');
  }

  private triBackground(value: string): Resource {
    if (value === 'yes') {
      return $r('app.color.chip_selected_background');
    }
    return $r('app.color.chip_background');
  }

  private modeResource(mode: string): Resource {
    if (mode === 'hardware') {
      return $r('app.string.capability_hardware');
    }
    if (mode === 'software') {
      return $r('app.string.capability_software');
    }
    return $r('app.string.capability_mode_none');
  }

  private availabilityResource(value: string): Resource {
    if (value === 'yes') {
      return $r('app.string.capability_available');
    }
    if (value === 'no') {
      return $r('app.string.capability_unavailable');
    }
    return $r('app.string.capability_unknown');
  }

  private numberText(value: number): string {
    return value > 0 ? value.toString() : UNKNOWN_TEXT;
  }

  private profilesText(slot: VideoCapabilitySlot): string {
    if (!slot.profilesKnown || slot.profileLabels.length === 0) {
      return UNKNOWN_TEXT;
    }
    return slot.profileLabels.join(', ');
  }

  private levelsText(slot: VideoCapabilitySlot): string {
    if (slot.levels.length === 0) {
      return UNKNOWN_TEXT;
    }
    const parts: string[] = [];
    for (let i = 0; i < slot.levels.length; i++) {
      const entry: ProfileLevels = slot.levels[i];
      const levels: string = entry.levelLabels.length > 0 ? entry.levelLabels.join('/') : UNKNOWN_TEXT;
      parts.push(entry.profileLabel + ': ' + levels);
    }
    return parts.join('; ');
  }

  private pixelsText(slot: VideoCapabilitySlot): string {
    if (!slot.pixelFormatsKnown || slot.pixelFormatLabels.length === 0) {
      return UNKNOWN_TEXT;
    }
    return slot.pixelFormatLabels.join(', ');
  }

  private modeFor(hardware: boolean): string {
    return hardware ? 'hardware' : 'software';
  }

  @Builder
  private topBar() {
    Row({ space: 8 }) {
      Text(this.rightToLeft ? '›' : '‹')
        .fontSize(28)
        .fontColor($r('app.color.text_primary'))
        .width(44)
        .height(44)
        .textAlign(TextAlign.Center)
        .accessibilityText($r('app.string.capability_a11y_back'))
        .accessibilityLevel('yes')
        .onClick((): void => {
          this.onBack();
        })
      Column({ space: 2 }) {
        Text($r('app.string.capability_title'))
          .fontSize($r('app.float.h2_font_size'))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .width('100%')
        Text($r('app.string.capability_subtitle'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text($r('app.string.capability_refresh'))
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.accent'))
        .height(44)
        .padding({ left: 12, right: 12 })
        .textAlign(TextAlign.Center)
        .accessibilityText($r('app.string.capability_a11y_refresh'))
        .accessibilityLevel('yes')
        .onClick((): void => {
          if (!this.loading) {
            this.refresh();
          }
        })
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
  }

  @Builder
  private statusChip(value: string) {
    Text(this.triResource(value))
      .fontSize($r('app.float.micro_font_size'))
      .fontColor(this.triColor(value))
      .backgroundColor(this.triBackground(value))
      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
      .borderRadius(10)
  }

  @Builder
  private availabilityChip(value: string) {
    Text(this.availabilityResource(value))
      .fontSize($r('app.float.micro_font_size'))
      .fontColor(this.triColor(value))
      .backgroundColor(this.triBackground(value))
      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
      .borderRadius(10)
  }

  @Builder
  private summaryRow(label: string, value: string, mode: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize($r('app.float.body_font_size'))
        .fontColor($r('app.color.text_primary'))
        .width(112)
      this.statusChip(value)
      if (value === 'yes' && (mode === 'hardware' || mode === 'software')) {
        Text(this.modeResource(mode))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
    }
    .width('100%')
    .height(32)
  }

  @Builder
  private summaryAvailabilityRow(label: string, value: string, mode: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize($r('app.float.body_font_size'))
        .fontColor($r('app.color.text_primary'))
        .width(112)
      this.availabilityChip(value)
      if (value === 'yes' && (mode === 'hardware' || mode === 'software')) {
        Text(this.modeResource(mode))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
      }
    }
    .width('100%')
    .height(32)
  }

  @Builder
  private summaryCard(report: CapabilityReport) {
    Column({ space: 4 }) {
      Text($r('app.string.capability_summary'))
        .fontSize($r('app.float.h2_font_size'))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      this.summaryRow('4K', CodecCapabilityService.best4K(report),
        this.modeFor(CodecCapabilityService.best4KHardware(report)))
      this.summaryRow('4K60', CodecCapabilityService.best4K60(report),
        this.modeFor(CodecCapabilityService.best4K60Hardware(report)))
      this.summaryAvailabilityRow('AV1', CodecCapabilityService.av1(report),
        this.modeFor(CodecCapabilityService.av1Hardware(report)))
      this.summaryRow('10-bit HEVC', CodecCapabilityService.hevcTenBit(report), 'none')
      this.summaryRow('HDR', CodecCapabilityService.hdr(), 'none')
      Text($r('app.string.capability_hdr_unknown_note'))
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private apiCard(report: CapabilityReport) {
    Column({ space: 6 }) {
      Text($r('app.string.capability_api_card'))
        .fontSize($r('app.float.body_font_size'))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      Row({ space: 8 }) {
        Text('API')
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width(112)
        Text(report.apiVersion > 0 ? report.apiVersion.toString() : UNKNOWN_TEXT)
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_primary'))
      }
      .width('100%')
      Row({ space: 8 }) {
        Text($r('app.string.capability_query_mode'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width(112)
        Text(report.queryMode)
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_primary'))
      }
      .width('100%')
      Row({ space: 8 }) {
        Text($r('app.string.capability_secure_api'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width(112)
        this.statusChip(report.secureApiAvailable ? 'yes' : 'no')
      }
      .width('100%')
      Row({ space: 8 }) {
        Text($r('app.string.capability_decoder_count'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width(112)
        Text(report.decoderCount.toString())
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_primary'))
      }
      .width('100%')
      if (report.decoderMimes.length > 0) {
        Text('MIMEs: ' + report.decoderMimes.join(', '))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private kv(label: string, value: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width(112)
      Text(value)
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  private kvStatus(label: string, value: string) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize($r('app.float.caption_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width(112)
      this.statusChip(value)
    }
    .width('100%')
  }

  @Builder
  private slotBlock(title: Resource, slot: VideoCapabilitySlot) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(title)
          .fontSize($r('app.float.body_font_size'))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Text(slot.name)
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .layoutWeight(1)
      }
      .width('100%')
      this.kv('Profile', this.profilesText(slot))
      this.kv('Levels', this.levelsText(slot))
      this.kv('Max width (range max)', this.numberText(slot.maxWidth))
      this.kv('Max height (range max)', this.numberText(slot.maxHeight))
      this.kv('Max fps (range max)', this.numberText(slot.maxFrameRate))
      this.kvStatus('4K', slot.supports4K)
      this.kvStatus('4K60', slot.supports4K60)
      this.kvStatus('1080p60', slot.supports1080p60)
      this.kv('4K max fps', this.numberText(slot.maxFrameRate4K))
      this.kv('Pixel formats', this.pixelsText(slot))
      this.kvStatus('Secure', slot.secure)
      this.kvStatus('Low latency', slot.lowLatency)
      this.kvStatus('10-bit', slot.tenBit)
      this.kvStatus('HDR', slot.hdr)
    }
    .width('100%')
    .padding(10)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
    .borderRadius($r('app.float.radius_s'))
  }

  @Builder
  private codecCard(codec: CodecCapability) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(codec.label)
            .fontSize($r('app.float.body_font_size'))
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .width('100%')
          Text(codec.mime)
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        if (codec.available || codec.secure !== 'yes') {
          this.availabilityChip(codec.available ? 'yes' : 'no')
        }
      }
      .width('100%')

      if (codec.available || codec.secure === 'yes') {
        Row({ space: 12 }) {
          this.statusChip(codec.secure)
          Text($r('app.string.capability_secure'))
            .fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary'))
          if (codec.available) {
            this.statusChip(codec.tenBit)
            Text($r('app.string.capability_ten_bit'))
              .fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_secondary'))
            this.statusChip(codec.hdr)
            Text('HDR')
              .fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_secondary'))
          }
        }
        .width('100%')
        ForEach(codec.decoders, (slot: VideoCapabilitySlot) => {
          this.slotBlock(this.modeResource(this.modeFor(slot.hardware)), slot)
        }, (slot: VideoCapabilitySlot, index: number) => slot.name + ':' + index)
      } else {
        Text($r('app.string.capability_no_decoder'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
      }
      Text(codec.notes)
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
    .borderRadius($r('app.float.radius_m'))
  }

  @Builder
  private reportBody(report: CapabilityReport) {
    Scroll() {
      Column({ space: 12 }) {
        Text($r('app.string.capability_desc'))
          .fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        if (this.errorText.length > 0) {
          Row({ space: 6 }) {
            Text($r('app.string.capability_query_failed'))
              .fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.danger'))
            Text(this.errorText)
              .fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.danger'))
              .layoutWeight(1)
          }
          .width('100%')
        }
        this.summaryCard(report)
        this.apiCard(report)
        ForEach(report.codecs, (codec: CodecCapability) => {
          this.codecCard(codec)
        }, (codec: CodecCapability) => codec.mime)
        Text($r('app.string.capability_unknown_note'))
          .fontSize($r('app.float.micro_font_size'))
          .fontColor($r('app.color.text_secondary'))
          .width('100%')
        Row().height(24)
      }
      .width('100%')
      .constraintSize({ maxWidth: CONTENT_MAX_WIDTH })
      .padding({ left: 16, right: 16, top: 12, bottom: 16 })
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  build() {
    Column() {
      this.topBar()
      if (this.loading) {
        Column({ space: 8 }) {
          LoadingProgress().width(40).height(40)
          Text($r('app.string.capability_loading'))
            .fontSize($r('app.float.caption_font_size'))
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        this.reportBody(this.report)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}

@Entry
@Component
struct CapabilityPage {
  build() {
    Column() {
      CapabilityContent({
        onBack: (): void => router.back()
      })
    }
    .width('100%')
    .height('100%')
  }
}
