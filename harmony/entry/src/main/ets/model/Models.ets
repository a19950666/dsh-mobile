export interface TodoDto {
  content?: string;
  status?: string;
}

export interface CountsDto {
  pending?: number;
  inProgress?: number;
  completed?: number;
  total?: number;
}

export interface TaskDto {
  id?: string;
  sessionId?: string;
  sessionTitle?: string;
  workspaceId?: string | null;
  workspaceTitle?: string;
  running?: boolean;
  state?: string;
  waitingApproval?: boolean;
  todos?: TodoDto[];
  counts?: CountsDto;
  currentTask?: string;
  todosAreHistory?: boolean;
  history?: TaskHistoryDto[];
  lastTurnKind?: string | null;
  lastTurnEndedAt?: number;
  updatedAt?: number;
}

export interface TaskHistoryDto {
  id?: string;
  turn?: number;
  capturedAt?: number;
  todos?: TodoDto[];
  counts?: CountsDto;
}

export interface ConversationMessageDto {
  id?: string;
  seq?: number;
  time?: number;
  role?: string;
  text?: string;
  truncated?: boolean;
  requestId?: string;
  images?: MessageImageDto[];
}

export interface ConversationDto {
  protocol?: number;
  sessionId?: string;
  messages?: ConversationMessageDto[];
  hasMore?: boolean;
  nextBeforeSeq?: number | null;
  running?: boolean;
  progress?: RunProgressDto | null;
  metrics?: SessionMetricsDto | null;
  runtime?: SessionRuntimeDto | null;
  generatedAt?: number;
}

export interface RunActivityDto {
  icon?: string;
  label?: string;
  detail?: string;
  status?: string;
  time?: number;
}

export interface RunProgressDto {
  elapsedMs?: number;
  activity?: RunActivityDto | null;
}

export interface SessionMetricsDto {
  turns?: number;
  steps?: number;
  tps?: number | null;
  totalTokens?: number;
  cacheHitText?: string | null;
  contextPercent?: number | null;
  contextUsedTokens?: number;
  contextWindow?: number;
}

export interface SessionRuntimeDto {
  permission?: RuntimePermissionDto | null;
  model?: RuntimeModelDto | null;
  craft?: RuntimeCraftDto | null;
}

export interface RuntimePermissionDto {
  id?: string;
  label?: string;
}

export interface RuntimeModelDto {
  id?: string;
  provider?: string;
  name?: string;
  effort?: string | null;
  effortId?: string | null;
  badge?: string;
}

export interface RuntimeCraftDto {
  available?: boolean;
  bridgeEnabled?: boolean;
  mode?: string;
}

export interface RuntimeOptionDto {
  id?: string;
  label?: string;
}

export interface RuntimeModelOptionDto {
  provider?: string;
  providerName?: string;
  id?: string;
  name?: string;
  efforts?: RuntimeOptionDto[];
  defaultEffort?: string;
}

export interface RuntimeControlsDto {
  protocol?: number;
  sessionId?: string;
  permissionOptions?: RuntimeOptionDto[];
  models?: RuntimeModelOptionDto[];
  generatedAt?: number;
}

export interface RuntimeUpdateDto {
  ok?: boolean;
  sessionId?: string;
  preset?: string;
  selected?: RuntimeModelSelectionDto | null;
  craft?: RuntimeCraftDto | null;
}

export interface RuntimeModelSelectionDto {
  provider?: string;
  model?: string;
  reasoningEffort?: string;
}

export interface SendMessageDto {
  ok?: boolean;
  accepted?: boolean;
  sessionId?: string;
  requestId?: string;
  mode?: string;
}

export interface MessageImageDto {
  attachmentId?: string;
  mediaType?: string;
  width?: number;
  height?: number;
  name?: string;
}

export interface DeliverableDto {
  id?: string;
  seq?: number;
  index?: number;
  turn?: number;
  name?: string;
  description?: string;
  presentedAt?: number;
  size?: number | null;
  source?: string;
  modifiedAt?: number;
  added?: number;
  deleted?: number;
  displayPath?: string;
}

export interface DeliverablesDto {
  protocol?: number;
  sessionId?: string;
  deliverables?: DeliverableDto[];
  files?: DeliverableDto[];
  generatedAt?: number;
}

export interface CreateTaskDto {
  ok?: boolean;
  accepted?: boolean;
  sessionId?: string;
  requestId?: string;
  workspaceId?: string | null;
  workspaceTitle?: string;
}

