class Episode {
  const Episode({
    required this.id,
    required this.workId,
    required this.number,
    required this.title,
    required this.duration,
    required this.assetId,
  });

  final String id;
  final String workId;
  final int number;
  final String title;
  final Duration duration;
  final String assetId;
}

class Work {
  const Work({
    required this.id,
    required this.title,
    required this.tagline,
    required this.description,
    required this.genres,
    required this.episodes,
    required this.posterColors,
    required this.accentColor,
    required this.badge,
    this.posterAsset,
    this.featureAsset,
    this.wideAsset,
    this.posterUrl,
    this.totalEpisodeCount,
    this.sourceName = '演示',
    this.isRemote = false,
  });

  final String id;
  final String title;
  final String tagline;
  final String description;
  final List<String> genres;
  final List<Episode> episodes;
  final List<int> posterColors;
  final int accentColor;
  final String badge;
  final String? posterAsset;
  final String? featureAsset;
  final String? wideAsset;
  final String? posterUrl;
  final int? totalEpisodeCount;
  final String sourceName;
  final bool isRemote;

  int get episodeCount => totalEpisodeCount ?? episodes.length;
}

class MediaVariant {
  const MediaVariant({
    required this.id,
    required this.label,
    required this.path,
    required this.mimeType,
    required this.headers,
    this.quality,
    this.validUntil,
    this.isRemote = true,
  });

  final String id;
  final String label;
  final String path;
  final String mimeType;
  final Map<String, String> headers;
  final int? quality;
  final DateTime? validUntil;
  final bool isRemote;
}

class MediaAsset {
  const MediaAsset({
    required this.id,
    required this.workId,
    required this.episodeId,
    required this.displayName,
    required this.path,
    required this.mimeType,
    required this.duration,
    required this.redistributable,
    this.isRemote = false,
    this.headers = const {},
    this.variants = const [],
  });

  final String id;
  final String workId;
  final String episodeId;
  final String displayName;
  final String path;
  final String mimeType;
  final Duration duration;
  final bool redistributable;
  final bool isRemote;
  final Map<String, String> headers;
  final List<MediaVariant> variants;

  bool get hasVariants => variants.length > 1;

  MediaAsset withVariant(MediaVariant variant) => MediaAsset(
    id: id,
    workId: workId,
    episodeId: episodeId,
    displayName: displayName,
    path: variant.path,
    mimeType: variant.mimeType,
    duration: duration,
    redistributable: redistributable,
    isRemote: variant.isRemote,
    headers: variant.headers,
    variants: variants,
  );
}

class WatchProgress {
  const WatchProgress({
    required this.workId,
    required this.episodeId,
    required this.position,
    required this.duration,
    required this.updatedAt,
  });

  final String workId;
  final String episodeId;
  final Duration position;
  final Duration duration;
  final DateTime updatedAt;

  bool get isComplete => fraction >= 1;

  double get fraction {
    if (duration.inMilliseconds <= 0) return 0;
    return (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1);
  }
}

class LibrarySnapshot {
  const LibrarySnapshot({
    this.favoriteWorkIds = const <String>{},
    this.followedWorkIds = const <String>{},
    this.followedEpisodeCounts = const <String, int>{},
    this.followedLatestEpisodeCounts = const <String, int>{},
    this.progressByWorkId = const <String, WatchProgress>{},
    this.searchHistory = const [],
    this.autoPlay = true,
    this.playbackSpeed = 1,
    this.compactPosters = false,
    this.lightTheme = false,
  });

  final List<String> searchHistory;
  final bool autoPlay;
  final double playbackSpeed;
  final bool compactPosters;
  final bool lightTheme;
  final Set<String> favoriteWorkIds;
  final Set<String> followedWorkIds;

  /// Episode count last seen by the user when opening a followed drama.
  final Map<String, int> followedEpisodeCounts;

  /// Latest observed public count. Episodes can become unavailable.
  final Map<String, int> followedLatestEpisodeCounts;
  final Map<String, WatchProgress> progressByWorkId;

  bool get hasTransferData =>
      favoriteWorkIds.isNotEmpty ||
      followedWorkIds.isNotEmpty ||
      progressByWorkId.isNotEmpty;

  bool hasFollowUpdate(String id) {
    final seen = followedEpisodeCounts[id];
    return seen != null && (followedLatestEpisodeCounts[id] ?? 0) > seen;
  }

  bool isFavorite(String workId) => favoriteWorkIds.contains(workId);

  bool isFollowed(String workId) => followedWorkIds.contains(workId);

  List<WatchProgress> get recentProgress {
    final items = progressByWorkId.values.toList()
      ..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
    return List.unmodifiable(items);
  }

  LibrarySnapshot copyWith({
    List<String>? searchHistory,
    bool? autoPlay,
    double? playbackSpeed,
    bool? compactPosters,
    bool? lightTheme,
    Set<String>? favoriteWorkIds,
    Set<String>? followedWorkIds,
    Map<String, int>? followedEpisodeCounts,
    Map<String, int>? followedLatestEpisodeCounts,
    Map<String, WatchProgress>? progressByWorkId,
  }) {
    return LibrarySnapshot(
      searchHistory: List.unmodifiable(searchHistory ?? this.searchHistory),
      autoPlay: autoPlay ?? this.autoPlay,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      compactPosters: compactPosters ?? this.compactPosters,
      lightTheme: lightTheme ?? this.lightTheme,
      favoriteWorkIds: Set.unmodifiable(
        favoriteWorkIds ?? this.favoriteWorkIds,
      ),
      followedWorkIds: Set.unmodifiable(
        followedWorkIds ?? this.followedWorkIds,
      ),
      followedEpisodeCounts: Map.unmodifiable(
        followedEpisodeCounts ?? this.followedEpisodeCounts,
      ),
      followedLatestEpisodeCounts: Map.unmodifiable(
        followedLatestEpisodeCounts ?? this.followedLatestEpisodeCounts,
      ),
      progressByWorkId: Map.unmodifiable(
        progressByWorkId ?? this.progressByWorkId,
      ),
    );
  }
}
