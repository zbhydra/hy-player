import { LibraryRepository, MediaEntry } from '../../data/LibraryRepository';
import { PlaylistLockAction, PlaylistLockController } from './PlaylistLockController';
import { PlaylistLockResult, PlaylistLockView } from './PlaylistLockRepository';
import { PrivacyLockService } from './PrivacyLockService';
import { PrivateMediaService } from './PrivateMediaService';
import { PrivacyWindow } from './PrivacyWindow';

@Component
export struct PlaylistLockPanel {
  @StorageProp('appearance.amoled') private amoled: boolean = false;
  playlistId: string = '';
  enroll: boolean = false;
  windowCurrent: () => boolean = (): boolean => false;
  onClose: () => void = (): void => {};
  @State private action: PlaylistLockAction = PlaylistLockAction.OPEN;
  @State private pin: string = '';
  @State private repeatedPin: string = '';
  @State private busy: boolean = false;
  @State private title: string = '';
  @State private names: string[] = [];
  @State private revealed: boolean = false;
  @State private privacyReady: boolean = false;
  @State private message: Resource | undefined = undefined;
  private controller: PlaylistLockController | undefined = undefined;
  private privacyOwner: number = 0;

  aboutToAppear(): void {
    if (this.enroll) {
      this.action = PlaylistLockAction.ENROLL;
    }
    this.controller = new PlaylistLockController(LibraryRepository.instance(), this.playlistId, this.windowCurrent,
      (): void => this.dismiss());
    const privacyOwner: number = PrivacyWindow.holdPrivateOverlay();
    this.privacyOwner = privacyOwner;
    PrivacyWindow.protectPrivateOverlay(privacyOwner).then((protectedWindow: boolean): void => {
      if (this.privacyOwner === privacyOwner && this.windowCurrent()) {
        this.privacyReady = protectedWindow;
        if (!protectedWindow) {
          this.message = $r('app.string.playlist_lock_unavailable');
        }
      }
    });
  }

  aboutToDisappear(): void {
    this.clearForm();
    this.title = '';
    this.names = [];
    this.revealed = false;
    this.controller?.dismiss();
    this.controller = undefined;
    PrivacyWindow.releasePrivateOverlay(this.privacyOwner);
    this.privacyOwner = 0;
    this.privacyReady = false;
  }

  private dismiss(): void {
    this.clearForm();
    this.title = '';
    this.names = [];
    this.revealed = false;
    this.controller?.dismiss();
    this.onClose();
  }

  private clearForm(): void {
    this.pin = '';
    this.repeatedPin = '';
    this.message = undefined;
  }

  private label(): Resource {
    if (this.action === PlaylistLockAction.ENROLL) {
      return $r('app.string.playlist_lock_enable');
    }
    return this.action === PlaylistLockAction.REMOVE ? $r('app.string.playlist_lock_remove') :
      $r('app.string.playlist_lock_open');
  }

  private async submit(): Promise<void> {
    const controller: PlaylistLockController | undefined = this.controller;
    if (controller === undefined || this.busy || !this.privacyReady || !this.windowCurrent()) {
      return;
    }
    if (!PrivacyLockService.isValidPin(this.pin)) {
      this.message = $r('app.string.playlist_lock_pin_rule');
      return;
    }
    if (this.action === PlaylistLockAction.ENROLL && this.pin !== this.repeatedPin) {
      this.message = $r('app.string.playlist_lock_mismatch');
      return;
    }
    const action: PlaylistLockAction = this.action;
    const pin: string = this.pin;
    const repeatedPin: string = this.repeatedPin;
    this.clearForm();
    this.busy = true;
    const approved = (): boolean => this.controller === controller && this.busy && this.action === action &&
      this.windowCurrent();
    const result: PlaylistLockResult | PlaylistLockView = await controller.submit(action, pin, repeatedPin, approved);
    if (!approved()) {
      return;
    }
    this.busy = false;
    if (result instanceof PlaylistLockView) {
      const library: LibraryRepository = LibraryRepository.instance();
      this.title = result.name ?? '';
      const entries: MediaEntry[] = [];
      for (const id of result.itemIds) {
        const entry: MediaEntry | undefined = library.findEntry(id);
        if (entry !== undefined) {
          entries.push(entry);
        }
      }
      this.names = PrivateMediaService.instance().visible(entries).map((entry: MediaEntry): string => entry.fileName);
      this.revealed = true;
    } else if (result === PlaylistLockResult.APPLIED) {
      this.dismiss();
    } else if (result === PlaylistLockResult.DENIED) {
      this.message = $r('app.string.playlist_lock_pin_incorrect');
    } else if (result === PlaylistLockResult.RETRY_LATER) {
      this.message = $r('app.string.playlist_lock_retry_later');
    } else {
      this.message = $r('app.string.playlist_lock_unavailable');
    }
  }