export interface WalletDto {
  currency?: string;
  balance?: string;
  kind?: string;
}

export interface AccountBalanceDto {
  protocol?: number;
  status?: string;
  wallets?: WalletDto[];
  fetchedAt?: number;
  topUpUrl?: string;
}

export interface ApprovalDto {
  id?: string;
  kind?: string;
  sessionId?: string | null;
  sessionTitle?: string;
  workspaceId?: string | null;
  workspaceTitle?: string;
  toolName?: string;
  toolLabel?: string;
  reason?: string;
  callId?: string;
  argsText?: string;
  createdAt?: number;
  fallbackAt?: number | null;
}

export interface SnapshotDto {
  protocol?: number;
  bridgeVersion?: string;
  revision?: number;
  serverTime?: number;
  approvalFallbackMs?: number;
  tasks?: TaskDto[];
  approvals?: ApprovalDto[];
  balanceAlert?: BalanceAlertDto | null;
}

export interface BalanceAlertDto {
  enabled?: boolean;
  thresholdCny?: number;
  status?: string;
  balanceCny?: number | null;
  low?: boolean;
  eventId?: number;
  updatedAt?: number;
  lastCheckedAt?: number;
  lastAlertAt?: number;
}

export interface PairDto {
  ok?: boolean;
  protocol?: number;
  bridgeVersion?: string;
  deviceId?: string;
  deviceName?: string;
  token?: string;
  approvalFallbackMs?: number;
}

export interface DecisionDto {
  ok?: boolean;
  approvalId?: string;
  outcome?: string;
  oneShot?: boolean;
}

export interface SavedConnection {
  serverUrl: string;
  deviceId: string;
  deviceName: string;
  token: string;
}

export class NotificationPreferences {
  permissionAsked: boolean = false;
  approvalEnabled: boolean = true;
  taskEnabled: boolean = true;
}

export class TodoModel {
  content: string = '';
  status: string = 'pending';
}

export class CountsModel {
  pending: number = 0;
  inProgress: number = 0;
  completed: number = 0;
  total: number = 0;
}

export class TaskModel {
  id: string = '';
  sessionId: string = '';
  sessionTitle: string = '';
  workspaceId: string = '';
  workspaceTitle: string = '';
  running: boolean = false;
  state: string = 'idle';
  waitingApproval: boolean = false;
  todos: TodoModel[] = [];
  counts: CountsModel = new CountsModel();
  currentTask: string = '';
  todosAreHistory: boolean = false;
  history: TaskHistoryModel[] = [];
  lastTurnKind: string = '';
  lastTurnEndedAt: number = 0;
  updatedAt: number = 0;
}

export class TaskHistoryModel {
  id: string = '';
  turn: number = 0;
  capturedAt: number = 0;
  todos: TodoModel[] = [];
  counts: CountsModel = new CountsModel();
}

export class ConversationMessageModel {
  id: string = '';
  seq: number = 0;
  time: number = 0;
  role: string = 'assistant';
  text: string = '';
  truncated: boolean = false;
  requestId: string = '';
  pending: boolean = false;
  images: MessageImageModel[] = [];
}

export class MessageImageModel {
  attachmentId: string = '';
  mediaType: string = '';
  width: number = 0;
  height: number = 0;
  name: string = '';
  uri: string = '';
  localBase64: string = '';
}

export class ConversationModel {
  messages: ConversationMessageModel[] = [];
  hasMore: boolean = false;
  nextBeforeSeq: number = 0;
  running: boolean = false;
  progress: RunProgressModel = new RunProgressModel();
  metrics: SessionMetricsModel = new SessionMetricsModel();
  runtime: SessionRuntimeModel = new SessionRuntimeModel();
}

export class RunProgressModel {
  available: boolean = false;
  elapsedMs: number = 0;
  receivedAt: number = 0;
  icon: string = '';
  label: string = '';
  detail: string = '';
  status: string = '';
}

export class SessionMetricsModel {
  available: boolean = false;
  turns: number = 0;
  steps: number = 0;
  tps: number = -1;
  totalTokens: number = -1;
  cacheHitText: string = '';
  contextPercent: number = -1;
  contextUsedTokens: number = 0;
  contextWindow: number = 0;
}

