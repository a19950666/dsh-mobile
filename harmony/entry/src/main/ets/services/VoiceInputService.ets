import { audio } from '@kit.AudioKit';
import { speechRecognizer } from '@kit.CoreSpeechKit';

export interface VoiceInputCallbacks {
  onTranscript: (text: string, isFinal: boolean) => void;
  onComplete: (text: string) => void;
  onError: (message: string) => void;
  onLevel: (level: number) => void;
}

/**
 * Press-and-hold Mandarin dictation using HarmonyOS CoreSpeechKit (offline
 * zh-CN) with a 16 kHz mono PCM capturer. Audio stays on the device and only
 * the recognized text is returned for the user to send to DSH.
 */
export class VoiceInputService {
  private callbacks: VoiceInputCallbacks;
  private engine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private capturer: audio.AudioCapturer | null = null;
  private active: boolean = false;
  private stopping: boolean = false;
  private sessionId: string = '';
  private latestText: string = '';

  constructor(callbacks: VoiceInputCallbacks) {
    this.callbacks = callbacks;
  }

  isActive(): boolean {
    return this.active;
  }

  private async ensureEngine(): Promise<speechRecognizer.SpeechRecognitionEngine> {
    if (this.engine !== null) return this.engine;
    const engine = await speechRecognizer.createEngine({
      language: 'zh-CN',
      online: 1,
      extraParams: { 'locate': 'CN', 'recognizerMode': 'short' }
    });
    engine.setListener({
      onStart: (sessionId: string, eventMessage: string) => {
        if (this.active && sessionId === this.sessionId) this.callbacks.onLevel(0.05);
      },
      onEvent: (sessionId: string, eventCode: number, eventMessage: string) => {
        if (this.active && sessionId === this.sessionId) this.callbacks.onLevel(eventCode === 1 ? 0.65 : 0.1);
      },
      onResult: (sessionId: string, result: speechRecognizer.SpeechRecognitionResult) => {
        if (!this.active || sessionId !== this.sessionId) return;
        const text = typeof result.result === 'string' ? result.result.trim() : '';
        if (text.length === 0) return;
        this.latestText = text;
        this.callbacks.onTranscript(text, result.isFinal === true);
      },
      onComplete: (sessionId: string, eventMessage: string) => {
        if (sessionId !== this.sessionId) return;
        const wasStopping = this.stopping;
        this.active = false;
        this.stopping = false;
        if (wasStopping) this.callbacks.onComplete(this.latestText);
      },
      onError: (sessionId: string, errorCode: number, errorMessage: string) => {
        if (sessionId !== this.sessionId) return;
        this.active = false;
        this.stopping = false;
        this.callbacks.onError('语音识别失败（' + errorCode.toString() + '），请重试或直接用键盘输入。');
      }
    });
    this.engine = engine;
    return engine;
  }

  async start(): Promise<void> {
    if (this.active) return;
    this.sessionId = 'dshvoice' + Date.now().toString();
    this.latestText = '';
    this.stopping = false;
    const engine = await this.ensureEngine();
    const capturer = await audio.createAudioCapturer({
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      }
    });
    this.capturer = capturer;
    this.active = true;
    capturer.on('readData', (buffer: ArrayBuffer) => {
      if (!this.active || this.stopping || buffer.byteLength === 0) return;
      try {
        engine.writeAudio(this.sessionId, new Uint8Array(buffer));
      } catch (error) {
        // The engine reports terminal errors through its listener.
      }
    });
    engine.startListening({
      sessionId: this.sessionId,
      audioInfo: { audioType: 'pcm', sampleRate: 16000, soundChannel: 1, sampleBit: 16 },
      extraParams: { 'online': 1 }
    });
    try {
      await capturer.start();
    } catch (error) {
      this.active = false;
      try {
        engine.cancel(this.sessionId);
      } catch (cancelError) {
        // Nothing else to release after a failed capture start.
      }
      throw error as Error;
    }
  }

  async stop(): Promise<void> {
    if (!this.active || this.stopping) return;
    this.stopping = true;
    const capturer = this.capturer;
    this.capturer = null;
    if (capturer !== null) {
      try {
        capturer.off('readData');
        await capturer.stop();
        await capturer.release();
      } catch (error) {
        // Finish recognition even if the recorder was already stopped by the OS.
      }
    }
    if (this.engine !== null && this.active) {
      try {
        this.engine.finish(this.sessionId);
      } catch (error) {
        this.active = false;
        this.callbacks.onError('语音识别未能结束，请重试。');
      }
    }
  }

  async cancel(): Promise<void> {
    if (!this.active && this.capturer === null) return;
    this.active = false;
    this.stopping = false;
    if (this.engine !== null && this.sessionId.length > 0) {
      try {
        this.engine.cancel(this.sessionId);
      } catch (error) {
        // A cancelled session may already have completed.
      }
    }
    const capturer = this.capturer;
    this.capturer = null;
    if (capturer !== null) {
      try {
        capturer.off('readData');
        await capturer.stop();
        await capturer.release();
      } catch (error) {
        // The recorder is already released.
      }
    }
  }
}
