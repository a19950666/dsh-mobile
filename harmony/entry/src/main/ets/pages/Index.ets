import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo, picker } from '@kit.CoreFileKit';
import { promptAction } from '@kit.ArkUI';
import {
  AccountBalanceModel,
  ApprovalModel,
  BalanceAlertModel,
  ConversationDto,
  ConversationMessageModel,
  DeliverableModel,
  DeliverablesDto,
  MessageImageModel,
  NotificationPreferences,
  PairDto,
  RunProgressModel,
  RuntimeModelOptionDto,
  RuntimeOptionDto,
  SessionMetricsModel,
  SessionRuntimeModel,
  SavedConnection,
  SendMessageDto,
  SnapshotDto,
  TaskHistoryModel,
  TaskModel,
  TodoModel,
  WalletModel,
  normalizeAccountBalance,
  normalizeBalanceAlert,
  normalizeConversation,
  normalizeDeliverables,
  normalizeSnapshot
} from '../model/Models';
import {
  ApiClient,
  ApiException,
  ImagePolicyDto,
  ImageUploadPart,
  describeApiError,
  normalizeServerUrl,
  validateServerUrl
} from '../services/ApiService';
import { SecureConfigStore } from '../services/StorageService';
import { RealtimeSync, SyncCallbacks } from '../services/SyncService';
import { VoiceInputService } from '../services/VoiceInputService';
import { countTasks, filterTasks, resolveTaskPhase } from '../domain/TaskRules';
import {
  changedFiles as splitChangedFiles,
  deliverableActionLabel,
  deliverableBadge as formatDeliverableBadge,
  deliverableMeta as formatDeliverableMeta,
  editedFilePath as formatEditedFilePath,
  presentedFiles as splitPresentedFiles,
  sumAddedLines,
  sumDeletedLines,
  visibleChangedFiles as sliceVisibleChangedFiles
} from '../domain/ResultRules';
import {
  LocalNotificationInput,
  LocalNotificationService,
  NotificationRoute
} from '../services/NotificationService';
import {
  formatAlertThreshold,
  formatClock,
  formatCompactTokenCount,
  formatFileSize,
  formatHistoryTime,
  formatProgressDuration,
  formatTokenVelocity,
  shortId
} from '../utils/Format';

const C_BG: string = '#F3F6FC';
const C_SURFACE: string = '#FFFFFF';
const C_PRIMARY: string = '#2F6BFF';
const C_PRIMARY_SOFT: string = '#EAF1FF';
const C_NAVY: string = '#101D3D';
const C_TEXT: string = '#17223B';
const C_MUTED: string = '#6B7A94';
const C_LINE: string = '#E5EBF5';
const C_GREEN: string = '#07875F';
const C_GREEN_SOFT: string = '#E4F8F0';
const C_AMBER: string = '#9A5B00';
const C_AMBER_SOFT: string = '#FFF3D6';
const C_RED: string = '#C53030';
const C_RED_SOFT: string = '#FFF1F1';

class TaskNotificationState {
  active: boolean = false;
  title: string = '';
}

@Entry
@Component
struct Index {
  @State stage: string = 'loading';
  @State tab: number = 0;
  @State serverInput: string = '';
  @State pairingCode: string = '';
  @State deviceNameInput: string = '我的鸿蒙手机';
  @State pairing: boolean = false;
  @State errorText: string = '';

  @State tasks: TaskModel[] = [];
  @State approvals: ApprovalModel[] = [];
  @State revision: number = 0;
  @State bridgeVersion: string = '';
  @State approvalFallbackMs: number = 45000;
  @State lastSyncAt: number = 0;
  @State connectionState: string = 'offline';
  @State refreshing: boolean = false;
  @State decidingId: string = '';
  @State decidingAction: string = '';
  @State nowTick: number = Date.now();
  @State expandedArgsId: string = '';
  @State historyToggledIds: string[] = [];

  @State detailTaskId: string = '';
  @State detailTaskTitle: string = '';
  @State detailWorkspaceTitle: string = '';
  @State messages: ConversationMessageModel[] = [];
  @State pendingMessages: ConversationMessageModel[] = [];
  @State conversationInput: string = '';
  @State conversationLoading: boolean = false;
  @State conversationLoadingOlder: boolean = false;
  @State conversationSending: boolean = false;
  @State conversationError: string = '';
  @State conversationHasMore: boolean = false;
  @State conversationBeforeSeq: number = 0;
  @State conversationRunning: boolean = false;
  @State deliverables: DeliverableModel[] = [];
  @State deliverablesError: string = '';
  @State deliverablesRefreshing: boolean = false;
  @State deliverablesExpanded: boolean = false;
  @State editedFilesExpanded: boolean = false;
  @State downloadingDeliverableId: string = '';
  @State savedDeliverableIds: string[] = [];
  @State taskFilter: string = 'all';
  @State unreadTaskIds: string[] = [];
  @State showNewTaskSheet: boolean = false;
  @State newTaskInput: string = '';
  @State newTaskWorkspaceId: string = '';
  @State newTaskWorkspaceTitle: string = '默认工作区';
  @State newTaskError: string = '';
  @State creatingTask: boolean = false;
  @State cancellingTask: boolean = false;
  @State accountBalance: AccountBalanceModel = new AccountBalanceModel();
  @State balanceLoading: boolean = false;
  @State balanceError: string = '';
  @State previewVisible: boolean = false;
  @State previewTitle: string = '';
  @State previewText: string = '';
  @State previewImageUri: string = '';
  @State previewIsImage: boolean = false;
  @State previewLoadingId: string = '';
  @State taskHeaderCollapsed: boolean = false;
  @State selectedImageParts: ImageUploadPart[] = [];
  @State selectedImageUris: string[] = [];
  @State maxImagesPerMessage: number = 4;
  @State maxImageBytes: number = 8 * 1024 * 1024;
  @State maxMessageImageBytes: number = 20 * 1024 * 1024;
  @State voiceRecording: boolean = false;
  @State voiceStarting: boolean = false;
  @State voiceTranscribing: boolean = false;
  @State voicePartial: string = '';
  @State voiceLevel: number = 0.3;
  @State imageRenderVersion: number = 0;
  @State runProgress: RunProgressModel = new RunProgressModel();
  @State sessionMetrics: SessionMetricsModel = new SessionMetricsModel();
  @State sessionRuntime: SessionRuntimeModel = new SessionRuntimeModel();
  @State runtimePanelVisible: boolean = false;
  @State runtimeControlsLoading: boolean = false;
  @State runtimeMutating: boolean = false;
  @State runtimePermissionOptions: RuntimeOptionDto[] = [];
  @State runtimeModelOptions: RuntimeModelOptionDto[] = [];
  @State balanceAlert: BalanceAlertModel = new BalanceAlertModel();
  @State balanceAlertSaving: boolean = false;
  @State notificationPermission: boolean = false;
  @State notificationPermissionChecked: boolean = false;
  @State notificationBusy: boolean = false;
  @State notifyApprovalEnabled: boolean = true;
  @State notifyTaskEnabled: boolean = true;
  @StorageLink('notificationRoute') @Watch('onNotificationRouteChanged') notificationRoute: string = '';

  private store: SecureConfigStore | null = null;
  private api: ApiClient | null = null;
  private sync: RealtimeSync | null = null;
  private endpoint: string = '';
  private token: string = '';
  private deviceId: string = '';
  private deviceName: string = '';
  private serverSkewMs: number = 0;
  private nowTimer: number = -1;
  private pollTimer: number = -1;
  private conversationTimer: number = -1;
  private conversationRequestLatch: boolean = false;
  private conversationRefreshSerial: number = 0;
  private deliverablesLatch: boolean = false;
  private deliverablesRequestSerial: number = 0;
  private deliverablesLastFetchAt: number = 0;
  private sendCounter: number = 0;
  private voiceService: VoiceInputService | null = null;
  private voicePressed: boolean = false;
  private triedImageIds: Set<string> = new Set<string>();
  private lastBalanceAlertEventId: number = 0;
  private conversationScroller: Scroller = new Scroller();
  private pageStack: NavPathStack = new NavPathStack();
  private refreshingLock: boolean = false;
  private authHandling: boolean = false;
  private pageVisible: boolean = true;
  private notificationPermissionAsked: boolean = false;
  private notificationInitStarted: boolean = false;
  private pendingNotificationRoute: string = '';
  private notificationTaskStates: Map<string, TaskNotificationState> = new Map<string, TaskNotificationState>();
  private previousApprovalIds: Set<string> = new Set<string>();
  private notificationTimers: Map<string, number> = new Map<string, number>();
  private deliveredApprovalNotifications: Map<string, number> = new Map<string, number>();
  private deliveredTaskNotifications: Set<string> = new Set<string>();

  aboutToAppear(): void {
    this.pageVisible = true;
    if (this.notificationRoute.length > 0) {
      this.pendingNotificationRoute = this.notificationRoute;
      this.notificationRoute = '';
    }
    this.bootstrap();
  }

  aboutToDisappear(): void {
    this.pageVisible = false;
    this.clearNotificationTimers();
    this.stopSync();
  }

  onBackPress(): boolean {
    if (this.stage === 'main' && (this.detailTaskId.length > 0 || this.pageStack.size() > 0)) {
      if (this.detailTaskId.length > 0) {
        this.closeConversation();
      }
      return true;
    }
    return false;
  }

  onPageShow(): void {
    this.pageVisible = true;
    this.refreshNotificationPermission(false);
    if (this.stage === 'main' && this.token.length > 0) {
      this.nowTick = Date.now();
      this.resumeFreshAfterShow();
    }
  }

  private async resumeFreshAfterShow(): Promise<void> {
    // Awaiting a fresh snapshot lets applySnapshot consume a cold-start
    // notification route against current tasks/approvals rather than cache.
    if (!this.refreshingLock) {
      await this.refreshSnapshot(false);
      this.consumeNotificationRoute();
    }
    if (this.detailTaskId.length > 0) {
      this.refreshConversation(false, true, true);
    }
    this.refreshAccountBalance(true);
  }

  onPageHide(): void {
    this.pageVisible = false;
  }

