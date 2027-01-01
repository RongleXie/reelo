import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/data/library_repository.dart';
import 'package:reelo/data/local_state_store.dart';

const _savedLibrary = {
  'schemaVersion': 1,
  'favoriteWorkIds': ['summer-letter'],
  'followedWorkIds': ['summer-letter'],
  'followedEpisodeCounts': {'summer-letter': 3},
  'followedLatestEpisodeCounts': {'summer-letter': 5},
  'searchHistory': ['夏风', '悬疑'],
  'autoPlay': false,
  'playbackSpeed': 1.5,
  'compactPosters': true,
  'lightTheme': true,
  'progress': [
    {
      'workId': 'summer-letter',
      'episodeId': 'summer-letter-02',
      'positionMs': 42000,
      'durationMs': 90000,
      'updatedAt': '2026-12-30T00:00:00.000Z',
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('reelo.storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'default native store restores and persists the complete library',
    () async {
      var persisted = jsonEncode(_savedLibrary);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'readState') return persisted;
        if (call.method == 'writeState') persisted = call.arguments as String;
        return null;
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = container.read(libraryProvider.notifier);
      await controller.ensureReady();
      await controller.toggleFavorite('rain-echo');

      final restored = ProviderContainer();
      addTearDown(restored.dispose);
      final snapshot = await restored
          .read(libraryProvider.notifier)
          .savedSnapshot();
      expect(snapshot.favoriteWorkIds, {'summer-letter', 'rain-echo'});
      expect(snapshot.followedWorkIds, {'summer-letter'});
      expect(snapshot.followedEpisodeCounts, {'summer-letter': 3});
      expect(snapshot.followedLatestEpisodeCounts, {'summer-letter': 5});
      expect(snapshot.searchHistory, ['夏风', '悬疑']);
      expect(snapshot.autoPlay, isFalse);
      expect(snapshot.playbackSpeed, 1.5);
      expect(snapshot.compactPosters, isTrue);
      expect(snapshot.lightTheme, isTrue);
      final progress = snapshot.progressByWorkId['summer-letter']!;
      expect(progress.episodeId, 'summer-letter-02');
      expect(progress.position, const Duration(seconds: 42));
      expect(progress.duration, const Duration(seconds: 90));
      expect(progress.updatedAt, DateTime.utc(2026, 12, 30));
    },
  );

  test('default native write failure rolls back and allows retry', () async {
    final original = jsonEncode(_savedLibrary);
    var persisted = original;
    var failWrite = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'readState') return persisted;
      if (call.method == 'writeState') {
        if (failWrite) throw PlatformException(code: 'storage_full');
        persisted = call.arguments as String;
      }
      return null;
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final controller = container.read(libraryProvider.notifier);

    await expectLater(
      controller.toggleFavorite('rain-echo'),
      throwsA(isA<PlatformException>()),
    );
    expect(persisted, original);
    expect(container.read(libraryProvider).favoriteWorkIds, {'summer-letter'});

    failWrite = false;
    await controller.toggleFavorite('rain-echo');
    expect(container.read(libraryProvider).favoriteWorkIds, {
      'summer-letter',
      'rain-echo',
    });
    expect((jsonDecode(persisted) as Map<String, dynamic>)['favoriteWorkIds'], [
      'summer-letter',
      'rain-echo',
    ]);
  });

  test(
    'default native read failure blocks writes until explicit retry',
    () async {
      var failRead = true;
      var writes = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'readState') {
          if (failRead) throw PlatformException(code: 'storage_denied');
          return jsonEncode(_savedLibrary);
        }
        if (call.method == 'writeState') writes++;
        return null;
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final controller = container.read(libraryProvider.notifier);

      await expectLater(
        controller.ensureReady(),
        throwsA(isA<PlatformException>()),
      );
      await expectLater(
        controller.toggleFavorite('rain-echo'),
        throwsA(isA<PlatformException>()),
      );
      expect(writes, 0);
      expect(container.read(libraryProvider).favoriteWorkIds, isEmpty);

      failRead = false;
      expect(await controller.retryHydration(), isFalse);
      expect(container.read(libraryProvider).favoriteWorkIds, {
        'summer-letter',
      });
    },
  );

  test('old schema tabs reject stale favorites', () async {
    final shared = _SharedLibrary(
      jsonEncode({
        'schemaVersion': 1,
        'favoriteWorkIds': ['summer-letter'],
        'progress': <Object>[],
      }),
    );
    final first = _libraryTab(shared);
    final second = _libraryTab(shared);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final a = first.read(libraryProvider.notifier);
    final b = second.read(libraryProvider.notifier);
    await Future.wait([a.ensureReady(), b.ensureReady()]);

    await a.toggleFavorite('rain-echo');
    await expectLater(
      b.toggleFavorite('night-train'),
      throwsA(isA<LocalStateConflict>()),
    );
    expect(b.hasStorageConflict, isTrue);
    expect(shared.writes, 1);
    expect(second.read(libraryProvider).favoriteWorkIds, {'summer-letter'});
    await expectLater(
      b.toggleFavorite('another-work'),
      throwsA(isA<LocalStateConflict>()),
    );
    expect(shared.attempts, 2);

    expect(await b.retryHydration(), isFalse);
    expect(b.hasStorageConflict, isFalse);
    expect(second.read(libraryProvider).favoriteWorkIds, {
      'summer-letter',
      'rain-echo',
    });
    await b.toggleFavorite('night-train');
    expect((jsonDecode(shared.encoded!) as Map)['favoriteWorkIds'], [
      'summer-letter',
      'rain-echo',
      'night-train',
    ]);
  });

  test('restore rejects stale queued mutations', () async {
    final shared = _SharedLibrary(jsonEncode(_savedLibrary));
    final first = _libraryTab(shared);
    final second = _libraryTab(shared);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final a = first.read(libraryProvider.notifier);
    final b = second.read(libraryProvider.notifier);
    await Future.wait([a.ensureReady(), b.ensureReady()]);
    final original = second.read(libraryProvider);
    final replacement = original.copyWith(
      favoriteWorkIds: {'rain-echo'},
      searchHistory: ['restored'],
      lightTheme: false,
    );
    await a.replaceBackup(replacement);
    final restored = shared.encoded;

    final preference = b.setAppearance(lightTheme: false);
    final queuedRestore = b.replaceBackup(original);
    await Future.wait([
      expectLater(preference, throwsA(isA<LocalStateConflict>())),
      expectLater(queuedRestore, throwsA(isA<LocalStateConflict>())),
    ]);
    expect(shared.encoded, restored);
    expect(shared.attempts, 2);
    await expectLater(b.savedSnapshot(), throwsA(isA<LocalStateConflict>()));

    final reads = shared.reads;
    await Future.wait([b.retryHydration(), b.retryHydration()]);
    expect(shared.reads, reads + 1);
    final reread = await b.savedSnapshot();
    expect(reread.favoriteWorkIds, {'rain-echo'});
    expect(reread.searchHistory, ['restored']);
    expect(reread.followedWorkIds, original.followedWorkIds);
    expect(reread.progressByWorkId.keys, original.progressByWorkId.keys);
    expect(shared.encoded, restored);

    // A new, explicit confirmation may replace the complete snapshot.
    await b.replaceBackup(original);
    final restoredAgain = _libraryTab(shared);
    addTearDown(restoredAgain.dispose);
    final result = await restoredAgain
        .read(libraryProvider.notifier)
        .savedSnapshot();
    expect(result.favoriteWorkIds, original.favoriteWorkIds);
    expect(result.followedWorkIds, original.followedWorkIds);
    expect(result.followedEpisodeCounts, original.followedEpisodeCounts);
    expect(
      result.followedLatestEpisodeCounts,
      original.followedLatestEpisodeCounts,
    );
    expect(result.searchHistory, original.searchHistory);
    expect(result.autoPlay, original.autoPlay);
    expect(result.playbackSpeed, original.playbackSpeed);
    expect(result.compactPosters, original.compactPosters);
    expect(result.lightTheme, original.lightTheme);
    final progress = result.progressByWorkId['summer-letter']!;
    expect(progress.episodeId, 'summer-letter-02');
    expect(progress.position, const Duration(seconds: 42));
    expect(progress.duration, const Duration(seconds: 90));
    expect(progress.updatedAt, DateTime.utc(2026, 12, 30));
  });

  test('failed reread blocks writes until retry', () async {
    final shared = _SharedLibrary(jsonEncode(_savedLibrary));
    final first = _libraryTab(shared);
    final second = _libraryTab(shared);
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final a = first.read(libraryProvider.notifier);
    final b = second.read(libraryProvider.notifier);
    await Future.wait([a.ensureReady(), b.ensureReady()]);
    await a.toggleFavorite('rain-echo');
    await expectLater(
      b.toggleFavorite('night-train'),
      throwsA(isA<LocalStateConflict>()),
    );
    final writes = shared.attempts;
    shared.denyRead = true;
    await expectLater(b.retryHydration(), throwsStateError);
    await expectLater(b.toggleFavorite('night-train'), throwsStateError);
    expect(shared.attempts, writes);

    shared.denyRead = false;
    shared.encoded = null;
    await b.retryHydration();
    expect((await b.savedSnapshot()).favoriteWorkIds, isEmpty);
    shared.denyWrite = true;
    await expectLater(b.toggleFavorite('night-train'), throwsStateError);
    expect((await b.savedSnapshot()).favoriteWorkIds, isEmpty);
    expect(shared.encoded, isNull);
    shared.denyWrite = false;
    await b.toggleFavorite('night-train');
    expect((await b.savedSnapshot()).favoriteWorkIds, {'night-train'});
  });
}