export class SessionRuntimeModel {
  available: boolean = false;
  permissionId: string = '';
  permissionLabel: string = '';
  modelName: string = '';
  modelId: string = '';
  modelProvider: string = '';
  modelEffort: string = '';
  modelEffortId: string = '';
  modelBadge: string = '';
  craftAvailable: boolean = false;
  craftBridgeEnabled: boolean = false;
  craftMode: string = '';
}

export class DeliverableModel {
  id: string = '';
  seq: number = 0;
  index: number = 0;
  turn: number = 0;
  name: string = '';
  description: string = '';
  presentedAt: number = 0;
  size: number = -1;
  saved: boolean = false;
  source: string = 'presented';
  modifiedAt: number = 0;
  added: number = 0;
  deleted: number = 0;
  displayPath: string = '';
}

export class WalletModel {
  currency: string = '';
  balance: string = '';
  kind: string = 'normal';
}

export class AccountBalanceModel {
  status: string = 'unavailable';
  wallets: WalletModel[] = [];
  fetchedAt: number = 0;
  topUpUrl: string = '';
}

export class ApprovalModel {
  id: string = '';
  kind: string = 'permission';
  sessionId: string = '';
  sessionTitle: string = '';
  workspaceId: string = '';
  workspaceTitle: string = '';
  toolName: string = '';
  toolLabel: string = '';
  reason: string = '';
  callId: string = '';
  argsText: string = '';
  createdAt: number = 0;
  fallbackAt: number = 0;
  fallbackMs: number = 45000;
}

export class SnapshotModel {
  protocol: number = 0;
  bridgeVersion: string = '';
  revision: number = 0;
  serverTime: number = 0;
  approvalFallbackMs: number = 45000;
  tasks: TaskModel[] = [];
  approvals: ApprovalModel[] = [];
  balanceAlert: BalanceAlertModel = new BalanceAlertModel();
}

export class BalanceAlertModel {
  available: boolean = false;
  enabled: boolean = true;
  thresholdCny: number = 10;
  status: string = 'pending';
  balanceCny: number = -1;
  low: boolean = false;
  eventId: number = 0;
  updatedAt: number = 0;
  lastCheckedAt: number = 0;
  lastAlertAt: number = 0;
}

function toStringValue(value: string | null | undefined, fallback: string = ''): string {
  return typeof value === 'string' ? value : fallback;
}

function toNumberValue(value: number | null | undefined, fallback: number = 0): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : fallback;
}

function normalizeTodo(dto: TodoDto): TodoModel {
  const todo = new TodoModel();
  todo.content = toStringValue(dto.content);
  const status = toStringValue(dto.status, 'pending');
  todo.status = status === 'completed' || status === 'in_progress' ? status : 'pending';
  return todo;
}

function normalizeCounts(dto: CountsDto | undefined, fallbackTotal: number): CountsModel {
  const counts = new CountsModel();
  counts.pending = toNumberValue(dto?.pending);
  counts.inProgress = toNumberValue(dto?.inProgress);
  counts.completed = toNumberValue(dto?.completed);
  counts.total = toNumberValue(dto?.total, fallbackTotal);
  return counts;
}

function normalizeTaskHistory(dto: TaskHistoryDto, sessionId: string, index: number): TaskHistoryModel {
  const history = new TaskHistoryModel();
  history.turn = toNumberValue(dto.turn);
  history.id = toStringValue(dto.id, sessionId + ':turn:' + history.turn.toString());
  history.capturedAt = toNumberValue(dto.capturedAt);
  if (Array.isArray(dto.todos)) {
    for (const rawTodo of dto.todos) {
      if (rawTodo && typeof rawTodo.content === 'string') {
        history.todos.push(normalizeTodo(rawTodo));
      }
    }
  }
  history.counts = normalizeCounts(dto.counts, history.todos.length);
  return history;
}

