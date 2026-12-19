import 'dart:convert';

import '../domain/models.dart';

/// A complete, versioned library backup. It contains user state only and
/// deliberately excludes media URLs, request headers, and local file paths.
class LibraryBackup {
  LibraryBackup._(this.snapshot);

  static const _prefix = 'ReeloBackup1.';
  static const maxLength = 8 * 1024 * 1024;
  static final _remoteId = RegExp(r'^hg:\d{6,30}$');
  static const _demoIds = {'summer-letter', 'rain-echo', 'city-blueprint'};
  static final _episodeSuffix = RegExp(r'^v1_[A-Za-z0-9_-]{8,128}$');
  static const _invalid = FormatException('备份内容无效，请重新选择');

  final LibrarySnapshot snapshot;

  static bool _validId(String value) =>
      _demoIds.contains(value) || _remoteId.hasMatch(value);

  static bool _validEpisode(String workId, String episodeId) {
    if (_demoIds.contains(workId)) {
      return const [
        '01',
        '02',
        '03',
      ].any((suffix) => episodeId == '$workId-$suffix');
    }
    return episodeId.startsWith('$workId:') &&
        _episodeSuffix.hasMatch(episodeId.substring(workId.length + 1));
  }

  static String encode(LibrarySnapshot snapshot) {
    for (final entry in snapshot.progressByWorkId.entries) {
      if (entry.key != entry.value.workId) throw _invalid;
    }
    final payload = {
      'format': 'reelo-library-backup',
      'version': 1,
      'favoriteWorkIds': snapshot.favoriteWorkIds.toList(),
      'followedWorkIds': snapshot.followedWorkIds.toList(),
      'followedEpisodeCounts': snapshot.followedEpisodeCounts,
      'followedLatestEpisodeCounts': snapshot.followedLatestEpisodeCounts,
      'searchHistory': snapshot.searchHistory,
      'autoPlay': snapshot.autoPlay,
      'playbackSpeed': snapshot.playbackSpeed,
      'compactPosters': snapshot.compactPosters,
      'lightTheme': snapshot.lightTheme,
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
    final encoded =
        _prefix + base64Url.encode(utf8.encode(jsonEncode(payload)));
    if (encoded.length > maxLength) throw _invalid;
    // Validate exports with the same schema and identity rules used on import.
    // Older local stores can contain values that current callers cannot create.
    decode(encoded);
    return encoded;
  }

  static LibraryBackup decode(String text) {
    final value = text.trim();
    if (value.length > maxLength || !value.startsWith(_prefix)) {
      throw _invalid;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(
        utf8.decode(base64Url.decode(value.substring(_prefix.length))),
      );
    } catch (_) {
      throw _invalid;
    }
    if (decoded is! Map ||
        decoded['format'] != 'reelo-library-backup' ||
        decoded['version'] != 1) {
      throw _invalid;
    }

    final favorites = _ids(decoded['favoriteWorkIds']);
    final followed = _ids(decoded['followedWorkIds']);
    final followedCounts = _counts(decoded['followedEpisodeCounts'], followed);
    final latestCounts = _counts(
      decoded['followedLatestEpisodeCounts'],
      followed,
    );
    final searchHistory = decoded['searchHistory'];
    if (searchHistory is! List ||
        searchHistory.length > 10 ||
        searchHistory.any(
          (value) => value is! String || value.isEmpty || value.length > 100,
        ) ||
        searchHistory.toSet().length != searchHistory.length) {
      throw _invalid;
    }
    final speed = decoded['playbackSpeed'];
    if (speed is! num || !const [0.75, 1, 1.25, 1.5, 1.75, 2].contains(speed)) {
      throw _invalid;
    }
    final autoPlay = decoded['autoPlay'];
    final compactPosters = decoded['compactPosters'];
    final lightTheme = decoded['lightTheme'];
    if (autoPlay is! bool || compactPosters is! bool || lightTheme is! bool) {
      throw _invalid;
    }
    final progress = <String, WatchProgress>{};
    final rawProgress = decoded['progress'];
    if (rawProgress is! List) throw _invalid;
    final latestAllowed = DateTime.now()
        .add(const Duration(minutes: 5))
        .microsecondsSinceEpoch;
    for (final row in rawProgress) {
      if (row is! Map) throw _invalid;
      final workId = row['workId'];
      final episodeId = row['episodeId'];
      final position = row['positionMs'];
      final duration = row['durationMs'];
      final updatedAt = row['updatedAt'];
      if (workId is! String ||
          episodeId is! String ||
          position is! int ||
          duration is! int ||
          updatedAt is! String ||
          !_validId(workId) ||
          !_validEpisode(workId, episodeId) ||
          progress.containsKey(workId) ||
          position < 0 ||
          duration < 0 ||
          (duration > 0 && position > duration) ||
          position > Duration.millisecondsPerDay ||
          duration > Duration.millisecondsPerDay) {
        throw _invalid;
      }
      final parsed = DateTime.tryParse(updatedAt);
      if (parsed == null || parsed.microsecondsSinceEpoch > latestAllowed) {
        throw _invalid;
      }
      progress[workId] = WatchProgress(
        workId: workId,
        episodeId: episodeId,
        position: Duration(milliseconds: position),
        duration: Duration(milliseconds: duration),
        updatedAt: parsed.toUtc(),
      );
    }

    return LibraryBackup._(
      LibrarySnapshot(
        favoriteWorkIds: favorites,
        followedWorkIds: followed,
        followedEpisodeCounts: followedCounts,
        followedLatestEpisodeCounts: latestCounts,
        searchHistory: List.unmodifiable(searchHistory.cast<String>()),
        autoPlay: autoPlay,
        playbackSpeed: speed.toDouble(),
        compactPosters: compactPosters,
        lightTheme: lightTheme,
        progressByWorkId: Map.unmodifiable(progress),
      ),
    );
  }

  static Set<String> _ids(Object? value) {
    if (value is! List) throw _invalid;
    final result = <String>{};
    for (final item in value) {
      if (item is! String || !_validId(item) || !result.add(item)) {
        throw _invalid;
      }
    }
    return result;
  }

  static Map<String, int> _counts(Object? value, Set<String> allowed) {
    if (value is! Map) throw _invalid;
    final result = <String, int>{};
    for (final entry in value.entries) {
      if (entry.key is! String ||
          entry.value is! int ||
          (entry.value as int) < 0 ||
          !allowed.contains(entry.key)) {
        throw _invalid;
      }
      result[entry.key as String] = entry.value as int;
    }
    return result;
  }
}
