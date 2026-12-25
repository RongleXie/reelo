import { media } from '@kit.MediaKit';
import { url } from '@kit.ArkTS';
import { systemDateTime } from '@kit.BasicServicesKit';
import hilog from '@ohos.hilog';
import common from '@ohos.app.ability.common';
import {
  BinaryMessenger,
  EventChannel,
  EventSink,
  FlutterAssets,
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult,
  StreamHandler,
  SurfaceTextureEntry,
  TextureRegistry
} from '@ohos/flutter_ohos';

const METHOD_CHANNEL_NAME: string = 'reelo.player';
const EVENT_CHANNEL_PREFIX: string = 'reelo.player/events/';
const DEMO_ASSET_PATH: string = 'assets/demo/reelo-synthetic.mp4';

class PlayerTrace {
  private readonly prefix: string;
  private readonly startMs: number = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP);

  constructor(call: MethodCall, playerId: number, textureId: number) {
    this.prefix = 'traceId=' + Number(call.argument('traceId')) +
      ' attempt=' + Number(call.argument('attempt')) + ' episodeKey=e' + Number(call.argument('episodeNumber')) +
      ' playerId=' + playerId + ' textureId=' + textureId;
  }

  mark(phase: string): void {
    const elapsedMs = systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) - this.startMs;
    hilog.info(0x0000, 'ReeloPlayer', '%{public}s', this.prefix + ' phase=' + phase + ' elapsedMs=' + elapsedMs);
  }
}

class ReeloPlayerEventHandler implements StreamHandler {
  private sink: EventSink | null = null;
  private pendingEvents: Array<Record<string, Object>> = [];

  onListen(_args: ESObject, events: EventSink): void {
    this.sink = events;
    const pending = this.pendingEvents;
    this.pendingEvents = [];
    for (let index = 0; index < pending.length; index++) {
      events.success(pending[index]);
    }
  }

  onCancel(_args: ESObject): void {
    this.sink = null;
  }

  emit(event: Record<string, Object>): void {
    const sink = this.sink;
    if (sink !== null) {
      sink.success(event);
    } else if (this.pendingEvents.length < 16) {
      this.pendingEvents.push(event);
    }
  }

  clear(): void {
    this.sink = null;
    this.pendingEvents = [];
  }
}

class SeekRequest {
  readonly positionMs: number;
  readonly resolve: (actualMs: number) => void;
  readonly reject: (error: Error) => void;
  issued: boolean = false;
  timer: number = -1;

  constructor(positionMs: number, resolve: (actualMs: number) => void, reject: (error: Error) => void) {
    this.positionMs = positionMs;
    this.resolve = resolve;
    this.reject = reject;
  }
}

class SpeedRequest {
  readonly speed: media.PlaybackSpeed;
  readonly resolve: () => void;
  readonly reject: (error: Error) => void;
  issued: boolean = false;
  timer: number = -1;

  constructor(speed: media.PlaybackSpeed, resolve: () => void, reject: (error: Error) => void) {
    this.speed = speed;
    this.resolve = resolve;
    this.reject = reject;
  }
}

class ReeloPlayerSession {
  readonly playerId: number;
  readonly textureId: number;
  readonly surfaceEntry: SurfaceTextureEntry;
  readonly avPlayer: media.AVPlayer;
  readonly eventChannel: EventChannel;
  readonly eventHandler: ReeloPlayerEventHandler;
  trace: PlayerTrace | null = null;
  playIssued: boolean = false;
  desiredPlaying: boolean = false;
  readonly speedRequests: SpeedRequest[] = [];
  confirmedSpeed: media.PlaybackSpeed = media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
  readonly seeks: SeekRequest[] = [];
  hasFrame: boolean = false;
  assetResourcePath: string | null = null;
  positionMs: number = 0;
  durationMs: number = 0;
  status: string = 'idle';
  disposed: boolean = false;

