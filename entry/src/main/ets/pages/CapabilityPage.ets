import { BusinessError } from '@kit.BasicServicesKit';
import { router } from '@kit.ArkUI';
import { CodecCapabilityService } from '../core/capability/CodecCapability';
import { CapabilityReport, CodecCapability, ProfileLevels, VideoCapabilitySlot } from 'libcapability.so';

const UNKNOWN_TEXT: string = 'unknown';

@Component
export struct CapabilityContent {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  onBack: () => void = (): void => {};
  @Prop rightToLeft: boolean = false;
  @State private report: CapabilityReport = {
    apiVersion: 0, queryMode: 'none', capabilityListAvailable: false, secureApiAvailable: false,
    decoderCount: 0, decoderMimes: [], codecs: [], error: ''
  };
  @State private loading: boolean = true;
  @State private errorText: string = '';

  aboutToAppear(): void { this.refresh(); }

  private refresh(): void {
    this.loading = true; this.errorText = '';
    try {
      const report: CapabilityReport = CodecCapabilityService.query(true);
      this.report = report;
      if (report.error.length > 0) { this.errorText = report.error; }
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.errorText = 'code=' + e.code + ' ' + e.message;
    }
    this.loading = false;
  }

  private triRes(v: string, avail: boolean): Resource {
    if (v === 'yes') { return avail ? $r('app.string.capability_available') : $r('app.string.capability_yes'); }
    if (v === 'no') { return avail ? $r('app.string.capability_unavailable') : $r('app.string.capability_no'); }
    return $r('app.string.capability_unknown');
  }

  private triColor(v: string): Resource {
    return v === 'yes' ? $r('app.color.success') : (v === 'no' ? $r('app.color.text_secondary') : $r('app.color.favorite'));
  }

  private modeRes(mode: string): Resource {
    return mode === 'hardware' ? $r('app.string.capability_hardware') :
      (mode === 'software' ? $r('app.string.capability_software') : $r('app.string.capability_mode_none'));
  }

  private numText(v: number): string { return v > 0 ? v.toString() : UNKNOWN_TEXT; }
  private listText(known: boolean, arr: string[]): string { return known && arr.length > 0 ? arr.join(', ') : UNKNOWN_TEXT; }

  private levelsText(slot: VideoCapabilitySlot): string {
    if (slot.levels.length === 0) { return UNKNOWN_TEXT; }
    return slot.levels.map((e: ProfileLevels): string =>
      e.profileLabel + ': ' + (e.levelLabels.length > 0 ? e.levelLabels.join('/') : UNKNOWN_TEXT)).join('; ');
  }

  @Builder private chip(v: string, avail: boolean = false) {
    Text(this.triRes(v, avail)).fontSize($r('app.float.micro_font_size')).fontColor(this.triColor(v))
      .backgroundColor(v === 'yes' ? $r('app.color.chip_selected_background') : $r('app.color.chip_background'))
      .padding({ left: 8, right: 8, top: 2, bottom: 2 }).borderRadius(10)
  }

