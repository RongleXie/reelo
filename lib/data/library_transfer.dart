import 'dart:convert';

import '../domain/models.dart';

/// Portable, versioned snapshots contain only catalog IDs and playback state.
class LibraryTransfer {
  LibraryTransfer._(
    this.favorites,
    this.followed,
    this.followedEpisodeCounts,
    this.progress,
  );

  static const _prefix = 'Reelo1.';
  static const maxLength = 512 * 1024;
  static final _remoteId = RegExp(r'^hg:\d{6,30}$');
  static final _episodeSuffix = RegExp(r'^v1_[A-Za-z0-9_-]{8,128}$');
  static const _demoIds = {'summer-letter', 'rain-echo', 'city-blueprint'};
  static const _invalid = FormatException('同步码无效，请检查是否完整');

  final Set<String> favorites;
  final Set<String> followed;
  final Map<String, int> followedEpisodeCounts;
  final Map<String, WatchProgress> progress;

  static bool _validId(String id) =>
      _demoIds.contains(id) || _remoteId.hasMatch(id);

  static bool _validEpisode(String id, String episode) {
    if (_demoIds.contains(id)) {
      return const ['01', '02', '03'].any((suffix) => episode == '$id-$suffix');
    }
    return episode.startsWith('$id:') &&
        _episodeSuffix.hasMatch(episode.substring(id.length + 1));
  }

  static String encode(LibrarySnapshot snapshot) {
    final payload = [
      snapshot.favoriteWorkIds.toList(),
      snapshot.followedWorkIds.toList(),
      snapshot.followedEpisodeCounts,
      [
        for (final item in snapshot.progressByWorkId.values)
          [
            item.workId,
            item.episodeId,
            item.position.inMilliseconds,
            item.duration.inMilliseconds,
            item.updatedAt.microsecondsSinceEpoch,
          ],
      ],
    ];
    final code = _prefix + base64Url.encode(utf8.encode(jsonEncode(payload)));
    // Validate IDs on export too, including records from older local stores.
    decode(code);
    return code;
  }

  static LibraryTransfer decode(String text) {
    final value = text.trim();
    if (value.length > maxLength || !value.startsWith(_prefix)) throw _invalid;
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(value.substring(_prefix.length))),
    );
    if (payload case [
      List rawIds,
      List rawFollowed,
      Map rawFollowedCounts,
      List rawProgress,
    ]) {
      final favorites = <String>{};
      for (final id in rawIds) {
        if (id is! String || !_validId(id) || !favorites.add(id)) {
          throw _invalid;
        }
      }
      final followed = <String>{};
      for (final id in rawFollowed) {
        if (id is! String || !_validId(id) || !followed.add(id)) {
          throw _invalid;
        }
      }
      final followedCounts = <String, int>{};
      for (final entry in rawFollowedCounts.entries) {
        if (entry.key is! String ||
            entry.value is! int ||
            (entry.value as int) < 0 ||
            !followed.contains(entry.key)) {
          throw _invalid;
        }
        followedCounts[entry.key as String] = entry.value as int;
      }
      final progress = <String, WatchProgress>{};
      final latest = DateTime.now()
          .add(const Duration(minutes: 5))
          .microsecondsSinceEpoch;
      for (final row in rawProgress) {
        if (row case [
          String id,
          String episode,
          int position,
          int duration,
          int timestamp,
        ]) {
          if (!_validId(id) ||
              !_validEpisode(id, episode) ||
              progress.containsKey(id) ||
              position < 0 ||
              duration < 0 ||
              (duration > 0 && position > duration) ||
              position > Duration.millisecondsPerDay ||
              duration > Duration.millisecondsPerDay ||
              timestamp <= 0 ||
              timestamp > latest) {
            throw _invalid;
          }
          progress[id] = WatchProgress(
            workId: id,
            episodeId: episode,
            position: Duration(milliseconds: position),
            duration: Duration(milliseconds: duration),
            updatedAt: DateTime.fromMicrosecondsSinceEpoch(
              timestamp,
              isUtc: true,
            ),
          );
        } else {
          throw _invalid;
        }
      }
      return LibraryTransfer._(
        Set.unmodifiable(favorites),
        Set.unmodifiable(followed),
        Map.unmodifiable(followedCounts),
        Map.unmodifiable(progress),
      );
    }
    if (payload case [List rawIds, List rawFollowed, List rawProgress]) {
      return _decodePayload(
        rawIds,
        rawFollowed,
        const <String, dynamic>{},
        rawProgress,
      );
    }
    if (payload case [List rawIds, List rawProgress]) {
      return _decodePayload(
        rawIds,
        const <String>[],
        const <String, dynamic>{},
        rawProgress,
      );
    }
    throw _invalid;
  }

  static LibraryTransfer _decodePayload(
    List rawIds,
    List rawFollowed,
    Map rawFollowedCounts,
    List rawProgress,
  ) {
    final upgraded = [rawIds, rawFollowed, rawFollowedCounts, rawProgress];
    final code =
        '$_prefix${base64Url.encode(utf8.encode(jsonEncode(upgraded)))}';
    // The migration path shares the current validators without mutating legacy input.
    return decode(code);
  }

  LibrarySnapshot mergeInto(LibrarySnapshot local) {
    Map<String, WatchProgress>? merged;
    for (final entry in progress.entries) {
      final current = local.progressByWorkId[entry.key];
      if (current == null || entry.value.updatedAt.isAfter(current.updatedAt)) {
        merged ??= {...local.progressByWorkId};
        merged[entry.key] = entry.value;
      }
    }
    final mergedCounts = {...local.followedEpisodeCounts};
    final latest = {...local.followedLatestEpisodeCounts};
    for (final entry in followedEpisodeCounts.entries) {
      final current = mergedCounts[entry.key] ?? -1;
      latest.putIfAbsent(entry.key, () => entry.value);
      if (entry.value > current) mergedCounts[entry.key] = entry.value;
    }
    final sameCounts =
        mergedCounts.length == local.followedEpisodeCounts.length &&
        mergedCounts.entries.every(
          (entry) => local.followedEpisodeCounts[entry.key] == entry.value,
        );
    if (merged == null &&
        sameCounts &&
        local.favoriteWorkIds.containsAll(favorites) &&
        local.followedWorkIds.containsAll(followed)) {
      return local;
    }
    return local.copyWith(
      favoriteWorkIds: local.favoriteWorkIds.union(favorites),
      followedWorkIds: local.followedWorkIds.union(followed),
      followedEpisodeCounts: mergedCounts,
      followedLatestEpisodeCounts: latest,
      progressByWorkId: merged,
    );
  }
}
