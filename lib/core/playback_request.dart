import 'package:flutter/foundation.dart';

import 'cancellation_token.dart';

/// One cancellable attempt. Retries share the intent ID, never its token.
class PlaybackRequest extends CancellationToken {
  PlaybackRequest(this.attempt, {int? retryOf, this.episodeNumber})
    : traceId = retryOf ?? ++_nextId;

  static const tracing = bool.fromEnvironment('REELO_PLAYBACK_TRACE');
  static int _nextId = 0;
  final int traceId;
  final int attempt;
  int? episodeNumber;
  final Stopwatch? _elapsed = tracing ? (Stopwatch()..start()) : null;

  // Callers supply fixed phase names and numeric aliases only. Media keys,
  // exception messages and network data must stay out of diagnostics.
  void record(String phase, {int? playerId, int? textureId}) {
    if (!tracing) return;
    debugPrint(
      'ReeloPlayer traceId=$traceId attempt=$attempt '
      'episodeKey=e${episodeNumber ?? 0} phase=$phase '
      'elapsedMs=${_elapsed!.elapsedMilliseconds}'
      '${playerId == null ? '' : ' playerId=$playerId'}'
      '${textureId == null ? '' : ' textureId=$textureId'}',
    );
  }
}
