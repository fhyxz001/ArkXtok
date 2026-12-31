import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    AppStorage.setOrCreate<boolean>('appInForeground', true);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err && err.code) {
        console.error(`ArkXtok loadContent failed: ${err.code} ${err.message}`);
      }
    });
  }

  onForeground(): void {
    AppStorage.setOrCreate<boolean>('appInForeground', true);
  }

  onBackground(): void {
    AppStorage.setOrCreate<boolean>('appInForeground', false);
  }
}