  constructor(
    playerId: number,
    textureId: number,
    surfaceEntry: SurfaceTextureEntry,
    avPlayer: media.AVPlayer,
    eventChannel: EventChannel,
    eventHandler: ReeloPlayerEventHandler
  ) {
    this.playerId = playerId;
    this.textureId = textureId;
    this.surfaceEntry = surfaceEntry;
    this.avPlayer = avPlayer;
    this.eventChannel = eventChannel;
    this.eventHandler = eventHandler;
  }
}

export class ReeloAvPlayerPlugin implements FlutterPlugin, MethodCallHandler {
  private methodChannel: MethodChannel | null = null;
  private messenger: BinaryMessenger | null = null;
  private textureRegistry: TextureRegistry | null = null;
  private applicationContext: common.Context | null = null;
  private flutterAssets: FlutterAssets | null = null;
  private sessions: Map<number, ReeloPlayerSession> = new Map();
  // Keep the audio barrier beyond route teardown and removal from sessions.
  private stopping: Map<number, media.AVPlayer> = new Map();
  private nextPlayerId: number = 0;

  getUniqueClassName(): string {
    return 'ReeloAvPlayerPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.messenger = binding.getBinaryMessenger();
    this.textureRegistry = binding.getTextureRegistry();
    this.applicationContext = binding.getApplicationContext();
    this.flutterAssets = binding.getFlutterAssets();
    this.methodChannel = new MethodChannel(this.messenger, METHOD_CHANNEL_NAME);
    this.methodChannel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    this.methodChannel?.setMethodCallHandler(null);
    this.methodChannel = null;
    // Start all disposals before dropping the original engine's bindings.
    const playerIds = Array.from(this.sessions.keys());
    for (let index = 0; index < playerIds.length; index++) {
      this.disposeSession(playerIds[index]).catch(() => {
        hilog.warn(0x0000, 'ReeloPlayer', 'detach.cleanup.failed');
      });
    }
    this.messenger = null;
    this.textureRegistry = null;
    this.applicationContext = null;
    this.flutterAssets = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    this.dispatchAsync(call, result);
  }

  private async dispatchAsync(call: MethodCall, result: MethodResult): Promise<void> {
    try {
      switch (call.method) {
        case 'create':
          if (this.hasPendingAudio()) {
            result.error('player_stopping', 'Previous player has not stopped', null);
            return;
          }
          result.success(await this.createSession(call));
          return;
        case 'open':
          await this.openSession(call);
          result.success(null);
          return;
        case 'play':
          await this.playSession(this.readPlayerId(call));
          result.success(null);
          return;
        case 'pause':
          await this.pauseSession(this.readPlayerId(call));
          result.success(null);
          return;
        case 'seek':
          result.success(await this.seekSession(call));
          return;
        case 'setSpeed':
          await this.setSpeed(call);
          result.success(null);
          return;
        case 'dispose':
          try {
            await this.disposeSession(this.readPlayerId(call));
            result.success(null);
          } catch (_error) {
            result.error(this.hasPendingAudio() ? 'player_stopping' : 'release_failed',
              'Player cleanup failed', null);
          }
          return;
        default:
          result.notImplemented();
      }
    } catch (error) {
      result.error('player_error', String(error), null);
    }
  }

  private readPlayerId(call: MethodCall): number {
    const playerId = Number(call.argument('playerId'));
    if (!Number.isInteger(playerId) || playerId <= 0) {
      throw new Error('A valid playerId is required');
    }
    return playerId;
  }

  private requireSession(playerId: number): ReeloPlayerSession {
    const session = this.sessions.get(playerId);
    if (session === undefined || session.disposed) {
      throw new Error('Unknown or disposed Reelo player session');
    }
    if (session.status === 'error') throw new Error('Player has failed');
    return session;
  }

  private hasPendingAudio(): boolean {
    this.stopping.forEach((player: media.AVPlayer, id: number) => {
      if (player.state === 'released' || player.state === 'stopped' || player.state === 'idle') {
        this.stopping.delete(id);
      }
    });
    return this.stopping.size > 0;
  }