  @Builder
  private form() {
    Text(this.label()).fontSize($r('app.float.h2_font_size')).fontWeight(FontWeight.Medium)
    if (this.action === PlaylistLockAction.ENROLL) {
      Text($r('app.string.playlist_lock_enable_note')).fontSize($r('app.float.caption_font_size'))
    } else if (this.action === PlaylistLockAction.REMOVE) {
      Text($r('app.string.playlist_lock_remove_note')).fontSize($r('app.float.caption_font_size'))
    }
    TextInput({ placeholder: $r('app.string.playlist_lock_pin'), text: this.pin })
      .type(InputType.NUMBER_PASSWORD)
      .maxLength(6)
      .enableAutoFill(false)
      .showPasswordIcon(false)
      .enabled(!this.busy)
      .accessibilityText($r('app.string.playlist_lock_pin'))
      .onChange((value: string): void => { this.pin = value; })
    if (this.action === PlaylistLockAction.ENROLL) {
      TextInput({ placeholder: $r('app.string.playlist_lock_repeat_pin'), text: this.repeatedPin })
        .type(InputType.NUMBER_PASSWORD)
        .maxLength(6)
        .enableAutoFill(false)
        .showPasswordIcon(false)
        .enabled(!this.busy)
        .accessibilityText($r('app.string.playlist_lock_repeat_pin'))
        .onChange((value: string): void => { this.repeatedPin = value; })
    }
    if (this.message !== undefined) {
      Text(this.message).fontColor($r('app.color.danger'))
    }
    Button(this.label()).height(44).enabled(!this.busy).onClick((): void => { void this.submit(); })
    if (this.action === PlaylistLockAction.OPEN) {
      Button($r('app.string.playlist_lock_remove')).height(44).enabled(!this.busy).onClick((): void => {
        this.clearForm();
        this.action = PlaylistLockAction.REMOVE;
      })
    }
  }

  build() {
    Column({ space: 12 }) {
      if (this.revealed) {
        Text(this.title).fontSize($r('app.float.h2_font_size')).fontWeight(FontWeight.Medium)
        if (this.names.length === 0) {
          Text($r('app.string.playlist_lock_empty'))
        } else {
          List({ space: 6 }) {
            ForEach(this.names, (name: string, index: number) => {
              ListItem() { Text(name).width('100%').padding(8) }
            }, (_name: string, index: number): string => String(index))
          }
          .layoutWeight(1)
        }
      } else if (this.privacyReady) {
        this.form()
      } else if (this.message !== undefined) {
        Text(this.message).fontColor($r('app.color.danger'))
      }
      Button(this.revealed ? $r('app.string.action_close') : $r('app.string.action_cancel'))
        .height(44).onClick((): void => this.dismiss())
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .backgroundColor(this.amoled ? $r('app.color.amoled_page_background') : $r('app.color.page_background'))
    .alignItems(HorizontalAlign.Start)
  }
}
