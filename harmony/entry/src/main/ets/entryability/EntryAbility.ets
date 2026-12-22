import { AbilityConstant, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';

const DOMAIN = 0x0000;
const TAG = 'DshCompanion';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.applyNotificationRoute(want);
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
    } catch (error) {
      hilog.warn(DOMAIN, TAG, 'Unable to force light color mode.');
    }
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.applyNotificationRoute(want);
  }

  private applyNotificationRoute(want: Want): void {
    const parameters = want.parameters;
    if (parameters === undefined) {
      return;
    }
    const route = parameters['dsh_notification_route'];
    if (typeof route === 'string' && route.length > 0) {
      AppStorage.setOrCreate<string>('notificationRoute', route);
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (error) => {
      if (error.code) {
        hilog.error(DOMAIN, TAG, 'Failed to load page: %{public}s', JSON.stringify(error));
      }
    });
  }
}
