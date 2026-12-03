import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrientationService';

/**
 * Internal visual-acceptance helper. This only changes the window's preferred
 * orientation for the shell/settings pages; it does not touch PlayerPage,
 * the playback engine or any media state.
 */
export class OrientationService {
  static async apply(context: common.UIAbilityContext, landscape: boolean): Promise<void> {
    const win: window.Window = await window.getLastWindow(context);
    const target: window.Orientation =
      landscape ? window.Orientation.LANDSCAPE : window.Orientation.PORTRAIT;
    await win.setPreferredOrientation(target);
    hilog.info(DOMAIN, TAG, 'orientation applied=%{public}s', landscape ? 'LANDSCAPE' : 'PORTRAIT');
  }
}
