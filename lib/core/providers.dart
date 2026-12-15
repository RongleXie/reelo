import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/catalog_repository.dart';
import '../data/hongguo_catalog_repository.dart';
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

final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => HongguoCatalogRepository(),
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
