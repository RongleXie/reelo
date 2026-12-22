import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/data/hongguo_catalog_repository.dart';

void main() {
  test('production provider uses Hongguo as the default catalog source', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(defaultCatalogSourceId, 'hongguo');
    expect(defaultCatalogSourceName, '红果');
    expect(
      container.read(catalogRepositoryProvider),
      isA<HongguoCatalogRepository>(),
    );
  });
}
