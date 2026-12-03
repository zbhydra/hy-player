import { PlayerView, PlayerViewLifecycle } from '../features/player/PlayerView';

@Entry
@Component
struct PlayerPage {
  private playerLifecycle: PlayerViewLifecycle | undefined = undefined;
  private pageVisible: boolean | undefined = undefined;

  onPageShow(): void {
    this.pageVisible = true;
    this.playerLifecycle?.show();
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.playerLifecycle?.hide();
  }

  onBackPress(): boolean {
    return this.playerLifecycle?.back() ?? false;
  }

  build() {
    Column() {
      PlayerView({
        onLifecycle: (lifecycle: PlayerViewLifecycle | undefined): void => {
          this.playerLifecycle = lifecycle;
          if (this.pageVisible === true) {
            lifecycle?.show();
          } else if (this.pageVisible === false) {
            lifecycle?.hide();
          }
        }
      })
    }
    .width('100%')
    .height('100%')
  }
}