function normalizeTask(dto: TaskDto): TaskModel {
  const task = new TaskModel();
  task.id = toStringValue(dto.id);
  task.sessionId = toStringValue(dto.sessionId, task.id);
  task.sessionTitle = toStringValue(dto.sessionTitle, '未命名会话');
  task.workspaceId = toStringValue(dto.workspaceId);
  task.workspaceTitle = toStringValue(dto.workspaceTitle, '未归入工作区');
  task.running = dto.running === true;
  task.state = toStringValue(dto.state, task.running ? 'running' : 'idle');
  task.waitingApproval = dto.waitingApproval === true;
  task.updatedAt = toNumberValue(dto.updatedAt);
  task.lastTurnKind = toStringValue(dto.lastTurnKind);
  task.lastTurnEndedAt = toNumberValue(dto.lastTurnEndedAt);
  task.todosAreHistory = dto.todosAreHistory === true;
  if (Array.isArray(dto.todos)) {
    if (!task.todosAreHistory) {
      for (const rawTodo of dto.todos) {
        if (rawTodo && typeof rawTodo.content === 'string') {
          task.todos.push(normalizeTodo(rawTodo));
        }
      }
    }
  }
  if (task.todosAreHistory) {
    task.counts = new CountsModel();
    task.currentTask = '';
  } else {
    task.counts = normalizeCounts(dto.counts, task.todos.length);
    task.currentTask = toStringValue(dto.currentTask);
  }
  if (Array.isArray(dto.history)) {
    for (let index = 0; index < dto.history.length && index < 30; index++) {
      const rawHistory = dto.history[index];
      if (rawHistory) {
        task.history.push(normalizeTaskHistory(rawHistory, task.sessionId, index));
      }
    }
  }
  return task;
}

function normalizeApproval(dto: ApprovalDto, fallbackMs: number): ApprovalModel {
  const approval = new ApprovalModel();
  approval.id = toStringValue(dto.id);
  approval.kind = toStringValue(dto.kind, 'permission');
  approval.sessionId = toStringValue(dto.sessionId);
  approval.sessionTitle = toStringValue(dto.sessionTitle, '未命名会话');
  approval.workspaceId = toStringValue(dto.workspaceId);
  approval.workspaceTitle = toStringValue(dto.workspaceTitle, '未归入工作区');
  approval.toolName = toStringValue(dto.toolName);
  approval.toolLabel = toStringValue(dto.toolLabel, approval.toolName || '权限请求');
  approval.reason = toStringValue(dto.reason, '该操作需要你的确认。');
  approval.callId = toStringValue(dto.callId);
  approval.argsText = toStringValue(dto.argsText);
  approval.createdAt = toNumberValue(dto.createdAt);
  approval.fallbackAt = toNumberValue(dto.fallbackAt);
  approval.fallbackMs = fallbackMs;
  return approval;
}

export function normalizeSnapshot(dto: SnapshotDto): SnapshotModel {
  const snapshot = new SnapshotModel();
  snapshot.protocol = toNumberValue(dto.protocol);
  snapshot.bridgeVersion = toStringValue(dto.bridgeVersion);
  snapshot.revision = toNumberValue(dto.revision);
  snapshot.serverTime = toNumberValue(dto.serverTime, Date.now());
  snapshot.approvalFallbackMs = toNumberValue(dto.approvalFallbackMs, 45000);
  if (dto.balanceAlert && typeof dto.balanceAlert === 'object') {
    snapshot.balanceAlert.available = true;
    snapshot.balanceAlert.enabled = dto.balanceAlert.enabled !== false;
    snapshot.balanceAlert.thresholdCny = toNumberValue(dto.balanceAlert.thresholdCny, 10);
    snapshot.balanceAlert.status = toStringValue(dto.balanceAlert.status, 'pending');
    snapshot.balanceAlert.balanceCny = typeof dto.balanceAlert.balanceCny === 'number' && Number.isFinite(dto.balanceAlert.balanceCny)
      ? dto.balanceAlert.balanceCny : -1;
    snapshot.balanceAlert.low = dto.balanceAlert.low === true;
    snapshot.balanceAlert.eventId = toNumberValue(dto.balanceAlert.eventId);
    snapshot.balanceAlert.updatedAt = toNumberValue(dto.balanceAlert.updatedAt);
    snapshot.balanceAlert.lastCheckedAt = toNumberValue(dto.balanceAlert.lastCheckedAt);
    snapshot.balanceAlert.lastAlertAt = toNumberValue(dto.balanceAlert.lastAlertAt);
  }
  if (Array.isArray(dto.tasks)) {
    const seenTaskIds = new Set<string>();
    for (const rawTask of dto.tasks.slice(0, 60)) {
      if (!rawTask || rawTask.id === undefined) {
        continue;
      }
      const task = normalizeTask(rawTask);
      if (!seenTaskIds.has(task.id)) {
        seenTaskIds.add(task.id);
        snapshot.tasks.push(task);
      }
    }
  }
  if (Array.isArray(dto.approvals)) {
    const seenApprovalIds = new Set<string>();
    for (const rawApproval of dto.approvals.slice(0, 20)) {
      if (!rawApproval || typeof rawApproval.id !== 'string') {
        continue;
      }
      const approval = normalizeApproval(rawApproval, snapshot.approvalFallbackMs);
      if (!seenApprovalIds.has(approval.id)) {
        seenApprovalIds.add(approval.id);
        snapshot.approvals.push(approval);
      }
    }
  }
  return snapshot;
}

