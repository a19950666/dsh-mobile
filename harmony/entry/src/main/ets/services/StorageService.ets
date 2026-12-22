import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { NotificationPreferences, SavedConnection } from '../model/Models';

const PREFERENCES_NAME: string = 'dsh_companion_connection';
const KEY_SERVER_URL: string = 'serverUrl';
const KEY_DEVICE_ID: string = 'deviceId';
const KEY_DEVICE_NAME: string = 'deviceName';
const KEY_NOTIFY_ASKED: string = 'notificationPermissionAsked';
const KEY_NOTIFY_APPROVAL: string = 'notificationApprovalEnabled';
const KEY_NOTIFY_TASK: string = 'notificationTaskEnabled';
const KEY_UNREAD_TASKS: string = 'unreadCompletedTaskIds';
const KEY_BALANCE_ALERT_EVENT: string = 'lastBalanceAlertEventId';
const TOKEN_ALIAS: string = 'dsh_mobile_device_token_v1';
const ASSET_NOT_FOUND: number = 24000002;

/**
 * Non-secret connection metadata lives in Preferences. The bearer token lives
 * only in the system Asset Store, encrypted and bound to this device's lock
 * screen state.
 */
export class SecureConfigStore {
  private prefs: preferences.Preferences | null = null;
  private context: common.UIAbilityContext;
  private encoder: util.TextEncoder = new util.TextEncoder();
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8');

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async init(): Promise<void> {
    this.prefs = await preferences.getPreferences(this.context, PREFERENCES_NAME);
  }

  async loadConnection(): Promise<SavedConnection> {
    const saved: SavedConnection = {
      serverUrl: '',
      deviceId: '',
      deviceName: '',
      token: ''
    };
    if (this.prefs === null) {
      return saved;
    }
    saved.serverUrl = this.prefs.getSync(KEY_SERVER_URL, '') as string;
    saved.deviceId = this.prefs.getSync(KEY_DEVICE_ID, '') as string;
    saved.deviceName = this.prefs.getSync(KEY_DEVICE_NAME, '') as string;
    saved.token = await this.readToken();
    return saved;
  }

  async saveConnection(serverUrl: string, deviceId: string, deviceName: string, token: string): Promise<void> {
    if (this.prefs === null) {
      throw new Error('本机存储尚未准备完成');
    }
    await this.writeToken(token);
    this.prefs.putSync(KEY_SERVER_URL, serverUrl);
    this.prefs.putSync(KEY_DEVICE_ID, deviceId);
    this.prefs.putSync(KEY_DEVICE_NAME, deviceName);
    await this.prefs.flush();
  }

  async clearConnection(): Promise<void> {
    await this.deleteToken();
    if (this.prefs !== null) {
      this.prefs.deleteSync(KEY_SERVER_URL);
      this.prefs.deleteSync(KEY_DEVICE_ID);
      this.prefs.deleteSync(KEY_DEVICE_NAME);
      await this.prefs.flush();
    }
  }

  async loadNotificationPreferences(): Promise<NotificationPreferences> {
    const prefs = new NotificationPreferences();
    if (this.prefs === null) {
      return prefs;
    }
    prefs.permissionAsked = this.prefs.getSync(KEY_NOTIFY_ASKED, false) as boolean;
    prefs.approvalEnabled = this.prefs.getSync(KEY_NOTIFY_APPROVAL, true) as boolean;
    prefs.taskEnabled = this.prefs.getSync(KEY_NOTIFY_TASK, true) as boolean;
    return prefs;
  }

  async saveNotificationPreferences(prefs: NotificationPreferences): Promise<void> {
    if (this.prefs === null) {
      return;
    }
    this.prefs.putSync(KEY_NOTIFY_ASKED, prefs.permissionAsked);
    this.prefs.putSync(KEY_NOTIFY_APPROVAL, prefs.approvalEnabled);
    this.prefs.putSync(KEY_NOTIFY_TASK, prefs.taskEnabled);
    await this.prefs.flush();
  }

  async loadUnreadTaskIds(): Promise<string[]> {
    if (this.prefs === null) {
      return [];
    }
    const raw = this.prefs.getSync(KEY_UNREAD_TASKS, '') as string;
    const ids: string[] = [];
    if (raw.length > 0) {
      for (const id of raw.split('\n')) {
        if (id.length > 0) {
          ids.push(id);
        }
      }
    }
    return ids;
  }

  async saveUnreadTaskIds(ids: string[]): Promise<void> {
    if (this.prefs === null) {
      return;
    }
    this.prefs.putSync(KEY_UNREAD_TASKS, ids.join('\n'));
    await this.prefs.flush();
  }

  async loadBalanceAlertEventId(): Promise<number> {
    if (this.prefs === null) return 0;
    const raw = this.prefs.getSync(KEY_BALANCE_ALERT_EVENT, '0') as string;
    const value = Number(raw);
    return Number.isFinite(value) && value >= 0 ? Math.floor(value) : 0;
  }

  async saveBalanceAlertEventId(eventId: number): Promise<void> {
    if (this.prefs === null) return;
    this.prefs.putSync(KEY_BALANCE_ALERT_EVENT, eventId.toString());
    await this.prefs.flush();
  }

  private tokenAlias(): Uint8Array {
    return this.encoder.encodeInto(TOKEN_ALIAS);
  }

  private async writeToken(token: string): Promise<void> {
    await this.deleteToken();
    const attributes: asset.AssetMap = new Map();
    attributes.set(asset.Tag.ALIAS, this.tokenAlias());
    attributes.set(asset.Tag.SECRET, this.encoder.encodeInto(token));
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    await asset.add(attributes);
  }

  private async readToken(): Promise<string> {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, this.tokenAlias());
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const results: asset.AssetMap[] = await asset.query(query);
      if (results.length === 0) {
        return '';
      }
      const secret = results[0].get(asset.Tag.SECRET);
      if (secret === undefined) {
        return '';
      }
      return this.decoder.decodeWithStream(secret as Uint8Array, { stream: false });
    } catch (error) {
      const businessError = error as BusinessError;
      if (businessError.code === ASSET_NOT_FOUND) {
        return '';
      }
      throw error as Error;
    }
  }

  private async deleteToken(): Promise<void> {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, this.tokenAlias());
    try {
      await asset.remove(query);
    } catch (error) {
      const businessError = error as BusinessError;
      if (businessError.code !== ASSET_NOT_FOUND) {
        throw error as Error;
      }
    }
  }
}
