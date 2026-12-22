import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/data/hongguo_catalog_repository.dart';
import 'package:reelo/data/hongguo_source_adapter.dart';
import 'package:reelo/domain/models.dart';

void main() {
  test('production provider uses Hongguo as the default catalog source', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(defaultCatalogSourceId, 'hongguo');
    expect(defaultCatalogSourceName, '红果');
    expect(
      container.read(catalogRepositoryProvider),
      isA<HongguoSourceAdapter>(),
    );
  });

  test('adapter accepts GuoApp-compatible Hongguo identifiers', () async {
    final adapter = HongguoSourceAdapter(repository: _FakeHongguoRepository());

    expect(await adapter.findWork('hongguo:123456'), isNull);
    expect(await adapter.findEpisode('hongguo:123456:v1_abcdefgh'), isNull);
  });
}

class _FakeHongguoRepository extends HongguoCatalogRepository {
  @override
  Future<Work?> findWork(String workId) async => null;

  @override
  Future<Episode?> findEpisode(String episodeId) async => null;
}
