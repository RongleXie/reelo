import 'dart:convert';

import '../domain/models.dart';

/// Portable, versioned snapshots contain only catalog IDs and playback state.
class LibraryTransfer {
  LibraryTransfer._(this.favorites, this.progress);

  static const _prefix = 'Reelo1.';
  static const maxLength = 512 * 1024;
  static final _remoteId = RegExp(r'^hg:\d{6,30}$');
  static final _episodeSuffix = RegExp(r'^v1_[A-Za-z0-9_-]{8,128}$');
  static const _demoIds = {'summer-letter', 'rain-echo', 'city-blueprint'};
  static const _invalid = FormatException('同步码无效，请检查是否完整');

  final Set<String> favorites;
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
    if (payload case [List rawIds, List rawProgress]) {
      final favorites = <String>{};
      for (final id in rawIds) {
        if (id is! String || !_validId(id) || !favorites.add(id)) {
          throw _invalid;
        }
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
        Map.unmodifiable(progress),
      );
    }
    throw _invalid;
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
    if (merged == null && local.favoriteWorkIds.containsAll(favorites)) {
      return local;
    }
    return local.copyWith(
      favoriteWorkIds: local.favoriteWorkIds.union(favorites),
      progressByWorkId: merged,
    );
  }
}
