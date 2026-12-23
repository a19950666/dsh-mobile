import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import {
  AccountBalanceDto,
  BalanceAlertDto,
  ConversationDto,
  CreateTaskDto,
  DecisionDto,
  DeliverablesDto,
  PairDto,
  RuntimeControlsDto,
  RuntimeUpdateDto,
  SendMessageDto,
  SnapshotDto
} from '../model/Models';

interface PairRequest {
  code: string;
  deviceName: string;
  platform: string;
  appVersion: string;
}

interface DecisionRequest {
  decision: string;
}

export interface ImageUploadPart {
  mediaType: string;
  data: string;
  name: string;
}

export interface ImagePolicyDto {
  maxImageBytes?: number;
  maxImagesPerMessage?: number;
  maxMessageImageBytes?: number;
  maxImagePixels?: number;
  maxImageDimension?: number;
  mediaTypes?: string[];
}

interface SendMessageRequest {
  text: string;
  mode: string;
  clientRequestId: string;
  images?: ImageUploadPart[];
}

interface CreateTaskRequest {
  text: string;
  clientRequestId: string;
  workspaceId?: string;
}

interface EmptyRequest {
}

interface RuntimePresetRequest {
  preset: string;
}

interface RuntimeModelRequest {
  provider: string;
  model: string;
  reasoningEffort?: string;
}

interface RuntimeBridgeRequest {
  enabled: boolean;
}

interface RuntimeModeRequest {
  mode: string;
}

interface RawResponse {
  status: number;
  text: string;
}

export class ApiException extends Error {
  status: number;
  code: string;

  constructor(status: number, code: string, message: string) {
    super(message);
    this.name = 'ApiException';
    this.status = status;
    this.code = code;
  }
}

export function normalizeServerUrl(input: string): string {
  let value = input.trim();
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  return value;
}

export function validateServerUrl(input: string): string {
  const value = normalizeServerUrl(input);
  if (value.length === 0) {
    return '请填写电脑端映射到公网的服务器地址';
  }
  if (value.length > 500 || value.includes(' ') || value.includes('?') || value.includes('#')) {
    return '服务器地址格式不正确';
  }
  const isHttps = value.startsWith('https://');
  const isLocalHttp = value.startsWith('http://127.0.0.1') ||
    value.startsWith('http://localhost') ||
    value.startsWith('http://10.0.2.2') ||
    value.startsWith('http://[::1]');
  if (!isHttps && !isLocalHttp) {
    return '公网地址必须使用 https://；手机令牌不能通过明文 HTTP 发送';
  }
  const prefixLength = isHttps ? 8 : value.indexOf('://') + 3;
  const hostAndPath = value.substring(prefixLength);
  if (hostAndPath.length < 3 || hostAndPath.startsWith('/') || hostAndPath.includes('@')) {
    return '服务器地址格式不正确';
  }
  return '';
}

export function describeApiError(error: Error, pairingMode: boolean = false): string {
  if (error instanceof ApiException) {
    if (error.status === 401) {
      return pairingMode
        ? '配对码无效或已过期，请在电脑端重新生成。'
        : '手机凭据已失效，请重新配对。';
    }
    if (error.status === 409) {
      return '这条请求已在电脑端处理或已超时，列表将自动刷新。';
    }
    if (error.status === 429) {
      return '尝试过于频繁，请稍后再试。';
    }
    return error.message;
  }
  const message = error.message;
  return message.length > 0 ? message : '发生未知错误，请稍后重试。';
}

export class ApiClient {
  private baseUrl: string;

  constructor(baseUrl: string) {
    this.baseUrl = normalizeServerUrl(baseUrl);
  }