export function normalizeConversation(dto: ConversationDto): ConversationModel {
  const result = new ConversationModel();
  result.hasMore = dto.hasMore === true;
  result.nextBeforeSeq = toNumberValue(dto.nextBeforeSeq);
  result.running = dto.running === true;
  const progress = new RunProgressModel();
  if (dto.progress && typeof dto.progress.elapsedMs === 'number' && Number.isFinite(dto.progress.elapsedMs)) {
    progress.available = true;
    progress.elapsedMs = Math.max(0, dto.progress.elapsedMs);
    progress.receivedAt = Date.now();
    if (dto.progress.activity) {
      progress.icon = toStringValue(dto.progress.activity.icon);
      progress.label = toStringValue(dto.progress.activity.label);
      progress.detail = toStringValue(dto.progress.activity.detail);
      progress.status = toStringValue(dto.progress.activity.status);
    }
  }
  result.progress = progress;
  if (dto.metrics) {
    const metrics = new SessionMetricsModel();
    const rawMetrics = dto.metrics;
    if (typeof rawMetrics.turns === 'number' && typeof rawMetrics.steps === 'number') {
      metrics.available = true;
      metrics.turns = toNumberValue(rawMetrics.turns);
      metrics.steps = toNumberValue(rawMetrics.steps);
      if (typeof rawMetrics.tps === 'number' && Number.isFinite(rawMetrics.tps)) metrics.tps = rawMetrics.tps;
    }
    if (typeof rawMetrics.totalTokens === 'number' && Number.isFinite(rawMetrics.totalTokens)) {
      metrics.available = true;
      metrics.totalTokens = rawMetrics.totalTokens;
    }
    if (typeof rawMetrics.cacheHitText === 'string' && rawMetrics.cacheHitText.length > 0) {
      metrics.available = true;
      metrics.cacheHitText = rawMetrics.cacheHitText;
    }
    if (typeof rawMetrics.contextPercent === 'number' && Number.isFinite(rawMetrics.contextPercent)) {
      metrics.available = true;
      metrics.contextPercent = rawMetrics.contextPercent;
      metrics.contextUsedTokens = toNumberValue(rawMetrics.contextUsedTokens);
      metrics.contextWindow = toNumberValue(rawMetrics.contextWindow);
    }
    result.metrics = metrics;
  }
  if (dto.runtime) {
    const runtime = new SessionRuntimeModel();
    runtime.available = true;
    const permission = dto.runtime.permission;
    if (permission && typeof permission.id === 'string') {
      runtime.permissionId = permission.id;
      runtime.permissionLabel = typeof permission.label === 'string' && permission.label.length > 0
        ? permission.label : permission.id;
    }
    const model = dto.runtime.model;
    if (model && typeof model.name === 'string' && model.name.length > 0) {
      runtime.modelName = model.name;
      runtime.modelId = typeof model.id === 'string' ? model.id : '';
      runtime.modelProvider = typeof model.provider === 'string' ? model.provider : '';
      runtime.modelEffort = typeof model.effort === 'string' ? model.effort : '';
      runtime.modelEffortId = typeof model.effortId === 'string' ? model.effortId : '';
      runtime.modelBadge = typeof model.badge === 'string' ? model.badge : '';
    }
    const craft = dto.runtime.craft;
    if (craft && craft.available === true) {
      runtime.craftAvailable = true;
      runtime.craftBridgeEnabled = craft.bridgeEnabled === true;
      runtime.craftMode = craft.mode === 'deep' ? 'deep' : 'clean';
    }
    if (runtime.permissionLabel.length > 0 || runtime.modelName.length > 0 || runtime.craftAvailable) {
      result.runtime = runtime;
    }
  }
  if (Array.isArray(dto.messages)) {
    for (const raw of dto.messages) {
      if (!raw || typeof raw.text !== 'string') {
        continue;
      }
      const role = raw.role === 'user' ? 'user' : 'assistant';
      const message = new ConversationMessageModel();
      message.seq = toNumberValue(raw.seq);
      message.id = toStringValue(raw.id, role + ':' + message.seq.toString());
      message.time = toNumberValue(raw.time);
      message.role = role;
      message.text = raw.text;
      message.truncated = raw.truncated === true;
      message.requestId = toStringValue(raw.requestId);
      message.pending = false;
      if (Array.isArray(raw.images)) {
        for (const rawImage of raw.images) {
          if (!rawImage || typeof rawImage.attachmentId !== 'string' || rawImage.attachmentId.length === 0) continue;
          const image = new MessageImageModel();
          image.attachmentId = rawImage.attachmentId;
          image.mediaType = toStringValue(rawImage.mediaType, 'image/jpeg');
          image.width = toNumberValue(rawImage.width);
          image.height = toNumberValue(rawImage.height);
          image.name = toStringValue(rawImage.name);
          message.images.push(image);
        }
      }
      result.messages.push(message);
    }
  }
  return result;
}

