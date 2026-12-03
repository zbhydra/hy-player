import { audio } from '@kit.AudioKit';
import { power } from '@kit.BasicServicesKit';

let volumeManager: audio.AudioVolumeManager | undefined;
let volumeGroup: audio.AudioVolumeGroupManager | undefined;

export function playerFeedbackAllowed(audible: boolean): boolean {
  if (!canIUse('SystemCapability.PowerManager.PowerManager.Core') ||
    !canIUse('SystemCapability.Multimedia.Audio.Volume')) {
    return false;
  }
  try {
    const mode: power.DevicePowerMode = power.getPowerMode();
    if (mode !== power.DevicePowerMode.MODE_NORMAL && mode !== power.DevicePowerMode.MODE_PERFORMANCE) {
      return false;
    }
    if (volumeManager === undefined) {
      volumeManager = audio.getAudioManager().getVolumeManager();
    }
    if (volumeGroup === undefined) {
      volumeGroup = volumeManager.getVolumeGroupManagerSync(audio.DEFAULT_VOLUME_GROUP_ID);
    }
    const ringer: audio.AudioRingMode = volumeGroup.getRingerModeSync();
    if (audible) {
      const usage: audio.StreamUsage = audio.StreamUsage.STREAM_USAGE_MUSIC;
      return ringer === audio.AudioRingMode.RINGER_MODE_NORMAL &&
        !volumeManager.isSystemMutedForStream(usage) && volumeManager.getVolumeByStream(usage) > 0;
    }
    return ringer === audio.AudioRingMode.RINGER_MODE_NORMAL || ringer === audio.AudioRingMode.RINGER_MODE_VIBRATE;
  } catch (err) {
    return false;
  }
}
