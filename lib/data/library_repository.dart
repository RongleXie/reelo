import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models.dart';
import 'library_transfer.dart';
import 'local_state_store.dart';

class LibraryWritePending implements Exception {
  const LibraryWritePending();
}

class LibraryController extends Notifier<LibrarySnapshot> {
  static const _schemaVersion = 1;
  static const _readTimeout = Duration(seconds: 5);
  // Duration stores microseconds. Keep the conversion exact on web as well.
  static const _maxMilliseconds =
      9007199254740991 ~/ Duration.microsecondsPerMillisecond;

  LibraryController({LocalStateStore? store})
    : _store = store ?? LocalStateStore();

  final LocalStateStore _store;
  Future<void>? _hydration;
  Object? _hydrationError;
  bool _recoveredCorruptState = false;
  Future<void> _writeTail = Future<void>.value();

  @override
  LibrarySnapshot build() {
    _hydration ??= _hydrate();
    unawaited(_hydration!);
    return const LibrarySnapshot();
  }

  Future<void> _hydrate() async {
    Map<String, dynamic>? raw;
    try {
      raw = await _store.read().timeout(_readTimeout);
    } on FormatException {
      _recoveredCorruptState = true;
      return;
    } catch (error) {
      _hydrationError = error;
      return;
    }
    if (raw == null) return;
    if (raw['schemaVersion'] != _schemaVersion) {
      _recoveredCorruptState = true;
      return;
    }

    try {
      state = _decode(raw);
    } on FormatException {
      _recoveredCorruptState = true;
    } catch (error) {
      _hydrationError = error;
    }
  }

  Future<bool> ensureReady() async {
    await (_hydration ??= _hydrate());
    final error = _hydrationError;
    if (error != null) throw error;
    return _recoveredCorruptState;
  }

  // Resume and export must observe the result of queued writes, including rollbacks.
  Future<LibrarySnapshot> savedSnapshot() async {
    await ensureReady();
    // Only the reader times out. A late native write must stay in order.
    await _writeTail.timeout(
      _readTimeout,
      onTimeout: () => throw const LibraryWritePending(),
    );
    return state;
  }

  Future<bool> retryHydration() async {
    if (_hydrationError == null) return ensureReady();
    _hydrationError = null;
    _recoveredCorruptState = false;
    _hydration = _hydrate();
    return ensureReady();
  }

  Future<void> toggleFavorite(String workId) {
    return _mutate((snapshot) {
      final favorites = {...snapshot.favoriteWorkIds};
      if (!favorites.add(workId)) favorites.remove(workId);
      return snapshot.copyWith(favoriteWorkIds: favorites);
    });
  }

  Future<void> saveProgress({
    required String workId,
    required String episodeId,
    required Duration position,
    required Duration duration,
  }) {
    final safeDuration = duration.isNegative ? Duration.zero : duration;
    final safePosition = position.isNegative
        ? Duration.zero
        : safeDuration > Duration.zero && position > safeDuration
        ? safeDuration
        : position;
    return _mutate((snapshot) {
      final progress = {
        ...snapshot.progressByWorkId,
        workId: WatchProgress(
          workId: workId,
          episodeId: episodeId,
          position: safePosition,
          duration: safeDuration,
          updatedAt: DateTime.now(),
        ),
      };
      return snapshot.copyWith(progressByWorkId: progress);
    });
  }

  Future<void> setPlaybackPreferences({bool? autoPlay, double? playbackSpeed}) {
    return _mutate(
      (snapshot) =>
          snapshot.copyWith(autoPlay: autoPlay, playbackSpeed: playbackSpeed),
    );
  }

  Future<void> setAppearance({bool? compactPosters, bool? lightTheme}) {
    return _mutate(
      (snapshot) => snapshot.copyWith(
        compactPosters: compactPosters,
        lightTheme: lightTheme,
      ),
    );
  }

  Future<void> rememberSearch(String input) {
    final query = input.trim();
    if (query.isEmpty || query.length > 100) return Future.value();
    return _mutate(
      (snapshot) => snapshot.copyWith(
        searchHistory: [
          query,
          ...snapshot.searchHistory.where((s) => s != query).take(9),
        ],
      ),
    );
  }

  Future<void> forgetSearch([String? query]) {
    return _mutate(
      (snapshot) => snapshot.copyWith(
        searchHistory: query == null
            ? []
            : snapshot.searchHistory.where((s) => s != query).toList(),
      ),
    );
  }