ProviderContainer _libraryTab(_SharedLibrary shared) => ProviderContainer(
  overrides: [
    libraryProvider.overrideWith(
      () => LibraryController(store: _TabStateStore(shared)),
    ),
  ],
);

class _SharedLibrary {
  _SharedLibrary(this.encoded);

  String? encoded;
  int reads = 0;
  int attempts = 0;
  int writes = 0;
  bool denyRead = false;
  bool denyWrite = false;
}

// Model the storage boundary's serialized compare-and-set for controller tests.
// Browser regressions must also exercise the actual IndexedDB scope.
class _TabStateStore extends LocalStateStore {
  _TabStateStore(this.shared);

  final _SharedLibrary shared;
  String? _lastEncoded;

  @override
  Future<Map<String, dynamic>?> read() async {
    shared.reads++;
    if (shared.denyRead) throw StateError('Read denied');
    _lastEncoded = shared.encoded;
    return _lastEncoded == null
        ? null
        : jsonDecode(_lastEncoded!) as Map<String, dynamic>;
  }

  @override
  Future<void> write(Map<String, dynamic> value) async {
    shared.attempts++;
    if (shared.encoded != _lastEncoded) throw const LocalStateConflict();
    if (shared.denyWrite) throw StateError('Write denied');
    shared.encoded = jsonEncode(value);
    _lastEncoded = shared.encoded;
    shared.writes++;
  }
}
