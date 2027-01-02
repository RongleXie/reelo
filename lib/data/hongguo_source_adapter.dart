import '../core/cancellation_token.dart';
import '../domain/models.dart';
import 'catalog_repository.dart';
import 'hongguo_catalog_repository.dart';

/// Reelo's independent adapter for the GuoApp `hongguo` source identity.
///
/// The GuoApp module is GPL/private-repository code and is intentionally not
/// copied into this Apache-2.0 project. This adapter maps GuoApp-compatible
/// identifiers to Reelo's stable IDs, then delegates catalogue requests,
/// parsing and media validation to Reelo's own Hongguo implementation.
class HongguoSourceAdapter
    implements
        CatalogRepository,
        PreparableCatalog,
        PaginatedCatalogRepository,
        SearchableCatalogPages,
        RefreshableCatalog,
        CachedFeaturedCatalog,
        CachedWorkCatalog {
  HongguoSourceAdapter({HongguoCatalogRepository? repository})
    : _repository = repository ?? HongguoCatalogRepository();

  static const sourceId = 'hongguo';
  static const sourceName = '红果';
  final HongguoCatalogRepository _repository;

  @override
  String get searchScopeNotice => _repository.searchScopeNotice;

  @override
  bool get canSearchMore => _repository.canSearchMore;

  @override
  Future<List<Work>> featured() => _repository.featured();

  @override
  List<Work>? get cachedFeatured => _repository.cachedFeatured;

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
      _repository.refreshWork(canonicalId(workId));

  @override
  Work? cachedWork(String workId) =>
      _repository.cachedWork(canonicalId(workId));

  @override
  Future<Work?> findWork(String workId) =>
      _repository.findWork(canonicalId(workId));

  @override
  Future<Episode?> findEpisode(String episodeId) =>
      _repository.findEpisode(canonicalId(episodeId));

  @override
  Future<MediaAsset?> findAsset(
    String assetId, {
    CancellationToken? cancellation,
  }) => _repository.findAsset(canonicalId(assetId), cancellation: cancellation);

  @override
  Future<void> prepareAsset(String assetId) =>
      _repository.prepareAsset(canonicalId(assetId));

  @override
  void cancelPreparation({String? keep}) => _repository.cancelPreparation(
    keep: keep == null ? null : canonicalId(keep),
  );

  static String canonicalId(String value) {
    final trimmed = value.trim();
    for (final prefix in const ['hongguo:', 'hg-series-v1:']) {
      if (trimmed.startsWith(prefix)) {
        return 'hg:${trimmed.substring(prefix.length)}';
      }
    }
    return trimmed;
  }
}