  private async bootstrap(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      this.store = new SecureConfigStore(context);
      await this.store.init();
      const notificationPrefs: NotificationPreferences = await this.store.loadNotificationPreferences();
      this.notificationPermissionAsked = notificationPrefs.permissionAsked;
      this.notifyApprovalEnabled = notificationPrefs.approvalEnabled;
      this.notifyTaskEnabled = notificationPrefs.taskEnabled;
      this.unreadTaskIds = await this.store.loadUnreadTaskIds();
      this.lastBalanceAlertEventId = await this.store.loadBalanceAlertEventId();
      this.notificationPermission = await LocalNotificationService.isEnabled();
      this.notificationPermissionChecked = true;
      const saved: SavedConnection = await this.store.loadConnection();
      if (saved.serverUrl.length > 0 && saved.deviceId.length > 0 && saved.token.length > 0) {
        this.endpoint = normalizeServerUrl(saved.serverUrl);
        this.deviceId = saved.deviceId;
        this.deviceName = saved.deviceName.length > 0 ? saved.deviceName : '我的鸿蒙手机';
        this.token = saved.token;
        this.deviceNameInput = this.deviceName;
        this.serverInput = this.endpoint;
        this.api = new ApiClient(this.endpoint);
        this.stage = 'main';
        this.startSync();
        return;
      }
      this.stage = 'onboarding';
    } catch (error) {
      this.stage = 'onboarding';
      this.errorText = '读取本机凭据失败，请重新配对。';
    }
  }

  private startSync(): void {
    this.stopTimers();
    if (this.endpoint.length === 0 || this.token.length === 0) {
      return;
    }
    if (this.sync === null) {
      this.sync = new RealtimeSync(this.endpoint);
    }
    this.connectionState = 'connecting';
    const callbacks: SyncCallbacks = {
      onSnapshot: (dto: SnapshotDto) => {
        this.applySnapshot(dto);
      },
      onState: (state: string) => {
        if (this.stage === 'main' && state !== 'online') {
          this.connectionState = state;
        }
      },
      onUnauthorized: () => {
        this.handleAuthLost();
      }
    };
    this.sync.start(this.token, callbacks);
    this.nowTick = Date.now();
    this.nowTimer = setInterval(() => {
      this.nowTick = Date.now();
    }, 1000);
    this.pollTimer = setInterval(() => {
      this.refreshSnapshot(false);
    }, 25000);
    if (!this.notificationInitStarted) {
      this.notificationInitStarted = true;
      this.refreshNotificationPermission(true);
    }
    this.consumeNotificationRoute();
    this.refreshSnapshot(false);
    this.refreshAccountBalance(true);
    this.refreshImagePolicy();
  }

  private stopTimers(): void {
    if (this.nowTimer >= 0) {
      clearInterval(this.nowTimer);
      this.nowTimer = -1;
    }
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private stopSync(): void {
    this.stopTimers();
    this.stopConversationPolling();
    if (this.sync !== null) {
      this.sync.stop();
      this.sync = null;
    }
  }

  private applySnapshot(dto: SnapshotDto): void {
    if (dto.protocol !== 1) {
      this.connectionState = 'offline';
      this.showToast('电脑端桥接版本不兼容，请更新插件');
      return;
    }
    const snapshot = normalizeSnapshot(dto);
    this.processSnapshotNotifications(snapshot.tasks, snapshot.approvals);
    this.tasks = snapshot.tasks;
    this.approvals = snapshot.approvals;
    this.revision = snapshot.revision;
    this.bridgeVersion = snapshot.bridgeVersion;
    this.approvalFallbackMs = snapshot.approvalFallbackMs;
    this.balanceAlert = snapshot.balanceAlert;
    this.processBalanceAlert(snapshot.balanceAlert);
    this.serverSkewMs = snapshot.serverTime - Date.now();
    this.lastSyncAt = Date.now();
    this.connectionState = 'online';
    this.authHandling = false;
    this.consumeNotificationRoute();
  }

  private onNotificationRouteChanged(): void {
    if (this.notificationRoute.length > 0) {
      this.pendingNotificationRoute = this.notificationRoute;
      this.notificationRoute = '';
      if (this.pageVisible) {
        this.consumeNotificationRoute();
      }
    }
  }

  private consumeNotificationRoute(): void {
    if (this.pendingNotificationRoute.length === 0 || this.stage !== 'main'
      || this.token.length === 0 || this.lastSyncAt <= 0) {
      return;
    }
    const raw = this.pendingNotificationRoute;
    let route: NotificationRoute;
    try {
      route = JSON.parse(raw) as NotificationRoute;
    } catch (error) {
      this.pendingNotificationRoute = '';
      return;
    }
    this.pendingNotificationRoute = '';
    if (route.kind === 'approval') {
      this.tab = 1;
      this.refreshSnapshot(false);
      let found = false;
      for (const approval of this.approvals) {
        if (route.approvalId !== undefined && approval.id === route.approvalId) {
          found = true;
          break;
        }
      }
      if (!found) {
        this.showToast('该权限请求已在电脑端处理或已超时');
      }
    } else if (route.kind === 'home') {
      this.tab = 0;
    } else if (route.kind === 'account') {
      if (this.detailTaskId.length > 0) this.closeConversation();
      this.tab = 2;
      this.refreshAccountBalance(false);
      this.refreshSnapshot(false);
    } else if (route.kind === 'task' && route.sessionId !== undefined && route.sessionId.length > 0) {
      const task = this.findTask(route.sessionId);
      if (task !== undefined) {
        if (this.detailTaskId.length > 0) {
          this.closeConversation();
        }
        this.openConversation(task);
        this.refreshSnapshot(false);
      } else {
        this.showToast('该任务当前不在列表中，请稍后重试');
      }
    }
  }

  private persistNotificationPreferences(): void {
    if (this.store === null) {
      return;
    }
    const prefs = new NotificationPreferences();
    prefs.permissionAsked = this.notificationPermissionAsked;
    prefs.approvalEnabled = this.notifyApprovalEnabled;
    prefs.taskEnabled = this.notifyTaskEnabled;
    this.store.saveNotificationPreferences(prefs).catch(() => {
      // The current session still keeps the in-memory choice.
    });
  }

  private async refreshNotificationPermission(requestIfNeeded: boolean): Promise<void> {
    const enabled = await LocalNotificationService.isEnabled();
    this.notificationPermission = enabled;
    this.notificationPermissionChecked = true;
    if (!enabled && requestIfNeeded && !this.notificationPermissionAsked
      && this.stage === 'main' && !this.notificationBusy) {
      this.notificationPermissionAsked = true;
      this.persistNotificationPreferences();
      this.notificationBusy = true;
      try {
        const context = getContext(this) as common.UIAbilityContext;
        const granted = await LocalNotificationService.requestEnable(context);
        this.notificationPermission = granted;
        this.notificationPermissionChecked = true;
        this.showToast(granted ? '系统通知已开启' : '未开启通知，可在连接页重新开启');
      } finally {
        this.notificationBusy = false;
      }
    }
  }

  private async requestNotificationPermissionFromUi(): Promise<void> {
    if (this.notificationBusy) {
      return;
    }
    this.notificationBusy = true;
    try {
      const context = getContext(this) as common.UIAbilityContext;
      let granted = await LocalNotificationService.isEnabled();
      if (!granted) {
        granted = await LocalNotificationService.requestEnable(context);
      }
      this.notificationPermission = granted;
      this.notificationPermissionChecked = true;
      this.notificationPermissionAsked = true;
      this.persistNotificationPreferences();
      this.showToast(granted ? '系统通知已开启' : '系统通知未开启，可在系统设置中开启');
    } finally {
      this.notificationBusy = false;
    }
  }

  private async openNotificationSettingsPage(): Promise<void> {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      await LocalNotificationService.openSettings(context);
    } catch (error) {
      this.showToast('无法打开系统通知设置');
    }
  }

  private async sendTestNotification(): Promise<void> {
    if (this.notificationBusy) {
      return;
    }
    this.notificationBusy = true;
    try {
      const notificationId = LocalNotificationService.idFor('test:task');
      const sessionId = this.tasks.length > 0 ? this.tasks[0].id : '';
      const input: LocalNotificationInput = {
        id: notificationId,
        title: 'DSH · 通知测试',
        text: '通知已开启。点按打开任务对话，确认系统通知和跳转正常。',
        route: sessionId.length > 0 ? { kind: 'task', sessionId: sessionId } : { kind: 'home' }
      };
      const published = await LocalNotificationService.publish(input);
      this.showToast(published ? '测试通知已发送，请下拉通知栏查看' : '发送失败，请检查系统通知权限');
    } finally {
      this.notificationBusy = false;
    }
  }

  private changeApprovalNotifications(enabled: boolean): void {
    this.notifyApprovalEnabled = enabled;
    this.persistNotificationPreferences();
    if (!enabled) {
      const keys: string[] = [];
      this.notificationTimers.forEach((_timer: number, key: string) => {
        if (key.startsWith('approval:')) {
          keys.push(key);
        }
      });
      for (const key of keys) {
        const timer = this.notificationTimers.get(key);
        if (timer !== undefined) {
          clearTimeout(timer);
          this.notificationTimers.delete(key);
        }
      }
      this.deliveredApprovalNotifications.forEach((notificationId: number) => {
        LocalNotificationService.cancel(notificationId);
      });
      this.deliveredApprovalNotifications.clear();
    }
  }

  private changeTaskNotifications(enabled: boolean): void {
    this.notifyTaskEnabled = enabled;
    this.persistNotificationPreferences();
    if (!enabled) {
      const keys: string[] = [];
      this.notificationTimers.forEach((_timer: number, key: string) => {
        if (key.startsWith('task:')) {
          keys.push(key);
        }
      });
      for (const key of keys) {
        const timer = this.notificationTimers.get(key);
        if (timer !== undefined) {
          clearTimeout(timer);
          this.notificationTimers.delete(key);
        }
      }
      this.deliveredTaskNotifications.forEach((sessionId: string) => {
        LocalNotificationService.cancel(LocalNotificationService.idFor('task:' + sessionId));
      });
      this.deliveredTaskNotifications.clear();
    }
  }

  private clearNotificationTimers(): void {
    this.notificationTimers.forEach((timer: number) => {
      clearTimeout(timer);
    });
    this.notificationTimers.clear();
  }

  private clearNotificationRuntime(): void {
    this.clearNotificationTimers();
    this.previousApprovalIds.clear();
    this.notificationTaskStates.clear();
    this.deliveredApprovalNotifications.clear();
    this.deliveredTaskNotifications.clear();
    LocalNotificationService.cancelAll();
  }

  private shortNotificationTitle(title: string): string {
    const value = title.trim().length > 0 ? title.trim() : '未命名会话';
    return value.length > 48 ? value.substring(0, 47) + '…' : value;
  }

  private alertThresholdText(value: number): string {
    return formatAlertThreshold(value);
  }

  private balanceAlertThresholds(): number[] {
    return [5, 10, 20, 50, 100];
  }

  private async processBalanceAlert(alert: BalanceAlertModel): Promise<void> {
    if (!alert.available) return;
    const notificationId = LocalNotificationService.idFor('balance:low');
    if (!alert.enabled || !alert.low) {
      LocalNotificationService.cancel(notificationId);
      return;
    }
    if (alert.eventId <= 0 || alert.eventId <= this.lastBalanceAlertEventId || alert.balanceCny < 0) return;
    const eventId = alert.eventId;
    const input: LocalNotificationInput = {
      id: notificationId,
      title: 'DSH · 账户余额不足',
      text: 'DeepSeek 可用余额 ¥' + alert.balanceCny.toFixed(2) + '，低于提醒线 ¥'
        + this.alertThresholdText(alert.thresholdCny) + '，请及时充值。点按查看余额与充值。',
      route: { kind: 'account' }
    };
    const published = await LocalNotificationService.publish(input);
    if (published && eventId > this.lastBalanceAlertEventId) {
      this.lastBalanceAlertEventId = eventId;
      if (this.store !== null) {
        this.store.saveBalanceAlertEventId(eventId).catch(() => {
          // The in-memory marker still prevents duplicate alerts in this run.
        });
      }
    }
  }

  private processSnapshotNotifications(tasks: TaskModel[], approvals: ApprovalModel[]): void {
    const currentApprovalIds = new Set<string>();
    for (const approval of approvals) {
      currentApprovalIds.add(approval.id);
      if (!this.previousApprovalIds.has(approval.id)) {
        this.scheduleApprovalNotification(approval.id);
      }
    }
    const staleApprovalTimers: string[] = [];
    this.notificationTimers.forEach((_timer: number, key: string) => {
      if (key.startsWith('approval:') && !currentApprovalIds.has(key.substring('approval:'.length))) {
        staleApprovalTimers.push(key);
      }
    });
    for (const key of staleApprovalTimers) {
      const timer = this.notificationTimers.get(key);
      if (timer !== undefined) {
        clearTimeout(timer);
        this.notificationTimers.delete(key);
      }
    }
    const staleDeliveredApprovals: string[] = [];
    this.deliveredApprovalNotifications.forEach((_notificationId: number, approvalId: string) => {
      if (!currentApprovalIds.has(approvalId)) {
        staleDeliveredApprovals.push(approvalId);
      }
    });
    for (const approvalId of staleDeliveredApprovals) {
      const notificationId = this.deliveredApprovalNotifications.get(approvalId);
      if (notificationId !== undefined) {
        LocalNotificationService.cancel(notificationId);
      }
      this.deliveredApprovalNotifications.delete(approvalId);
    }
    this.previousApprovalIds = currentApprovalIds;

    const nextStates = new Map<string, TaskNotificationState>();
    const presentTaskIds = new Set<string>();
    for (const task of tasks) {
      presentTaskIds.add(task.id);
      const state = new TaskNotificationState();
      state.active = task.running || task.waitingApproval;
      state.title = task.sessionTitle;
      const previous = this.notificationTaskStates.get(task.id);
      if (previous !== undefined && previous.active && !state.active) {
        this.scheduleTaskFinishedNotification(task.id, task.sessionTitle, task.lastTurnKind);
        if ((task.lastTurnKind === '' || task.lastTurnKind === 'completed' || task.lastTurnKind === 'max-tokens')
          && !(this.pageVisible && this.detailTaskId === task.id)) {
          this.markTaskUnread(task.id);
        }
      }
      if (state.active) this.clearTaskUnread(task.id);
      if (state.active && this.deliveredTaskNotifications.has(task.id)) {
        LocalNotificationService.cancel(LocalNotificationService.idFor('task:' + task.id));
        this.deliveredTaskNotifications.delete(task.id);
      }
      nextStates.set(task.id, state);
    }
    this.notificationTaskStates.forEach((previous: TaskNotificationState, sessionId: string) => {
      if (!presentTaskIds.has(sessionId) && previous.active) {
        this.scheduleTaskFinishedNotification(sessionId, previous.title, 'completed');
        if (!(this.pageVisible && this.detailTaskId === sessionId)) this.markTaskUnread(sessionId);
      }
    });
    this.notificationTaskStates = nextStates;
    const keptUnread: string[] = [];
    for (const id of this.unreadTaskIds) {
      if (presentTaskIds.has(id)) keptUnread.push(id);
    }
    if (keptUnread.length !== this.unreadTaskIds.length) {
      this.unreadTaskIds = keptUnread;
      this.persistUnreadTaskIds();
    }
  }

  private scheduleApprovalNotification(approvalId: string): void {
    const key = 'approval:' + approvalId;
    const existing = this.notificationTimers.get(key);
    if (existing !== undefined) {
      clearTimeout(existing);
    }
    const timer = setTimeout(() => {
      this.notificationTimers.delete(key);
      this.deliverApprovalNotification(approvalId);
    }, 1200);
    this.notificationTimers.set(key, timer);
  }

  private async deliverApprovalNotification(approvalId: string): Promise<void> {
    if (!this.notifyApprovalEnabled) {
      return;
    }
    let found: ApprovalModel | undefined = undefined;
    for (const approval of this.approvals) {
      if (approval.id === approvalId) {
        found = approval;
        break;
      }
    }
    if (found === undefined) {
      return;
    }
    if (this.pageVisible && this.tab === 1) {
      return;
    }
    if (this.pageVisible && found.sessionId.length > 0 && this.detailTaskId === found.sessionId) {
      return;
    }
    const isTest = found.kind === 'test';
    const title = isTest ? 'DSH · 连通性测试等待确认' : 'DSH · 需要你确认权限';
    const taskTitle = this.shortNotificationTitle(found.sessionTitle);
    const tool = found.toolLabel.length > 0 ? found.toolLabel : found.toolName;
    const text = isTest
      ? '连通性测试请求等待你处理，点按查看。'
      : '「' + taskTitle + '」请求使用 ' + tool + '，点按查看并决定是否允许。';
    const notificationId = LocalNotificationService.idFor('approval:' + approvalId);
    const input: LocalNotificationInput = {
      id: notificationId,
      title: title,
      text: text,
      route: { kind: 'approval', approvalId: approvalId, sessionId: found.sessionId }
    };
    const published = await LocalNotificationService.publish(input);
    if (published) {
      this.deliveredApprovalNotifications.set(approvalId, notificationId);
    }
  }

  private scheduleTaskFinishedNotification(sessionId: string, title: string, kind: string): void {
    const key = 'task:' + sessionId;
    const existing = this.notificationTimers.get(key);
    if (existing !== undefined) {
      clearTimeout(existing);
    }
    const timer = setTimeout(() => {
      this.notificationTimers.delete(key);
      this.deliverTaskFinishedNotification(sessionId, title, kind);
    }, 1200);
    this.notificationTimers.set(key, timer);
  }

  private async deliverTaskFinishedNotification(sessionId: string, sessionTitle: string, kind: string): Promise<void> {
    if (!this.notifyTaskEnabled) {
      return;
    }
    const current = this.findTask(sessionId);
    if (current !== undefined && (current.running || current.waitingApproval)) {
      return;
    }
    if (this.pageVisible && this.detailTaskId === sessionId) {
      return;
    }
    const shortTitle = this.shortNotificationTitle(sessionTitle);
    let title = 'DSH · 任务已完成';
    let text = '「' + shortTitle + '」本轮已结束，点按查看对话与成果。';
    if (kind === 'error') {
      title = 'DSH · 任务执行失败';
      text = '「' + shortTitle + '」本轮执行出错，点按查看对话并继续任务。';
    } else if (kind === 'aborted' || kind === 'interrupted' || kind === 'forked') {
      title = 'DSH · 任务已中断';
      text = '「' + shortTitle + '」本轮已中止，点按查看当前进度。';
    } else if (kind === 'blocked') {
      title = 'DSH · 任务需要你的关注';
      text = '「' + shortTitle + '」本轮已暂停，点按查看对话。';
    } else if (kind === 'max-tokens') {
      title = 'DSH · 回复达到长度上限';
      text = '「' + shortTitle + '」本轮输出已达到长度上限，点按查看并决定是否继续。';
    }
    const notificationId = LocalNotificationService.idFor('task:' + sessionId);
    const input: LocalNotificationInput = {
      id: notificationId,
      title: title,
      text: text,
      route: { kind: 'task', sessionId: sessionId }
    };
    const published = await LocalNotificationService.publish(input);
    if (published) {
      this.deliveredTaskNotifications.add(sessionId);
    }
  }

  private async refreshSnapshot(manual: boolean): Promise<void> {
    if (this.refreshingLock || this.api === null || this.token.length === 0) {
      return;
    }
    this.refreshingLock = true;
    this.refreshing = true;
    try {
      const dto = await this.api.getSnapshot(this.token);
      this.applySnapshot(dto);
      if (manual) {
        this.showToast('已同步最新状态');
      }
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else if (this.stage === 'main') {
        if (this.connectionState === 'online') {
          this.connectionState = 'reconnecting';
        }
        if (manual) {
          this.showToast(describeApiError(failure));
        }
      }
    } finally {
      this.refreshingLock = false;
      this.refreshing = false;
    }
  }

  private findTask(taskId: string): TaskModel | undefined {
    for (const task of this.tasks) {
      if (task.id === taskId) {
        return task;
      }
    }
    return undefined;
  }

  private historyExpanded(task: TaskModel): boolean {
    return this.historyToggledIds.includes(task.id);
  }

  private historyToggleLabel(task: TaskModel): string {
    return this.historyExpanded(task) ? '收起历史任务' : '查看历史任务（' + task.history.length.toString() + ' 轮）';
  }

  private toggleHistory(taskId: string): void {
    const next: string[] = [];
    let removed = false;
    for (const id of this.historyToggledIds) {
      if (id === taskId) {
        removed = true;
      } else {
        next.push(id);
      }
    }
    if (!removed) {
      next.push(taskId);
    }
    this.historyToggledIds = next;
  }

  private historyTitle(task: TaskModel): string {
    return task.todos.length === 0 ? '历史任务清单' : '更早的任务清单';
  }

  private stopConversationPolling(): void {
    if (this.conversationTimer >= 0) {
      clearInterval(this.conversationTimer);
      this.conversationTimer = -1;
    }
  }

  private resetConversationView(): void {
    this.stopConversationPolling();
    this.conversationRefreshSerial++;
    this.conversationRequestLatch = false;
    this.deliverablesRequestSerial++;
    this.deliverablesLatch = false;
    this.closePreview();
    this.clearSelectedImages();
    this.voicePressed = false;
    this.voiceRecording = false;
    this.voiceTranscribing = false;
    this.voiceStarting = false;
    this.voicePartial = '';
    if (this.voiceService !== null) {
      this.voiceService.cancel();
    }
    if (this.pageStack.size() > 0) {
      this.pageStack.clear(false);
    }
    this.detailTaskId = '';
    this.detailTaskTitle = '';
    this.detailWorkspaceTitle = '';
    this.messages = [];
    this.pendingMessages = [];
    this.conversationInput = '';
    this.conversationLoading = false;
    this.conversationLoadingOlder = false;
    this.conversationSending = false;
    this.cancellingTask = false;
    this.conversationError = '';
    this.conversationHasMore = false;
    this.conversationBeforeSeq = 0;
    this.conversationRunning = false;
    this.runProgress = new RunProgressModel();
    this.sessionMetrics = new SessionMetricsModel();
    this.sessionRuntime = new SessionRuntimeModel();
    this.deliverables = [];
    this.deliverablesError = '';
    this.deliverablesRefreshing = false;
    this.deliverablesExpanded = false;
    this.editedFilesExpanded = false;
    this.downloadingDeliverableId = '';
    this.savedDeliverableIds = [];
    this.deliverablesLastFetchAt = 0;
  }

  private openConversation(task: TaskModel): void {
    this.stopConversationPolling();
    this.conversationRefreshSerial++;
    this.conversationRequestLatch = false;
    this.deliverablesRequestSerial++;
    this.deliverablesLatch = false;
    this.closePreview();
    this.clearSelectedImages();
    this.voicePressed = false;
    this.voiceRecording = false;
    this.voiceTranscribing = false;
    this.voiceStarting = false;
    this.voicePartial = '';
    if (this.voiceService !== null) {
      this.voiceService.cancel();
    }
    this.clearTaskUnread(task.id);
    this.cancellingTask = false;
    if (this.deliveredTaskNotifications.has(task.id)) {
      LocalNotificationService.cancel(LocalNotificationService.idFor('task:' + task.id));
      this.deliveredTaskNotifications.delete(task.id);
    }
    this.detailTaskId = task.id;
    this.detailTaskTitle = task.sessionTitle;
    this.detailWorkspaceTitle = task.workspaceTitle;
    this.messages = [];
    this.pendingMessages = [];
    this.conversationInput = '';
    this.conversationError = '';
    this.conversationHasMore = false;
    this.conversationBeforeSeq = 0;
    this.conversationRunning = task.running;
    this.runProgress = new RunProgressModel();
    this.sessionMetrics = new SessionMetricsModel();
    this.sessionRuntime = new SessionRuntimeModel();
    this.deliverables = [];
    this.deliverablesError = '';
    this.deliverablesRefreshing = false;
    this.deliverablesExpanded = false;
    this.editedFilesExpanded = false;
    this.downloadingDeliverableId = '';
    this.savedDeliverableIds = [];
    this.deliverablesLastFetchAt = 0;
    this.pageStack.pushPathByName('conversation', task.id, true);
    this.refreshConversation(false, false, true);
    this.refreshDeliverables(false, true);
    this.conversationTimer = setInterval(() => {
      if (this.detailTaskId.length > 0) {
        this.refreshConversation(true, true);
      }
    }, 2000);
  }

  private closeConversation(): void {
    if (this.detailTaskId.length === 0) {
      return;
    }
    if (this.pageStack.size() > 0) {
      this.pageStack.pop(true);
    }
    this.resetConversationView();
    this.refreshSnapshot(false);
  }

  private scrollConversationToBottom(): void {
    setTimeout(() => {
      try {
        this.conversationScroller.scrollEdge(Edge.Bottom);
      } catch (error) {
        // The conversation view may have closed before the frame ran.
      }
    }, 80);
  }

  private conversationFailureMessage(error: Error): string {
    if (error instanceof ApiException) {
      if (error.code === 'session_not_found' || error.status === 404) {
        return '这个任务在电脑端已不存在。';
      }
      if (error.status === 429) {
        return '操作太频繁，请稍后再试。';
      }
      if (error.status === 409) {
        return '电脑端当前正忙，消息暂未被接受，请稍后再试。';
      }
      if (error.code === 'image_rejected' || error.status === 422) {
        return '图片未通过电脑端校验（格式/尺寸/张数或总大小不符合当前限制），请减少图片或换一张后重试。';
      }
      if (error.status === 504) {
        return '电脑端响应超时，请确认 DSH 正在运行。';
      }
      return error.message.length > 0 ? error.message : '电脑端无法完成这个对话请求。';
    }
    return error.message.length > 0 ? error.message : '电脑端无法完成这个对话请求。';
  }

  private async refreshConversation(silent: boolean, polling: boolean, force: boolean = false): Promise<void> {
    if ((this.conversationRequestLatch && !force) || this.detailTaskId.length === 0
      || this.api === null || this.token.length === 0) {
      return;
    }
    if (polling && this.conversationSending) {
      return;
    }
    const serial = ++this.conversationRefreshSerial;
    this.conversationRequestLatch = true;
    if (!silent) {
      this.conversationLoading = true;
    }
    const taskId = this.detailTaskId;
    const previousCount = this.messages.length + this.pendingMessages.length;
    try {
      const dto: ConversationDto = await this.api.getConversation(this.token, taskId, 40, 0);
      if (this.detailTaskId !== taskId || serial !== this.conversationRefreshSerial) {
        return;
      }
      const conversation = normalizeConversation(dto);
      const remainingPending: ConversationMessageModel[] = [];
      for (const pending of this.pendingMessages) {
        let matched = false;
        for (const message of conversation.messages) {
          if (message.requestId.length > 0 && message.requestId === pending.requestId) {
            matched = true;
            break;
          }
        }
        if (!matched) {
          remainingPending.push(pending);
        }
      }
      this.pendingMessages = remainingPending;
      this.messages = conversation.messages;
      this.hydrateMessageImages(taskId);
      this.conversationHasMore = conversation.hasMore && conversation.nextBeforeSeq > 0;
      this.conversationBeforeSeq = conversation.nextBeforeSeq;
      this.conversationRunning = conversation.running;
      this.runProgress = conversation.progress;
      this.sessionMetrics = conversation.metrics;
      this.sessionRuntime = conversation.runtime;
      this.conversationError = '';
      if (!silent || conversation.messages.length + remainingPending.length !== previousCount) {
        this.scrollConversationToBottom();
      }
      this.refreshDeliverables(true, false);
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else if (this.detailTaskId === taskId
        && (!silent || (this.messages.length === 0 && this.pendingMessages.length === 0))) {
        this.conversationError = this.conversationFailureMessage(failure);
      }
    } finally {
      if (serial === this.conversationRefreshSerial) {
        this.conversationRequestLatch = false;
        if (!silent) {
          this.conversationLoading = false;
        }
      }
    }
  }

  private async hydrateMessageImages(taskId: string): Promise<void> {
    if (this.api === null) return;
    const cachedUris: Map<string, string> = new Map<string, string>();
    const snapshots: ConversationMessageModel[] = [];
    for (const message of this.messages) snapshots.push(message);
    for (const message of snapshots) {
      for (const image of message.images) {
        if (image.attachmentId.length === 0 || image.uri.length > 0) continue;
        const cacheKey = taskId + ':' + image.attachmentId;
        if (this.triedImageIds.has(cacheKey)) continue;
        this.triedImageIds.add(cacheKey);
        try {
          const data = await this.api.downloadAttachment(this.token, taskId, image.attachmentId);
          if (this.detailTaskId !== taskId) return;
          const context = getContext(this) as common.UIAbilityContext;
          const ext = image.mediaType === 'image/png' ? 'png' : (image.mediaType === 'image/webp' ? 'webp' : (image.mediaType === 'image/gif' ? 'gif' : 'jpg'));
          const path = context.cacheDir + '/dsh-chat-' + image.attachmentId.replace(/[^A-Za-z0-9_-]/g, '') + '.' + ext;
          const file: fileIo.File = await fileIo.open(path,
            fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
          try {
            const written: number = await fileIo.write(file.fd, data);
            if (written !== data.byteLength) throw new Error('图片缓存没有完整写入');
          } finally {
            await fileIo.close(file);
          }
          if (this.detailTaskId !== taskId) return;
          cachedUris.set(image.attachmentId, 'file://' + path);
        } catch (error) {
          if (this.detailTaskId !== taskId) return;
          // A deleted or unavailable attachment is simply not shown; text remains.
        }
      }
    }
    if (cachedUris.size > 0 && this.detailTaskId === taskId) {
      // Polling or pagination may have replaced the messages during the writes.
      const next: ConversationMessageModel[] = [];
      for (const message of this.messages) {
        for (const image of message.images) {
          const uri: string | undefined = cachedUris.get(image.attachmentId);
          if (uri !== undefined) image.uri = uri;
        }
        next.push(message);
      }
      this.messages = next;
      this.imageRenderVersion++;
    }
  }

  private async loadOlderMessages(): Promise<void> {
    if (this.conversationRequestLatch || this.conversationLoadingOlder || !this.conversationHasMore
      || this.conversationBeforeSeq <= 0 || this.api === null || this.detailTaskId.length === 0) {
      return;
    }
    this.conversationRequestLatch = true;
    this.conversationLoadingOlder = true;
    const taskId = this.detailTaskId;
    try {
      const dto: ConversationDto = await this.api.getConversation(
        this.token, taskId, 40, this.conversationBeforeSeq);
      if (this.detailTaskId !== taskId) {
        return;
      }
      const conversation = normalizeConversation(dto);
      const merged: ConversationMessageModel[] = [];
      for (const message of conversation.messages) {
        merged.push(message);
      }
      for (const message of this.messages) {
        merged.push(message);
      }
      this.messages = merged;
      this.conversationHasMore = conversation.hasMore && conversation.nextBeforeSeq > 0;
      this.conversationBeforeSeq = conversation.nextBeforeSeq;
      this.conversationRunning = conversation.running;
      this.conversationError = '';
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else {
        this.showToast(this.conversationFailureMessage(failure));
      }
    } finally {
      this.conversationRequestLatch = false;
      this.conversationLoadingOlder = false;
    }
  }

  private async sendConversationMessage(): Promise<void> {
    if (this.conversationSending || this.api === null || this.detailTaskId.length === 0) {
      return;
    }
    const text = this.conversationInput.trim();
    if (text.length === 0 && this.selectedImageParts.length === 0) {
      this.showToast('请输入要继续发送的内容，或先选择图片');
      return;
    }
    if (text.length > 4000) {
      this.showToast('单条消息不能超过 4000 个字符');
      return;
    }
    this.conversationSending = true;
    this.conversationError = '';
    const taskId = this.detailTaskId;
    this.sendCounter++;
    const clientRequestId = 'm' + Date.now().toString() + '-' + this.sendCounter.toString();
    try {
      const dto: SendMessageDto = await this.api.sendMessage(
        this.token, taskId, text, 'queue', clientRequestId, this.selectedImageParts);
      if (dto.accepted !== true || this.detailTaskId !== taskId) {
        throw new ApiException(409, 'message_not_accepted', '电脑端没有接受这条消息，请稍后再试。');
      }
      this.conversationInput = '';
      const localImages: MessageImageModel[] = [];
      for (let i = 0; i < this.selectedImageParts.length; i++) {
        const image = new MessageImageModel();
        image.mediaType = this.selectedImageParts[i].mediaType;
        image.name = this.selectedImageParts[i].name;
        image.uri = i < this.selectedImageUris.length ? this.selectedImageUris[i] : '';
        localImages.push(image);
      }
      this.clearSelectedImages();
      const pendingMessage = new ConversationMessageModel();
      pendingMessage.id = 'local:' + clientRequestId;
      pendingMessage.seq = 0;
      pendingMessage.time = Date.now();
      pendingMessage.role = 'user';
      pendingMessage.text = text;
      pendingMessage.images = localImages;
      pendingMessage.truncated = false;
      pendingMessage.requestId = typeof dto.requestId === 'string' && dto.requestId.length > 0
        ? dto.requestId
        : 'mobile-' + clientRequestId;
      pendingMessage.pending = true;
      const nextPending: ConversationMessageModel[] = [];
      for (const existing of this.pendingMessages) {
        nextPending.push(existing);
      }
      nextPending.push(pendingMessage);
      this.pendingMessages = nextPending;
      this.scrollConversationToBottom();
      this.showToast(localImages.length > 0
        ? '已发送 ' + localImages.length.toString() + ' 张图片，DSH 将在这个任务中继续'
        : '已发送，DSH 将在这个任务中继续');
      setTimeout(() => {
        if (this.detailTaskId === taskId) {
          this.refreshConversation(true, true);
          this.refreshSnapshot(false);
        }
      }, 650);
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else {
        this.conversationError = '发送失败：' + this.conversationFailureMessage(failure);
      }
    } finally {
      this.conversationSending = false;
    }
  }

  private deliverableFailureMessage(error: Error): string {
    if (error instanceof ApiException) {
      if (error.status === 401) {
        return '手机凭据已失效，请重新配对。';
      }
      if (error.code === 'deliverable_not_found' || error.status === 404) {
        return '成果文件已不存在，请刷新列表后重试。';
      }
      if (error.code === 'deliverables_unavailable') {
        return '电脑端文件服务暂不可用，请稍后重试。';
      }
      if (error.status === 504) {
        return '电脑端读取文件超时，请稍后重试。';
      }
      return error.message.length > 0 ? error.message : '电脑端暂时无法读取这个成果文件。';
    }
    const message = error.message.length > 0 ? error.message : '保存失败，请重试。';
    return message.toLowerCase().includes('cancel') ? '已取消保存' : ('保存失败：' + message);
  }

  private deliverableBadge(name: string): string {
    return formatDeliverableBadge(name);
  }

  private presentedFiles(): DeliverableModel[] {
    return splitPresentedFiles(this.deliverables);
  }

  private changedFiles(): DeliverableModel[] {
    return splitChangedFiles(this.deliverables);
  }

  private visibleChangedFiles(): DeliverableModel[] {
    return sliceVisibleChangedFiles(this.deliverables, this.editedFilesExpanded);
  }

  private changedAddedTotal(): number {
    return sumAddedLines(this.deliverables);
  }

  private changedDeletedTotal(): number {
    return sumDeletedLines(this.deliverables);
  }

  private editedFilePath(item: DeliverableModel): string {
    return formatEditedFilePath(item);
  }

  private deliverableMeta(item: DeliverableModel): string {
    return formatDeliverableMeta(item);
  }

  private deliverableButtonLabel(item: DeliverableModel): string {
    return deliverableActionLabel(item, this.downloadingDeliverableId, this.savedDeliverableIds);
  }

  private toggleDeliverables(): void {
    if (this.deliverables.length > 0) {
      this.deliverablesExpanded = !this.deliverablesExpanded;
    } else if (this.deliverablesError.length > 0) {
      this.deliverablesLastFetchAt = 0;
      this.refreshDeliverables(false, true);
    }
  }

  private async refreshDeliverables(silent: boolean, force: boolean): Promise<void> {
    if ((this.deliverablesLatch && !force) || this.detailTaskId.length === 0
      || this.api === null || this.token.length === 0) {
      return;
    }
    const now = Date.now();
    if (!force && now - this.deliverablesLastFetchAt < 3000) {
      return;
    }
    const serial = ++this.deliverablesRequestSerial;
    this.deliverablesLatch = true;
    this.deliverablesLastFetchAt = now;
    if (!silent) {
      this.deliverablesRefreshing = true;
    }
    const taskId = this.detailTaskId;
    try {
      const dto: DeliverablesDto = await this.api.getSessionFiles(this.token, taskId);
      if (this.detailTaskId !== taskId || serial !== this.deliverablesRequestSerial) {
        return;
      }
      const next = normalizeDeliverables(dto);
      this.deliverables = next;
      this.deliverablesError = '';
      const stillSaved: string[] = [];
      for (const savedId of this.savedDeliverableIds) {
        for (const item of next) {
          if (item.id === savedId) {
            stillSaved.push(savedId);
            break;
          }
        }
      }
      this.savedDeliverableIds = stillSaved;
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else if (this.detailTaskId === taskId && (!silent || this.deliverables.length === 0)) {
        this.deliverablesError = this.deliverableFailureMessage(failure);
      }
    } finally {
      if (serial === this.deliverablesRequestSerial) {
        this.deliverablesLatch = false;
        this.deliverablesRefreshing = false;
      }
    }
  }

  private async saveDeliverable(item: DeliverableModel): Promise<void> {
    if (this.downloadingDeliverableId.length > 0 || this.api === null || this.detailTaskId.length === 0) {
      return;
    }
    const taskId = this.detailTaskId;
    this.downloadingDeliverableId = item.id;
    let cachePath = '';
    try {
      const context = getContext(this) as common.UIAbilityContext;
      cachePath = context.cacheDir + '/dsh-download-' + Date.now().toString() + '-' + item.index.toString() + '.part';
      // Stream to disk first: HarmonyOS buffered HttpResponse is capped at
      // 5MB/50MB depending on API level and cannot carry large deliverables.
      const expectedBytes = await this.api.downloadDeliverableToFile(
        this.token, taskId, item.seq, item.index, item.source, cachePath);
      if (this.detailTaskId !== taskId) return;
      const saveOptions = new picker.DocumentSaveOptions();
      saveOptions.newFileNames = [item.name];
      const documentPicker = new picker.DocumentViewPicker(context);
      let uris: string[] = [];
      try {
        uris = await documentPicker.save(saveOptions);
      } catch (pickerError) {
        const failure = pickerError as Error;
        if (failure.message.toLowerCase().includes('cancel')) {
          this.showToast('已取消保存');
          return;
        }
        throw failure;
      }
      if (!uris || uris.length === 0) {
        this.showToast('已取消保存');
        return;
      }
      const sourceFile = fileIo.openSync(cachePath, fileIo.OpenMode.READ_ONLY);
      const targetFile = fileIo.openSync(uris[0],
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      let copied = 0;
      try {
        const buffer = new ArrayBuffer(1024 * 1024);
        while (true) {
          const count = fileIo.readSync(sourceFile.fd, buffer);
          if (count <= 0) break;
          let offset = 0;
          while (offset < count) {
            const part = offset === 0 && count === buffer.byteLength ? buffer : buffer.slice(offset, count);
            const written = fileIo.writeSync(targetFile.fd, part);
            if (written <= 0) throw new Error('文件没有完整写入');
            offset += written;
            copied += written;
          }
        }
        if (copied !== expectedBytes) throw new Error('文件没有完整写入');
      } finally {
        fileIo.closeSync(sourceFile);
        fileIo.closeSync(targetFile);
      }
      const saved: string[] = [];
      for (const savedId of this.savedDeliverableIds) {
        saved.push(savedId);
      }
      if (!saved.includes(item.id)) {
        saved.push(item.id);
      }
      this.savedDeliverableIds = saved;
      this.showToast('已保存到手机：' + item.name + '（' + formatFileSize(copied) + '）');
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else {
        this.showToast(this.deliverableFailureMessage(failure));
      }
    } finally {
      if (cachePath.length > 0) {
        try {
          if (fileIo.accessSync(cachePath)) fileIo.unlinkSync(cachePath);
        } catch (error) {
          // Best-effort cleanup of the private cache copy.
        }
      }
      this.downloadingDeliverableId = '';
    }
  }

  private async refreshAccountBalance(silent: boolean): Promise<void> {
    if (this.balanceLoading || this.api === null || this.token.length === 0) return;
    this.balanceLoading = true;
    if (!silent) this.balanceError = '';
    try {
      const dto = await this.api.getAccountBalance(this.token);
      this.accountBalance = normalizeAccountBalance(dto);
      this.balanceError = '';
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else {
        this.balanceError = '余额暂时无法获取，点按重试';
      }
    } finally {
      this.balanceLoading = false;
    }
  }

  private async saveBalanceAlertSettings(enabled: boolean, thresholdCny: number): Promise<void> {
    if (this.balanceAlertSaving || this.api === null || this.token.length === 0) return;
    this.balanceAlertSaving = true;
    try {
      const dto = await this.api.updateBalanceAlertSettings(this.token, enabled, thresholdCny);
      this.balanceAlert = normalizeBalanceAlert(dto);
      this.processBalanceAlert(this.balanceAlert);
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else {
        this.showToast('低余额提醒设置保存失败：' + (failure.message.length > 0 ? failure.message : '请重试'));
      }
    } finally {
      this.balanceAlertSaving = false;
    }
  }

  private changeBalanceAlertEnabled(enabled: boolean): void {
    this.saveBalanceAlertSettings(enabled, this.balanceAlert.thresholdCny);
  }

  private changeBalanceAlertThreshold(thresholdCny: number): void {
    if (!this.balanceAlert.enabled) {
      this.saveBalanceAlertSettings(true, thresholdCny);
    } else {
      this.saveBalanceAlertSettings(true, thresholdCny);
    }
  }

  private balanceAlertStatusText(): string {
    const alert = this.balanceAlert;
    if (!alert.available) return '请先把电脑端桥接升级到 1.9.0 或更高版本，才能开启低余额提醒。';
    if (!alert.enabled) return '低余额提醒已关闭；开启后，余额不足时电脑端会通知手机。';
    if (alert.status === 'pending') return '正在等待电脑端完成首次余额检查…';
    if (alert.status === 'ready' && alert.low && alert.balanceCny >= 0) {
      return '当前可用余额 ¥' + alert.balanceCny.toFixed(2) + ' 已低于提醒线 ¥'
        + this.alertThresholdText(alert.thresholdCny) + '，请及时充值。';
    }
    if (alert.status === 'ready' && alert.balanceCny >= 0) {
      return '当前可用余额 ¥' + alert.balanceCny.toFixed(2) + '，高于提醒线 ¥'
        + this.alertThresholdText(alert.thresholdCny) + '；不足时通知手机。';
    }
    if (alert.status === 'signed_out') return '电脑端尚未登录 DeepSeek 账户，暂时无法监测余额。';
    if (alert.status === 'failed') return '最近一次余额查询失败，电脑端会自动重试；持续不足提醒仍会保留。';
    return '电脑端暂时无法查询余额，稍后会自动重试。';
  }

  private async refreshImagePolicy(): Promise<void> {
    if (this.api === null || this.token.length === 0) return;
    try {
      const policy: ImagePolicyDto = await this.api.getImagePolicy(this.token);
      if (typeof policy.maxImagesPerMessage === 'number' && policy.maxImagesPerMessage > 0) {
        this.maxImagesPerMessage = Math.min(policy.maxImagesPerMessage, 10);
      }
      if (typeof policy.maxImageBytes === 'number' && policy.maxImageBytes > 0) {
        this.maxImageBytes = Math.min(policy.maxImageBytes, 18 * 1024 * 1024);
      }
      if (typeof policy.maxMessageImageBytes === 'number' && policy.maxMessageImageBytes > 0) {
        this.maxMessageImageBytes = Math.min(policy.maxMessageImageBytes, 44 * 1024 * 1024);
      }
    } catch (error) {
      // Keep conservative defaults; DSH remains authoritative on upload.
    }
  }

  private openTopUp(): void {
    const url = this.accountBalance.topUpUrl;
    if (!url.startsWith('https://')) {
      this.showToast('电脑端未提供官方充值链接，请先刷新或在电脑端充值。');
      return;
    }
    const context = getContext(this) as common.UIAbilityContext;
    context.openLink(url).catch(() => {
      this.showToast('无法打开系统浏览器，请稍后重试。');
    });
  }

  private imageMediaType(bytes: Uint8Array): string {
    if (bytes.length >= 8 && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4E && bytes[3] === 0x47) return 'image/png';
    if (bytes.length >= 3 && bytes[0] === 0xFF && bytes[1] === 0xD8 && bytes[2] === 0xFF) return 'image/jpeg';
    if (bytes.length >= 6 && bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46) return 'image/gif';
    if (bytes.length >= 12 && bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46
      && bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50) return 'image/webp';
    return '';
  }

  private async pickConversationImages(): Promise<void> {
    if (this.api === null || this.detailTaskId.length === 0 || this.conversationSending) return;
    const remaining = this.maxImagesPerMessage - this.selectedImageParts.length;
    if (remaining <= 0) {
      this.showToast('每条消息最多发送 ' + this.maxImagesPerMessage.toString() + ' 张图片');
      return;
    }
    try {
      const options = new picker.PhotoSelectOptions();
      options.MIMEType = picker.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = remaining;
      const photoPicker = new picker.PhotoViewPicker();
      const selected = await photoPicker.select(options);
      if (!selected.photoUris || selected.photoUris.length === 0) return;
      const parts: ImageUploadPart[] = [];
      for (const part of this.selectedImageParts) parts.push(part);
      const uris: string[] = [];
      for (const uri of this.selectedImageUris) uris.push(uri);
      let totalBytes = 0;
      for (const part of parts) totalBytes += Math.floor(part.data.length * 3 / 4);
      for (const uri of selected.photoUris) {
        if (parts.length >= this.maxImagesPerMessage) break;
        let file: fileIo.File | null = null;
        try {
          file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
          const stat = fileIo.statSync(file.fd);
          if (stat.size <= 0) {
            this.showToast('跳过了一个空图片文件');
            continue;
          }
          if (stat.size > this.maxImageBytes) {
            this.showToast('图片超过电脑端单张 ' + formatFileSize(this.maxImageBytes) + ' 上限，已跳过');
            continue;
          }
          if (totalBytes + stat.size > this.maxMessageImageBytes) {
            this.showToast('所选图片合计超过电脑端单条消息上限，已跳过');
            break;
          }
          const buffer = new ArrayBuffer(stat.size);
          const read = fileIo.readSync(file.fd, buffer);
          if (read !== stat.size) {
            this.showToast('读取图片不完整，已跳过');
            continue;
          }
          const bytes = new Uint8Array(buffer);
          const mediaType = this.imageMediaType(bytes);
          if (mediaType.length === 0) {
            this.showToast('仅支持 PNG / JPEG / WebP / GIF 图片；HEIC 等格式请先转为 JPEG。');
            continue;
          }
          const extension = mediaType === 'image/png' ? 'png' : (mediaType === 'image/webp' ? 'webp' : (mediaType === 'image/gif' ? 'gif' : 'jpg'));
          const base64 = new util.Base64Helper().encodeToStringSync(bytes);
          parts.push({ mediaType: mediaType, data: base64, name: '手机图片-' + (parts.length + 1).toString() + '.' + extension });
          uris.push(uri);
          totalBytes += stat.size;
        } catch (error) {
          this.showToast('无法读取所选图片，请重试或换一张。');
        } finally {
          if (file !== null) fileIo.closeSync(file);
        }
      }
      this.selectedImageParts = parts;
      this.selectedImageUris = uris;
    } catch (error) {
      const failure = error as Error;
      if (!failure.message.toLowerCase().includes('cancel')) {
        this.showToast('无法打开系统相册，请检查存储权限后重试。');
      }
    }
  }

  private removeSelectedImage(index: number): void {
    const parts: ImageUploadPart[] = [];
    const uris: string[] = [];
    for (let i = 0; i < this.selectedImageParts.length; i++) {
      if (i !== index) {
        parts.push(this.selectedImageParts[i]);
        uris.push(this.selectedImageUris[i]);
      }
    }
    this.selectedImageParts = parts;
    this.selectedImageUris = uris;
  }

  private clearSelectedImages(): void {
    this.selectedImageParts = [];
    this.selectedImageUris = [];
  }

  private async startVoiceHold(): Promise<void> {
    if (this.voiceRecording || this.voiceStarting || this.voiceTranscribing || this.conversationSending) return;
    this.voicePressed = true;
    const context = getContext(this) as common.UIAbilityContext;
    try {
      const atManager = abilityAccessCtrl.createAtManager();
      const permission = await atManager.requestPermissionsFromUser(context, ['ohos.permission.MICROPHONE']);
      if (permission.authResults.length === 0 || permission.authResults[0] !== 0) {
        this.voicePressed = false;
        this.showToast('需要麦克风权限才能语音输入；也可以继续用键盘打字。');
        return;
      }
      if (!this.voicePressed) return;
      this.voiceStarting = true;
      this.voicePartial = '';
      this.voiceLevel = 0.3;
      if (this.voiceService === null) {
        this.voiceService = new VoiceInputService({
          onTranscript: (text: string, isFinal: boolean) => {
            this.voicePartial = text;
            this.voiceLevel = isFinal ? 0.18 : 0.82;
          },
          onComplete: (text: string) => {
            this.voiceTranscribing = false;
            this.voiceRecording = false;
            this.voicePartial = '';
            const clean = text.trim();
            if (clean.length > 0) {
              const prefix = this.conversationInput.trim();
              this.conversationInput = (prefix.length > 0 ? prefix + ' ' : '') + clean;
              this.showToast('语音已转为文字，已填入输入框；确认内容后点发送。');
            } else {
              this.showToast('没有识别到文字，请重试或直接用键盘输入。');
            }
          },
          onError: (message: string) => {
            this.voiceRecording = false;
            this.voiceStarting = false;
            this.voiceTranscribing = false;
            this.voicePartial = '';
            this.showToast(message);
          },
          onLevel: (level: number) => {
            this.voiceLevel = Math.min(1, Math.max(0.08, level));
          }
        });
      }
      await this.voiceService.start();
      this.voiceStarting = false;
      this.voiceRecording = true;
      if (!this.voicePressed) await this.finishVoiceHold();
    } catch (error) {
      this.voiceStarting = false;
      this.voiceRecording = false;
      this.voicePressed = false;
      this.showToast('语音输入暂不可用（需手机支持离线中文语音识别与麦克风）；可继续用键盘输入。');
    }
  }

  private async finishVoiceHold(): Promise<void> {
    this.voicePressed = false;
    if (!this.voiceRecording || this.voiceService === null) return;
    this.voiceRecording = false;
    this.voiceTranscribing = true;
    this.voiceLevel = 0.12;
    try {
      await this.voiceService.stop();
    } catch (error) {
      this.voiceTranscribing = false;
      this.showToast('结束录音失败，请重试。');
    }
  }

  private balanceAmount(raw: string): string {
    const numeric = Number(raw);
    if (!Number.isFinite(numeric)) return raw;
    if (Math.abs(numeric) > 0 && Math.abs(numeric) < 0.01) return numeric.toFixed(4);
    return numeric.toFixed(2);
  }

  private balanceText(wallet: WalletModel): string {
    const symbol = wallet.currency === 'CNY' ? '¥' : (wallet.currency === 'USD' ? '$' : wallet.currency + ' ');
    return symbol + this.balanceAmount(wallet.balance);
  }

  private hasWalletKind(kind: string): boolean {
    for (const wallet of this.accountBalance.wallets) {
      if (wallet.kind === kind) return true;
    }
    return false;
  }

  private balanceStatusText(): string {
    if (this.balanceLoading && this.accountBalance.wallets.length === 0) return '正在读取 DeepSeek 账户余额…';
    if (this.balanceError.length > 0) return this.balanceError;
    if (this.accountBalance.status === 'ready') return '来自电脑端已登录的 DeepSeek 账户 · 实时钱包余额';
    if (this.accountBalance.status === 'signed_out') return '电脑端 DSH 尚未登录 DeepSeek 账户，登录后点按刷新';
    if (this.accountBalance.status === 'failed') return 'DeepSeek 余额查询暂时失败，点按重试';
    if (this.accountBalance.status === 'unavailable') return '当前电脑端桥接不支持余额查询，请升级桥接';
    return '点按读取 DeepSeek 账户余额';
  }

  private previewKind(name: string): string {
    const dot = name.lastIndexOf('.');
    if (dot < 0) return '';
    const ext = name.substring(dot + 1).toLowerCase();
    if (['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'].includes(ext)) return 'image';
    if (['md', 'markdown', 'txt', 'log', 'json', 'jsonl', 'js', 'mjs', 'cjs', 'ts', 'ets', 'jsx', 'tsx', 'py', 'sh', 'ps1',
      'cmd', 'bat', 'yaml', 'yml', 'toml', 'xml', 'html', 'htm', 'css', 'csv', 'tsv', 'ini', 'conf', 'java', 'kt', 'c', 'h', 'cpp'].includes(ext)) return 'text';
    return '';
  }

  private closePreview(): void {
    this.previewVisible = false;
    this.previewTitle = '';
    this.previewText = '';
    this.previewImageUri = '';
    this.previewIsImage = false;
  }

  private async previewDeliverable(item: DeliverableModel): Promise<void> {
    if (this.previewLoadingId.length > 0 || this.api === null || this.detailTaskId.length === 0) return;
    const kind = this.previewKind(item.name);
    if (kind.length === 0) {
      this.showToast('该格式暂不支持应用内预览，请下载后查看；支持图片与文本/Markdown/代码。');
      return;
    }
    this.previewLoadingId = item.id;
    const taskId = this.detailTaskId;
    try {
      const data = await this.api.downloadDeliverable(this.token, taskId, item.seq, item.index, item.source);
      if (this.detailTaskId !== taskId) return;
      if (kind === 'text') {
        const limit = Math.min(data.byteLength, 240000);
        const decoder = util.TextDecoder.create('utf-8');
        let text = decoder.decodeWithStream(new Uint8Array(data.slice(0, limit)), { stream: false });
        if (text.charCodeAt(0) === 0xFEFF) text = text.substring(1);
        if (data.byteLength > limit) text += '\n\n…（文件较大，仅预览前 240 KB；完整内容请下载）';
        this.previewTitle = item.name;
        this.previewText = text;
        this.previewImageUri = '';
        this.previewIsImage = false;
        this.previewVisible = true;
      } else {
        const context = getContext(this) as common.UIAbilityContext;
        const dot = item.name.lastIndexOf('.');
        const ext = dot >= 0 ? item.name.substring(dot + 1).toLowerCase().replace(/[^a-z0-9]/g, '') : 'img';
        const path = context.cacheDir + '/dsh-preview-' + Date.now().toString() + '.' + ext;
        const file = fileIo.openSync(path, fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
        try {
          const written = fileIo.writeSync(file.fd, data);
          if (written !== data.byteLength) throw new Error('预览文件没有完整写入');
        } finally {
          fileIo.closeSync(file);
        }
        this.previewTitle = item.name;
        this.previewText = '';
        this.previewImageUri = 'file://' + path;
        this.previewIsImage = true;
        this.previewVisible = true;
      }
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else {
        this.showToast('预览失败：' + (failure.message.length > 0 ? failure.message : '请稍后重试'));
      }
    } finally {
      this.previewLoadingId = '';
    }
  }

  private async openRuntimePanel(): Promise<void> {
    if (this.runtimeMutating || this.runtimeControlsLoading || this.api === null
      || this.token.length === 0 || this.detailTaskId.length === 0) {
      return;
    }
    this.runtimeControlsLoading = true;
    try {
      const controls = await this.api.getRuntimeControls(this.token, this.detailTaskId);
      this.runtimePermissionOptions = Array.isArray(controls.permissionOptions) ? controls.permissionOptions : [];
      this.runtimeModelOptions = Array.isArray(controls.models) ? controls.models : [];
      this.runtimePanelVisible = true;
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else {
        this.showToast(describeApiError(failure));
      }
    } finally {
      this.runtimeControlsLoading = false;
    }
  }

  private closeRuntimePanel(): void {
    if (!this.runtimeMutating) this.runtimePanelVisible = false;
  }

  private async applyRuntimePermission(preset: string): Promise<void> {
    if (this.runtimeMutating || this.api === null || this.detailTaskId.length === 0) return;
    this.runtimeMutating = true;
    try {
      await this.api.setRuntimePermission(this.token, this.detailTaskId, preset);
      this.showToast('权限模式已切换');
      this.runtimePanelVisible = false;
      await this.refreshConversation(true, true, true);
    } catch (error) {
      this.showRuntimeError(error as Error);
    } finally {
      this.runtimeMutating = false;
    }
  }

  private async applyRuntimeModel(provider: string, model: string, effort: string): Promise<void> {
    if (this.runtimeMutating || this.api === null || this.detailTaskId.length === 0) return;
    this.runtimeMutating = true;
    try {
      await this.api.setRuntimeModel(this.token, this.detailTaskId, provider, model, effort);
      this.showToast('模型设置已更新');
      this.runtimePanelVisible = false;
      await this.refreshConversation(true, true, true);
    } catch (error) {
      this.showRuntimeError(error as Error);
    } finally {
      this.runtimeMutating = false;
    }
  }

  private async toggleCraftBridge(): Promise<void> {
    if (this.runtimeMutating || this.api === null || this.token.length === 0) return;
    const next = !this.sessionRuntime.craftBridgeEnabled;
    this.runtimeMutating = true;
    try {
      await this.api.setCraftBridge(this.token, next);
      this.showToast(next ? 'Craft MCP 桥已开启' : 'Craft MCP 桥已关闭');
      await this.refreshConversation(true, true, true);
    } catch (error) {
      this.showRuntimeError(error as Error);
    } finally {
      this.runtimeMutating = false;
    }
  }

  private async toggleCraftMode(): Promise<void> {
    if (this.runtimeMutating || this.api === null || this.token.length === 0) return;
    const next = this.sessionRuntime.craftMode === 'deep' ? 'clean' : 'deep';
    this.runtimeMutating = true;
    this.showToast(next === 'deep' ? '正在切换到深度模式…' : '正在切回净室模式…');
    try {
      await this.api.setCraftMode(this.token, next);
      this.showToast(next === 'deep' ? '已切换到深度模式' : '已切换到净室模式');
      await this.refreshConversation(true, true, true);
    } catch (error) {
      this.showRuntimeError(error as Error);
    } finally {
      this.runtimeMutating = false;
    }
  }

  private showRuntimeError(error: Error): void {
    if (error instanceof ApiException && error.status === 401) {
      this.handleAuthLost();
    } else {
      this.showToast(describeApiError(error));
    }
  }

  private runtimeModelIsCurrent(item: RuntimeModelOptionDto): boolean {
    return item.provider === this.sessionRuntime.modelProvider && item.id === this.sessionRuntime.modelId;
  }

  private runtimeOptionLabel(item: RuntimeOptionDto): string {
    return item.label !== undefined && item.label.length > 0 ? item.label : (item.id !== undefined ? item.id : '');
  }

  private runtimeModelTitle(item: RuntimeModelOptionDto): string {
    return item.name !== undefined && item.name.length > 0 ? item.name : (item.id !== undefined ? item.id : '');
  }

  private runtimeEfforts(item: RuntimeModelOptionDto): RuntimeOptionDto[] {
    return item.efforts !== undefined ? item.efforts : [];
  }

  private runtimeDefaultEffort(item: RuntimeModelOptionDto): string {
    return item.defaultEffort !== undefined ? item.defaultEffort : '';
  }

  private chooseRuntimeModel(item: RuntimeModelOptionDto): void {
    const effort = this.runtimeModelIsCurrent(item) ? this.sessionRuntime.modelEffortId : this.runtimeDefaultEffort(item);
    this.applyRuntimeModel(item.provider !== undefined ? item.provider : '',
      item.id !== undefined ? item.id : '', effort);
  }

  private runtimeEffortIsCurrent(item: RuntimeModelOptionDto, effort: RuntimeOptionDto): boolean {
    return this.runtimeModelIsCurrent(item) && (effort.id === this.sessionRuntime.modelEffortId
      || effort.label === this.sessionRuntime.modelEffort);
  }

  private chooseRuntimeEffort(item: RuntimeModelOptionDto, effort: RuntimeOptionDto): void {
    this.applyRuntimeModel(item.provider !== undefined ? item.provider : '',
      item.id !== undefined ? item.id : '', effort.id !== undefined ? effort.id : '');
  }

  private metricsTpsText(): string {
    return formatTokenVelocity(this.sessionMetrics.tps);
  }

  private metricsTokensText(value: number): string {
    return formatCompactTokenCount(value);
  }

  private progressElapsedText(): string {
    return formatProgressDuration(this.runProgress.elapsedMs, this.runProgress.receivedAt, this.nowTick,
      this.runProgress.available, this.conversationRunning);
  }

  private detailStatusText(): string {
    if (this.conversationRunning) {
      return 'DSH 正在处理';
    }
    const task = this.findTask(this.detailTaskId);
    if (task !== undefined && task.waitingApproval) {
      return '等待你的权限确认';
    }
    return '可以继续对话';
  }

  private detailStatusColor(): string {
    if (this.conversationRunning) {
      return '#FCD34D';
    }
    const task = this.findTask(this.detailTaskId);
    if (task !== undefined && task.waitingApproval) {
      return '#FCD34D';
    }
    return '#6EE7B7';
  }

  private handleAuthLost(): void {
    if (this.authHandling) {
      return;
    }
    this.authHandling = true;
    this.stopSync();
    this.clearNotificationRuntime();
    this.pendingNotificationRoute = '';
    this.notificationRoute = '';
    this.endpoint = '';
    this.token = '';
    this.deviceId = '';
    this.api = null;
    this.tasks = [];
    this.approvals = [];
    this.resetConversationView();
    this.lastSyncAt = 0;
    this.connectionState = 'offline';
    this.pairingCode = '';
    this.serverInput = '';
    this.errorText = '连接已失效，请在电脑端重新生成配对码后再次配对。';
    this.stage = 'onboarding';
    if (this.store !== null) {
      this.store.clearConnection().catch(() => {
        // The onboarding screen can still recover by pairing again.
      });
    }
  }

  private async submitPair(): Promise<void> {
    if (this.pairing) {
      return;
    }
    this.errorText = '';
    const normalized = normalizeServerUrl(this.serverInput);
    const validation = validateServerUrl(normalized);
    if (validation.length > 0) {
      this.errorText = validation;
      return;
    }
    const code = this.pairingCode.trim().toUpperCase();
    if (code.replace(/-/g, '').length < 8) {
      this.errorText = '请输入电脑端生成的 12 位配对码';
      return;
    }
    const wantedName = this.deviceNameInput.trim().length > 0 ? this.deviceNameInput.trim() : '我的鸿蒙手机';
    if (this.store === null) {
      this.errorText = '本机存储尚未就绪，请稍后再试';
      return;
    }
    this.pairing = true;
    try {
      const api = new ApiClient(normalized);
      const result: PairDto = await api.pair(code, wantedName);
      if (typeof result.token !== 'string' || typeof result.deviceId !== 'string' || result.token.length < 20) {
        throw new ApiException(502, 'bad_response', '电脑端返回了不完整的配对信息。');
      }
      const pairedName = typeof result.deviceName === 'string' && result.deviceName.length > 0
        ? result.deviceName
        : wantedName;
      await this.store.saveConnection(normalized, result.deviceId, pairedName, result.token);
      this.endpoint = normalized;
      this.token = result.token;
      this.deviceId = result.deviceId;
      this.deviceName = pairedName;
      this.api = api;
      this.pairingCode = '';
      this.errorText = '';
      this.tab = 0;
      this.stage = 'main';
      this.authHandling = false;
      this.startSync();
    } catch (error) {
      this.errorText = describeApiError(error as Error, true);
    } finally {
      this.pairing = false;
    }
  }

  private isAllowDecision(decision: string): boolean {
    return decision === 'allow';
  }

  private confirmDecision(approval: ApprovalModel, decision: string): void {
    if (this.decidingId.length > 0) {
      return;
    }
    const allow = this.isAllowDecision(decision);
    let effect = '此允许只对当前这一次操作生效，不会保存为长期权限。';
    if (!allow) {
      effect = '拒绝后，这次操作不会执行；电脑端上的任务可以继续请求你的决定。';
    }
    if (approval.kind === 'test') {
      effect = '这是连通性测试，不会在电脑上执行任何命令。';
    }
    const message = approval.toolLabel + ' · ' + approval.sessionTitle + '\n\n' + effect;
    AlertDialog.show({
      title: allow ? '确认允许本次操作？' : '确认拒绝本次操作？',
      message: message,
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: allow ? '确认允许一次' : '确认拒绝',
        fontColor: allow ? C_PRIMARY : C_RED,
        action: () => {
          this.submitDecision(approval.id, decision);
        }
      }
    });
  }

  private async submitDecision(id: string, decision: string): Promise<void> {
    if (this.decidingId.length > 0 || this.api === null) {
      return;
    }
    this.decidingId = id;
    this.decidingAction = decision;
    const allow = this.isAllowDecision(decision);
    try {
      await this.api.decide(this.token, id, decision);
      const remaining: ApprovalModel[] = [];
      for (const item of this.approvals) {
        if (item.id !== id) {
          remaining.push(item);
        }
      }
      this.approvals = remaining;
      this.showToast(allow ? '已允许本次操作' : '已拒绝本次操作');
      setTimeout(() => {
        this.refreshSnapshot(false);
      }, 380);
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else if (failure instanceof ApiException && failure.status === 409) {
        this.showToast('这条请求已失效，正在刷新');
        setTimeout(() => {
          this.refreshSnapshot(false);
        }, 200);
      } else {
        this.showToast(describeApiError(failure));
      }
    } finally {
      this.decidingId = '';
      this.decidingAction = '';
    }
  }

  private confirmForget(): void {
    AlertDialog.show({
      title: '断开并清除本机凭据？',
      message: '本机保存的设备令牌会被删除，需要重新配对才能再次使用。若电脑端暂时不可达，请在电脑运行桌面管理工具的 revoke 命令撤销该设备。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '断开并清除',
        fontColor: C_RED,
        action: () => {
          this.disconnectAndForget();
        }
      }
    });
  }

  private async disconnectAndForget(): Promise<void> {
    this.stopSync();
    this.clearNotificationRuntime();
    this.pendingNotificationRoute = '';
    this.notificationRoute = '';
    if (this.api !== null && this.token.length > 0) {
      try {
        await this.api.unpair(this.token);
      } catch (error) {
        // Local forgetting still works when the desktop is unreachable.
      }
    }
    if (this.store !== null) {
      try {
        await this.store.clearConnection();
      } catch (error) {
        this.showToast('清除本机凭据时遇到问题，请重试');
        return;
      }
    }
    this.endpoint = '';
    this.token = '';
    this.deviceId = '';
    this.deviceName = '';
    this.api = null;
    this.tasks = [];
    this.approvals = [];
    this.resetConversationView();
    this.revision = 0;
    this.lastSyncAt = 0;
    this.connectionState = 'offline';
    this.serverInput = '';
    this.pairingCode = '';
    this.deviceNameInput = '我的鸿蒙手机';
    this.errorText = '';
    this.tab = 0;
    this.stage = 'onboarding';
    this.authHandling = false;
    this.showToast('已断开并清除本机凭据');
  }

  private showToast(message: string): void {
    try {
      promptAction.showToast({ message: message, duration: 2200 });
    } catch (error) {
      // A toast is non-essential.
    }
  }

  private runningCount(): number {
    let count = 0;
    for (const task of this.tasks) {
      if (task.running || task.waitingApproval) {
        count++;
      }
    }
    return count;
  }

  private statusText(): string {
    if (this.connectionState === 'online') {
      return '已同步';
    }
    if (this.connectionState === 'connecting') {
      return '连接中';
    }
    if (this.connectionState === 'reconnecting') {
      return '重连中';
    }
    return '离线';
  }

  private statusDotColor(): string {
    if (this.connectionState === 'online') {
      return '#6EE7B7';
    }
    if (this.connectionState === 'offline') {
      return '#FCA5A5';
    }
    return '#FCD34D';
  }

  private syncFootnote(): string {
    if (this.lastSyncAt <= 0) {
      return '正在获取电脑端状态…';
    }
    return '最近同步 ' + formatClock(this.lastSyncAt) + ' · 当前与历史任务';
  }

  private taskPercent(task: TaskModel): string {
    if (task.counts.total <= 0) {
      return '0';
    }
    return Math.round(task.counts.completed * 100 / task.counts.total).toString();
  }

  private navBadge(index: number): number {
    return index === 1 ? this.approvals.length : 0;
  }

  private navBadgeText(index: number): string {
    const count = this.navBadge(index);
    return count > 99 ? '99+' : count.toString();
  }

  /**
   * Single, mutually-exclusive status aligned with WorkBuddy's task list:
   * running / approval / completed / stopped / failed / attention, with
   * history-only and legacy cold sessions as neutral end states.
   */
  private taskPhase(task: TaskModel): string {
    return resolveTaskPhase(task);
  }

  private taskStateLabel(task: TaskModel): string {
    const phase = this.taskPhase(task);
    if (phase === 'approval') return '待确认';
    if (phase === 'running') return '进行中';
    if (phase === 'completed') return '已完成';
    if (phase === 'failed') return '失败';
    if (phase === 'stopped') return '已停止';
    if (phase === 'attention') return '需关注';
    if (phase === 'history') return '历史任务';
    if (phase === 'paused') return '已暂停';
    return '已结束';
  }

  private taskStateColor(task: TaskModel): string {
    const phase = this.taskPhase(task);
    if (phase === 'approval') return C_AMBER;
    if (phase === 'running') return C_PRIMARY;
    if (phase === 'completed') return C_GREEN;
    if (phase === 'failed') return C_RED;
    if (phase === 'stopped') return '#775A39';
    if (phase === 'attention') return C_AMBER;
    if (phase === 'history') return '#49648E';
    return C_MUTED;
  }

  private taskStateBg(task: TaskModel): string {
    const phase = this.taskPhase(task);
    if (phase === 'approval' || phase === 'attention') return C_AMBER_SOFT;
    if (phase === 'running') return C_PRIMARY_SOFT;
    if (phase === 'completed') return C_GREEN_SOFT;
    if (phase === 'failed') return C_RED_SOFT;
    if (phase === 'stopped') return '#F6EEE4';
    if (phase === 'history') return '#EAF1FB';
    return '#EEF2F8';
  }

  private taskHeadline(task: TaskModel): string {
    const phase = this.taskPhase(task);
    if (phase === 'approval') return '电脑端正在等待你在手机上确认权限';
    if (phase === 'running' && task.currentTask.length > 0) return task.currentTask;
    if (phase === 'running') {
      return task.history.length > 0
        ? 'AI 正在处理新指令，可查看历史或继续对话'
        : 'AI 正在处理，尚未列出具体步骤';
    }
    if (phase === 'failed') return '本轮任务执行失败，可打开对话查看并继续重试';
    if (phase === 'stopped') return '本轮任务已停止，已完成的结果仍保留在对话中';
    if (phase === 'attention') return '任务需要你的关注，打开对话查看后继续';
    if (phase === 'completed') return '任务已完成，可打开对话查看结果与成果文件';
    if (task.currentTask.length > 0) return task.currentTask;
    if (phase === 'history') return '当前没有进行中的清单，可查看历史或继续对话';
    if (phase === 'paused') return '任务暂时没有进行中的步骤，可继续对话';
    return '打开对话查看历史消息，或继续向 DSH 发送新指令';
  }

  private filteredTasks(): TaskModel[] {
    return filterTasks(this.tasks, this.taskFilter);
  }

  private taskFilterCount(filter: string): number {
    return countTasks(this.tasks, filter);
  }

  private isTaskUnread(taskId: string): boolean {
    return this.unreadTaskIds.includes(taskId);
  }

  private persistUnreadTaskIds(): void {
    if (this.store === null) return;
    this.store.saveUnreadTaskIds(this.unreadTaskIds).catch(() => {
      // Keep the in-memory unread indicators if Preferences is unavailable.
    });
  }

  private markTaskUnread(taskId: string): void {
    if (taskId.length === 0 || this.unreadTaskIds.includes(taskId)) return;
    const next: string[] = [];
    for (const id of this.unreadTaskIds) next.push(id);
    next.push(taskId);
    this.unreadTaskIds = next;
    this.persistUnreadTaskIds();
  }

  private clearTaskUnread(taskId: string): void {
    if (!this.unreadTaskIds.includes(taskId)) return;
    const next: string[] = [];
    for (const id of this.unreadTaskIds) {
      if (id !== taskId) next.push(id);
    }
    this.unreadTaskIds = next;
    this.persistUnreadTaskIds();
  }

  private openNewTaskSheet(): void {
    this.newTaskInput = '';
    this.newTaskError = '';
    this.creatingTask = false;
    let workspaceId = '';
    let workspaceTitle = '默认工作区';
    for (const task of this.tasks) {
      if (task.workspaceId.length > 0) {
        workspaceId = task.workspaceId;
        workspaceTitle = task.workspaceTitle;
        break;
      }
    }
    this.newTaskWorkspaceId = workspaceId;
    this.newTaskWorkspaceTitle = workspaceTitle;
    this.showNewTaskSheet = true;
  }

  private closeNewTaskSheet(): void {
    if (this.creatingTask) return;
    this.showNewTaskSheet = false;
    this.newTaskError = '';
  }

  private initialTaskTitle(text: string): string {
    const firstLine = text.split('\n')[0].trim();
    if (firstLine.length === 0) return '新任务';
    return firstLine.length > 34 ? firstLine.substring(0, 34) + '…' : firstLine;
  }

  private async createNewTask(): Promise<void> {
    if (this.creatingTask || this.api === null || this.token.length === 0) return;
    const text = this.newTaskInput.trim();
    if (text.length === 0) {
      this.newTaskError = '请先描述你希望 DSH 完成的任务。';
      return;
    }
    if (text.length > 4000) {
      this.newTaskError = '任务描述不能超过 4000 个字符。';
      return;
    }
    this.creatingTask = true;
    this.newTaskError = '';
    this.sendCounter++;
    const clientRequestId = 't' + Date.now().toString() + '-' + this.sendCounter.toString();
    try {
      const dto = await this.api.createTask(this.token, this.newTaskWorkspaceId, text, clientRequestId);
      const newSessionId = typeof dto.sessionId === 'string' ? dto.sessionId : '';
      if (dto.accepted !== true || newSessionId.length === 0) {
        throw new ApiException(409, 'task_not_accepted', '电脑端没有接受这个新任务，请稍后重试。');
      }
      this.showNewTaskSheet = false;
      this.newTaskInput = '';
      this.showToast('任务已创建，已在工作区开始执行');
      const task = new TaskModel();
      task.id = newSessionId;
      task.sessionId = newSessionId;
      task.sessionTitle = this.initialTaskTitle(text);
      task.workspaceId = typeof dto.workspaceId === 'string' ? dto.workspaceId : this.newTaskWorkspaceId;
      task.workspaceTitle = typeof dto.workspaceTitle === 'string' ? dto.workspaceTitle : this.newTaskWorkspaceTitle;
      task.running = true;
      task.state = 'running';
      task.updatedAt = Date.now();
      this.refreshSnapshot(false);
      this.openConversation(task);
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else if (failure instanceof ApiException && failure.code === 'workspace_not_found') {
        this.newTaskError = '所选工作区已不存在，请关闭后刷新任务再试。';
      } else {
        this.newTaskError = failure.message.length > 0 ? failure.message : '创建任务失败，请稍后重试。';
      }
    } finally {
      this.creatingTask = false;
    }
  }

  private async stopConversationTask(): Promise<void> {
    if (this.cancellingTask || this.api === null || this.detailTaskId.length === 0) return;
    this.cancellingTask = true;
    const taskId = this.detailTaskId;
    try {
      await this.api.cancelTask(this.token, taskId);
      if (this.detailTaskId === taskId) {
        this.showToast('已请求 DSH 停止当前任务');
        setTimeout(() => {
          if (this.detailTaskId === taskId) {
            this.refreshConversation(true, true);
            this.refreshSnapshot(false);
          }
        }, 500);
      }
    } catch (error) {
      const failure = error as Error;
      if (failure instanceof ApiException && failure.status === 401) {
        this.handleAuthLost();
      } else {
        this.showToast('停止失败：' + this.conversationFailureMessage(failure));
      }
    } finally {
      this.cancellingTask = false;
    }
  }

  private remainingSeconds(approval: ApprovalModel): number {
    if (approval.fallbackAt <= 0) {
      return -1;
    }
    const serverNow = this.nowTick + this.serverSkewMs;
    return Math.max(0, Math.ceil((approval.fallbackAt - serverNow) / 1000));
  }

  private approvalCountdown(approval: ApprovalModel): string {
    const remaining = this.remainingSeconds(approval);
    if (remaining < 0) {
      return '等待你的决定';
    }
    if (remaining === 0) {
      return '即将转交电脑端';
    }
    if (approval.kind === 'test') {
      return '测试 ' + remaining.toString() + ' 秒后结束';
    }
    return remaining.toString() + ' 秒后转交电脑端';
  }

  private approvalCountdownBg(approval: ApprovalModel): string {
    const remaining = this.remainingSeconds(approval);
    if (remaining >= 0 && remaining <= 10) {
      return C_RED_SOFT;
    }
    return C_AMBER_SOFT;
  }

  private approvalCountdownColor(approval: ApprovalModel): string {
    const remaining = this.remainingSeconds(approval);
    if (remaining >= 0 && remaining <= 10) {
      return C_RED;
    }
    return C_AMBER;
  }

  private allowButtonLabel(approval: ApprovalModel): string {
    if (this.decidingId === approval.id && this.decidingAction === 'allow') {
      return '正在提交…';
    }
    return '允许一次';
  }

  private rejectButtonLabel(approval: ApprovalModel): string {
    if (this.decidingId === approval.id && this.decidingAction === 'reject') {
      return '正在提交…';
    }
    return '拒绝';
  }

  private approvalKindLabel(approval: ApprovalModel): string {
    return approval.kind === 'test' ? '连通性测试' : '权限请求';
  }

  private approvalReasonTitle(approval: ApprovalModel): string {
    return approval.kind === 'test' ? '测试说明' : '电脑端说明';
  }

  private argsMaxLines(approval: ApprovalModel): number {
    return this.expandedArgsId === approval.id ? 40 : 10;
  }

  private argsToggleLabel(approval: ApprovalModel): string {
    return this.expandedArgsId === approval.id ? '收起调用内容' : '展开全部调用内容';
  }

  @Builder
  BrandMark() {
    Stack({ alignContent: Alignment.Center }) {
      Row()
        .width(64)
        .height(64)
        .borderRadius(20)
        .backgroundColor('#26FFFFFF')
        .border({ width: 1, color: '#40FFFFFF' })
      Text('✓')
        .fontSize(38)
        .fontWeight(FontWeight.Bold)
        .fontColor('#77F4D3')
    }
    .width(64)
    .height(64)
  }

  @Builder
  LoadingView() {
    Column() {
      this.BrandMark()
      Text('DSH 随行')
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_NAVY)
        .margin({ top: 18 })
      LoadingProgress()
        .width(28)
        .height(28)
        .color(C_PRIMARY)
        .margin({ top: 22 })
      Text('正在准备安全连接')
        .fontSize(14)
        .fontColor(C_MUTED)
        .margin({ top: 10 })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(C_BG)
  }

  @Builder
  StepItem(number: string, title: string, detail: string) {
    Row() {
      Stack({ alignContent: Alignment.Center }) {
        Row()
          .width(26)
          .height(26)
          .borderRadius(13)
          .backgroundColor(C_PRIMARY_SOFT)
        Text(number)
          .fontSize(13)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_PRIMARY)
      }
      .width(26)
      .height(26)

      Column() {
        Text(title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT)
        Text(detail)
          .fontSize(12)
          .fontColor(C_MUTED)
          .lineHeight(18)
          .margin({ top: 3 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 12 })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: 16 })
  }

  @Builder
  OnboardingView() {
    Scroll() {
      Column() {
        Column() {
          Row() {
            this.BrandMark()
            Column() {
              Text('DSH 随行')
                .fontSize(28)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
              Text('手机确认，电脑继续')
                .fontSize(14)
                .fontColor('#C8D9FF')
                .margin({ top: 4 })
            }
            .alignItems(HorizontalAlign.Start)
            .margin({ left: 16 })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Row() {
            Text('鸿蒙 NEXT 原生客户端')
              .fontSize(12)
              .fontColor('#D7E5FF')
            Text(' · ')
              .fontSize(12)
              .fontColor('#8EB0FF')
            Text('凭据存入系统资产保险箱')
              .fontSize(12)
              .fontColor('#D7E5FF')
          }
          .margin({ top: 24 })
          .width('100%')
        }
        .width('100%')
        .padding({ left: 24, right: 24, top: 38, bottom: 32 })
        .alignItems(HorizontalAlign.Start)
        .linearGradient({ angle: 135, colors: [['#111F45', 0.0], ['#2A5ED1', 1.0]] })
        .borderRadius({ bottomLeft: 32, bottomRight: 32 })

        Column() {
          Row() {
            Column() {
              Text('配对你的电脑')
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_TEXT)
              Text('只需要一次性配对码，不需要输入电脑密码。')
                .fontSize(13)
                .fontColor(C_MUTED)
                .margin({ top: 5 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')

          Text('服务器地址')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT)
            .margin({ top: 22 })
          TextInput({ placeholder: 'https://你的公网映射地址', text: this.serverInput })
            .height(52)
            .fontSize(15)
            .fontColor(C_TEXT)
            .placeholderColor('#9AA7BB')
            .backgroundColor('#F3F6FB')
            .borderRadius(14)
            .padding({ left: 14, right: 14 })
            .margin({ top: 8 })
            .onChange((value: string) => {
              this.serverInput = value;
            })

          Text('一次性配对码')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT)
            .margin({ top: 16 })
          TextInput({ placeholder: 'XXXX-XXXX-XXXX', text: this.pairingCode })
            .height(52)
            .fontSize(17)
            .fontColor(C_TEXT)
            .placeholderColor('#9AA7BB')
            .backgroundColor('#F3F6FB')
            .borderRadius(14)
            .padding({ left: 14, right: 14 })
            .letterSpacing(1.2)
            .maxLength(16)
            .margin({ top: 8 })
            .onChange((value: string) => {
              this.pairingCode = value.toUpperCase();
            })

          Text('这台手机的名称')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT)
            .margin({ top: 16 })
          TextInput({ placeholder: '我的鸿蒙手机', text: this.deviceNameInput })
            .height(52)
            .fontSize(15)
            .fontColor(C_TEXT)
            .placeholderColor('#9AA7BB')
            .backgroundColor('#F3F6FB')
            .borderRadius(14)
            .padding({ left: 14, right: 14 })
            .maxLength(32)
            .margin({ top: 8 })
            .onChange((value: string) => {
              this.deviceNameInput = value;
            })

          if (this.errorText.length > 0) {
            Row() {
              Text('!')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_RED)
              Text(this.errorText)
                .fontSize(13)
                .fontColor(C_RED)
                .lineHeight(19)
                .layoutWeight(1)
                .margin({ left: 8 })
            }
            .width('100%')
            .padding(12)
            .backgroundColor(C_RED_SOFT)
            .borderRadius(12)
            .alignItems(VerticalAlign.Top)
            .margin({ top: 16 })
          }

          Button(this.pairing ? '正在安全配对…' : '连接并配对')
            .width('100%')
            .height(52)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .backgroundColor(this.pairing ? '#8AA9F5' : C_PRIMARY)
            .borderRadius(15)
            .enabled(!this.pairing)
            .margin({ top: 22 })
            .onClick(() => {
              this.submitPair();
            })

          Text('公网访问必须使用 HTTPS。仅本机调试允许 http://127.0.0.1、localhost 或模拟器地址 10.0.2.2。')
            .fontSize(12)
            .fontColor(C_MUTED)
            .lineHeight(18)
            .margin({ top: 12 })
        }
        .width('92%')
        .padding({ left: 20, right: 20, top: 24, bottom: 24 })
        .backgroundColor(C_SURFACE)
        .borderRadius(24)
        .alignItems(HorizontalAlign.Start)
        .margin({ top: 18 })

        Column() {
          Text('三步开始使用')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_TEXT)
          this.StepItem('1', '在电脑上生成配对码', '在 DSH 手机桥接插件目录运行 dsh-mobile-admin.cmd new-code')
          this.StepItem('2', '填写 HTTPS 地址并配对', '地址是你的公网映射基址，配对码只能使用一次，默认 10 分钟内有效。')
          this.StepItem('3', '在手机上做下一步确认', '电脑端的权限请求会优先到达手机；每次允许只生效一次。')
          Divider()
            .color(C_LINE)
            .margin({ top: 18, bottom: 14 })
          Row() {
            Text('盾')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_GREEN)
            Text('配对后自动同步当前与历史任务；打开任务时才读取完整对话，并可发送消息让 DSH 继续同一任务。')
              .fontSize(12)
              .fontColor(C_MUTED)
              .lineHeight(18)
              .layoutWeight(1)
              .margin({ left: 9 })
          }
          .alignItems(VerticalAlign.Top)
          .width('100%')
        }
        .width('92%')
        .padding({ left: 20, right: 20, top: 18, bottom: 20 })
        .alignItems(HorizontalAlign.Start)
        .backgroundColor(C_SURFACE)
        .borderRadius(24)
        .margin({ top: 13 })
      }
      .width('100%')
      .padding({ bottom: 36 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
    .scrollBar(BarState.Off)
  }

  @Builder
  ConnectionPill() {
    Row() {
      if (this.refreshing) {
        LoadingProgress()
          .width(13)
          .height(13)
          .color('#FFFFFF')
      } else {
        Row()
          .width(8)
          .height(8)
          .borderRadius(4)
          .backgroundColor(this.statusDotColor())
      }
      Text(this.statusText())
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor('#FFFFFF')
        .margin({ left: 6 })
    }
    .padding({ left: 11, right: 11, top: 7, bottom: 7 })
    .backgroundColor('#24FFFFFF')
    .borderRadius(18)
    .border({ width: 1, color: '#2EFFFFFF' })
  }

  @Builder
  ApprovalCallout() {
    Row() {
      Stack({ alignContent: Alignment.Center }) {
        Row()
          .width(34)
          .height(34)
          .borderRadius(17)
          .backgroundColor('#FFE7B0')
        Text('!')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor('#805200')
      }
      .width(34)
      .height(34)

      Column() {
        Text('有 ' + this.approvals.length.toString() + ' 条权限请求等待确认')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
        Text(this.approvals[0].toolLabel + ' · ' + this.approvals[0].sessionTitle)
          .fontSize(12)
          .fontColor('#FFE7B0')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ top: 3 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 10 })

      Text('去确认')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_NAVY)
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .backgroundColor('#FFFFFF')
        .borderRadius(14)
    }
    .width('100%')
    .padding(12)
    .backgroundColor('#1FFFFFFF')
    .borderRadius(18)
    .border({ width: 1, color: '#36FFFFFF' })
    .onClick(() => {
      this.tab = 1;
    })
  }

  @Builder
  TodoList(todos: TodoModel[], keyPrefix: string, topMargin: number) {
    Column() {
      ForEach(todos, (todo: TodoModel, index: number) => {
        Row() {
          if (todo.status === 'completed') {
            Stack({ alignContent: Alignment.Center }) {
              Row()
                .width(20)
                .height(20)
                .borderRadius(10)
                .backgroundColor('#DDF5EB')
              Text('✓')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_GREEN)
            }
            .width(20)
            .height(20)
          } else if (todo.status === 'in_progress') {
            Stack({ alignContent: Alignment.Center }) {
              Row()
                .width(20)
                .height(20)
                .borderRadius(10)
                .backgroundColor(C_PRIMARY_SOFT)
                .border({ width: 1.5, color: C_PRIMARY })
              Row()
                .width(8)
                .height(8)
                .borderRadius(4)
                .backgroundColor(C_PRIMARY)
            }
            .width(20)
            .height(20)
          } else {
            Row()
              .width(20)
              .height(20)
              .borderRadius(10)
              .border({ width: 1.5, color: '#C8D3E5' })
              .backgroundColor('#FFFFFF')
          }

          Text(todo.content)
            .fontSize(14)
            .fontColor(todo.status === 'in_progress' ? C_TEXT : (todo.status === 'completed' ? '#8B98AD' : C_MUTED))
            .fontWeight(todo.status === 'in_progress' ? FontWeight.Medium : FontWeight.Regular)
            .lineHeight(20)
            .layoutWeight(1)
            .margin({ left: 10 })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .margin({ top: index === 0 ? 0 : 11 })
      }, (todo: TodoModel, index: number) => keyPrefix + ':' + index.toString() + ':' + todo.status)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .margin({ top: topMargin })
  }

  @Builder
  TaskCard(task: TaskModel) {
    Column() {
      Row() {
        Row() {
          Text('◆')
            .fontSize(10)
            .fontColor('#7F97C8')
          Text(task.workspaceTitle)
            .fontSize(12)
            .fontColor(C_MUTED)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .margin({ left: 5 })
        }
        .layoutWeight(1)

        if (this.isTaskUnread(task.id)) {
          Row()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor(C_GREEN)
            .margin({ right: 7 })
        }

        Text(this.taskStateLabel(task))
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.taskStateColor(task))
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .backgroundColor(this.taskStateBg(task))
          .borderRadius(10)
      }
      .width('100%')

      Text(task.sessionTitle)
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_TEXT)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 9 })
        .width('100%')

      Row() {
        Text(this.taskHeadline(task))
          .fontSize(13)
          .fontColor(task.waitingApproval ? C_AMBER : C_MUTED)
          .lineHeight(19)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 5 })

      if (task.counts.total > 0) {
        Row() {
          Text('已完成 ' + task.counts.completed.toString() + ' / ' + task.counts.total.toString())
            .fontSize(12)
            .fontColor(C_MUTED)
          Blank()
          Text(this.taskPercent(task) + '%')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_PRIMARY)
        }
        .width('100%')
        .margin({ top: 15 })

        Stack({ alignContent: Alignment.Start }) {
          Row()
            .width('100%')
            .height(6)
            .borderRadius(3)
            .backgroundColor('#E9EEF7')
          Row()
            .width(this.taskPercent(task) + '%')
            .height(6)
            .borderRadius(3)
            .backgroundColor(task.waitingApproval ? '#F2B84B' : C_PRIMARY)
        }
        .width('100%')
        .height(6)
        .margin({ top: 7 })

        this.TodoList(task.todos, task.id + ':todo', 16)
      }

      if (task.history.length > 0) {
        Divider()
          .color(C_LINE)
          .margin({ top: 16, bottom: 12 })
        Row() {
          Column() {
            Text(this.historyTitle(task))
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
            Text('自动保存每轮最后的清单 · 共 ' + task.history.length.toString() + ' 轮')
              .fontSize(11)
              .fontColor(C_MUTED)
              .margin({ top: 3 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(this.historyToggleLabel(task))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_PRIMARY)
            .padding({ left: 10, right: 10, top: 7, bottom: 7 })
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(12)
            .onClick(() => {
              this.toggleHistory(task.id);
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.historyExpanded(task)) {
          ForEach(task.history, (entry: TaskHistoryModel, index: number) => {
            Column() {
              Row() {
                Text(entry.turn > 0 ? '第 ' + entry.turn.toString() + ' 轮' : '历史清单')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(C_TEXT)
                Blank()
                Text('完成 ' + entry.counts.completed.toString() + '/' + entry.counts.total.toString() +
                  (formatHistoryTime(entry.capturedAt).length > 0 ? ' · ' + formatHistoryTime(entry.capturedAt) : ''))
                  .fontSize(11)
                  .fontColor(C_MUTED)
              }
              .width('100%')

              this.TodoList(entry.todos, task.id + ':history:' + index.toString(), 10)
            }
            .width('100%')
            .padding(12)
            .backgroundColor('#F7F9FD')
            .borderRadius(14)
            .alignItems(HorizontalAlign.Start)
            .margin({ top: 10 })
          }, (entry: TaskHistoryModel, index: number) => entry.id + ':' + task.id + ':' + index.toString())
        }
      }

      Row() {
        Text('查看完整对话，继续让 DSH 推进这个任务')
          .fontSize(12)
          .fontColor(C_MUTED)
          .layoutWeight(1)
        Text('打开对话 →')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_PRIMARY)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(13)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 15 })
      .onClick(() => {
        this.openConversation(task);
      })
    }
    .width('100%')
    .padding(17)
    .backgroundColor(C_SURFACE)
    .borderRadius(20)
    .border({ width: 1, color: task.waitingApproval ? '#F4D89B' : C_LINE })
    .alignItems(HorizontalAlign.Start)
    .margin({ top: 12 })
  }

  @Builder
  EmptyTasks() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Row()
          .width(58)
          .height(58)
          .borderRadius(29)
          .backgroundColor(C_PRIMARY_SOFT)
        Text('任')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_PRIMARY)
      }
      .width(58)
      .height(58)

      Text('还没有可同步的任务')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_TEXT)
        .margin({ top: 16 })
      Text('当电脑上的 DSH 任务创建待办清单后，具体步骤和进度会自动出现在这里。进行中的任务即使暂时没有清单也会显示。')
        .fontSize(13)
        .fontColor(C_MUTED)
        .lineHeight(20)
        .textAlign(TextAlign.Center)
        .margin({ top: 8 })
    }
    .width('100%')
    .padding({ left: 22, right: 22, top: 28, bottom: 28 })
    .backgroundColor(C_SURFACE)
    .borderRadius(20)
    .border({ width: 1, color: C_LINE })
    .margin({ top: 12 })
  }

  @Builder
  TaskFilterChip(filter: string, label: string) {
    Text(label + ' ' + this.taskFilterCount(filter).toString())
      .fontSize(12)
      .fontWeight(this.taskFilter === filter ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.taskFilter === filter ? '#FFFFFF' : C_MUTED)
      .padding({ left: 11, right: 11, top: 7, bottom: 7 })
      .backgroundColor(this.taskFilter === filter ? C_PRIMARY : '#EEF3FB')
      .borderRadius(16)
      .margin({ right: 7 })
      .onClick(() => {
        this.taskFilter = filter;
      })
  }

  @Builder
  BalanceStrip() {
    Row() {
      Column() {
        Text('DEEPSEEK 账户余额')
          .fontSize(10)
          .fontWeight(FontWeight.Medium)
          .fontColor('#BFD2FF')
          .letterSpacing(1)
        if (this.accountBalance.status === 'ready' && !this.balanceLoading && this.balanceError.length === 0) {
          Row() {
            ForEach(this.accountBalance.wallets, (wallet: WalletModel) => {
              if (wallet.kind === 'normal') {
                Text(this.balanceText(wallet))
                  .fontSize(25)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                  .margin({ right: 9 })
              }
            }, (wallet: WalletModel, index: number) => wallet.currency + ':' + wallet.kind + ':' + index.toString())
          }
          .alignItems(VerticalAlign.Bottom)
          .margin({ top: 2 })
          if (this.hasWalletKind('bonus')) {
            Row() {
              Text('赠金')
                .fontSize(10)
                .fontColor('#BFD2FF')
                .margin({ right: 5 })
              ForEach(this.accountBalance.wallets, (wallet: WalletModel) => {
                if (wallet.kind === 'bonus') {
                  Text(this.balanceText(wallet))
                    .fontSize(12)
                    .fontColor('#E3EDFF')
                    .margin({ right: 8 })
                }
              }, (wallet: WalletModel, index: number) => 'bonus:' + wallet.currency + ':' + index.toString())
            }
            .margin({ top: 1 })
          }
        } else {
          Text(this.balanceStatusText())
            .fontSize(12)
            .fontColor('#E3EDFF')
            .lineHeight(17)
            .margin({ top: 4 })
            .maxLines(2)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.balanceLoading ? '读取中…' : '刷新')
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor('#FFFFFF')
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor('#26FFFFFF')
        .borderRadius(12)
        .onClick(() => {
          this.refreshAccountBalance(false);
        })
    }
    .width('100%')
    .padding({ left: 13, right: 12, top: 10, bottom: 10 })
    .backgroundColor('#14FFFFFF')
    .borderRadius(15)
    .margin({ top: 14 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  AccountBalanceCard() {
    Column() {
      Row() {
        Column() {
          Text('DeepSeek 账户余额')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_MUTED)
          if (this.accountBalance.status === 'ready' && !this.balanceLoading && this.balanceError.length === 0) {
            Row() {
              ForEach(this.accountBalance.wallets, (wallet: WalletModel) => {
                if (wallet.kind === 'normal') {
                  Text(this.balanceText(wallet))
                    .fontSize(30)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(C_TEXT)
                    .margin({ right: 9 })
                }
              }, (wallet: WalletModel, index: number) => 'mine:' + wallet.currency + ':' + index.toString())
            }
            .alignItems(VerticalAlign.Bottom)
            .margin({ top: 4 })
            if (this.hasWalletKind('bonus')) {
              Row() {
                Text('赠金')
                  .fontSize(11)
                  .fontColor(C_MUTED)
                  .margin({ right: 5 })
                ForEach(this.accountBalance.wallets, (wallet: WalletModel) => {
                  if (wallet.kind === 'bonus') {
                    Text(this.balanceText(wallet))
                      .fontSize(12)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(C_TEXT)
                      .margin({ right: 8 })
                  }
                }, (wallet: WalletModel, index: number) => 'minebonus:' + wallet.currency + ':' + index.toString())
              }
              .margin({ top: 2 })
            }
          } else {
            Text(this.balanceStatusText())
              .fontSize(13)
              .fontColor(C_MUTED)
              .lineHeight(19)
              .margin({ top: 7 })
              .width('100%')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')

      Row() {
        Text(this.balanceLoading ? '读取中…' : '刷新余额')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_PRIMARY)
          .padding({ left: 12, right: 12, top: 8, bottom: 8 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(12)
          .onClick(() => {
            this.refreshAccountBalance(false);
          })
        if (this.accountBalance.topUpUrl.length > 0 && this.accountBalance.status === 'ready') {
          Text('去充值 →')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .padding({ left: 17, right: 17, top: 9, bottom: 9 })
            .backgroundColor(C_PRIMARY)
            .borderRadius(12)
            .margin({ left: 9 })
            .onClick(() => {
              this.openTopUp();
            })
        }
        Blank()
        Text('余额来自电脑端登录账户')
          .fontSize(10)
          .fontColor('#93A0B5')
      }
      .width('100%')
      .margin({ top: 13 })
      .alignItems(VerticalAlign.Center)

      Text('充值将在系统浏览器打开 DeepSeek 官方充值页；本 App 不保存支付信息，也不会自动扣款。')
        .fontSize(11)
        .fontColor(C_MUTED)
        .lineHeight(17)
        .width('100%')
        .margin({ top: 12 })

      Divider()
        .color(C_LINE)
        .margin({ top: 15, bottom: 4 })

      Row() {
        Column() {
          Text('低余额提醒')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_TEXT)
          Text(this.balanceAlertStatusText())
            .fontSize(11)
            .fontColor(this.balanceAlert.available && this.balanceAlert.enabled && this.balanceAlert.low ? C_RED : C_MUTED)
            .lineHeight(17)
            .width('100%')
            .margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ right: 10 })

        Toggle({ type: ToggleType.Switch, isOn: this.balanceAlert.available && this.balanceAlert.enabled })
          .selectedColor(C_PRIMARY)
          .enabled(this.balanceAlert.available && !this.balanceAlertSaving)
          .onChange((isOn: boolean) => {
            this.changeBalanceAlertEnabled(isOn);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ top: 8, bottom: 4 })

      if (this.balanceAlert.available && this.balanceAlert.enabled) {
        Text('提醒门槛（可用余额低于此金额时通知，单位：人民币）')
          .fontSize(11)
          .fontColor(C_MUTED)
          .lineHeight(17)
          .width('100%')
          .margin({ top: 8 })
        Row() {
          ForEach(this.balanceAlertThresholds(), (option: number) => {
            Text('¥' + this.alertThresholdText(option))
              .fontSize(12)
              .fontWeight(this.balanceAlert.thresholdCny === option ? FontWeight.Bold : FontWeight.Medium)
              .fontColor(this.balanceAlert.thresholdCny === option ? '#FFFFFF' : C_PRIMARY)
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .backgroundColor(this.balanceAlert.thresholdCny === option ? C_PRIMARY : C_PRIMARY_SOFT)
              .borderRadius(12)
              .margin({ right: 7 })
              .onClick(() => {
                this.changeBalanceAlertThreshold(option);
              })
          }, (option: number) => option.toString() + ':' + this.balanceAlert.thresholdCny.toString())
        }
        .width('100%')
        .margin({ top: 8 })
      }

      Text('电脑端每分钟自动检查。余额首次跌破门槛时提醒一次；仍不足则每 6 小时最多再提醒一次；恢复或关闭后撤销通知。需允许系统通知并保持手机可连接；若 App 被系统彻底冻结，将在恢复连接后补发。')
        .fontSize(10)
        .fontColor(C_MUTED)
        .lineHeight(16)
        .width('100%')
        .margin({ top: 10 })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(C_SURFACE)
    .borderRadius(18)
    .border({ width: 1, color: C_LINE })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  TaskTab() {
    Column() {
      Column() {
        Row() {
          Column() {
            Text('DSH 随行')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#C6D8FF')
              .letterSpacing(1)
            Text('工作区任务')
              .fontSize(27)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .margin({ top: 3 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Row() {
            this.ConnectionPill()
            Text(this.taskHeaderCollapsed ? '展开 ▼' : '收起 ▲')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .padding({ left: 9, right: 9, top: 6, bottom: 6 })
              .backgroundColor('#26FFFFFF')
              .borderRadius(12)
              .margin({ left: 7 })
              .onClick(() => {
                this.taskHeaderCollapsed = !this.taskHeaderCollapsed;
              })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        if (!this.taskHeaderCollapsed) {
          Row() {
            Column() {
              Text(this.runningCount().toString())
                .fontSize(32)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
              Text('进行中 / 等待确认')
                .fontSize(12)
                .fontColor('#BFD2FF')
                .margin({ top: 3 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Column() {
              Text(this.approvals.length.toString())
                .fontSize(32)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.approvals.length > 0 ? '#FFE29A' : '#FFFFFF')
              Text('待你确认')
                .fontSize(12)
                .fontColor('#BFD2FF')
                .margin({ top: 3 })
            }
            .alignItems(HorizontalAlign.Start)
            .width(108)
          }
          .width('100%')
          .margin({ top: 19 })

          if (this.approvals.length > 0) {
            this.ApprovalCallout()
          }
        } else {
          Text(this.runningCount().toString() + ' 个进行中 · ' + this.approvals.length.toString() + ' 个待你确认')
            .fontSize(12)
            .fontColor('#DCE8FF')
            .margin({ top: 10 })
            .width('100%')
            .onClick(() => {
              this.taskHeaderCollapsed = false;
            })
        }
      }
      .width('100%')
      .padding({ left: 22, right: 22, top: 20, bottom: 20 })
      .linearGradient({ angle: 135, colors: [['#111F45', 0.0], ['#2A5ED1', 1.0]] })
      .borderRadius({ bottomLeft: 28, bottomRight: 28 })

      Scroll() {
        Column() {
          Row() {
            Column() {
              Text('任务清单')
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_TEXT)
              Text('来自电脑端 DSH 的实时待办进展')
                .fontSize(12)
                .fontColor(C_MUTED)
                .margin({ top: 3 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Row() {
              Text('＋ 新任务')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                .backgroundColor(C_PRIMARY)
                .borderRadius(14)
                .margin({ right: 7 })
                .onClick(() => {
                  this.openNewTaskSheet();
                })
              Text(this.refreshing ? '同步中…' : '刷新')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.refreshing ? C_MUTED : C_PRIMARY)
                .padding({ left: 11, right: 11, top: 8, bottom: 8 })
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(14)
                .onClick(() => {
                  this.refreshSnapshot(true);
                })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Row() {
            this.TaskFilterChip('all', '全部')
            this.TaskFilterChip('active', '进行中')
            this.TaskFilterChip('attention', '需关注')
            this.TaskFilterChip('completed', '已完成')
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: 14, bottom: 1 })

          if (this.tasks.length === 0) {
            this.EmptyTasks()
          } else if (this.filteredTasks().length === 0) {
            Column() {
              Text('该状态下暂无任务')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_TEXT)
              Text('切换上方的筛选条件查看其它任务。')
                .fontSize(13)
                .fontColor(C_MUTED)
                .margin({ top: 7 })
            }
            .width('100%')
            .padding({ top: 34, bottom: 30 })
            .alignItems(HorizontalAlign.Center)
          } else {
            ForEach(this.filteredTasks(), (task: TaskModel) => {
              this.TaskCard(task)
            }, (task: TaskModel) => task.id + ':' + this.revision.toString() + ':' + this.taskFilter)
          }

          Text(this.syncFootnote())
            .fontSize(12)
            .fontColor('#93A0B5')
            .textAlign(TextAlign.Center)
            .width('100%')
            .margin({ top: 18 })
          Text('任务会自动同步；打开任务可查看历史与完整对话，并继续发送消息。')
            .fontSize(12)
            .fontColor('#93A0B5')
            .textAlign(TextAlign.Center)
            .width('100%')
            .margin({ top: 5 })
        }
        .width('100%')
        .constraintSize({ minHeight: '100%' })
        .padding({ left: 16, right: 16, top: 18, bottom: 26 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  ApprovalCard(approval: ApprovalModel) {
    Column() {
      Row() {
        Text(this.approvalKindLabel(approval))
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor(approval.kind === 'test' ? '#1D5C9C' : C_AMBER)
          .letterSpacing(0.5)
          .padding({ left: 9, right: 9, top: 5, bottom: 5 })
          .backgroundColor(approval.kind === 'test' ? '#E4F2FF' : C_AMBER_SOFT)
          .borderRadius(10)
        Blank()
        Text(this.approvalCountdown(approval))
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.approvalCountdownColor(approval))
          .padding({ left: 9, right: 9, top: 5, bottom: 5 })
          .backgroundColor(this.approvalCountdownBg(approval))
          .borderRadius(10)
      }
      .width('100%')

      Text(approval.toolLabel)
        .fontSize(21)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_TEXT)
        .margin({ top: 12 })
        .width('100%')

      Row() {
        Text(approval.workspaceTitle)
          .fontSize(12)
          .fontColor(C_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('  ·  ')
          .fontSize(12)
          .fontColor('#AAB4C5')
        Text(approval.sessionTitle)
          .fontSize(12)
          .fontColor(C_MUTED)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 5 })

      Column() {
        Text(this.approvalReasonTitle(approval))
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor('#8694AB')
        Text(approval.reason)
          .fontSize(14)
          .fontColor(C_TEXT)
          .lineHeight(21)
          .margin({ top: 5 })
          .width('100%')
      }
      .width('100%')
      .padding(12)
      .backgroundColor('#F5F8FD')
      .borderRadius(14)
      .alignItems(HorizontalAlign.Start)
      .margin({ top: 13 })

      if (approval.argsText.length > 0) {
        Text('调用摘要（敏感字段已脱敏）')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor('#8694AB')
          .margin({ top: 14 })
          .width('100%')
        Text(approval.argsText)
          .fontSize(12)
          .fontColor('#DCE8FF')
          .lineHeight(18)
          .maxLines(this.argsMaxLines(approval))
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .padding(12)
          .backgroundColor('#111D35')
          .borderRadius(12)
          .width('100%')
          .margin({ top: 6 })
        if (approval.argsText.length > 180) {
          Text(this.argsToggleLabel(approval))
            .fontSize(12)
            .fontColor(C_PRIMARY)
            .padding({ top: 8, bottom: 2 })
            .onClick(() => {
              this.expandedArgsId = this.expandedArgsId === approval.id ? '' : approval.id;
            })
        }
      }

      if (approval.kind === 'test') {
        Text('安全测试：无论允许或拒绝，都不会在电脑上执行命令。')
          .fontSize(12)
          .fontColor('#5D7CA6')
          .lineHeight(18)
          .margin({ top: 12 })
          .width('100%')
      }

      Row() {
        Button(this.rejectButtonLabel(approval), { type: ButtonType.Normal })
          .layoutWeight(1)
          .height(46)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_RED)
          .backgroundColor(C_RED_SOFT)
          .border({ width: 1, color: '#F3C4C4' })
          .borderRadius(14)
          .enabled(this.decidingId.length === 0)
          .opacity(this.decidingId.length > 0 && this.decidingId !== approval.id ? 0.5 : 1)
          .onClick(() => {
            this.confirmDecision(approval, 'reject');
          })

        Button(this.allowButtonLabel(approval), { type: ButtonType.Normal })
          .layoutWeight(1)
          .height(46)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(C_PRIMARY)
          .borderRadius(14)
          .enabled(this.decidingId.length === 0)
          .opacity(this.decidingId.length > 0 && this.decidingId !== approval.id ? 0.5 : 1)
          .margin({ left: 10 })
          .onClick(() => {
            this.confirmDecision(approval, 'allow');
          })
      }
      .width('100%')
      .margin({ top: 16 })

      Text('只允许这一次 · 超时后自动交给电脑端')
        .fontSize(11)
        .fontColor('#96A2B5')
        .textAlign(TextAlign.Center)
        .width('100%')
        .margin({ top: 10 })
    }
    .width('100%')
    .padding(17)
    .backgroundColor(C_SURFACE)
    .borderRadius(22)
    .border({ width: 1, color: '#F0DDB8' })
    .alignItems(HorizontalAlign.Start)
    .margin({ top: 13 })
  }

  @Builder
  EmptyApprovals() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Row()
          .width(64)
          .height(64)
          .borderRadius(32)
          .backgroundColor(C_GREEN_SOFT)
        Text('✓')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_GREEN)
      }
      .width(64)
      .height(64)

      Text('目前没有待你确认的请求')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_TEXT)
        .margin({ top: 16 })
      Text('电脑端需要你授权时，会优先出现在这里并显示倒计时。\n\n想先检查手机是否连通，可在电脑端运行 dsh-mobile-admin.cmd test-approval，发送一条不会执行任何命令的测试请求。')
        .fontSize(13)
        .fontColor(C_MUTED)
        .lineHeight(20)
        .textAlign(TextAlign.Center)
        .margin({ top: 8 })
      Button('立即同步', { type: ButtonType.Normal })
        .height(44)
        .fontSize(14)
        .fontColor(C_PRIMARY)
        .backgroundColor(C_PRIMARY_SOFT)
        .borderRadius(14)
        .padding({ left: 22, right: 22 })
        .margin({ top: 18 })
        .onClick(() => {
          this.refreshSnapshot(true);
        })
    }
    .width('100%')
    .padding({ left: 22, right: 22, top: 30, bottom: 28 })
    .backgroundColor(C_SURFACE)
    .borderRadius(22)
    .border({ width: 1, color: C_LINE })
    .alignItems(HorizontalAlign.Center)
    .margin({ top: 13 })
  }

  @Builder
  ApprovalTab() {
    Column() {
      Column() {
        Row() {
          Column() {
            Text('下一步确认')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFE0A3')
              .letterSpacing(1)
            Text('待你确认')
              .fontSize(27)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .margin({ top: 3 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          this.ConnectionPill()
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        Row() {
          Text(this.approvals.length.toString())
            .fontSize(38)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.approvals.length > 0 ? '#FFE29A' : '#FFFFFF')
          Column() {
            Text(this.approvals.length > 0 ? '条操作等待你的决定' : '现在没有需要处理的请求')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
            Text('每次允许只生效一次，不会记住长期权限')
              .fontSize(12)
              .fontColor('#BFD2FF')
              .margin({ top: 3 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 12 })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ top: 17 })
      }
      .width('100%')
      .padding({ left: 22, right: 22, top: 20, bottom: 20 })
      .linearGradient({ angle: 135, colors: [['#17213A', 0.0], ['#324E88', 1.0]] })
      .borderRadius({ bottomLeft: 28, bottomRight: 28 })

      Scroll() {
        Column() {
          Row() {
            Text('按到达顺序处理')
              .fontSize(13)
              .fontColor(C_MUTED)
              .layoutWeight(1)
            Text(this.refreshing ? '同步中…' : '刷新')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.refreshing ? C_MUTED : C_PRIMARY)
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(14)
              .onClick(() => {
                this.refreshSnapshot(true);
              })
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          if (this.approvals.length === 0) {
            this.EmptyApprovals()
          } else {
            ForEach(this.approvals, (approval: ApprovalModel) => {
              this.ApprovalCard(approval)
            }, (approval: ApprovalModel) => approval.id)
          }

          Text('请在倒计时结束前处理。超时后该请求会从手机列表消失，并交回电脑端原有提示。')
            .fontSize(12)
            .fontColor('#93A0B5')
            .lineHeight(18)
            .textAlign(TextAlign.Center)
            .width('100%')
            .margin({ top: 18 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 16, bottom: 26 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  InfoRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(13)
        .fontColor(C_MUTED)
        .width(82)
      Text(value)
        .fontSize(13)
        .fontColor(C_TEXT)
        .fontWeight(FontWeight.Medium)
        .layoutWeight(1)
        .textAlign(TextAlign.End)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ top: 11, bottom: 11 })
  }

  @Builder
  SecurityPoint(title: string, detail: string) {
    Row() {
      Row()
        .width(7)
        .height(7)
        .borderRadius(4)
        .backgroundColor(C_PRIMARY)
        .margin({ top: 7 })
      Column() {
        Text(title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT)
        Text(detail)
          .fontSize(12)
          .fontColor(C_MUTED)
          .lineHeight(18)
          .margin({ top: 3 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 10 })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .margin({ top: 14 })
  }

  @Builder
  NotificationSettingsCard() {
    Column() {
      Row() {
        Stack({ alignContent: Alignment.Center }) {
          Row()
            .width(42)
            .height(42)
            .borderRadius(14)
            .backgroundColor(C_PRIMARY_SOFT)
          Text('铃')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_PRIMARY)
        }
        .width(42)
        .height(42)

        Column() {
          Text('任务通知')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_TEXT)
          Text('等待审批、完成、中断或失败时提醒到手机')
            .fontSize(12)
            .fontColor(C_MUTED)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 11 })

        Text(!this.notificationPermissionChecked ? '检查中…'
          : (this.notificationPermission ? '已开启' : '未开启'))
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.notificationPermission ? C_GREEN : C_AMBER)
          .padding({ left: 9, right: 9, top: 5, bottom: 5 })
          .backgroundColor(this.notificationPermission ? C_GREEN_SOFT : C_AMBER_SOFT)
          .borderRadius(11)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (!this.notificationPermission) {
        Row() {
          Button(this.notificationBusy ? '请求中…' : '开启通知', { type: ButtonType.Normal })
            .layoutWeight(1)
            .height(40)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .backgroundColor(C_PRIMARY)
            .borderRadius(13)
            .enabled(!this.notificationBusy)
            .onClick(() => {
              this.requestNotificationPermissionFromUi();
            })
          Button('系统设置', { type: ButtonType.Normal })
            .width(104)
            .height(40)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_PRIMARY)
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(13)
            .margin({ left: 9 })
            .onClick(() => {
              this.openNotificationSettingsPage();
            })
        }
        .width('100%')
        .margin({ top: 13 })

        Text('首次开启会弹出 HarmonyOS 系统授权；拒绝后可用“系统设置”重新开启。')
          .fontSize(11)
          .fontColor(C_MUTED)
          .lineHeight(17)
          .width('100%')
          .margin({ top: 9 })
      } else {
        Row() {
          Text('点击通知会直接进入对应的权限确认或任务对话，处理后通知自动撤下。')
            .fontSize(12)
            .fontColor(C_MUTED)
            .lineHeight(18)
            .layoutWeight(1)
            .margin({ right: 10 })
          Button(this.notificationBusy ? '发送中…' : '测试提醒', { type: ButtonType.Normal })
            .height(36)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_PRIMARY)
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(12)
            .padding({ left: 11, right: 11 })
            .enabled(!this.notificationBusy)
            .onClick(() => {
              this.sendTestNotification();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ top: 11 })
      }

      Divider()
        .color(C_LINE)
        .margin({ top: 15, bottom: 4 })

      Row() {
        Column() {
          Text('等待审批')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT)
          Text('收到权限请求后提醒；已处理、超时或离开待确认页后撤下。')
            .fontSize(11)
            .fontColor(C_MUTED)
            .lineHeight(16)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ right: 10 })
        Toggle({ type: ToggleType.Switch, isOn: this.notifyApprovalEnabled })
          .selectedColor(C_PRIMARY)
          .onChange((isOn: boolean) => {
            this.changeApprovalNotifications(isOn);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ top: 10, bottom: 10 })

      Row() {
        Column() {
          Text('任务完成 / 中断 / 失败')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT)
          Text('从运行变为空闲时提醒；点击回到该任务的对话和成果。')
            .fontSize(11)
            .fontColor(C_MUTED)
            .lineHeight(16)
            .margin({ top: 3 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ right: 10 })
        Toggle({ type: ToggleType.Switch, isOn: this.notifyTaskEnabled })
          .selectedColor(C_PRIMARY)
          .onChange((isOn: boolean) => {
            this.changeTaskNotifications(isOn);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ top: 2, bottom: 10 })

      Text('提醒前保留约 1.2 秒缓冲，避免已经处理的旧事件打扰；正在查看该对话或待确认页时不重复提醒。通知只显示任务标题和事件类型，不显示命令、聊天正文或权限参数。')
        .fontSize(11)
        .fontColor(C_MUTED)
        .lineHeight(17)
        .width('100%')
        .margin({ top: 4 })

      Text('当前使用系统本地通知，未接入华为 Push Kit：App 进程仍存活（前台或刚进入后台）时可提醒；被系统彻底挂起、强行停止或重启后无法保证实时送达，重新打开 App 会自动补齐状态。')
        .fontSize(11)
        .fontColor(C_AMBER)
        .lineHeight(17)
        .width('100%')
        .margin({ top: 8 })
    }
    .width('100%')
    .padding({ left: 17, right: 17, top: 17, bottom: 15 })
    .backgroundColor(C_SURFACE)
    .borderRadius(22)
    .border({ width: 1, color: C_LINE })
    .alignItems(HorizontalAlign.Start)
    .margin({ top: 13 })
  }

  @Builder
  ConnectionTab() {
    Column() {
      Column() {
        Row() {
          Column() {
            Text('账户 · 设备 · 通知')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#C6D8FF')
              .letterSpacing(1)
            Text('我的')
              .fontSize(27)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .margin({ top: 3 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          this.ConnectionPill()
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      .width('100%')
      .padding({ left: 22, right: 22, top: 20, bottom: 20 })
      .linearGradient({ angle: 135, colors: [['#111F45', 0.0], ['#2A5ED1', 1.0]] })
      .borderRadius({ bottomLeft: 28, bottomRight: 28 })

      Scroll() {
        Column() {
          this.AccountBalanceCard()

          Column() {
            Row() {
              Stack({ alignContent: Alignment.Center }) {
                Row()
                  .width(42)
                  .height(42)
                  .borderRadius(14)
                  .backgroundColor(C_PRIMARY_SOFT)
                Text('电')
                  .fontSize(18)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(C_PRIMARY)
              }
              .width(42)
              .height(42)

              Column() {
                Text('电脑端桥接')
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(C_TEXT)
                Text(this.statusText() + ' · 最近同步 ' + formatClock(this.lastSyncAt))
                  .fontSize(12)
                  .fontColor(this.connectionState === 'online' ? C_GREEN : C_MUTED)
                  .margin({ top: 3 })
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              .margin({ left: 11 })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Divider()
              .color(C_LINE)
              .margin({ top: 14, bottom: 2 })

            this.InfoRow('服务器', this.endpoint)
            this.InfoRow('设备名称', this.deviceName)
            this.InfoRow('设备 ID', shortId(this.deviceId))
            this.InfoRow('桥接版本', this.bridgeVersion.length > 0 ? this.bridgeVersion : '未知')
            this.InfoRow('快照版本', '#' + this.revision.toString())

            Button(this.refreshing ? '正在同步…' : '立即同步', { type: ButtonType.Normal })
              .width('100%')
              .height(46)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_PRIMARY)
              .backgroundColor(C_PRIMARY_SOFT)
              .borderRadius(14)
              .enabled(!this.refreshing)
              .margin({ top: 8 })
              .onClick(() => {
                this.refreshSnapshot(true);
              })
          }
          .width('100%')
          .padding(17)
          .backgroundColor(C_SURFACE)
          .borderRadius(22)
          .border({ width: 1, color: C_LINE })
          .alignItems(HorizontalAlign.Start)

          this.NotificationSettingsCard()

          Column() {
            Text('同步与确认规则')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
              .width('100%')
            this.SecurityPoint('任务与历史自动同步', '配对成功后自动同步当前任务、历史任务清单、进度与运行状态；无需手动刷新。')
            this.SecurityPoint('继续任务对话', '打开任务时才读取完整对话文本；发送的消息会交给 DSH 继续推进这个任务，并按顺序自动保存到同一会话。')
            this.SecurityPoint('成果文件下载', '只提供 DSH 在本任务中明确展示的成果文件或记录的改动文件；手机不保存电脑绝对路径，下载时重新核验并保存到系统选择器指定的手机位置。文件传输不设固定大小上限，超时按传输过程而非文件大小控制。')
            this.SecurityPoint('手机优先的权限确认', 'DSH 权限请求会先到这里。超时未处理时，请求自动回到电脑端提示；已在电脑端处理的请求不能再从手机允许。')
            this.SecurityPoint('每次只生效一次', '点击“允许一次”只授权当前这一条请求，不会记住长期权限，也不会改变 DSH 的权限预设。')
            this.SecurityPoint('公网传输边界', '本机由路由器 Lucky 提供 HTTPS 再转发到桥接；桥接要求已配对令牌，并只接受带可信代理头的非回环请求。')
            this.SecurityPoint('通知使用限制', '已接入 HarmonyOS 系统本地通知：点击可直达对应权限确认或任务对话，提醒前有缓冲，离开相关页面后自动撤下。当前未接入华为 Push Kit，App 被系统彻底挂起、强行停止或重启后不保证实时送达；重新打开 App 会自动补齐状态。')
          }
          .width('100%')
          .padding({ left: 17, right: 17, top: 17, bottom: 10 })
          .backgroundColor(C_SURFACE)
          .borderRadius(22)
          .border({ width: 1, color: C_LINE })
          .alignItems(HorizontalAlign.Start)
          .margin({ top: 13 })

          Column() {
            Text('关于凭据')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
              .width('100%')
            this.SecurityPoint('令牌不写入普通配置', '设备令牌加密保存在 HarmonyOS 资产保险箱中；服务器地址和设备名称保存在应用偏好设置里。')
            this.SecurityPoint('随时撤销', '断开时会通知电脑端撤销当前设备并清除本机凭据。也可以在电脑端运行 dsh-mobile-admin.cmd devices 和 revoke 管理设备。')
          }
          .width('100%')
          .padding({ left: 17, right: 17, top: 17, bottom: 10 })
          .backgroundColor(C_SURFACE)
          .borderRadius(22)
          .border({ width: 1, color: C_LINE })
          .alignItems(HorizontalAlign.Start)
          .margin({ top: 13 })

          Button('断开并清除本机凭据', { type: ButtonType.Normal })
            .width('100%')
            .height(48)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_RED)
            .backgroundColor(C_RED_SOFT)
            .border({ width: 1, color: '#F3C4C4' })
            .borderRadius(15)
            .margin({ top: 17 })
            .onClick(() => {
              this.confirmForget();
            })

          Text('DSH 随行 1.15.1 · 协议版本 1')
            .fontSize(12)
            .fontColor('#93A0B5')
            .textAlign(TextAlign.Center)
            .width('100%')
            .margin({ top: 18, bottom: 8 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 16, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  NavItem(index: number, glyph: string, label: string) {
    Column() {
      Stack({ alignContent: Alignment.TopEnd }) {
        Stack({ alignContent: Alignment.Center }) {
          Row()
            .width(42)
            .height(30)
            .borderRadius(15)
            .backgroundColor(this.tab === index ? C_PRIMARY_SOFT : '#00000000')
          Text(glyph)
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.tab === index ? C_PRIMARY : '#7D8CA5')
        }
        .width(42)
        .height(30)

        if (this.navBadge(index) > 0) {
          Text(this.navBadgeText(index))
            .fontSize(9)
            .fontWeight(FontWeight.Bold)
            .fontColor('#FFFFFF')
            .textAlign(TextAlign.Center)
            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
            .backgroundColor('#E24C4C')
            .borderRadius(10)
            .margin({ top: -4, right: -9 })
        }
      }
      .width(48)
      .height(34)

      Text(label)
        .fontSize(11)
        .fontWeight(this.tab === index ? FontWeight.Medium : FontWeight.Regular)
        .fontColor(this.tab === index ? C_PRIMARY : '#7D8CA5')
        .margin({ top: 2 })
    }
    .layoutWeight(1)
    .height(62)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.tab = index;
    })
  }

  @Builder
  BottomNav() {
    Row() {
      this.NavItem(0, '任', '任务')
      this.NavItem(1, '确', '待确认')
      this.NavItem(2, '我', '我的')
    }
    .width('100%')
    .height(66)
    .backgroundColor(C_SURFACE)
    .border({ width: { top: 1 }, color: C_LINE })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  SessionRuntimeBar() {
    if (this.sessionRuntime.available) {
      Scroll() {
        Row() {
          if (this.sessionRuntime.permissionLabel.length > 0) {
            Text('◇ ')
              .fontSize(12)
              .fontColor('#41536E')
              .onClick(() => { this.openRuntimePanel(); })
            Text(this.sessionRuntime.permissionLabel)
              .fontSize(12)
              .fontColor('#263652')
              .fontWeight(FontWeight.Medium)
              .margin({ right: 4 })
              .onClick(() => { this.openRuntimePanel(); })
            Text('⌄')
              .fontSize(11)
              .fontColor(C_MUTED)
              .margin({ right: 14 })
              .onClick(() => { this.openRuntimePanel(); })
          }
          if (this.sessionRuntime.craftAvailable) {
            Text('●')
              .fontSize(8)
              .fontColor(this.sessionRuntime.craftBridgeEnabled ? '#F5A623' : '#B8C2D0')
              .margin({ right: 5 })
              .onClick(() => { this.toggleCraftBridge(); })
            Text(this.sessionRuntime.craftBridgeEnabled ? '桥 开' : '桥 关')
              .fontSize(12)
              .fontColor('#3E4A5F')
              .margin({ right: 13 })
              .onClick(() => { this.toggleCraftBridge(); })
            Text('●')
              .fontSize(8)
              .fontColor(this.sessionRuntime.craftMode === 'deep' ? C_GREEN : '#C7D0DC')
              .margin({ right: 5 })
              .onClick(() => { this.toggleCraftMode(); })
            Text(this.sessionRuntime.craftMode === 'deep' ? '深度模式' : '净室模式')
              .fontSize(12)
              .fontColor('#3E4A5F')
              .margin({ right: 14 })
              .onClick(() => { this.toggleCraftMode(); })
          }
          if (this.sessionRuntime.modelName.length > 0) {
            if (this.sessionRuntime.modelBadge.length > 0) {
              Text(this.sessionRuntime.modelBadge)
                .fontSize(10)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_PRIMARY)
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(9)
                .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                .margin({ right: 6 })
                .onClick(() => { this.openRuntimePanel(); })
            }
            Text(this.sessionRuntime.modelName
              + (this.sessionRuntime.modelEffort.length > 0 ? ' ' + this.sessionRuntime.modelEffort : ''))
              .fontSize(12)
              .fontColor('#263652')
              .maxLines(1)
              .margin({ right: 4 })
              .onClick(() => { this.openRuntimePanel(); })
            Text('⌄')
              .fontSize(11)
              .fontColor(C_MUTED)
              .onClick(() => { this.openRuntimePanel(); })
          }
        }
        .alignItems(VerticalAlign.Center)
        .padding({ left: 14, right: 14, top: 8, bottom: 5 })
      }
      .width('100%')
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .backgroundColor(C_SURFACE)
    }
  }

  @Builder
  SessionMetricsBar() {
    if (this.sessionMetrics.available) {
      Scroll() {
        Row() {
          if (this.sessionMetrics.turns >= 0 && this.sessionMetrics.steps >= 0) {
            Text('◉ ' + this.sessionMetrics.turns.toString() + ' 轮 ' + this.sessionMetrics.steps.toString() + ' 步'
              + (this.sessionMetrics.tps >= 0 ? ' · ' + this.metricsTpsText() + ' tok/s' : ''))
              .fontSize(11)
              .fontColor('#75849A')
              .margin({ right: 18 })
              .maxLines(1)
          }
          if (this.sessionMetrics.totalTokens >= 0) {
            Text('▤ ' + this.metricsTokensText(this.sessionMetrics.totalTokens) + ' tok'
              + (this.sessionMetrics.cacheHitText.length > 0 ? ' · 缓存命中 ' + this.sessionMetrics.cacheHitText + '%' : ''))
              .fontSize(11)
              .fontColor('#75849A')
              .margin({ right: 18 })
              .maxLines(1)
          }
          if (this.sessionMetrics.contextPercent >= 0) {
            Text('◔ ' + this.sessionMetrics.contextPercent.toString() + '%')
              .fontSize(11)
              .fontColor('#75849A')
              .maxLines(1)
          }
        }
        .padding({ left: 14, right: 14, top: 7, bottom: 7 })
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .backgroundColor('#F9FAFD')
      .border({ width: { top: 1 }, color: C_LINE })
    }
  }

  @Builder
  RunningProgressView() {
    Column() {
      if (this.runProgress.available && this.runProgress.label.length > 0) {
        Row() {
          Text(this.runProgress.icon.length > 0 ? this.runProgress.icon : '>_')
            .width(28)
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontFamily('monospace')
            .fontColor(this.runProgress.status === 'failed' ? C_RED : '#536B91')
          Text(this.runProgress.label + (this.runProgress.detail.length > 0 ? ' · ' + this.runProgress.detail : ''))
            .fontSize(13)
            .fontColor(this.runProgress.status === 'failed' ? C_RED : '#536079')
            .lineHeight(19)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .margin({ bottom: 12 })
      }

      Row() {
        LoadingProgress()
          .width(17)
          .height(17)
          .color(C_PRIMARY)
        Text(this.runProgress.available
          ? ('深度求索中，用时 ' + this.progressElapsedText() + ' …')
          : '深度求索中，正在读取电脑端进展…')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.runProgress.available ? '#4D68BD' : C_MUTED)
          .margin({ left: 8 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding({ left: 5, right: 5, top: 13, bottom: 5 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  MessageBubble(message: ConversationMessageModel) {
    Row() {
      if (message.role === 'user') {
        Blank()
      }
      Column() {
        Row() {
          Text(message.role === 'user' ? (message.pending ? '你 · 等待 DSH 接收' : '你') : 'DSH')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(message.role === 'user' ? '#DCE8FF' : C_PRIMARY)
          Blank()
          Text(formatClock(message.time))
            .fontSize(10)
            .fontColor(message.role === 'user' ? '#C8D9FF' : '#93A0B5')
        }
        .width('100%')

        if (message.images.length > 0) {
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(message.images, (image: MessageImageModel, index: number) => {
              if (image.uri.length > 0) {
                Image(image.uri)
                  .width(118)
                  .height(118)
                  .objectFit(ImageFit.Cover)
                  .borderRadius(12)
                  .backgroundColor('#DCE6F7')
                  .margin({ right: 7, top: 7 })
              }
            }, (image: MessageImageModel, index: number) => image.attachmentId.length > 0
              ? image.attachmentId : image.uri + ':' + index.toString())
          }
          .width('100%')
          .margin({ top: 2 })
        }

        if (message.text.length > 0) {
          Text(message.text)
            .fontSize(15)
            .lineHeight(23)
            .fontColor(message.role === 'user' ? '#FFFFFF' : C_TEXT)
            .copyOption(CopyOptions.LocalDevice)
            .width('100%')
            .margin({ top: 7 })
        }

        if (message.truncated) {
          Text('内容较长，这里显示前 20000 个字符')
            .fontSize(11)
            .fontColor(message.role === 'user' ? '#DCE8FF' : C_AMBER)
            .margin({ top: 8 })
            .width('100%')
        }
      }
      .width('86%')
      .padding(13)
      .backgroundColor(message.role === 'user' ? C_PRIMARY : C_SURFACE)
      .borderRadius(16)
      .border({ width: 1, color: message.role === 'user' ? C_PRIMARY : C_LINE })
      .alignItems(HorizontalAlign.Start)

      if (message.role !== 'user') {
        Blank()
      }
    }
    .width('100%')
    .margin({ top: 10 })
  }

  @Builder
  EditedFileRow(item: DeliverableModel) {
    Row() {
      Text(this.editedFilePath(item))
        .fontSize(12)
        .fontColor('#44546A')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      if (item.added > 0 || item.deleted > 0) {
        if (item.added > 0) {
          Text('+' + item.added.toString())
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_GREEN)
            .margin({ left: 8 })
        }
        if (item.deleted > 0) {
          Text('-' + item.deleted.toString())
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_RED)
            .margin({ left: 6 })
        }
      } else {
        Text('二进制 / 重命名')
          .fontSize(10)
          .fontColor('#93A0B5')
          .margin({ left: 8 })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 9, bottom: 9 })
    .alignItems(VerticalAlign.Center)
    .border({ width: { top: 1 }, color: '#EDF1F7' })
  }

  @Builder
  ArtifactCard(item: DeliverableModel) {
    Column() {
      Row() {
        Stack({ alignContent: Alignment.Center }) {
          Row()
            .width(38)
            .height(38)
            .borderRadius(11)
            .backgroundColor(item.name.toLowerCase().endsWith('.md') ? '#E7F0FF' : (item.name.toLowerCase().endsWith('.jpeg') || item.name.toLowerCase().endsWith('.jpg') || item.name.toLowerCase().endsWith('.png') ? '#EAF7F0' : '#EEF2F8'))
          Text(this.deliverableBadge(item.name))
            .fontSize(9)
            .fontWeight(FontWeight.Bold)
            .fontColor(item.name.toLowerCase().endsWith('.md') ? C_PRIMARY : (item.name.toLowerCase().endsWith('.jpeg') || item.name.toLowerCase().endsWith('.jpg') || item.name.toLowerCase().endsWith('.png') ? C_GREEN : '#526079'))
            .maxLines(1)
        }
        .width(38)
        .height(38)

        Column() {
          Text(item.name)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_TEXT)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text(item.description)
            .fontSize(10)
            .fontColor(C_MUTED)
            .lineHeight(14)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 3 })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 8 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .height(62)

      Row() {
        Text(item.size >= 0 ? formatFileSize(item.size) : '')
          .fontSize(10)
          .fontColor('#8B98AD')
          .maxLines(1)
          .layoutWeight(1)
        Text(this.previewLoadingId === item.id ? '载入…' : '预览')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_PRIMARY)
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(9)
          .margin({ right: 5 })
          .onClick(() => {
            this.previewDeliverable(item);
          })
        Text(this.deliverableButtonLabel(item))
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.savedDeliverableIds.includes(item.id) ? C_GREEN : C_PRIMARY)
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .backgroundColor(this.savedDeliverableIds.includes(item.id) ? C_GREEN_SOFT : '#EEF3FB')
          .borderRadius(9)
          .onClick(() => {
            if (this.downloadingDeliverableId.length === 0) this.saveDeliverable(item);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .margin({ top: 6 })
    }
    .width('48.5%')
    .height(144)
    .padding(11)
    .backgroundColor('#FBFCFE')
    .borderRadius(16)
    .border({ width: 1, color: C_LINE })
    .alignItems(HorizontalAlign.Start)
    .margin({ bottom: 8 })
  }

  @Builder
  DeliverableRow(item: DeliverableModel) {
    Row() {
      Stack({ alignContent: Alignment.Center }) {
        Row()
          .width(48)
          .height(48)
          .borderRadius(13)
          .backgroundColor(C_PRIMARY_SOFT)
        Text(this.deliverableBadge(item.name))
          .fontSize(10)
          .fontWeight(FontWeight.Bold)
          .fontColor(C_PRIMARY)
          .maxLines(1)
      }
      .width(48)
      .height(48)

      Column() {
        Text(item.name)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        if (item.description.length > 0) {
          Text(item.description)
            .fontSize(11)
            .fontColor(C_MUTED)
            .lineHeight(16)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .margin({ top: 3 })
        }
        if (this.deliverableMeta(item).length > 0) {
          Text(this.deliverableMeta(item))
            .fontSize(10)
            .fontColor('#8B98AD')
            .width('100%')
            .margin({ top: 3 })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 11, right: 8 })

      Text(this.previewLoadingId === item.id ? '载入中' : '预览')
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_PRIMARY)
        .padding({ left: 8, right: 8, top: 9, bottom: 9 })
        .backgroundColor('#F1F6FF')
        .borderRadius(11)
        .margin({ right: 6 })
        .onClick(() => {
          this.previewDeliverable(item);
        })

      Button(this.deliverableButtonLabel(item), { type: ButtonType.Normal })
        .height(38)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.savedDeliverableIds.includes(item.id) ? C_GREEN : C_PRIMARY)
        .backgroundColor(this.savedDeliverableIds.includes(item.id) ? C_GREEN_SOFT : C_PRIMARY_SOFT)
        .borderRadius(12)
        .padding({ left: 12, right: 12 })
        .enabled(this.downloadingDeliverableId.length === 0)
        .onClick(() => {
          this.saveDeliverable(item);
        })
    }
    .width('100%')
    .padding({ top: 9, bottom: 9 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  ConversationView() {
    Column() {
      Column() {
        Row() {
          Text('‹')
            .fontSize(36)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .width(38)
            .height(40)
            .textAlign(TextAlign.Start)
            .onClick(() => {
              this.closeConversation();
            })

          Column() {
            Text('继续任务对话')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor('#C6D8FF')
              .letterSpacing(1)
            Text(this.detailTaskTitle)
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 4 })

          Row() {
            Row()
              .width(8)
              .height(8)
              .borderRadius(4)
              .backgroundColor(this.detailStatusColor())
            Text(this.detailStatusText())
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .margin({ left: 6 })
          }
          .padding({ left: 10, right: 10, top: 7, bottom: 7 })
          .backgroundColor('#24FFFFFF')
          .borderRadius(16)
          .border({ width: 1, color: '#2EFFFFFF' })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row() {
          Text('◆')
            .fontSize(9)
            .fontColor('#A9C2FF')
          Text(this.detailWorkspaceTitle)
            .fontSize(12)
            .fontColor('#C6D8FF')
            .margin({ left: 5 })
          Text(' · 消息会继续同一个 DSH 任务')
            .fontSize(12)
            .fontColor('#A9C2FF')
            .margin({ left: 3 })
        }
        .width('100%')
        .margin({ top: 9 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 13, bottom: 14 })
      .linearGradient({ angle: 135, colors: [['#111F45', 0.0], ['#2A5ED1', 1.0]] })
      .borderRadius({ bottomLeft: 24, bottomRight: 24 })

      if (this.deliverables.length > 0 || this.deliverablesRefreshing || this.deliverablesError.length > 0) {
        Column() {
          Row() {
            Stack({ alignContent: Alignment.Center }) {
              Row()
                .width(36)
                .height(36)
                .borderRadius(11)
                .backgroundColor(C_PRIMARY_SOFT)
              Text('↓')
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_PRIMARY)
            }
            .width(36)
            .height(36)

            Column() {
              Text(this.deliverables.length > 0
                ? '任务成果 · ' + this.deliverables.length.toString() + ' 项'
                : '任务成果')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_TEXT)
              Text(this.deliverables.length > 0
                ? (this.deliverablesExpanded
                  ? '已编辑文件与交付成果 · 点击收起'
                  : ('已编辑 ' + this.changedFiles().length.toString() + ' 个文件 · 交付 ' + this.presentedFiles().length.toString() + ' 个成果'))
                : (this.deliverablesRefreshing ? '正在检查任务文件…' : this.deliverablesError))
                .fontSize(11)
                .fontColor(this.deliverables.length === 0 && this.deliverablesError.length > 0 ? C_RED : C_MUTED)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ top: 2 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            .margin({ left: 10 })

            if (this.deliverables.length > 0) {
              Text(this.deliverablesExpanded ? '收起 ▲' : '查看成果 ▼')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_PRIMARY)
                .padding({ left: 8, right: 8, top: 6, bottom: 6 })
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(11)
            } else if (this.deliverablesError.length > 0) {
              Text('重试')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_PRIMARY)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(11)
            }
          }
          .width('100%')
          .padding({ left: 15, right: 15, top: 9, bottom: 9 })
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            this.toggleDeliverables();
          })

          if (this.deliverablesExpanded && this.deliverables.length > 0) {
            Scroll() {
              Column() {
                if (this.changedFiles().length > 0) {
                  Column() {
                    Row() {
                      Stack({ alignContent: Alignment.Center }) {
                        Row()
                          .width(36)
                          .height(36)
                          .borderRadius(11)
                          .backgroundColor('#1D2A44')
                        Text('</>')
                          .fontSize(10)
                          .fontWeight(FontWeight.Bold)
                          .fontColor('#8FB4FF')
                      }
                      .width(36)
                      .height(36)

                      Column() {
                        Text('已编辑 ' + this.changedFiles().length.toString() + ' 个文件')
                          .fontSize(15)
                          .fontWeight(FontWeight.Bold)
                          .fontColor(C_TEXT)
                        Row() {
                          Text('+' + this.changedAddedTotal().toString())
                            .fontSize(11)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(C_GREEN)
                          Text(' -' + this.changedDeletedTotal().toString())
                            .fontSize(11)
                            .fontWeight(FontWeight.Medium)
                            .fontColor(C_RED)
                            .margin({ left: 7 })
                        }
                        .margin({ top: 3 })
                      }
                      .alignItems(HorizontalAlign.Start)
                      .layoutWeight(1)
                      .margin({ left: 10 })
                    }
                    .width('100%')
                    .padding({ left: 13, right: 13, top: 12, bottom: 12 })
                    .alignItems(VerticalAlign.Center)

                    ForEach(this.visibleChangedFiles(), (item: DeliverableModel) => {
                      this.EditedFileRow(item)
                    }, (item: DeliverableModel) => item.id + ':' + this.editedFilesExpanded.toString())

                    if (this.changedFiles().length > 4) {
                      Text(this.editedFilesExpanded
                        ? '收起文件列表 ▲'
                        : ('全部 ' + this.changedFiles().length.toString() + ' 个文件 ∨'))
                        .fontSize(12)
                        .fontWeight(FontWeight.Medium)
                        .fontColor('#526079')
                        .width('100%')
                        .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                        .border({ width: { top: 1 }, color: '#EDF1F7' })
                        .onClick(() => {
                          this.editedFilesExpanded = !this.editedFilesExpanded;
                        })
                    }
                  }
                  .width('100%')
                  .backgroundColor('#FFFFFF')
                  .borderRadius(16)
                  .border({ width: 1, color: C_LINE })
                  .alignItems(HorizontalAlign.Start)
                  .margin({ bottom: 13 })
                }

                if (this.presentedFiles().length > 0) {
                  Row() {
                    Text('交付成果')
                      .fontSize(13)
                      .fontWeight(FontWeight.Bold)
                      .fontColor(C_TEXT)
                    Text(this.presentedFiles().length.toString() + ' 个 · 可预览或下载到手机')
                      .fontSize(11)
                      .fontColor(C_MUTED)
                      .margin({ left: 8 })
                  }
                  .width('100%')
                  .margin({ left: 2, bottom: 8 })

                  Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
                    ForEach(this.presentedFiles(), (item: DeliverableModel) => {
                      this.ArtifactCard(item)
                    }, (item: DeliverableModel) => item.id)
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 11, bottom: 4 })
            }
            .width('100%')
            .constraintSize({ maxHeight: 390 })
            .scrollBar(BarState.Auto)
            .backgroundColor('#F1F4FA')
          }
        }
        .width('100%')
        .backgroundColor(C_SURFACE)
        .border({ width: { bottom: 1 }, color: C_LINE })
      }

      Scroll(this.conversationScroller) {
        Column() {
          if (this.conversationHasMore) {
            Text(this.conversationLoadingOlder ? '正在加载更早消息…' : '加载更早的消息')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_PRIMARY)
              .textAlign(TextAlign.Center)
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              .onClick(() => {
                this.loadOlderMessages();
              })
          }

          if (this.conversationLoading && this.messages.length === 0 && this.pendingMessages.length === 0) {
            Column() {
              LoadingProgress()
                .width(28)
                .height(28)
                .color(C_PRIMARY)
              Text('正在同步完整对话…')
                .fontSize(13)
                .fontColor(C_MUTED)
                .margin({ top: 10 })
            }
            .width('100%')
            .padding({ top: 36, bottom: 36 })
          } else if (this.conversationError.length > 0 && this.messages.length === 0
            && this.pendingMessages.length === 0) {
            Column() {
              Text('对话暂时无法加载')
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_TEXT)
              Text(this.conversationError)
                .fontSize(13)
                .fontColor(C_MUTED)
                .lineHeight(20)
                .textAlign(TextAlign.Center)
                .margin({ top: 8 })
              Button('重新加载', { type: ButtonType.Normal })
                .height(42)
                .fontSize(14)
                .fontColor(C_PRIMARY)
                .backgroundColor(C_PRIMARY_SOFT)
                .borderRadius(13)
                .padding({ left: 20, right: 20 })
                .margin({ top: 15 })
                .onClick(() => {
                  this.refreshConversation(false, false, true);
                })
            }
            .width('100%')
            .padding({ left: 20, right: 20, top: 34, bottom: 30 })
          } else if (this.messages.length === 0 && this.pendingMessages.length === 0) {
            Column() {
              Text('还没有可显示的对话文本')
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_TEXT)
              Text('这个任务的历史里目前只有工具操作记录。发送一条消息，就可以让 DSH 在原任务中继续处理。')
                .fontSize(13)
                .fontColor(C_MUTED)
                .lineHeight(20)
                .textAlign(TextAlign.Center)
                .margin({ top: 8 })
            }
            .width('100%')
            .padding({ left: 20, right: 20, top: 34, bottom: 25 })
          } else {
            ForEach(this.messages, (message: ConversationMessageModel) => {
              this.MessageBubble(message)
            }, (message: ConversationMessageModel) => message.id + ':' + this.imageRenderVersion.toString())
            ForEach(this.pendingMessages, (message: ConversationMessageModel) => {
              this.MessageBubble(message)
            }, (message: ConversationMessageModel) => message.id + ':' + this.imageRenderVersion.toString())
          }

          if (this.conversationRunning) {
            this.RunningProgressView()
          }

          if ((this.messages.length > 0 || this.pendingMessages.length > 0) && !this.conversationRunning) {
            Text('当前对话已同步到最后一条；发送消息可继续推进这个任务。')
              .fontSize(12)
              .fontColor('#93A0B5')
              .lineHeight(18)
              .textAlign(TextAlign.Center)
              .width('100%')
              .margin({ top: 16 })
          }
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 18 })
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)

      if (this.conversationError.length > 0
        && (this.messages.length > 0 || this.pendingMessages.length > 0)) {
        Text(this.conversationError)
          .fontSize(12)
          .fontColor(C_RED)
          .lineHeight(18)
          .width('100%')
          .padding({ left: 14, right: 14, top: 8, bottom: 8 })
          .backgroundColor(C_RED_SOFT)
      }

      this.SessionRuntimeBar()
      this.SessionMetricsBar()

      Column() {
        if (this.selectedImageUris.length > 0) {
          Scroll() {
            Row() {
              ForEach(this.selectedImageUris, (uri: string, index: number) => {
                Stack({ alignContent: Alignment.TopEnd }) {
                  Image(uri)
                    .width(70)
                    .height(70)
                    .objectFit(ImageFit.Cover)
                    .borderRadius(12)
                    .backgroundColor('#DCE6F7')
                  Text('✕')
                    .fontSize(11)
                    .fontColor('#FFFFFF')
                    .width(22)
                    .height(22)
                    .textAlign(TextAlign.Center)
                    .backgroundColor('#B317223B')
                    .borderRadius(11)
                    .onClick(() => {
                      this.removeSelectedImage(index);
                    })
                }
                .width(70)
                .height(70)
                .margin({ right: 8 })
              }, (uri: string, index: number) => uri + ':' + index.toString())
            }
          }
          .width('100%')
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .margin({ bottom: 8 })
        }

        if (this.voiceRecording || this.voiceStarting || this.voiceTranscribing) {
          Row() {
            if (this.voiceStarting || this.voiceTranscribing) {
              LoadingProgress()
                .width(16)
                .height(16)
                .color(C_PRIMARY)
            } else {
              Row()
                .width(Math.max(12, Math.round(this.voiceLevel * 42)))
                .height(12)
                .borderRadius(6)
                .backgroundColor(C_RED)
            }
            Text(this.voiceStarting ? '正在启动语音识别…'
              : (this.voiceTranscribing ? '正在把语音转为文字…'
                : (this.voicePartial.length > 0 ? this.voicePartial : '正在听，请说话；松开结束')))
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
              .margin({ left: 8 })
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 9, bottom: 9 })
          .backgroundColor(C_PRIMARY_SOFT)
          .borderRadius(12)
          .margin({ bottom: 8 })
          .alignItems(VerticalAlign.Center)
        }

        Row() {
          Text(this.voiceRecording ? '松开' : (this.voiceStarting ? '启动' : '语音'))
            .width(46)
            .height(48)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.voiceRecording ? '#FFFFFF' : C_PRIMARY)
            .textAlign(TextAlign.Center)
            .backgroundColor(this.voiceRecording ? C_PRIMARY : C_PRIMARY_SOFT)
            .borderRadius(14)
            .margin({ right: 6 })
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Down) {
                this.startVoiceHold();
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.finishVoiceHold();
              }
            })

          Text('＋图')
            .width(46)
            .height(48)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_PRIMARY)
            .textAlign(TextAlign.Center)
            .backgroundColor(C_PRIMARY_SOFT)
            .borderRadius(14)
            .margin({ right: 6 })
            .onClick(() => {
              this.pickConversationImages();
            })

          TextInput({ placeholder: '继续这个任务，输入消息…', text: this.conversationInput })
            .layoutWeight(1)
            .height(48)
            .fontSize(15)
            .fontColor(C_TEXT)
            .placeholderColor('#9AA7BB')
            .backgroundColor('#F3F6FB')
            .borderRadius(14)
            .padding({ left: 13, right: 13 })
            .maxLength(4000)
            .onChange((value: string) => {
              this.conversationInput = value;
            })

          if (this.conversationRunning && this.conversationInput.trim().length === 0
            && this.selectedImageParts.length === 0) {
            Button(this.cancellingTask ? '停止中…' : '停止', { type: ButtonType.Normal })
              .width(86)
              .height(48)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_RED)
              .backgroundColor(C_RED_SOFT)
              .borderRadius(14)
              .enabled(!this.cancellingTask)
              .margin({ left: 8 })
              .onClick(() => {
                this.stopConversationTask();
              })
          } else {
            Button(this.conversationSending ? '发送中…' : '发送', { type: ButtonType.Normal })
              .width(86)
              .height(48)
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor((this.conversationInput.trim().length === 0 && this.selectedImageParts.length === 0) || this.conversationSending
                ? '#9DB6F7' : C_PRIMARY)
              .borderRadius(14)
              .enabled((this.conversationInput.trim().length > 0 || this.selectedImageParts.length > 0) && !this.conversationSending)
              .margin({ left: 8 })
              .onClick(() => {
                this.sendConversationMessage();
              })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text(this.conversationRunning && this.conversationInput.trim().length === 0 && this.selectedImageParts.length === 0
          ? '任务运行中：右侧可停止本轮；输入新消息后按钮变回发送，DSH 正忙时排队。'
          : '可发送图片（最多 ' + this.maxImagesPerMessage.toString() + ' 张）；按住“语音”说话，松开后转为文字填入输入框，确认再发送。')
          .fontSize(11)
          .fontColor(C_MUTED)
          .lineHeight(16)
          .width('100%')
          .margin({ top: 7 })
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 10 })
      .backgroundColor(C_SURFACE)
      .border({ width: { top: 1 }, color: C_LINE })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 24 })
        .onActionEnd((event: GestureEvent) => {
          if (Math.abs(event.offsetX) > 72) {
            this.closeConversation();
          }
        })
    )
  }

  @Builder
  FilePreviewSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor('#730B1428')
        .onClick(() => {
          this.closePreview();
        })
      Column() {
        Row() {
          Column() {
            Text('文件预览')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_PRIMARY)
              .letterSpacing(1)
            Text(this.previewTitle)
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .margin({ top: 2 })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Start)
          Text('✕')
            .fontSize(19)
            .fontColor(C_MUTED)
            .width(38)
            .height(38)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.closePreview();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 18, right: 12, top: 14, bottom: 10 })

        if (this.previewIsImage) {
          Image(this.previewImageUri)
            .width('100%')
            .layoutWeight(1)
            .objectFit(ImageFit.Contain)
            .backgroundColor('#F3F6FB')
            .borderRadius(14)
            .margin({ left: 16, right: 16, bottom: 12 })
        } else {
          Scroll() {
            Text(this.previewText)
              .fontSize(13)
              .fontColor(C_TEXT)
              .fontFamily('monospace')
              .lineHeight(20)
              .width('100%')
              .copyOption(CopyOptions.LocalDevice)
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 16, right: 16, top: 12, bottom: 12 })
          .backgroundColor('#F7F9FC')
          .scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.Spring)
          .margin({ bottom: 12 })
        }
        Text('内容由电脑端任务文件直接读取；仅预览，不会修改原文件。')
          .fontSize(11)
          .fontColor(C_MUTED)
          .width('100%')
          .padding({ left: 18, right: 18, bottom: 14 })
      }
      .width('100%')
      .height('84%')
      .backgroundColor(C_SURFACE)
      .borderRadius({ topLeft: 24, topRight: 24 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  RuntimeSettingsSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor('#730B1428')
        .onClick(() => { this.closeRuntimePanel(); })

      Column() {
        Row() {
          Column() {
            Text('运行时设置')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
            Text('修改当前任务的权限、模型与 Craft 分析模式')
              .fontSize(12)
              .fontColor(C_MUTED)
              .margin({ top: 4 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(this.runtimeMutating ? '应用中…' : '完成')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_PRIMARY)
            .padding({ left: 14, right: 4, top: 10, bottom: 10 })
            .onClick(() => { this.closeRuntimePanel(); })
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
        .padding({ left: 20, right: 16, top: 18, bottom: 8 })

        Scroll() {
          Column() {
            Text('权限模式')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_MUTED)
              .margin({ bottom: 9 })
            if (this.runtimePermissionOptions.length === 0) {
              Text('暂无可切换的权限预设')
                .fontSize(12)
                .fontColor(C_MUTED)
            } else {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.runtimePermissionOptions, (item: RuntimeOptionDto) => {
                  Text((item.id === this.sessionRuntime.permissionId ? '✓ ' : '') + this.runtimeOptionLabel(item))
                    .fontSize(13)
                    .fontWeight(item.id === this.sessionRuntime.permissionId ? FontWeight.Medium : FontWeight.Regular)
                    .fontColor(item.id === this.sessionRuntime.permissionId ? C_PRIMARY : '#46556C')
                    .backgroundColor(item.id === this.sessionRuntime.permissionId ? C_PRIMARY_SOFT : '#F2F5FA')
                    .borderRadius(12)
                    .padding({ left: 13, right: 13, top: 8, bottom: 8 })
                    .margin({ right: 8, bottom: 8 })
                    .onClick(() => {
                      if (item.id !== undefined && item.id !== this.sessionRuntime.permissionId) this.applyRuntimePermission(item.id);
                    })
                })
              }
              .width('100%')
            }

            if (this.sessionRuntime.craftAvailable) {
              Text('Craft Anything')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_MUTED)
                .margin({ top: 13, bottom: 7 })
              Row() {
                Text('●')
                  .fontSize(10)
                  .fontColor(this.sessionRuntime.craftBridgeEnabled ? '#F5A623' : '#B8C2D0')
                  .margin({ right: 8 })
                Column() {
                  Text('MCP 桥')
                    .fontSize(14)
                    .fontColor(C_TEXT)
                  Text(this.sessionRuntime.craftBridgeEnabled ? '已开启，Craft 工具可用' : '已关闭，Craft 工具已从上下文移除')
                    .fontSize(11)
                    .fontColor(C_MUTED)
                    .margin({ top: 2 })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Text(this.sessionRuntime.craftBridgeEnabled ? '关闭' : '开启')
                  .fontSize(13)
                  .fontColor(this.sessionRuntime.craftBridgeEnabled ? '#A25100' : C_GREEN)
                  .backgroundColor(this.sessionRuntime.craftBridgeEnabled ? C_AMBER_SOFT : C_GREEN_SOFT)
                  .borderRadius(10)
                  .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                  .onClick(() => { this.toggleCraftBridge(); })
              }
              .width('100%')
              .padding({ top: 9, bottom: 9 })
              .alignItems(VerticalAlign.Center)
              Row() {
                Text('●')
                  .fontSize(10)
                  .fontColor(this.sessionRuntime.craftMode === 'deep' ? C_GREEN : '#C7D0DC')
                  .margin({ right: 8 })
                Column() {
                  Text(this.sessionRuntime.craftMode === 'deep' ? '深度模式' : '净室模式')
                    .fontSize(14)
                    .fontColor(C_TEXT)
                  Text(this.sessionRuntime.craftMode === 'deep' ? '可读取目标内部以进行深度检查' : '不读取目标内部，默认更安全')
                    .fontSize(11)
                    .fontColor(C_MUTED)
                    .margin({ top: 2 })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Text(this.sessionRuntime.craftMode === 'deep' ? '切回净室' : '切换到深度')
                  .fontSize(13)
                  .fontColor(C_PRIMARY)
                  .backgroundColor(C_PRIMARY_SOFT)
                  .borderRadius(10)
                  .padding({ left: 13, right: 13, top: 8, bottom: 8 })
                  .onClick(() => { this.toggleCraftMode(); })
              }
              .width('100%')
              .padding({ top: 9, bottom: 9 })
              .alignItems(VerticalAlign.Center)
            }

            Text('模型与推理档位')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_MUTED)
              .margin({ top: 14, bottom: 8 })
            if (this.runtimeModelOptions.length === 0) {
              Text('电脑端没有返回可切换的模型')
                .fontSize(12)
                .fontColor(C_MUTED)
            } else {
              ForEach(this.runtimeModelOptions, (item: RuntimeModelOptionDto) => {
                Column() {
                  Row() {
                    Text(this.runtimeModelTitle(item))
                      .fontSize(14)
                      .fontWeight(this.runtimeModelIsCurrent(item) ? FontWeight.Medium : FontWeight.Regular)
                      .fontColor(this.runtimeModelIsCurrent(item) ? C_PRIMARY : C_TEXT)
                      .layoutWeight(1)
                    if (this.runtimeModelIsCurrent(item)) {
                      Text('当前模型')
                        .fontSize(10)
                        .fontColor(C_PRIMARY)
                        .backgroundColor(C_PRIMARY_SOFT)
                        .borderRadius(8)
                        .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                    }
                  }
                  .width('100%')
                  .onClick(() => { this.chooseRuntimeModel(item); })
                  if (this.runtimeModelIsCurrent(item) && this.runtimeEfforts(item).length > 0) {
                    Row() {
                      ForEach(this.runtimeEfforts(item), (effort: RuntimeOptionDto) => {
                        Text(effort.label !== undefined ? effort.label : (effort.id !== undefined ? effort.id : ''))
                          .fontSize(11)
                          .fontColor(this.runtimeEffortIsCurrent(item, effort) ? C_PRIMARY : '#53627A')
                          .backgroundColor(this.runtimeEffortIsCurrent(item, effort) ? C_PRIMARY_SOFT : '#F2F5FA')
                          .borderRadius(9)
                          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                          .margin({ right: 7, top: 8 })
                          .onClick(() => { this.chooseRuntimeEffort(item, effort); })
                      })
                    }
                    .width('100%')
                  }
                }
                .width('100%')
                .alignItems(HorizontalAlign.Start)
                .padding({ left: 12, right: 12, top: 10, bottom: 10 })
                .margin({ bottom: 7 })
                .backgroundColor(this.runtimeModelIsCurrent(item) ? '#F4F8FF' : '#FAFBFD')
                .borderRadius(12)
              })
            }
            if (this.runtimeMutating) {
              Text('正在应用修改，请稍候… Craft 模式切换可能需要等待正在执行的调用完成。')
                .fontSize(12)
                .fontColor(C_PRIMARY)
                .padding({ top: 10, bottom: 14 })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 20, right: 16, bottom: 24 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Auto)
      }
      .width('100%')
      .height('82%')
      .backgroundColor(C_SURFACE)
      .borderRadius({ topLeft: 26, topRight: 26 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  NewTaskSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Row()
        .width('100%')
        .height('100%')
        .backgroundColor('#730B1428')
        .onClick(() => {
          this.closeNewTaskSheet();
        })

      Column() {
        Row() {
          Stack({ alignContent: Alignment.Center }) {
            Row()
              .width(40)
              .height(40)
              .borderRadius(13)
              .backgroundColor(C_PRIMARY_SOFT)
            Text('＋')
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_PRIMARY)
          }
          .width(40)
          .height(40)

          Column() {
            Text('新建任务')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
            Text('交给电脑端 DSH 执行，可在手机上随时查看和接管')
              .fontSize(12)
              .fontColor(C_MUTED)
              .margin({ top: 3 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          .margin({ left: 11 })

          Text('✕')
            .fontSize(18)
            .fontColor(C_MUTED)
            .width(36)
            .height(36)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              this.closeNewTaskSheet();
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row() {
          Text('◆')
            .fontSize(9)
            .fontColor(C_PRIMARY)
          Text('工作区：' + this.newTaskWorkspaceTitle)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT)
            .margin({ left: 6 })
          Text(' · 新任务将在最近使用的当前工作区创建')
            .fontSize(11)
            .fontColor(C_MUTED)
            .margin({ left: 3 })
        }
        .width('100%')
        .margin({ top: 15 })

        TextArea({
          placeholder: '描述你希望 DSH 完成什么，例如：检查本周项目进度，整理风险并生成报告…',
          text: this.newTaskInput
        })
          .width('100%')
          .height(132)
          .fontSize(15)
          .fontColor(C_TEXT)
          .placeholderColor('#9AA7BB')
          .backgroundColor('#F3F6FB')
          .borderRadius(16)
          .padding(13)
          .maxLength(4000)
          .margin({ top: 12 })
          .onChange((value: string) => {
            this.newTaskInput = value;
          })

        if (this.newTaskError.length > 0) {
          Text(this.newTaskError)
            .fontSize(12)
            .fontColor(C_RED)
            .lineHeight(18)
            .width('100%')
            .margin({ top: 8 })
        }

        Row() {
          Button('取消', { type: ButtonType.Normal })
            .layoutWeight(1)
            .height(47)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(C_TEXT)
            .backgroundColor('#EEF2F8')
            .borderRadius(14)
            .enabled(!this.creatingTask)
            .onClick(() => {
              this.closeNewTaskSheet();
            })
          Button(this.creatingTask ? '正在创建…' : '开始任务', { type: ButtonType.Normal })
            .layoutWeight(2)
            .height(47)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .backgroundColor(this.newTaskInput.trim().length === 0 || this.creatingTask ? '#9DB6F7' : C_PRIMARY)
            .borderRadius(14)
            .enabled(this.newTaskInput.trim().length > 0 && !this.creatingTask)
            .margin({ left: 10 })
            .onClick(() => {
              this.createNewTask();
            })
        }
        .width('100%')
        .margin({ top: 15 })

        Text('创建后 DSH 会把这段描述作为首个用户消息开始执行；停止、继续对话与普通任务相同。不会携带附件或图片。')
          .fontSize(11)
          .fontColor(C_MUTED)
          .lineHeight(17)
          .width('100%')
          .margin({ top: 10 })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 20, bottom: 20 })
      .backgroundColor(C_SURFACE)
      .borderRadius({ topLeft: 24, topRight: 24 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  ConversationDestination(name: string) {
    if (name === 'conversation') {
      NavDestination() {
        this.ConversationView()
      }
      .hideTitleBar(true)
      .backgroundColor(C_BG)
      .onBackPressed(() => {
        if (this.detailTaskId.length > 0) {
          this.closeConversation();
          return true;
        }
        return false;
      })
      .onDisAppear(() => {
        if (this.detailTaskId.length > 0) {
          this.resetConversationView();
          this.refreshSnapshot(false);
        }
      })
    }
  }

  @Builder
  MainView() {
    Column() {
      if (this.tab === 0) {
        this.TaskTab()
      } else if (this.tab === 1) {
        this.ApprovalTab()
      } else {
        this.ConnectionTab()
      }
      this.BottomNav()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }

  build() {
    Stack() {
      Navigation(this.pageStack) {
        if (this.stage === 'loading') {
          this.LoadingView()
        } else if (this.stage === 'onboarding') {
          this.OnboardingView()
        } else {
          this.MainView()
        }
      }
      .width('100%')
      .height('100%')
      .hideTitleBar(true)
      .mode(NavigationMode.Stack)
      .navDestination(this.ConversationDestination)
      .backgroundColor(C_BG)
      if (this.showNewTaskSheet) {
        this.NewTaskSheet()
      }
      if (this.previewVisible) {
        this.FilePreviewSheet()
      }
      if (this.runtimePanelVisible) {
        this.RuntimeSettingsSheet()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }
}