  private async createSession(call: MethodCall): Promise<Record<string, number>> {
    const registry = this.textureRegistry;
    const messenger = this.messenger;
    const attachment = this.methodChannel;
    if (registry === null || messenger === null || attachment === null) {
      throw new Error('ReeloAvPlayerPlugin is not attached to a FlutterEngine');
    }

    const playerId = ++this.nextPlayerId;
    const surfaceEntry = registry.registerTexture(registry.getTextureId());
    let avPlayer: media.AVPlayer | null = null;
    let eventChannel: EventChannel | null = null;
    let trace: PlayerTrace | null = null;
    try {
      if (call.args instanceof Map && Number(call.argument('traceId')) > 0) {
        trace = new PlayerTrace(call, playerId, surfaceEntry.getTextureId());
        trace.mark('texture.registered');
      }
      if (surfaceEntry.getSurfaceId() <= 0) {
        throw new Error('Reelo video surface is unavailable');
      }
      avPlayer = await media.createAVPlayer();
      if (this.methodChannel !== attachment) {
        throw new Error('FlutterEngine detached during player creation');
      }
      const eventHandler = new ReeloPlayerEventHandler();
      eventChannel = new EventChannel(
        messenger,
        EVENT_CHANNEL_PREFIX + String(playerId)
      );
      eventChannel.setStreamHandler(eventHandler);
      const session = new ReeloPlayerSession(
        playerId,
        surfaceEntry.getTextureId(),
        surfaceEntry,
        avPlayer,
        eventChannel,
        eventHandler
      );
      session.trace = trace;
      trace?.mark('created');
      this.wirePlayerEvents(session);
      this.sessions.set(playerId, session);
      return { 'playerId': playerId, 'textureId': session.textureId };
    } catch (error) {
      try {
        eventChannel?.setStreamHandler(null);
      } finally {
        try {
          if (avPlayer !== null) {
            await avPlayer.release();
            trace?.mark('create.cleanup.released');
          }
        } catch (_error) {
          hilog.warn(0x0000, 'ReeloPlayer', 'create.cleanup.failed');
        } finally {
          registry.unregisterTexture(surfaceEntry.getTextureId());
          trace?.mark('texture.unregistered');
        }
      }
      throw new Error(String(error));
    }
  }

  private async openSession(call: MethodCall): Promise<void> {
    const session = this.requireSession(this.readPlayerId(call));
    const source = String(call.argument('source') ?? '');
    const isRemote = call.argument('isRemote') === true;
    const rawHeaders: Object | null = call.argument('headers') as Object | null;
    const headers: Record<string, string> = {};
    if (rawHeaders instanceof Map) {
      (rawHeaders as Map<string, Object>).forEach((value: Object, key: string) => {
        if (typeof key === 'string' && typeof value === 'string') {
          headers[key] = value;
        }
      });
    }
    if (isRemote) {
      const uri = new url.URL(source);
      const host = uri.hostname.toLowerCase();
      const allowed = ['qznovelvod.com', 'fqnovelvod.com', 'douyinvod.com'];
      if (uri.protocol !== 'https:' ||
        !allowed.some((domain: string) => host === domain || host.endsWith('.' + domain))) {
        throw new Error('The requested remote media host is unsupported');
      }
      session.status = 'preparing';
      const mediaSource = media.createMediaSourceWithUrl(source, headers);
      await session.avPlayer.setMediaSource(mediaSource);
      this.emit(session);
      return;
    }
    const assetPath = source;
    if (assetPath !== DEMO_ASSET_PATH) {
      throw new Error('The requested offline media asset is not in the demo catalog');
    }
    const context = this.applicationContext;
    const flutterAssets = this.flutterAssets;
    if (context === null || flutterAssets === null) {
      throw new Error('Reelo media resources are unavailable');
    }

    const resourcePath = flutterAssets.getAssetFilePathByName(assetPath);
    const descriptor = await context.resourceManager.getRawFd(resourcePath);
    if (session.disposed) {
      await context.resourceManager.closeRawFd(resourcePath);
      throw new Error('Player disposed while opening a resource');
    }
    session.assetResourcePath = resourcePath;
    session.status = 'preparing';
    session.avPlayer.fdSrc = descriptor;
    this.emit(session);
  }

