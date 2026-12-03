import { common, WantAgent, wantAgent } from '@kit.AbilityKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'BackgroundTask';

export type BackgroundTaskLostHandler = (reason: string) => void;

/**
 * Single AUDIO_PLAYBACK continuous task (research 09 C-08 / A-13).
 *
 * API20+ only one continuous task is assumed for this ability; F6 never
 * requests a second one. The old startBackgroundRunning(context, mode, agent)
 * overload is used because it is available from API9 and behaves identically
 * for a single audio task on API24/26. The task is started while real audio is
 * playing (foreground or background) and stopped on pause/stop/exit.
 */
export class BackgroundTaskController {
  private context: common.UIAbilityContext;
  private lostHandler: BackgroundTaskLostHandler;
  private agent: WantAgent | undefined = undefined;
  private running: boolean = false;
  private starting: boolean = false;
  private reasonText: string = 'audio playback';
  private lastErrorText: string = '';
  private registered: boolean = false;

  private cancelCallback = (info: backgroundTaskManager.ContinuousTaskCancelInfo): void => {
    this.running = false;
    const reason: string = 'cancel reason=' + info.reason + ' id=' + info.id;
    hilog.warn(DOMAIN, TAG, 'continuous task canceled %{public}s', reason);
    this.lostHandler(reason);
  };

  private suspendCallback = (info: backgroundTaskManager.ContinuousTaskSuspendInfo): void => {
    const reason: string = 'suspend state=' + info.suspendState +
      ' reason=' + info.suspendReason + ' id=' + info.continuousTaskId;
    hilog.warn(DOMAIN, TAG, 'continuous task %{public}s', reason);
    if (info.suspendState) {
      this.running = false;
      this.lostHandler(reason);
    }
  };

  private activeCallback = (info: backgroundTaskManager.ContinuousTaskActiveInfo): void => {
    hilog.info(DOMAIN, TAG, 'continuous task active id=%{public}d', info.id);
  };

  constructor(context: common.UIAbilityContext, lostHandler: BackgroundTaskLostHandler) {
    this.context = context;
    this.lostHandler = lostHandler;
  }

  isRunning(): boolean {
    return this.running;
  }

  lastError(): string {
    return this.lastErrorText;
  }

  reason(): string {
    return this.reasonText;
  }

  async init(): Promise<void> {
    try {
      this.reasonText = this.context.resourceManager.getStringByNameSync('background_task_reason');
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'reason string unavailable code=%{public}d', e.code);
    }
    try {
      backgroundTaskManager.on('continuousTaskCancel', this.cancelCallback);
      backgroundTaskManager.on('continuousTaskSuspend', this.suspendCallback);
      backgroundTaskManager.on('continuousTaskActive', this.activeCallback);
      this.registered = true;
      hilog.info(DOMAIN, TAG, '%{public}s', 'continuous task listeners registered');
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      hilog.warn(DOMAIN, TAG, 'continuous task listener registration failed code=%{public}d message=%{public}s',
        e.code, e.message);
    }
  }

  async start(reason: string): Promise<boolean> {
    if (this.running) {
      return true;
    }
    if (this.starting) {
      hilog.info(DOMAIN, TAG, '%{public}s', 'start already in flight');
      return false;
    }
    this.starting = true;
    try {
      const agent: WantAgent = await this.ensureAgent();
      await backgroundTaskManager.startBackgroundRunning(
        this.context,
        backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK,
        agent
      );
      this.running = true;
      this.lastErrorText = '';
      hilog.info(DOMAIN, TAG, 'continuous task started reason=%{public}s detail=%{public}s',
        reason, this.reasonText);
      return true;
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.running = false;
      this.lastErrorText = 'start code=' + e.code + ' ' + e.message;
      hilog.error(DOMAIN, TAG, 'continuous task start failed code=%{public}d message=%{public}s reason=%{public}s',
        e.code, e.message, reason);
      return false;
    } finally {
      this.starting = false;
    }
  }

  async stop(reason: string): Promise<void> {
    if (!this.running) {
      return;
    }
    try {
      await backgroundTaskManager.stopBackgroundRunning(this.context);
      hilog.info(DOMAIN, TAG, 'continuous task stopped reason=%{public}s', reason);
    } catch (err) {
      const e: BusinessError = err as BusinessError;
      this.lastErrorText = 'stop code=' + e.code + ' ' + e.message;
      hilog.warn(DOMAIN, TAG, 'continuous task stop failed code=%{public}d message=%{public}s reason=%{public}s',
        e.code, e.message, reason);
    }
    this.running = false;
  }

  async shutdown(): Promise<void> {
    await this.stop('shutdown');
    if (this.registered) {
      try {
        backgroundTaskManager.off('continuousTaskCancel', this.cancelCallback);
        backgroundTaskManager.off('continuousTaskSuspend', this.suspendCallback);
        backgroundTaskManager.off('continuousTaskActive', this.activeCallback);
      } catch (err) {
        const e: BusinessError = err as BusinessError;
        hilog.warn(DOMAIN, TAG, 'continuous task listener removal failed code=%{public}d', e.code);
      }
      this.registered = false;
    }
    this.agent = undefined;
  }

  private async ensureAgent(): Promise<WantAgent> {
    if (this.agent !== undefined) {
      return this.agent;
    }
    const info: wantAgent.WantAgentInfo = {
      wants: [{
        bundleName: this.context.abilityInfo.bundleName,
        abilityName: this.context.abilityInfo.name
      }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 6002,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    const agent: WantAgent = await wantAgent.getWantAgent(info);
    this.agent = agent;
    return agent;
  }
}
