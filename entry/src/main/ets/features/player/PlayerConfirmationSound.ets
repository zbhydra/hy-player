import { audio } from '@kit.AudioKit';
import { systemDateTime } from '@kit.BasicServicesKit';
import { resourceManager } from '@kit.LocalizationKit';
import { media } from '@kit.MediaKit';
import { playerFeedbackAllowed } from './PlayerFeedbackPolicy';

const SOUND_FILE: string = 'player_confirm.wav';
const LOAD_TIMEOUT_MS: number = 2000;
const MIN_INTERVAL_MS: number = 400;

export class PlayerConfirmationSound {
  private resources: resourceManager.ResourceManager | undefined;
  private generation: number = 0;
  private busy: boolean = false;
  private pool: media.SoundPool | undefined;
  private soundId: number = 0;
  private cancelLoad: (() => void) | undefined;
  private playPending: boolean = false;
  private lastAttemptAt: number = Number.NEGATIVE_INFINITY;

  setActiveResources(resources: resourceManager.ResourceManager | undefined): void {
    if (this.resources === resources) {
      return;
    }
    this.resources = resources;
    this.generation++;
    this.cancelLoad?.();
    const pool: media.SoundPool | undefined = this.pool;
    this.pool = undefined;
    this.soundId = 0;
    this.playPending = false;
    if (pool !== undefined) {
      this.busy = true;
      this.releasePool(pool).then((): void => {
        this.busy = false;
        this.prepare();
      });
      return;
    }
    this.prepare();
  }

  play(readVolume: () => number): void {
    const pool: media.SoundPool | undefined = this.pool;
    if (pool === undefined || this.playPending) {
      return;
    }
    this.playPending = true;
    setTimeout((): void => {
      this.tryPlay(pool, readVolume);
    }, 0);
  }

  private async tryPlay(pool: media.SoundPool, readVolume: () => number): Promise<void> {
    if (pool !== this.pool) {
      return;
    }
    try {
      const now: number = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP, false);
      const volume: number = readVolume();
      if (!(volume > 0) || now - this.lastAttemptAt < MIN_INTERVAL_MS || !playerFeedbackAllowed(true)) {
        return;
      }
      this.lastAttemptAt = now;
      await pool.play(this.soundId, { leftVolume: volume, rightVolume: volume });
    } catch (err) {
      // Feedback is optional if the audio service is unavailable.
    } finally {
      if (pool === this.pool) {
        this.playPending = false;
      }
    }
  }

  private prepare(): void {
    const resources: resourceManager.ResourceManager | undefined = this.resources;
    if (resources === undefined || this.busy || this.pool !== undefined ||
      !canIUse('SystemCapability.Multimedia.Media.SoundPool')) {
      return;
    }
    this.busy = true;
    this.load(resources, this.generation);
  }

  private async load(resources: resourceManager.ResourceManager, generation: number): Promise<void> {
    let pool: media.SoundPool | undefined;
    let descriptorOpen: boolean = false;
    try {
      // SoundPool mixes MUSIC usage with existing streams.
      pool = await media.createSoundPool(1, { usage: audio.StreamUsage.STREAM_USAGE_MUSIC, rendererFlags: 0 });
      if (generation !== this.generation) {
        return;
      }
      const raw: resourceManager.RawFileDescriptor = resources.getRawFdSync(SOUND_FILE);
      descriptorOpen = true;
      const soundId: number = await this.loadSample(pool, raw);
      if (soundId > 0 && generation === this.generation) {
        pool.off('loadComplete');
        pool.off('error');
        this.pool = pool;
        this.soundId = soundId;
        pool = undefined;
      }
    } catch (err) {
      // The media operation can continue without a confirmation sound.
    } finally {
      this.cancelLoad = undefined;
      if (pool !== undefined) {
        await this.releasePool(pool);
      }
      if (descriptorOpen) {
        try {
          resources.closeRawFdSync(SOUND_FILE);
        } catch (err) {
          // The resource manager may have closed the descriptor on teardown.
        }
      }
      this.busy = false;
      if (generation !== this.generation) {
        this.prepare();
      }
    }
  }

  private loadSample(pool: media.SoundPool, raw: resourceManager.RawFileDescriptor): Promise<number> {
    return new Promise<number>((resolve): void => {
      let requestedId: number = 0;
      let loadedId: number = 0;
      const timeoutId: number = setTimeout((): void => finish(0), LOAD_TIMEOUT_MS);
      const finish = (soundId: number): void => {
        clearTimeout(timeoutId);
        resolve(soundId);
      };
      const completeIfReady = (): void => {
        if (requestedId > 0 && requestedId === loadedId) {
          finish(loadedId);
        }
      };
      this.cancelLoad = (): void => finish(0);
      try {
        pool.on('loadComplete', (soundId: number): void => {
          loadedId = soundId;
          completeIfReady();
        });
        pool.on('error', (): void => finish(0));
        pool.load(raw.fd, raw.offset, raw.length).then((soundId: number): void => {
          requestedId = soundId;
          completeIfReady();
        }).catch((): void => finish(0));
      } catch (err) {
        finish(0);
      }
    });
  }

  private async releasePool(pool: media.SoundPool): Promise<void> {
    try {
      await pool.release();
    } catch (err) {
      // The system may already have released the pool.
    }
  }
}