  async pair(code: string, deviceName: string): Promise<PairDto> {
    const payload: PairRequest = {
      code: code,
      deviceName: deviceName,
      platform: 'HarmonyOS NEXT',
      appVersion: '1.15.1'
    };
    const raw = await this.requestText(http.RequestMethod.POST, '/v1/pair', '', JSON.stringify(payload));
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as PairDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的配对结果。');
    }
  }

  async getSnapshot(token: string): Promise<SnapshotDto> {
    const raw = await this.requestText(http.RequestMethod.GET, '/v1/snapshot', token, '');
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as SnapshotDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的任务数据。');
    }
  }

  async decide(token: string, approvalId: string, decision: string): Promise<DecisionDto> {
    const payload: DecisionRequest = { decision: decision };
    const path = '/v1/approvals/' + encodeURIComponent(approvalId) + '/decision';
    const raw = await this.requestText(http.RequestMethod.POST, path, token, JSON.stringify(payload));
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as DecisionDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的确认结果。');
    }
  }

  async getConversation(token: string, sessionId: string, limit: number, beforeSeq: number): Promise<ConversationDto> {
    let path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/conversation?limit=' + limit.toString();
    if (beforeSeq > 0) {
      path += '&beforeSeq=' + beforeSeq.toString();
    }
    const raw = await this.requestText(http.RequestMethod.GET, path, token, '');
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as ConversationDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的对话数据。');
    }
  }

  async getRuntimeControls(token: string, sessionId: string): Promise<RuntimeControlsDto> {
    const path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/runtime/options';
    const raw = await this.requestText(http.RequestMethod.GET, path, token, '');
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as RuntimeControlsDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的运行时选项。');
    }
  }

  async setRuntimePermission(token: string, sessionId: string, preset: string): Promise<RuntimeUpdateDto> {
    const payload: RuntimePresetRequest = { preset: preset };
    const path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/runtime/permission';
    const raw = await this.requestText(http.RequestMethod.POST, path, token, JSON.stringify(payload), 30000);
    this.throwIfError(raw);
    return this.parseRuntimeUpdate(raw.text);
  }

  async setRuntimeModel(token: string, sessionId: string, provider: string, model: string,
    reasoningEffort: string): Promise<RuntimeUpdateDto> {
    const payload: RuntimeModelRequest = { provider: provider, model: model };
    if (reasoningEffort.length > 0) payload.reasoningEffort = reasoningEffort;
    const path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/runtime/model';
    const raw = await this.requestText(http.RequestMethod.POST, path, token, JSON.stringify(payload), 45000);
    this.throwIfError(raw);
    return this.parseRuntimeUpdate(raw.text);
  }

  async setCraftBridge(token: string, enabled: boolean): Promise<RuntimeUpdateDto> {
    const payload: RuntimeBridgeRequest = { enabled: enabled };
    const raw = await this.requestText(http.RequestMethod.POST, '/v1/craft/bridge', token, JSON.stringify(payload), 40000);
    this.throwIfError(raw);
    return this.parseRuntimeUpdate(raw.text);
  }

  async setCraftMode(token: string, mode: string): Promise<RuntimeUpdateDto> {
    const payload: RuntimeModeRequest = { mode: mode };
    const raw = await this.requestText(http.RequestMethod.POST, '/v1/craft/mode', token, JSON.stringify(payload), 45000);
    this.throwIfError(raw);
    return this.parseRuntimeUpdate(raw.text);
  }

  private parseRuntimeUpdate(text: string): RuntimeUpdateDto {
    try {
      return JSON.parse(text) as RuntimeUpdateDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的修改结果。');
    }
  }

  async sendMessage(token: string, sessionId: string, text: string, mode: string,
    clientRequestId: string, images: ImageUploadPart[] = []): Promise<SendMessageDto> {
    const payload: SendMessageRequest = {
      text: text,
      mode: mode,
      clientRequestId: clientRequestId
    };
    if (images.length > 0) payload.images = images;
    const path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/messages';
    const raw = await this.requestText(http.RequestMethod.POST, path, token, JSON.stringify(payload), 60000);
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as SendMessageDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的发送结果。');
    }
  }

  async getDeliverables(token: string, sessionId: string): Promise<DeliverablesDto> {
    const path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/deliverables';
    const raw = await this.requestText(http.RequestMethod.GET, path, token, '');
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as DeliverablesDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的成果文件列表。');
    }
  }

  async getSessionFiles(token: string, sessionId: string): Promise<DeliverablesDto> {
    const path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/files';
    const raw = await this.requestText(http.RequestMethod.GET, path, token, '');
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as DeliverablesDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的文件列表。');
    }
  }

  async getAccountBalance(token: string): Promise<AccountBalanceDto> {
    const raw = await this.requestText(http.RequestMethod.GET, '/v1/account/balance', token, '');
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as AccountBalanceDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的账户余额。');
    }
  }

  async getImagePolicy(token: string): Promise<ImagePolicyDto> {
    const raw = await this.requestText(http.RequestMethod.GET, '/v1/image-policy', token, '');
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as ImagePolicyDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的图片策略。');
    }
  }

  async updateBalanceAlertSettings(token: string, enabled: boolean, thresholdCny: number): Promise<BalanceAlertDto> {
    const payload: string = JSON.stringify({ enabled: enabled, thresholdCny: thresholdCny });
    const raw = await this.requestText(http.RequestMethod.POST, '/v1/balance-alert/settings', token, payload);
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as BalanceAlertDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的低余额提醒设置。');
    }
  }

  async downloadAttachment(token: string, sessionId: string, attachmentId: string): Promise<ArrayBuffer> {
    const path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/attachments/' + encodeURIComponent(attachmentId);
    const headers: Record<string, string> = {};
    headers['Accept'] = 'image/*';
    headers['Cache-Control'] = 'no-store';
    headers['Authorization'] = 'Bearer ' + token;
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      connectTimeout: 8000,
      readTimeout: 30000,
      usingCache: false,
      expectDataType: http.HttpDataType.ARRAY_BUFFER
    };
    const request = http.createHttp();
    let response: http.HttpResponse;
    try {
      response = await request.request(this.baseUrl + path, options);
    } catch (error) {
      throw new ApiException(0, 'network_error', '无法读取对话图片，请检查网络。');
    } finally {
      request.destroy();
    }
    const status = response.responseCode as number;
    if (status < 200 || status >= 300 || !(response.result instanceof ArrayBuffer)) {
      throw new ApiException(status, status === 404 ? 'attachment_not_found' : 'attachment_read_failed', '该图片暂时无法读取。');
    }
    return response.result;
  }

  async downloadDeliverable(token: string, sessionId: string, seq: number, index: number,
    source: string = 'presented'): Promise<ArrayBuffer> {
    const safeSource = source === 'changed' ? 'changed' : 'presented';
    const path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/files/' + safeSource + '/' +
      seq.toString() + '/' + index.toString();
    const headers: Record<string, string> = {};
    headers['Accept'] = 'application/octet-stream';
    headers['Cache-Control'] = 'no-store';
    headers['Authorization'] = 'Bearer ' + token;
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      connectTimeout: 8000,
      // A transfer has no total-size or fixed-duration cap; the connection still has its own timeout.
      readTimeout: 0,
      usingCache: false,
      expectDataType: http.HttpDataType.ARRAY_BUFFER
    };
    const request = http.createHttp();
    let response: http.HttpResponse;
    try {
      response = await request.request(this.baseUrl + path, options);
    } catch (error) {
      throw new ApiException(0, 'network_error', '无法下载成果文件，请检查 HTTPS 映射、网络与服务器地址。');
    } finally {
      request.destroy();
    }
    const status = response.responseCode as number;
    if (status < 200 || status >= 300) {
      let code = 'deliverable_read_failed';
      let serverMessage = '';
      if (response.result instanceof ArrayBuffer) {
        try {
          const bytes = new Uint8Array(response.result);
          let decoder = util.TextDecoder.create('utf-8');
          const parsed = JSON.parse(decoder.decodeWithStream(bytes, { stream: false })) as ApiErrorShape;
          if (typeof parsed.code === 'string') {
            code = parsed.code;
          }
          if (typeof parsed.message === 'string') {
            serverMessage = parsed.message;
          }
        } catch (error) {
          // Use the status-only message below.
        }
      }
      let message = serverMessage.length > 0 ? serverMessage : '下载成果文件时电脑端返回了错误。';
      if (status === 401) {
        code = 'unauthorized';
        message = '手机凭据已失效，请重新配对。';
      } else if (status === 404) {
        message = '成果文件已不存在，请刷新列表后重试。';
      } else if (status === 504) {
        message = '电脑端读取文件超时，请稍后重试。';
      } else if (status >= 500 && status !== 502) {
        message = '电脑端暂时无法读取这个成果文件。';
      }
      throw new ApiException(status, code, message);
    }
    if (!(response.result instanceof ArrayBuffer)) {
      throw new ApiException(502, 'bad_download', '电脑端没有返回可保存的文件内容。');
    }
    return response.result;
  }

  /**
   * Stream a deliverable straight to a cache file. Regular buffered HTTP
   * responses are capped by HarmonyOS (5/50MB depending on API), so large
   * transfers must use requestInStream and never hold the whole file in RAM.
   */
  async downloadDeliverableToFile(token: string, sessionId: string, seq: number, index: number,
    source: string, filePath: string): Promise<number> {
    const safeSource = source === 'changed' ? 'changed' : 'presented';
    const path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/files/' + safeSource + '/' +
      seq.toString() + '/' + index.toString();
    const headers: Record<string, string> = {};
    headers['Accept'] = 'application/octet-stream';
    headers['Cache-Control'] = 'no-store';
    headers['Authorization'] = 'Bearer ' + token;
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      connectTimeout: 8000,
      readTimeout: 0,
      usingCache: false
    };
    const file = fileIo.openSync(filePath,
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    const fd = file.fd;
    let written = 0;
    let writeFailure = '';
    const onData = (data: ArrayBuffer): void => {
      if (writeFailure.length > 0) return;
      try {
        let offset = 0;
        while (offset < data.byteLength) {
          const count = fileIo.writeSync(fd, offset === 0 ? data : data.slice(offset));
          if (count <= 0) {
            writeFailure = '手机存储写入失败，空间可能不足。';
            return;
          }
          offset += count;
          written += count;
        }
      } catch (error) {
        writeFailure = '手机存储写入失败，请检查可用空间。';
      }
    };
    const request = http.createHttp();
    let status = 0;
    let requestFailure = false;
    try {
      request.on('dataReceive', onData);
      status = await request.requestInStream(this.baseUrl + path, options);
    } catch (error) {
      requestFailure = true;
    } finally {
      request.off('dataReceive', onData);
      fileIo.closeSync(fd);
      request.destroy();
    }
    if (requestFailure) {
      throw new ApiException(0, 'network_error', '无法下载成果文件，请检查 HTTPS 映射、网络与服务器地址。');
    }
    if (status < 200 || status >= 300) {
      let code = 'deliverable_read_failed';
      let message = status === 401 ? '手机凭据已失效，请重新配对。'
        : (status === 404 ? '成果文件已不存在，请刷新列表后重试。' : '电脑端暂时无法读取这个成果文件。');
      if (status !== 401) {
        try {
          const raw = fileIo.readTextSync(filePath, { encoding: 'utf-8' });
          const parsed = JSON.parse(raw) as ApiErrorShape;
          if (typeof parsed.code === 'string') code = parsed.code;
          if (typeof parsed.message === 'string' && parsed.message.length > 0) message = parsed.message;
        } catch (error) {
          // Keep the status-derived fallback message.
        }
      }
      throw new ApiException(status, code, message);
    }
    if (writeFailure.length > 0) throw new ApiException(507, 'download_write_failed', writeFailure);
    return written;
  }

  async createTask(token: string, workspaceId: string, text: string, clientRequestId: string): Promise<CreateTaskDto> {
    const payload: CreateTaskRequest = {
      text: text,
      clientRequestId: clientRequestId
    };
    if (workspaceId.length > 0) {
      payload.workspaceId = workspaceId;
    }
    const raw = await this.requestText(http.RequestMethod.POST, '/v1/tasks', token, JSON.stringify(payload));
    this.throwIfError(raw);
    try {
      return JSON.parse(raw.text) as CreateTaskDto;
    } catch (error) {
      throw new ApiException(502, 'bad_response', '电脑端返回了无法识别的新建任务结果。');
    }
  }

  async cancelTask(token: string, sessionId: string): Promise<void> {
    const payload: EmptyRequest = {};
    const path = '/v1/sessions/' + encodeURIComponent(sessionId) + '/cancel';
    const raw = await this.requestText(http.RequestMethod.POST, path, token, JSON.stringify(payload));
    this.throwIfError(raw);
  }

  async unpair(token: string): Promise<void> {
    const payload: EmptyRequest = {};
    const raw = await this.requestText(http.RequestMethod.POST, '/v1/unpair', token, JSON.stringify(payload));
    if (raw.status === 401) {
      return;
    }
    this.throwIfError(raw);
  }

  private throwIfError(raw: RawResponse): void {
    if (raw.status >= 200 && raw.status < 300) {
      return;
    }
    let code = 'http_error';
    let message = '电脑端暂时无法完成请求（HTTP ' + raw.status.toString() + '）。';
    try {
      const parsed = JSON.parse(raw.text) as ApiErrorShape;
      if (typeof parsed.code === 'string') {
        code = parsed.code;
      }
      if (typeof parsed.message === 'string' && parsed.message.length > 0) {
        message = parsed.message;
      }
    } catch (error) {
      // Keep the status-based generic message when the proxy returned HTML.
    }
    if (raw.status === 403) {
      message = '服务器要求 HTTPS 或拒绝了该请求，请检查反向代理配置。';
    } else if (raw.status === 404 && code !== 'session_not_found') {
      message = '没有找到手机桥接接口，请检查服务器地址是否包含正确的路径前缀。';
    } else if (raw.status >= 500) {
      message = '电脑端暂时出错，请查看 DSH 日志后重试。';
    }
    throw new ApiException(raw.status, code, message);
  }

  private async requestText(method: http.RequestMethod, path: string, token: string, body: string,
    timeoutMs: number = 20000): Promise<RawResponse> {
    const headers: Record<string, string> = {};
    headers['Accept'] = 'application/json';
    headers['Cache-Control'] = 'no-store';
    if (token.length > 0) {
      headers['Authorization'] = 'Bearer ' + token;
    }
    if (method === http.RequestMethod.POST) {
      headers['Content-Type'] = 'application/json';
    }
    const options: http.HttpRequestOptions = {
      method: method,
      header: headers,
      connectTimeout: 8000,
      readTimeout: timeoutMs,
      usingCache: false,
      expectDataType: http.HttpDataType.STRING
    };
    if (method === http.RequestMethod.POST) {
      options.extraData = body;
    }
    const request = http.createHttp();
    try {
      const response = await request.request(this.baseUrl + path, options);
      let text = '';
      if (typeof response.result === 'string') {
        text = response.result;
      } else if (response.result instanceof ArrayBuffer) {
        const bytes = new Uint8Array(response.result);
        let decoder = util.TextDecoder.create('utf-8');
        text = decoder.decodeWithStream(bytes, { stream: false });
      } else {
        text = JSON.stringify(response.result);
      }
      return { status: response.responseCode as number, text: text };
    } catch (error) {
      throw new ApiException(0, 'network_error', '无法连接电脑端，请检查 HTTPS 映射、网络与服务器地址。');
    } finally {
      request.destroy();
    }
  }
}

interface ApiErrorShape {
  error?: string;
  code?: string;
  message?: string;
}