  private wirePlayerEvents(session: ReeloPlayerSession): void {
    const player = session.avPlayer;
    player.on('stateChange', async (state: string, _reason: media.StateChangeReason) => {
      if (session.disposed || session.status === 'error') return;
      if (state === 'initialized') {
        try {
          player.surfaceId = String(session.surfaceEntry.getSurfaceId());
          session.status = 'preparing';
          this.emit(session);
          await player.prepare();
        } catch (error) {
          this.emitError(session, error);
        }
        return;
      }
      if (state === 'prepared') {
        session.trace?.mark('prepared');
        try {
          session.durationMs = Math.max(0, Math.trunc(player.duration));
          session.positionMs = Math.max(0, Math.trunc(player.currentTime));
          session.status = 'ready';
          this.issueSeek(session);
          this.emit(session);
          this.applyNextSpeed(session);
          if (session.desiredPlaying && session.status === 'ready') {
            await this.playSession(session.playerId);
          }
        } catch (error) {
          this.emitError(session, error);
        }
        return;
      }
      if (state === 'playing') {
        if (!session.desiredPlaying) {
          try {
            await player.pause();
          } catch (error) {
            this.emitError(session, error);
          }
          return;
        }
        session.status = 'playing';
        session.trace?.mark('playing');
      } else if (state === 'paused') {
        session.status = 'paused';
      } else if (state === 'completed') {
        session.status = 'completed';
        session.positionMs = session.durationMs;
      } else if (state === 'stopped' || state === 'idle') {
        session.status = 'ready';
      } else if (state === 'error') {
        this.emitError(session, new Error('AVPlayer entered the error state'));
        return;
      } else {
        return;
      }
      this.emit(session);
    });

    player.on('speedDone', (speed: number) => {
      const request = session.speedRequests[0];
      if (session.disposed || !request?.issued || request.speed !== speed) return;
      clearTimeout(request.timer);
      session.speedRequests.shift();
      session.confirmedSpeed = request.speed;
      request.resolve();
      this.applyNextSpeed(session);
    });

    player.on('startRenderFrame', () => {
      if (session.disposed || session.status === 'error' || session.hasFrame) return;
      session.hasFrame = true;
      session.trace?.mark('startRenderFrame');
      this.emit(session);
    });

    player.on('seekDone', (_requestedMs: number) => {
      const request = session.seeks[0];
      if (session.disposed || !request?.issued) return;
      try {
        // The callback argument is the requested point. Read the actual frame.
        const actual = Math.trunc(player.currentTime);
        if (!Number.isFinite(actual) || actual < 0) {
          throw new Error('AVPlayer returned an invalid seek position');
        }
        clearTimeout(request.timer);
        session.seeks.shift();
        session.positionMs = actual;
        if (session.status === 'completed' && actual < session.durationMs) session.status = 'paused';
        request.resolve(actual);
        this.emit(session);
        this.issueSeek(session);
      } catch (error) {
        this.emitError(session, error);
      }
    });

    player.on('timeUpdate', (positionMs: number) => {
      if (session.disposed || session.seeks.length > 0 || session.status === 'error') return;
      session.positionMs = Math.max(0, Math.trunc(positionMs));
      if (player.duration > 0) {
        session.durationMs = Math.max(0, Math.trunc(player.duration));
      }
      this.emit(session);
    });

    player.on('durationUpdate', (durationMs: number) => {
      if (session.disposed || durationMs <= 0) return;
      session.durationMs = Math.max(0, Math.trunc(durationMs));
      this.emit(session);
    });

    player.on('error', (error: Error) => {
      this.emitError(session, error);
    });
  }

  private emit(session: ReeloPlayerSession, message?: string): void {
    if (session.disposed) return;
    const event: Record<string, Object> = {
      'status': session.status,
      'positionMs': session.positionMs,
      'hasFrame': session.hasFrame,
      'durationMs': session.durationMs
    };
    if (message !== undefined) {
      event['message'] = message;
    }
    session.eventHandler.emit(event);
  }

  private emitError(session: ReeloPlayerSession, error: Error): void {
    if (session.disposed || session.status === 'error') return;
    session.status = 'error';
    this.cancelSeeks(session, error);
    this.cancelSpeedRequests(session, error);
    this.emit(session, error.message);
  }

