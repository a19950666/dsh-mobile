import { common, wantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';

export interface NotificationRoute {
  kind: string;
  sessionId?: string;
  approvalId?: string;
}

export interface LocalNotificationInput {
  id: number;
  title: string;
  text: string;
  route: NotificationRoute;
}

/**
 * HarmonyOS system notifications posted locally from snapshots received over
 * the paired bridge. Clicking uses a WantAgent that relaunches EntryAbility
 * with the route and lets Index open the relevant approval or conversation.
 */
export class LocalNotificationService {
  static async isEnabled(): Promise<boolean> {
    try {
      return await notificationManager.isNotificationEnabled();
    } catch (error) {
      return false;
    }
  }

  static async requestEnable(context: common.UIAbilityContext): Promise<boolean> {
    try {
      await notificationManager.requestEnableNotification(context);
    } catch (error) {
      // A declined request is reported as a business error; the authoritative
      // state is read again below.
    }
    return await LocalNotificationService.isEnabled();
  }

  static async openSettings(context: common.UIAbilityContext): Promise<void> {
    try {
      await notificationManager.openNotificationSettings(context);
    } catch (error) {
      // The caller refreshes the permission state when the page is shown again.
    }
  }

  static idFor(key: string): number {
    let hash = 5381;
    for (let index = 0; index < key.length; index++) {
      hash = ((hash * 33) + key.charCodeAt(index)) >>> 0;
    }
    return 100000 + (hash % 900000000);
  }

  static async publish(input: LocalNotificationInput): Promise<boolean> {
    if (!(await LocalNotificationService.isEnabled())) {
      return false;
    }
    try {
      const routeJson = JSON.stringify(input.route);
      const agent = await wantAgent.getWantAgent({
        wants: [{
          bundleName: 'com.dsh.companion',
          abilityName: 'EntryAbility',
          parameters: {
            dsh_notification_route: routeJson
          }
        }],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: input.id,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      const content: notificationManager.NotificationContent = {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: input.title,
          text: input.text,
          additionalText: 'DSH 随行'
        }
      };
      const request: notificationManager.NotificationRequest = {
        id: input.id,
        notificationSlotType: notificationManager.SlotType.SERVICE_INFORMATION,
        content: content,
        wantAgent: agent,
        deliveryTime: Date.now(),
        showDeliveryTime: true,
        tapDismissed: true,
        isOngoing: false
      };
      await notificationManager.publish(request);
      return true;
    } catch (error) {
      return false;
    }
  }

  static async cancel(id: number): Promise<void> {
    try {
      await notificationManager.cancel(id);
    } catch (error) {
      // Already dismissed or never posted.
    }
  }

  static async cancelAll(): Promise<void> {
    try {
      await notificationManager.cancelAll();
    } catch (error) {
      // No notifications or permission unavailable.
    }
  }
}
