import { AdaptivePerformanceService } from '../../core/performance/AdaptivePerformanceService';
import { PerformanceTier } from '../../core/performance/AdaptivePolicy';

@Component
export struct PerformanceSettings {
  @StorageProp('performance.tier') private tier: PerformanceTier = PerformanceTier.MEDIUM;
  @StorageProp('performance.restored') private restored: boolean = false;
  @StorageProp('performance.limited') private limited: boolean = false;
  @StorageProp('performance.overheated') private overheated: boolean = false;

  private readonly service: AdaptivePerformanceService = AdaptivePerformanceService.instance();
  private readonly panelId: number = this.service.createPanelId();

  aboutToDisappear(): void {
    this.service.setPanelVisible(this.panelId, false);
  }

  private description(): Resource {
    if (this.restored) {
      return $r('app.string.performance_restored');
    }
    if (this.overheated) {
      return $r('app.string.performance_overheated');
    }
    if (this.limited) {
      return $r('app.string.performance_limited');
    }
    if (this.tier === PerformanceTier.HIGH) {
      return $r('app.string.performance_high');
    }
    return this.tier === PerformanceTier.LOW ? $r('app.string.performance_low') :
      $r('app.string.performance_medium');
  }

  build() {
    Column({ space: 8 }) {
      Text($r('app.string.performance_title'))
        .fontSize($r('app.float.body_font_size'))
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      Text(this.description())
        .fontSize($r('app.float.micro_font_size'))
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
      if (this.restored || (this.tier !== PerformanceTier.HIGH && !this.overheated)) {
        Button(this.restored ? $r('app.string.performance_resume_auto') :
          $r('app.string.performance_restore'))
          .height(44)
          .fontSize($r('app.float.micro_font_size'))
          .backgroundColor($r('app.color.accent'))
          .onClick((): void => {
            this.service.changeRestoreMode(!this.restored);
          })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ top: 8 })
    .onVisibleAreaChange([0.0, 0.5], (visible: boolean, ratio: number): void => {
      this.service.setPanelVisible(this.panelId, visible && ratio >= 0.5);
    })
  }
}