  private setSpeed(call: MethodCall): Promise<void> {
    const session = this.requireSession(this.readPlayerId(call));
    let speed: media.PlaybackSpeed;
    switch (Number(call.argument('speed'))) {
      case 0.75:
        speed = media.PlaybackSpeed.SPEED_FORWARD_0_75_X;
        break;
      case 1:
        speed = media.PlaybackSpeed.SPEED_FORWARD_1_00_X;
        break;
      case 1.25:
        speed = media.PlaybackSpeed.SPEED_FORWARD_1_25_X;
        break;
      case 1.5:
        speed = media.PlaybackSpeed.SPEED_FORWARD_1_50_X;
        break;
      case 1.75:
        speed = media.PlaybackSpeed.SPEED_FORWARD_1_75_X;
        break;
      case 2:
        speed = media.PlaybackSpeed.SPEED_FORWARD_2_00_X;
        break;
      default:
        throw new Error('Unsupported playback speed');
    }
    return new Promise<void>((resolve, reject) => {
      session.speedRequests.push(new SpeedRequest(speed, resolve, reject));
      this.applyNextSpeed(session);
    });
  }

  private applyNextSpeed(session: ReeloPlayerSession): void {
    while (session.speedRequests.length > 0) {
      const request = session.speedRequests[0];
      if (request.issued) return;
      if (request.speed === session.confirmedSpeed) {
        session.speedRequests.shift();
        request.resolve();
        continue;
      }
      const state = session.avPlayer.state;
      const ready = state === 'prepared' || state === 'playing' || state === 'paused' || state === 'completed';
      if (!ready && request.timer >= 0) return;
      if (request.timer >= 0) clearTimeout(request.timer);
      // speedDone has no request ID. After a timeout only a new session can
      // safely distinguish another attempt from a late acknowledgement.
      request.timer = setTimeout(() => {
        if (session.speedRequests[0] === request && request.issued === ready) {
          this.emitError(session, new Error('Playback speed confirmation timed out'));
        }
      }, ready ? 5000 : 30000);
      if (!ready) return;
      request.issued = true;
      try {
        session.avPlayer.setSpeed(request.speed);
      } catch (error) {
        this.emitError(session, error);
      }
      return;
    }
  }

  private cancelSpeedRequests(session: ReeloPlayerSession, error: Error): void {
    session.speedRequests.forEach((request: SpeedRequest) => {
      if (request.timer >= 0) clearTimeout(request.timer);
      request.reject(error);
    });
    session.speedRequests.length = 0;
  }

  private async playSession(playerId: number): Promise<void> {
    const session = this.requireSession(playerId);
    if (this.hasPendingAudio() || Array.from(this.sessions.values()).some((other: ReeloPlayerSession) =>
      other !== session && (other.desiredPlaying || other.avPlayer.state === 'playing'))) {
      throw new Error('Previous player has not stopped');
    }
    session.desiredPlaying = true;
    if (session.avPlayer.state === 'prepared' ||
      session.avPlayer.state === 'paused' ||
      session.avPlayer.state === 'completed') {
      session.playIssued = true;
      await session.avPlayer.play();
    }
  }

  private async pauseSession(playerId: number): Promise<void> {
    const session = this.requireSession(playerId);
    session.desiredPlaying = false;
    if (session.avPlayer.state === 'playing') {
      await session.avPlayer.pause();
    } else {
      session.status = 'paused';
      this.emit(session);
    }
  }

  private seekSession(call: MethodCall): Promise<number> {
    const session = this.requireSession(this.readPlayerId(call));
    const positionMs = Math.trunc(Number(call.argument('positionMs')));
    if (session.status === 'error' || !Number.isFinite(positionMs) || positionMs < 0) {
      throw new Error('Invalid seek request');
    }
    return new Promise<number>((resolve, reject) => {
      session.seeks.push(new SeekRequest(positionMs, resolve, reject));
      this.issueSeek(session);
    });
  }

