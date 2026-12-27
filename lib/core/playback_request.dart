import 'package:flutter/foundation.dart';

import 'cancellation_token.dart';

typedef PlaybackInput = ({String source, Stopwatch elapsed});

/// One cancellable attempt. Retries share the intent ID, never its token.
class PlaybackRequest extends CancellationToken {
  PlaybackRequest(
    this.attempt, {
    int? retryOf,
    this.episodeNumber,
    PlaybackInput? input,
  }) : traceId = retryOf ?? ++_nextId,
       _elapsed = input?.elapsed ?? (tracing ? (Stopwatch()..start()) : null);

  static const tracing = bool.fromEnvironment('REELO_PLAYBACK_TRACE');
  static int _nextId = 0;
  final int traceId;
  final int attempt;
  int? episodeNumber;
  final Stopwatch? _elapsed;

  // Start before panel dismissal, checkpoint writes and the old player's stop.
  static PlaybackInput? startInput(String source) =>
      tracing ? (source: source, elapsed: Stopwatch()..start()) : null;

  // Callers supply fixed phase names and numeric aliases only. Media keys,
  // exception messages and network data must stay out of diagnostics.
  void record(
    String phase, {
    int? playerId,
    int? textureId,
    String? input,
    PlaybackRequest? releasing,
  }) {
    if (!tracing) return;
    debugPrint(
      'ReeloPlayer traceId=$traceId attempt=$attempt '
      'episodeKey=e${episodeNumber ?? 0} phase=$phase '
      'elapsedMs=${_elapsed!.elapsedMilliseconds}'
      '${input == null ? '' : ' input=$input'}'
      '${releasing == null ? '' : ' releasingTraceId=${releasing.traceId} releasingAttempt=${releasing.attempt}'}'
      '${playerId == null ? '' : ' playerId=$playerId'}'
      '${textureId == null ? '' : ' textureId=$textureId'}',
    );
  }
}
