import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { SnapshotDto } from '../model/Models';

export interface SyncCallbacks {
  onSnapshot: (dto: SnapshotDto) => void;
  onState: (state: string) => void;
  onUnauthorized: () => void;
}

class StreamBuffer {
  text: string = '';
  gotSnapshot: boolean = false;
}

/**
 * Server-Sent Events over HarmonyOS NetworkKit's streaming HTTP API.
 * The server sends a full snapshot on connect and on every material change;
 * heartbeats arrive as SSE comments and keep the reverse proxy connection warm.
 */
export class RealtimeSync {
  private baseUrl: string;
  private token: string = '';
  private callbacks: SyncCallbacks | null = null;
  private generation: number = 0;
  private stopped: boolean = true;
  private retry: number = 0;
  private reconnectTimer: number = -1;
  private request: http.HttpRequest | null = null;

  constructor(baseUrl: string) {
    this.baseUrl = baseUrl;
  }

  start(token: string, callbacks: SyncCallbacks): void {
    this.stop();
    this.token = token;
    this.callbacks = callbacks;
    this.stopped = false;
    this.retry = 0;
    this.generation++;
    const generation = this.generation;
    this.open(generation);
  }

  stop(): void {
    this.stopped = true;
    this.generation++;
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
    if (this.request !== null) {
      try {
        this.request.destroy();
      } catch (error) {
        // The request may already be closing.
      }
      this.request = null;
    }
  }

  private scheduleReconnect(generation: number): void {
    const callbacks = this.callbacks;
    if (this.stopped || generation !== this.generation || callbacks === null) {
      return;
    }
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
    }
    const exponent = Math.max(0, Math.min(this.retry - 1, 4));
    const delay = Math.min(15000, 800 * Math.pow(2, exponent));
    callbacks.onState('reconnecting');
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      if (!this.stopped && generation === this.generation) {
        this.open(generation);
      }
    }, delay);
  }

  private async open(generation: number): Promise<void> {
    const callbacks = this.callbacks;
    if (this.stopped || generation !== this.generation || callbacks === null) {
      return;
    }
    callbacks.onState(this.retry === 0 ? 'connecting' : 'reconnecting');
    const request = http.createHttp();
    this.request = request;
    const buffer = new StreamBuffer();
    const decoder = util.TextDecoder.create('utf-8');
    request.on('dataReceive', (data: ArrayBuffer) => {
      if (generation !== this.generation) {
        return;
      }
      try {
        buffer.text += decoder.decodeWithStream(new Uint8Array(data), { stream: true });
        this.consumeBlocks(buffer, callbacks, generation);
      } catch (error) {
        // A malformed chunk is ignored; the next snapshot replaces local state.
      }
    });
    const headers: Record<string, string> = {};
    headers['Accept'] = 'text/event-stream';
    headers['Cache-Control'] = 'no-cache';
    headers['Authorization'] = 'Bearer ' + this.token;
    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: headers,
      connectTimeout: 10000,
      readTimeout: 0,
      usingCache: false
    };
    try {
      const status = await request.requestInStream(this.baseUrl + '/v1/events', options);
      if (generation !== this.generation || this.stopped) {
        return;
      }
      if (status === 401 || status === 403) {
        this.stopped = true;
        callbacks.onUnauthorized();
        return;
      }
      this.retry = Math.min(this.retry + 1, 5);
      this.scheduleReconnect(generation);
    } catch (error) {
      if (generation !== this.generation || this.stopped) {
        return;
      }
      this.retry = Math.min(this.retry + 1, 5);
      this.scheduleReconnect(generation);
    } finally {
      if (this.request === request) {
        this.request = null;
      }
      try {
        request.off('dataReceive');
        request.destroy();
      } catch (error) {
        // Already released by stop().
      }
    }
  }

  private consumeBlocks(buffer: StreamBuffer, callbacks: SyncCallbacks, generation: number): void {
    let boundary = buffer.text.indexOf('\n\n');
    while (boundary >= 0) {
      const block = buffer.text.substring(0, boundary);
      buffer.text = buffer.text.substring(boundary + 2);
      let eventName = 'message';
      let data = '';
      const lines = block.split('\n');
      for (const rawLine of lines) {
        let line = rawLine;
        if (line.endsWith('\r')) {
          line = line.substring(0, line.length - 1);
        }
        if (line.startsWith('event:')) {
          eventName = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          let part = line.substring(5);
          if (part.startsWith(' ')) {
            part = part.substring(1);
          }
          data += (data.length > 0 ? '\n' : '') + part;
        }
      }
      if (eventName === 'snapshot' && data.length > 0 && generation === this.generation) {
        try {
          const dto = JSON.parse(data) as SnapshotDto;
          buffer.gotSnapshot = true;
          this.retry = 0;
          callbacks.onState('online');
          callbacks.onSnapshot(dto);
        } catch (error) {
          // Keep waiting for a complete, parseable snapshot.
        }
      }
      boundary = buffer.text.indexOf('\n\n');
    }
  }
}
