import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/catalog_repository.dart';
import '../data/hongguo_source_adapter.dart';
import '../data/library_repository.dart';
import '../domain/models.dart';
import '../playback/player_backend.dart';

final deviceTypeProvider = FutureProvider<String?>((ref) async {
  const channel = MethodChannel('reelo.device');
  try {
    return await channel.invokeMethod<String>('deviceType');
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
});

/// The production catalog source. DemoCatalogRepository is only used by
/// tests and local preview overrides.
const defaultCatalogSourceId = HongguoSourceAdapter.sourceId;
const defaultCatalogSourceName = HongguoSourceAdapter.sourceName;

CatalogRepository createDefaultCatalogRepository() => HongguoSourceAdapter();

final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => createDefaultCatalogRepository(),
);

final libraryProvider = NotifierProvider<LibraryController, LibrarySnapshot>(
  LibraryController.new,
);

final libraryHydrationProvider = FutureProvider<bool>(
  (ref) => ref.watch(libraryProvider.notifier).ensureReady(),
);

final playerBackendProvider = Provider<PlayerBackend>(
  (ref) => HybridPlayerBackend(),
);
