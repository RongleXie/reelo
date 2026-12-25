import 'dart:async';

import 'package:flutter/services.dart';

import '../core/cancellation_token.dart';
import '../core/playback_request.dart';
import '../domain/models.dart';

enum PlayerStatus {
  idle,
  preparing,
  ready,
  playing,
  paused,
  completed,
  error,
  disposed,
}

class PlaybackEvent {
  const PlaybackEvent({
    required this.status,
    required this.position,
    required this.duration,
    this.message,
  });

  final PlayerStatus status;
  final Duration position;
  final Duration duration;
  final String? message;
}

abstract interface class PlayerSession {
  Stream<PlaybackEvent> get events;
  PlaybackEvent get currentEvent;
  Duration get duration;
  Duration get position;
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setSpeed(double speed);
  Future<void> dispose();
}

const playbackSpeeds = <double>[0.75, 1, 1.25, 1.5, 1.75, 2];

abstract interface class PlayerBackend {
  Future<PlayerSession> open(
    MediaAsset asset, {
    CancellationToken? cancellation,
  });
}

class HybridPlayerBackend implements PlayerBackend {
  HybridPlayerBackend({PlayerBackend? fallback})
    : _fallback = fallback ?? FakePlayerBackend();

  final PlayerBackend _fallback;

  @override
  Future<PlayerSession> open(
    MediaAsset asset, {
    CancellationToken? cancellation,
  }) async {
    try {
      return await OhosPlayerBackend().open(asset, cancellation: cancellation);
    } on MissingPluginException {
      if (asset.isRemote || cancellation?.isCancelled == true) rethrow;
      return _fallback.open(asset, cancellation: cancellation);
    } on UnsupportedError {
      if (asset.isRemote || cancellation?.isCancelled == true) rethrow;
      return _fallback.open(asset, cancellation: cancellation);
    }
  }
}

class OhosPlayerBackend implements PlayerBackend {
  OhosPlayerBackend({
    MethodChannel? methodChannel,
    EventChannel Function(int playerId)? eventChannelFactory,
  }) : _methodChannel = methodChannel ?? const MethodChannel('reelo.player'),
       _eventChannelFactory =
           eventChannelFactory ??
           ((playerId) => EventChannel('reelo.player/events/$playerId'));

  final MethodChannel _methodChannel;
  final EventChannel Function(int playerId) _eventChannelFactory;

  @override
  Future<PlayerSession> open(
    MediaAsset asset, {
    CancellationToken? cancellation,
  }) async {
    if (cancellation?.isCancelled == true) {
      throw const OperationCancelledException();
    }
    int? playerId;
    OhosPlayerSession? session;
    final trace = cancellation is PlaybackRequest ? cancellation : null;
    try {
      trace?.record('create.start');
      final created = await _methodChannel.invokeMapMethod<String, dynamic>(
        'create',
        PlaybackRequest.tracing && trace != null
            ? {
                'traceId': trace.traceId,
                'attempt': trace.attempt,
                'episodeNumber': trace.episodeNumber,
              }
            : null,
      );
      final rawPlayerId = created?['playerId'];
      if (rawPlayerId is int && rawPlayerId > 0) playerId = rawPlayerId;
      final rawTextureId = created?['textureId'];
      if (playerId == null || rawTextureId is! int || rawTextureId < 0) {
        throw PlatformException(
          code: 'invalid_player_session',
          message: 'OHOS player did not return valid player and texture IDs',
        );
      }
      trace?.record('create.done', playerId: playerId, textureId: rawTextureId);
      if (cancellation?.isCancelled == true) {
        throw const OperationCancelledException();
      }
      session = OhosPlayerSession(
        channel: _methodChannel,
        eventChannel: _eventChannelFactory(playerId),
        playerId: playerId,
        textureId: rawTextureId,
        trace: trace,
      );
      await waitForOperation(
        session.open(
          asset.path,
          isRemote: asset.isRemote,
          headers: asset.headers,
        ),
        cancellation,
      );
      if (cancellation?.isCancelled == true) {
        throw const OperationCancelledException();
      }
      trace?.record('open.done', playerId: playerId);
      return session;
    } catch (_) {
      trace?.record(
        trace.isCancelled ? 'open.cancelled' : 'open.failed',
        playerId: playerId,
      );
      try {
        if (session != null) {
          await session.dispose();
        } else if (playerId != null) {
          await _methodChannel.invokeMethod<void>('dispose', {
            'playerId': playerId,
          });
        }
      } on PlatformException {
        // Preserve the original open failure.
      } on MissingPluginException {
        // The engine detached before cleanup.
      }
      rethrow;
    }
  }
}