  private issueSeek(session: ReeloPlayerSession): void {
    const request = session.seeks[0];
    if (!request || request.issued || session.disposed) return;
    const state = session.avPlayer.state;
    const ready = state === 'prepared' || state === 'playing' || state === 'paused' || state === 'completed';
    if (!ready && request.timer >= 0) return;
    if (request.timer >= 0) clearTimeout(request.timer);
    // There is no request ID. A timed-out player cannot safely serve another seek.
    request.timer = setTimeout(() => {
      if (session.seeks[0] === request && request.issued === ready) {
        this.emitError(session, new Error('Seek confirmation timed out'));
      }
    }, ready ? 5000 : 30000);
    if (!ready) return;
    request.issued = true;
    const target = session.durationMs > 0 ? Math.min(request.positionMs, session.durationMs) : request.positionMs;
    try {
      session.avPlayer.seek(target, media.SeekMode.SEEK_CLOSEST);
    } catch (error) {
      this.emitError(session, error);
    }
  }

  private cancelSeeks(session: ReeloPlayerSession, error: Error): void {
    session.seeks.forEach((request: SeekRequest) => {
      if (request.timer >= 0) clearTimeout(request.timer);
      request.reject(error);
    });
    session.seeks.length = 0;
  }

  private async disposeSession(playerId: number): Promise<void> {
    const session = this.sessions.get(playerId);
    if (session === undefined) return;
    this.sessions.delete(playerId);
    const registry = this.textureRegistry;
    const context = this.applicationContext;
    session.disposed = true;
    session.desiredPlaying = false;
    session.trace?.mark('release.start');
    const player = session.avPlayer;
    if (session.playIssued) {
      this.stopping.set(playerId, player);
      try {
        if (player.state === 'playing' || player.state === 'paused' ||
          player.state === 'prepared' || player.state === 'completed') {
          player.setVolume(0);
        }
      } catch (_error) {
        session.trace?.mark('mute.failed');
      }
    }
    this.cancelSeeks(session, new Error('Player disposed'));
    this.cancelSpeedRequests(session, new Error('Player disposed'));
    session.eventHandler.clear();

    try {
      session.eventChannel.setStreamHandler(null);
      session.avPlayer.off('stateChange');
      session.avPlayer.off('speedDone');
      session.avPlayer.off('seekDone');
      session.avPlayer.off('startRenderFrame');
      session.avPlayer.off('timeUpdate');
      session.avPlayer.off('durationUpdate');
      session.avPlayer.off('error');
    } catch (_error) {
      // The player may have detached during teardown.
    }

    let released = false;
    try {
      try {
        await player.release();
        released = true;
        this.stopping.delete(playerId);
        session.trace?.mark('release.done');
      } catch (_error) {
        hilog.warn(0x0000, 'ReeloPlayer', 'release.failed');
        session.trace?.mark('release.failed');
        // A volume command is not an acknowledgement. Only a confirmed
        // stop/reset can lift the barrier if release itself failed.
        if (session.playIssued) {
          if (player.state === 'error') {
            await player.reset();
          } else if (player.state === 'playing' || player.state === 'paused' ||
            player.state === 'prepared' || player.state === 'completed') {
            await player.stop();
          } else if (player.state !== 'released' && player.state !== 'stopped' && player.state !== 'idle') {
            throw new Error('Audio stop unconfirmed');
          }
          this.stopping.delete(playerId);
          session.trace?.mark('audio.stopped');
        }
      }
    } finally {
      try {
        const resourcePath = session.assetResourcePath;
        if (resourcePath !== null && context !== null) {
          await context.resourceManager.closeRawFd(resourcePath);
        }
      } catch (_error) {
        session.trace?.mark('descriptor.close.failed');
      } finally {
        try {
          if (registry === null) throw new Error('Missing texture registry');
          registry.unregisterTexture(session.textureId);
          session.trace?.mark('texture.unregistered');
        } catch (_error) {
          hilog.warn(0x0000, 'ReeloPlayer', 'texture.unregister.failed');
          throw new Error('Texture cleanup failed');
        }
      }
    }
    if (!released) throw new Error('Player release failed');
  }
}