  Future<void> removeEntries(Set<String> ids, {required bool history}) {
    return _mutate(
      (snapshot) => history
          ? snapshot.copyWith(
              progressByWorkId: {...snapshot.progressByWorkId}
                ..removeWhere((id, _) => ids.contains(id)),
            )
          : snapshot.copyWith(
              favoriteWorkIds: snapshot.favoriteWorkIds.difference(ids),
            ),
    );
  }

  Future<void> clear({bool historyOnly = false}) {
    return _mutate(
      (snapshot) => snapshot.copyWith(
        favoriteWorkIds: historyOnly ? null : const {},
        progressByWorkId: const {},
      ),
    );
  }

  Future<void> mergeTransfer(LibraryTransfer transfer) {
    return _mutate(transfer.mergeInto);
  }

  Future<void> _mutate(LibrarySnapshot Function(LibrarySnapshot) update) {
    final operation = _writeTail.then((_) async {
      await ensureReady();
      final previous = state;
      final updated = update(previous);
      if (identical(previous, updated)) return;
      state = updated;
      try {
        await _store.write(_encode(updated));
      } catch (_) {
        state = previous;
        rethrow;
      }
    });
    _writeTail = operation.catchError((Object _) {});
    return operation;
  }

  Map<String, dynamic> _encode(LibrarySnapshot snapshot) {
    return {
      'schemaVersion': _schemaVersion,
      'searchHistory': snapshot.searchHistory,
      'autoPlay': snapshot.autoPlay,
      'playbackSpeed': snapshot.playbackSpeed,
      'compactPosters': snapshot.compactPosters,
      'lightTheme': snapshot.lightTheme,
      'favoriteWorkIds': snapshot.favoriteWorkIds.toList(),
      'progress': [
        for (final item in snapshot.progressByWorkId.values)
          {
            'workId': item.workId,
            'episodeId': item.episodeId,
            'positionMs': item.position.inMilliseconds,
            'durationMs': item.duration.inMilliseconds,
            'updatedAt': item.updatedAt.toUtc().toIso8601String(),
          },
      ],
    };
  }

  LibrarySnapshot _decode(Map<String, dynamic> raw) {
    final favoriteIds = <String>{};
    final rawFavorites = raw['favoriteWorkIds'];
    if (rawFavorites is List) {
      for (final value in rawFavorites) {
        if (value is String) favoriteIds.add(value);
      }
    }

    final progress = <String, WatchProgress>{};
    final rawProgress = raw['progress'];
    if (rawProgress is List) {
      for (final value in rawProgress) {
        if (value is! Map) continue;
        final workId = value['workId'];
        final episodeId = value['episodeId'];
        final positionMs = value['positionMs'];
        final durationMs = value['durationMs'];
        final updatedAt = value['updatedAt'];
        if (workId is! String ||
            episodeId is! String ||
            positionMs is! num ||
            durationMs is! num ||
            updatedAt is! String) {
          continue;
        }
        if (!positionMs.isFinite ||
            !durationMs.isFinite ||
            positionMs > _maxMilliseconds ||
            durationMs > _maxMilliseconds ||
            positionMs < 0 ||
            durationMs < 0) {
          continue;
        }
        final parsedDate = DateTime.tryParse(updatedAt);
        if (parsedDate == null) continue;
        final current = progress[workId];
        if (current != null && !parsedDate.isAfter(current.updatedAt)) continue;
        progress[workId] = WatchProgress(
          workId: workId,
          episodeId: episodeId,
          position: Duration(
            milliseconds: durationMs > 0
                ? positionMs.toInt().clamp(0, durationMs.toInt())
                : positionMs.toInt(),
          ),
          duration: Duration(milliseconds: durationMs.toInt()),
          updatedAt: parsedDate,
        );
      }
    }
    final searches = raw['searchHistory'];
    final speed = raw['playbackSpeed'];
    return LibrarySnapshot(
      autoPlay: raw['autoPlay'] != false,
      compactPosters: raw['compactPosters'] == true,
      lightTheme: raw['lightTheme'] == true,
      playbackSpeed:
          speed is num && const [0.75, 1, 1.25, 1.5, 1.75, 2].contains(speed)
          ? speed.toDouble()
          : 1,
      searchHistory: searches is List
          ? List.unmodifiable(
              searches
                  .whereType<String>()
                  .where((s) => s.isNotEmpty && s.length <= 100)
                  .toSet()
                  .take(10),
            )
          : const [],
      favoriteWorkIds: Set.unmodifiable(favoriteIds),
      progressByWorkId: Map.unmodifiable(progress),
    );
  }
}