class OhosPlayerSession implements PlayerSession {
  OhosPlayerSession({
    required MethodChannel channel,
    required EventChannel eventChannel,
    required this.playerId,
    required this.textureId,
    this.trace,
  }) : _channel = channel {
    _eventSubscription = eventChannel.receiveBroadcastStream().listen(
      _onNativeEvent,
      onError: (Object error) {
        _emit(PlayerStatus.error, message: error.toString());
      },
    );
  }

  final MethodChannel _channel;
  final int playerId;
  final int textureId;
  final PlaybackRequest? trace;
  final StreamController<PlaybackEvent> _events =
      StreamController<PlaybackEvent>.broadcast();
  late final StreamSubscription<dynamic> _eventSubscription;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  PlayerStatus _status = PlayerStatus.preparing;
  int _positionRevision = 0;
  bool _hasFrame = false;
  bool get hasFrame => _hasFrame;
  bool _disposed = false;
  Future<void>? _disposal;

  @override
  Stream<PlaybackEvent> get events => _events.stream;

  @override
  Duration get duration => _duration;

  @override
  PlaybackEvent get currentEvent =>
      PlaybackEvent(status: _status, position: _position, duration: _duration);

  @override
  Duration get position => _position;

  Future<void> open(
    String source, {
    required bool isRemote,
    required Map<String, String> headers,
  }) async {
    await _channel.invokeMethod<void>('open', {
      'playerId': playerId,
      'source': source,
      'isRemote': isRemote,
      'headers': headers,
    });
  }

  @override
  Future<void> play() => _invoke('play');

  @override
  Future<void> pause() => _invoke('pause');

  @override
  Future<void> seek(Duration position) async {
    if (_disposed) return;
    final requestedMs = position.inMilliseconds;
    final maxMs = _duration.inMilliseconds;
    final safeMs = maxMs <= 0
        ? (requestedMs < 0 ? 0 : requestedMs)
        : requestedMs.clamp(0, maxMs).toInt();
    final revision = ++_positionRevision;
    final actual = await _channel.invokeMethod<num>('seek', {
      'playerId': playerId,
      'positionMs': safeMs,
    });
    // A newer seek or a native time update takes precedence over this reply.
    if (_disposed || revision != _positionRevision) return;
    if (actual == null || !actual.isFinite || actual < 0) {
      throw StateError('Missing native seek confirmation');
    }
    _position = Duration(milliseconds: actual.toInt());
    _emit(_status);
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (_disposed) return;
    if (!playbackSpeeds.contains(speed)) throw ArgumentError.value(speed);
    await _channel.invokeMethod<void>('setSpeed', {
      'playerId': playerId,
      'speed': speed,
    });
  }

  Future<void> _invoke(String method) async {
    if (_disposed) return;
    await _channel.invokeMethod<void>(method, {'playerId': playerId});
  }

  void _onNativeEvent(dynamic value) {
    if (_disposed || value is! Map) return;
    if (!_hasFrame && value['hasFrame'] == true) {
      _hasFrame = true;
      trace?.record('frame.received', playerId: playerId, textureId: textureId);
    }
    final rawStatus = value['status'];
    if (rawStatus is String) {
      for (final status in PlayerStatus.values) {
        if (status.name == rawStatus) {
          _status = status;
          break;
        }
      }
    }
    final positionMs = value['positionMs'];
    if (positionMs is num) {
      _positionRevision++;
      _position = Duration(milliseconds: positionMs.toInt());
    }
    final durationMs = value['durationMs'];
    if (durationMs is num && durationMs > 0) {
      _duration = Duration(milliseconds: durationMs.toInt());
    }
    final message = value['message'];
    _emit(_status, message: message is String ? message : null);
  }