  @Builder private summaryRow(label: string, value: string, mode: string, avail: boolean = false) {
    Row({ space: 8 }) {
      Text(label).fontSize($r('app.float.body_font_size')).fontColor($r('app.color.text_primary')).width(112)
      this.chip(value, avail)
      if (value === 'yes' && (mode === 'hardware' || mode === 'software')) {
        Text(this.modeRes(mode)).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').height(32)
  }

  @Builder private kv(label: Resource | string, value: string) {
    Row({ space: 8 }) {
      Text(label).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary')).width(112)
      Text(value).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_primary')).layoutWeight(1)
    }.width('100%').alignItems(VerticalAlign.Top)
  }

  @Builder private kvStatus(label: Resource | string, value: string) {
    Row({ space: 8 }) {
      Text(label).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary')).width(112)
      this.chip(value)
    }.width('100%')
  }

  @Builder private slotBlock(title: Resource, slot: VideoCapabilitySlot) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(title).fontSize($r('app.float.body_font_size')).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text(slot.name).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      }.width('100%')
      this.kv('Profile', this.listText(slot.profilesKnown, slot.profileLabels))
      this.kv('Levels', this.levelsText(slot))
      this.kv('Max width (range max)', this.numText(slot.maxWidth))
      this.kv('Max height (range max)', this.numText(slot.maxHeight))
      this.kv('Max fps (range max)', this.numText(slot.maxFrameRate))
      this.kvStatus('4K', slot.supports4K)
      this.kvStatus('4K60', slot.supports4K60)
      this.kvStatus('1080p60', slot.supports1080p60)
      this.kv('4K max fps', this.numText(slot.maxFrameRate4K))
      this.kv('Pixel formats', this.listText(slot.pixelFormatsKnown, slot.pixelFormatLabels))
      this.kvStatus('Secure', slot.secure)
      this.kvStatus('Low latency', slot.lowLatency)
      this.kvStatus('10-bit', slot.tenBit)
      this.kvStatus('HDR', slot.hdr)
    }.width('100%').padding(10).borderRadius($r('app.float.radius_s'))
      .backgroundColor(this.amoled ? $r('app.color.amoled_surface_secondary') : $r('app.color.surface_secondary'))
  }

  @Builder private codecCard(codec: CodecCapability) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Column({ space: 2 }) {
          Text(codec.label).fontSize($r('app.float.body_font_size')).fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary')).width('100%')
          Text(codec.mime).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary')).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (codec.available || codec.secure !== 'yes') { this.chip(codec.available ? 'yes' : 'no', true) }
      }.width('100%')
      if (codec.available || codec.secure === 'yes') {
        Row({ space: 12 }) {
          this.chip(codec.secure)
          Text($r('app.string.capability_secure')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary'))
          if (codec.available) {
            this.chip(codec.tenBit)
            Text($r('app.string.capability_ten_bit')).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary'))
            this.chip(codec.hdr)
            Text('HDR').fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_secondary'))
          }
        }.width('100%')
        ForEach(codec.decoders, (slot: VideoCapabilitySlot) => {
          this.slotBlock(this.modeRes(slot.hardware ? 'hardware' : 'software'), slot)
        }, (slot: VideoCapabilitySlot, i: number) => slot.name + ':' + i)
      } else {
        Text($r('app.string.capability_no_decoder')).fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.text_secondary')).width('100%')
      }
      Text(codec.notes).fontSize($r('app.float.micro_font_size')).fontColor($r('app.color.text_tertiary')).width('100%')
    }.width('100%').padding(14).borderRadius($r('app.float.radius_m'))
      .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Text(this.rightToLeft ? '›' : '‹').fontSize(28).fontColor($r('app.color.text_primary'))
          .width(44).height(44).textAlign(TextAlign.Center).accessibilityText($r('app.string.capability_a11y_back'))
          .accessibilityLevel('yes').onClick((): void => { this.onBack(); })
        Column({ space: 2 }) {
          Text($r('app.string.capability_title')).fontSize($r('app.float.h2_font_size'))
            .fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).width('100%')
          Text($r('app.string.capability_subtitle')).fontSize($r('app.float.micro_font_size'))
            .fontColor($r('app.color.text_secondary')).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Text($r('app.string.capability_refresh')).fontSize($r('app.float.caption_font_size'))
          .fontColor($r('app.color.accent')).height(44).padding({ left: 12, right: 12 }).textAlign(TextAlign.Center)
          .accessibilityText($r('app.string.capability_a11y_refresh')).accessibilityLevel('yes')
          .onClick((): void => { if (!this.loading) { this.refresh(); } })
      }.width('100%').padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))

      if (this.loading) {
        Column({ space: 8 }) {
          LoadingProgress().width(40).height(40)
          Text($r('app.string.capability_loading')).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.text_secondary'))
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Scroll() {
          Column({ space: 12 }) {
            Text($r('app.string.capability_desc')).fontSize($r('app.float.caption_font_size'))
              .fontColor($r('app.color.text_secondary')).width('100%')
            if (this.errorText.length > 0) {
              Row({ space: 6 }) {
                Text($r('app.string.capability_query_failed')).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.danger'))
                Text(this.errorText).fontSize($r('app.float.caption_font_size')).fontColor($r('app.color.danger')).layoutWeight(1)
              }.width('100%')
            }
            Column({ space: 4 }) {
              Text($r('app.string.capability_summary')).fontSize($r('app.float.h2_font_size'))
                .fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).width('100%')
              this.summaryRow('4K', CodecCapabilityService.best4K(this.report),
                CodecCapabilityService.best4KHardware(this.report) ? 'hardware' : 'software')
              this.summaryRow('4K60', CodecCapabilityService.best4K60(this.report),
                CodecCapabilityService.best4K60Hardware(this.report) ? 'hardware' : 'software')
              this.summaryRow('AV1', CodecCapabilityService.av1(this.report),
                CodecCapabilityService.av1Hardware(this.report) ? 'hardware' : 'software', true)
              this.summaryRow('10-bit HEVC', CodecCapabilityService.hevcTenBit(this.report), 'none')
              this.summaryRow('HDR', CodecCapabilityService.hdr(), 'none')
              Text($r('app.string.capability_hdr_unknown_note')).fontSize($r('app.float.micro_font_size'))
                .fontColor($r('app.color.text_secondary')).width('100%')
            }.width('100%').padding(14).borderRadius($r('app.float.radius_m'))
              .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))

            Column({ space: 6 }) {
              Text($r('app.string.capability_api_card')).fontSize($r('app.float.body_font_size'))
                .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
              this.kv('API', this.numText(this.report.apiVersion))
              this.kv($r('app.string.capability_query_mode'), this.report.queryMode)
              this.kvStatus($r('app.string.capability_secure_api'), this.report.secureApiAvailable ? 'yes' : 'no')
              this.kv($r('app.string.capability_decoder_count'), this.report.decoderCount.toString())
              if (this.report.decoderMimes.length > 0) {
                Text('MIMEs: ' + this.report.decoderMimes.join(', ')).fontSize($r('app.float.micro_font_size'))
                  .fontColor($r('app.color.text_secondary')).width('100%')
              }
            }.width('100%').padding(14).borderRadius($r('app.float.radius_m'))
              .backgroundColor(this.amoled ? $r('app.color.amoled_surface') : $r('app.color.surface'))

            ForEach(this.report.codecs, (codec: CodecCapability) => { this.codecCard(codec) },
              (codec: CodecCapability) => codec.mime)
            Text($r('app.string.capability_unknown_note')).fontSize($r('app.float.micro_font_size'))
              .fontColor($r('app.color.text_secondary')).width('100%')
            Row().height(24)
          }.width('100%').constraintSize({ maxWidth: 920 }).padding({ left: 16, right: 16, top: 12, bottom: 16 })
        }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
      }
    }.width('100%').height('100%')
      .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
  }
}

@Entry
@Component
struct CapabilityPage {
  build() {
    Column() { CapabilityContent({ onBack: (): void => router.back() }) }.width('100%').height('100%')
  }
}
