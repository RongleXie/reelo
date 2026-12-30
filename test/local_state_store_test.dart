import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/core/providers.dart';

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
}