  void _emit(PlayerStatus status, {String? message}) {
    _status = status;
    if (!_events.isClosed) {
      _events.add(
        PlaybackEvent(
          status: status,
          position: _position,
          duration: _duration,
          message: message,
        ),
      );
    }
  }

  @override
  Future<void> dispose() => _disposal ??= _dispose();

  Future<void> _dispose() async {
    _disposed = true;
    trace?.record('dispose.start', playerId: playerId, textureId: textureId);
    // Start cancellation before the native handler disappears. Only the
    // release reply can confirm that the old audio track has stopped.
    unawaited(
      _eventSubscription.cancel().then<void>(
        (_) => trace?.record('unsubscribe.done', playerId: playerId),
        onError: (Object _) =>
            trace?.record('unsubscribe.failed', playerId: playerId),
      ),
    );
    try {
      await _channel.invokeMethod<void>('dispose', {'playerId': playerId});
      trace?.record('dispose.done', playerId: playerId);
    } catch (_) {
      trace?.record('dispose.failed', playerId: playerId);
      rethrow;
    } finally {
      _emit(PlayerStatus.disposed);
      unawaited(_events.close());
    }
  }
}

class FakePlayerBackend implements PlayerBackend {
  @override
  Future<PlayerSession> open(
    MediaAsset asset, {
    CancellationToken? cancellation,
  }) async {
    if (cancellation?.isCancelled == true) {
      throw const OperationCancelledException();
    }
    return FakePlayerSession(
      duration: asset.duration,
      label: asset.displayName,
    );
  }
}

class FakePlayerSession implements PlayerSession {
  FakePlayerSession({required Duration duration, required this.label})
    : _duration = duration {
    _emit(PlayerStatus.ready);
  }

  final Duration _duration;
  final String label;
  final StreamController<PlaybackEvent> _events =
      StreamController<PlaybackEvent>.broadcast();
  Timer? _timer;
  double _speed = 1;
  Duration _position = Duration.zero;
  PlayerStatus _status = PlayerStatus.ready;
  bool _disposed = false;

  @override
  Stream<PlaybackEvent> get events => _events.stream;

  @override
  Duration get duration => _duration;

  @override
  PlaybackEvent get currentEvent =>
      PlaybackEvent(status: _status, position: _position, duration: _duration);

  @override
  Duration get position => _position;

  @override
  Future<void> play() async {
    if (_disposed) return;
    _status = PlayerStatus.playing;
    _emit(_status);
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (_status != PlayerStatus.playing) return;
      final next = _position + Duration(milliseconds: (1000 * _speed).round());
      if (next >= _duration) {
        _position = _duration;
        _status = PlayerStatus.completed;
        _timer?.cancel();
        _timer = null;
      } else {
        _position = next;
      }
      _emit(_status);
    });
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    _status = PlayerStatus.paused;
    _timer?.cancel();
    _timer = null;
    _emit(_status);
  }

  @override
  Future<void> seek(Duration position) async {
    if (_disposed) return;
    _position = position < Duration.zero
        ? Duration.zero
        : position > _duration
        ? _duration
        : position;
    _emit(_status);
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (_disposed) return;
    if (!playbackSpeeds.contains(speed)) throw ArgumentError.value(speed);
    _speed = speed;
  }

  void _emit(PlayerStatus status) {
    if (!_events.isClosed) {
      _events.add(
        PlaybackEvent(status: status, position: _position, duration: _duration),
      );
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _status = PlayerStatus.disposed;
    _emit(_status);
    await _events.close();
  }
}
