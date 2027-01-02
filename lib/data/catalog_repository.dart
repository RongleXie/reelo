import '../core/cancellation_token.dart';
import '../domain/models.dart';

abstract interface class CatalogRepository {
  Future<List<Work>> featured();

  Future<List<String>> genres();

  Future<List<Work>> byGenre(String genre);

  Future<List<Work>> search(String query);

  Future<Work?> findWork(String workId);

  Future<Episode?> findEpisode(String episodeId);

  Future<MediaAsset?> findAsset(
    String assetId, {
    CancellationToken? cancellation,
  });
}

abstract interface class PreparableCatalog {
  Future<void> prepareAsset(String assetId);
  void cancelPreparation({String? keep});
}

abstract interface class PaginatedCatalogRepository {
  String? get searchScopeNotice;
  Future<List<Work>> moreByGenre(String genre, int page);
}

abstract interface class SearchableCatalogPages {
  bool get canSearchMore;

  /// Returns all matches found so far, including earlier pages.
  Future<List<Work>> searchMore(String query);
  void cancelSearch();
}

abstract interface class RefreshableCatalog {
  Future<List<Work>> refreshFeatured();
  Future<Work?> refreshWork(String workId);
}

abstract interface class CachedFeaturedCatalog {
  /// The same valid snapshot returned by featured, or null after invalidation.
  List<Work>? get cachedFeatured;
}

abstract interface class CachedWorkCatalog {
  /// A valid resolved detail, never a directory preview.
  Work? cachedWork(String workId);
}

extension CatalogCapabilities on CatalogRepository {
  Work? cachedWork(String workId) => this is CachedWorkCatalog
      ? (this as CachedWorkCatalog).cachedWork(workId)
      : null;

  List<Work>? get cachedFeatured => this is CachedFeaturedCatalog
      ? (this as CachedFeaturedCatalog).cachedFeatured
      : null;

  String? get searchScopeNotice => this is PaginatedCatalogRepository
      ? (this as PaginatedCatalogRepository).searchScopeNotice
      : null;

  bool get supportsPagination => this is PaginatedCatalogRepository;

  bool get canSearchMore =>
      this is SearchableCatalogPages &&
      (this as SearchableCatalogPages).canSearchMore;

  Future<List<Work>> searchMore(String query) => this is SearchableCatalogPages
      ? (this as SearchableCatalogPages).searchMore(query)
      : search(query);

  void cancelSearch() {
    if (this is SearchableCatalogPages) {
      (this as SearchableCatalogPages).cancelSearch();
    }
  }

  Future<List<Work>> refreshFeatured() => this is RefreshableCatalog
      ? (this as RefreshableCatalog).refreshFeatured()
      : featured();

  Future<Work?> refreshWork(String workId) => this is RefreshableCatalog
      ? (this as RefreshableCatalog).refreshWork(workId)
      : findWork(workId);

  Future<List<Work>> moreByGenre(String genre, int page) =>
      this is PaginatedCatalogRepository
      ? (this as PaginatedCatalogRepository).moreByGenre(genre, page)
      : Future.value(const <Work>[]);
}

class DemoCatalogRepository implements CatalogRepository, CachedWorkCatalog {
  DemoCatalogRepository() : _works = _demoWorks;

  final List<Work> _works;

  @override
  Future<List<Work>> featured() async => List.unmodifiable(_works);

  @override
  Future<List<String>> genres() async {
    final values = <String>{for (final work in _works) ...work.genres};
    return List.unmodifiable(values);
  }

  @override
  Future<List<Work>> byGenre(String genre) async {
    if (genre.isEmpty) return featured();
    return List.unmodifiable(
      _works.where((work) => work.genres.contains(genre)),
    );
  }

  @override
  Future<List<Work>> search(String query) async {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return featured();
    return List.unmodifiable(
      _works.where(
        (work) =>
            work.title.toLowerCase().contains(normalized) ||
            work.tagline.toLowerCase().contains(normalized) ||
            work.genres.any(
              (genre) => genre.toLowerCase().contains(normalized),
            ),
      ),
    );
  }

  @override
  Future<Work?> findWork(String workId) async => cachedWork(workId);

  @override
  Work? cachedWork(String workId) {
    for (final work in _works) {
      if (work.id == workId) return work;
    }
    return null;
  }

  @override
  Future<Episode?> findEpisode(String episodeId) async {
    for (final work in _works) {
      for (final episode in work.episodes) {
        if (episode.id == episodeId) return episode;
      }
    }
    return null;
  }