export function normalizeDeliverables(dto: DeliverablesDto): DeliverableModel[] {
  const result: DeliverableModel[] = [];
  const rawItems: DeliverableDto[] = Array.isArray(dto.files)
    ? dto.files
    : (Array.isArray(dto.deliverables) ? dto.deliverables : []);
  if (rawItems.length === 0) {
    return result;
  }
  for (let index = 0; index < rawItems.length && index < 240; index++) {
    const raw = rawItems[index];
    if (!raw || typeof raw.name !== 'string' || raw.name.length === 0) {
      continue;
    }
    const seq = toNumberValue(raw.seq, -1);
    const fileIndex = toNumberValue(raw.index, -1);
    if (seq < 0 || fileIndex < 0) {
      continue;
    }
    const item = new DeliverableModel();
    item.seq = seq;
    item.index = fileIndex;
    item.id = toStringValue(raw.id, seq.toString() + ':' + fileIndex.toString());
    item.turn = toNumberValue(raw.turn);
    item.name = raw.name;
    item.description = toStringValue(raw.description);
    item.presentedAt = toNumberValue(raw.presentedAt);
    item.size = typeof raw.size === 'number' && Number.isFinite(raw.size) && raw.size >= 0 ? raw.size : -1;
    item.source = toStringValue(raw.source, 'presented');
    item.modifiedAt = toNumberValue(raw.modifiedAt, item.presentedAt);
    item.added = toNumberValue(raw.added);
    item.deleted = toNumberValue(raw.deleted);
    item.displayPath = toStringValue(raw.displayPath);
    item.saved = false;
    result.push(item);
  }
  return result;
}

export function normalizeAccountBalance(dto: AccountBalanceDto): AccountBalanceModel {
  const result = new AccountBalanceModel();
  result.status = toStringValue(dto.status, 'unavailable');
  result.fetchedAt = toNumberValue(dto.fetchedAt, Date.now());
  result.topUpUrl = toStringValue(dto.topUpUrl);
  if (Array.isArray(dto.wallets)) {
    for (const raw of dto.wallets) {
      if (!raw || typeof raw.currency !== 'string' || typeof raw.balance !== 'string') continue;
      const wallet = new WalletModel();
      wallet.currency = raw.currency;
      wallet.balance = raw.balance;
      wallet.kind = raw.kind === 'bonus' ? 'bonus' : 'normal';
      result.wallets.push(wallet);
    }
  }
  return result;
}

export function normalizeBalanceAlert(dto: BalanceAlertDto | null | undefined): BalanceAlertModel {
  const result = new BalanceAlertModel();
  if (!dto || typeof dto !== 'object') return result;
  result.available = true;
  result.enabled = dto.enabled !== false;
  result.thresholdCny = toNumberValue(dto.thresholdCny, 10);
  result.status = toStringValue(dto.status, 'pending');
  result.balanceCny = typeof dto.balanceCny === 'number' && Number.isFinite(dto.balanceCny) ? dto.balanceCny : -1;
  result.low = dto.low === true;
  result.eventId = toNumberValue(dto.eventId);
  result.updatedAt = toNumberValue(dto.updatedAt);
  result.lastCheckedAt = toNumberValue(dto.lastCheckedAt);
  result.lastAlertAt = toNumberValue(dto.lastAlertAt);
  return result;
}
