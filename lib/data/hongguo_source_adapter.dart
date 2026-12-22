import '../core/cancellation_token.dart';
import '../domain/models.dart';
import 'catalog_repository.dart';
import 'hongguo_catalog_repository.dart';

/// Reelo's independent compatibility layer for the GuoApp `hongguo` source.
///
/// The GuoApp module is GPL/private-repository code and is intentionally not
/// copied into this Apache-2.0 project. This adapter keeps the public source
/// identity and accepts the stable GuoApp-style IDs while delegating network
/// parsing and media validation to Reelo's own Hongguo implementation.
class HongguoSourceAdapter
    implements
        CatalogRepository,
        PreparableCatalog,
        PaginatedCatalogRepository,
        SearchableCatalogPages,
        RefreshableCatalog {
  HongguoSourceAdapter({HongguoCatalogRepository? repository})
    : _repository = repository ?? HongguoCatalogRepository();

  static const sourceId = 'hongguo';
  static const sourceName = '红果';
  static const capabilities = <String>{
    'search',
    'recommendations',
    'catalogState',
    'cover',
  };

  final HongguoCatalogRepository _repository;

  CatalogRepository get repository => _repository;

  @override
  String get searchScopeNotice => _repository.searchScopeNotice;

  @override
  bool get canSearchMore => _repository.canSearchMore;

  @override
  Future<List<Work>> featured() => _repository.featured();

  @override
  Future<List<String>> genres() => _repository.genres();

  @override
  Future<List<Work>> byGenre(String genre) => _repository.byGenre(genre);

  @override
  Future<List<Work>> moreByGenre(String genre, int page) =>
      _repository.moreByGenre(genre, page);

  @override
  Future<List<Work>> search(String query) => _repository.search(query);

  @override
  Future<List<Work>> searchMore(String query) => _repository.searchMore(query);

  @override
  void cancelSearch() => _repository.cancelSearch();

  @override
  Future<List<Work>> refreshFeatured() => _repository.refreshFeatured();

  @override
  Future<Work?> refreshWork(String workId) =>
      _repository.refreshWork(_normalizeWorkId(workId));

  @override
  Future<Work?> findWork(String workId) =>
      _repository.findWork(_normalizeWorkId(workId));

  @override
  Future<Episode?> findEpisode(String episodeId) =>
      _repository.findEpisode(_normalizeEpisodeId(episodeId));

  @override
  Future<MediaAsset?> findAsset(
    String assetId, {
    CancellationToken? cancellation,
  }) => _repository.findAsset(
    _normalizeEpisodeId(assetId),
    cancellation: cancellation,
  );

  @override
  Future<void> prepareAsset(String assetId) =>
      _repository.prepareAsset(_normalizeEpisodeId(assetId));

  @override
  void cancelPreparation({String? keep}) => _repository.cancelPreparation(
    keep: keep == null ? null : _normalizeEpisodeId(keep),
  );

  String _normalizeWorkId(String value) {
    final trimmed = value.trim();
    if (trimmed.startsWith('hongguo:')) {
      return 'hg:${trimmed.substring('hongguo:'.length)}';
    }
    if (trimmed.startsWith('hg-series-v1:')) {
      return 'hg:${trimmed.substring('hg-series-v1:'.length)}';
    }
    return trimmed;
  }

  String _normalizeEpisodeId(String value) {
    final trimmed = value.trim();
    if (trimmed.startsWith('hongguo:')) {
      return 'hg:${trimmed.substring('hongguo:'.length)}';
    }
    if (trimmed.startsWith('hg-series-v1:')) {
      return 'hg:${trimmed.substring('hg-series-v1:'.length)}';
    }
    return trimmed;
  }
}