  @override
  Future<MediaAsset?> findAsset(
    String assetId, {
    CancellationToken? cancellation,
  }) async {
    if (cancellation?.isCancelled == true) return null;
    for (final work in _works) {
      for (final episode in work.episodes) {
        if (episode.assetId == assetId) {
          return MediaAsset(
            id: assetId,
            workId: work.id,
            episodeId: episode.id,
            displayName: '${work.title} ${episode.title}',
            path: 'assets/demo/reelo-synthetic.mp4',
            mimeType: 'video/mp4',
            duration: episode.duration,
            redistributable: true,
          );
        }
      }
    }
    return null;
  }
}

const _demoWorks = <Work>[
  Work(
    id: 'summer-letter',
    posterAsset: 'assets/artwork/summer-poster.webp',
    featureAsset: 'assets/artwork/summer-feature.webp',
    wideAsset: 'assets/artwork/summer-wide.webp',
    title: '夏风有信',
    tagline: '一封迟到的信，吹回盛夏的心动。',
    description: '摄影师林知夏回到海边小城，和多年未见的旧友重新遇见。',
    genres: ['甜宠', '治愈'],
    badge: '今日热播',
    accentColor: 0xFFFFB85C,
    posterColors: [0xFF8A3F53, 0xFFED8A66, 0xFFFFC977],
    episodes: [
      Episode(
        id: 'summer-letter-01',
        workId: 'summer-letter',
        number: 1,
        title: '海风吹来的重逢',
        duration: Duration(seconds: 45),
        assetId: 'summer-letter-01',
      ),
      Episode(
        id: 'summer-letter-02',
        workId: 'summer-letter',
        number: 2,
        title: '旧相机里的秘密',
        duration: Duration(seconds: 45),
        assetId: 'summer-letter-02',
      ),
      Episode(
        id: 'summer-letter-03',
        workId: 'summer-letter',
        number: 3,
        title: '把心事交给晚风',
        duration: Duration(seconds: 45),
        assetId: 'summer-letter-03',
      ),
    ],
  ),
  Work(
    id: 'rain-echo',
    posterAsset: 'assets/artwork/rain-poster.webp',
    featureAsset: 'assets/artwork/rain-feature.webp',
    wideAsset: 'assets/artwork/rain-wide.webp',
    title: '雨夜回声',
    tagline: '真相落在雨里，回声指向唯一的答案。',
    description: '电台主播沈宁收到一段匿名录音，追查时发现它与自己的旧案有关。',
    genres: ['悬疑', '都市'],
    badge: '悬疑新作',
    accentColor: 0xFF67D7E9,
    posterColors: [0xFF122C4A, 0xFF1A6C87, 0xFF8CD7D7],
    episodes: [
      Episode(
        id: 'rain-echo-01',
        workId: 'rain-echo',
        number: 1,
        title: '凌晨三点的录音',
        duration: Duration(seconds: 45),
        assetId: 'rain-echo-01',
      ),
      Episode(
        id: 'rain-echo-02',
        workId: 'rain-echo',
        number: 2,
        title: '没有寄出的信',
        duration: Duration(seconds: 45),
        assetId: 'rain-echo-02',
      ),
      Episode(
        id: 'rain-echo-03',
        workId: 'rain-echo',
        number: 3,
        title: '回声背后的人',
        duration: Duration(seconds: 45),
        assetId: 'rain-echo-03',
      ),
    ],
  ),
  Work(
    id: 'city-blueprint',
    posterAsset: 'assets/artwork/city-poster.webp',
    featureAsset: 'assets/artwork/city-feature.webp',
    wideAsset: 'assets/artwork/city-wide.webp',
    title: '城市改造计划',
    tagline: '把旧街区变成新生活，也把彼此变成更好的人。',
    description: '建筑师顾言和社区策划人乔乔，在一场旧城更新中重新认识生活的方向。',
    genres: ['女性成长', '职场'],
    badge: '口碑精选',
    accentColor: 0xFFB98BFF,
    posterColors: [0xFF3E2967, 0xFF6950A9, 0xFFE6A7D0],
    episodes: [
      Episode(
        id: 'city-blueprint-01',
        workId: 'city-blueprint',
        number: 1,
        title: '从一张蓝图开始',
        duration: Duration(seconds: 45),
        assetId: 'city-blueprint-01',
      ),
      Episode(
        id: 'city-blueprint-02',
        workId: 'city-blueprint',
        number: 2,
        title: '把旧巷留给春天',
        duration: Duration(seconds: 45),
        assetId: 'city-blueprint-02',
      ),
      Episode(
        id: 'city-blueprint-03',
        workId: 'city-blueprint',
        number: 3,
        title: '答案在屋顶花园',
        duration: Duration(seconds: 45),
        assetId: 'city-blueprint-03',
      ),
    ],
  ),
];
