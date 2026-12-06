import { common } from '@kit.AbilityKit';
import { UIContext } from '@kit.ArkUI';
import { PrivacyLockService } from '../privacy/PrivacyLockService';
import { FolderAccessService, FolderAddResult } from './FolderAccessService';

let picking: boolean = false;

function toast(ui: UIContext, message: Resource): void {
  if (PrivacyLockService.instance().foregroundSession() >= 0) {
    ui.getPromptAction().showToast({ message: message, duration: 2500 });
  }
}

/** Lets the user grant one folder. With expectedUri, only that folder is accepted. */
export async function addFolder(ui: UIContext, expectedUri: string = ''): Promise<void> {
  const context: common.UIAbilityContext | undefined = ui.getHostContext() as common.UIAbilityContext | undefined;
  if (picking || context === undefined) {
    return;
  }
  picking = true;
  try {
    const result: FolderAddResult = await FolderAccessService.instance().pickRoot(context, expectedUri);
    if (result === FolderAddResult.DIFFERENT) {
      toast(ui, $r('app.string.folders_different'));
    } else if (result === FolderAddResult.TEMPORARY) {
      toast(ui, $r('app.string.folders_temporary'));
    } else if (result === FolderAddResult.FAILED) {
      toast(ui, $r('app.string.folders_pick_failed'));
    }
  } finally {
    picking = false;
  }
}
