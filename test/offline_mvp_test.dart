import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/data/library_repository.dart';
import 'package:reelo/data/local_state_store.dart';
import 'package:reelo/domain/models.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/playback/player_backend.dart';

class _FollowStore extends LocalStateStore {
  Map<String, dynamic>? data;

  @override
  Future<Map<String, dynamic>?> read() async => data;

  @override
  Future<void> write(Map<String, dynamic> value) async => data = value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('offline catalog resolves every episode to packaged media', () async {
    final catalog = DemoCatalogRepository();
    final works = await catalog.featured();
    expect(works, hasLength(3));

    final episodeIds = <String>{};
    for (final work in works) {
      for (final episode in work.episodes) {
        expect(episodeIds.add(episode.id), isTrue);
        final asset = await catalog.findAsset(episode.assetId);
        expect(asset, isNotNull);
        expect(asset!.redistributable, isTrue);
        expect(asset.path, 'assets/demo/reelo-synthetic.mp4');
        expect(asset.mimeType, 'video/mp4');
        expect(asset.duration, episode.duration);
      }
    }
    expect(episodeIds, hasLength(9));

    final media = await rootBundle.load('assets/demo/reelo-synthetic.mp4');
    expect(media.lengthInBytes, greaterThan(100000));
  });

  test(
    'catalog search, categories and missing IDs resolve consistently',
    () async {
      final catalog = DemoCatalogRepository();
      final works = await catalog.featured();
      expect(works.map((work) => work.id).toSet(), hasLength(works.length));
      expect(await catalog.genres(), containsAll(['甜宠', '悬疑', '职场']));
      expect((await catalog.search('  夏风  ')).map((work) => work.id), [
        'summer-letter',
      ]);
      expect((await catalog.byGenre('悬疑')).map((work) => work.id), [
        'rain-echo',
      ]);
      expect(await catalog.search('不存在的剧名'), isEmpty);
      expect(await catalog.byGenre('不存在的题材'), isEmpty);
      expect(await catalog.findWork('missing'), isNull);
      expect(await catalog.findEpisode('missing'), isNull);
      expect(await catalog.findAsset('missing'), isNull);
    },
  );

  test('fake player clamps seek and publishes playback state', () async {
    final asset = MediaAsset(
      id: 'sample',
      workId: 'sample-work',
      episodeId: 'sample-episode',
      displayName: 'Offline sample',
      path: 'assets/demo/reelo-synthetic.mp4',
      mimeType: 'video/mp4',
      duration: const Duration(seconds: 45),
      redistributable: true,
    );
    final session = await FakePlayerBackend().open(asset) as FakePlayerSession;
    expect(session.currentEvent.status, PlayerStatus.ready);
    expect(session.duration, asset.duration);
    final statuses = <PlayerStatus>[];
    final subscription = session.events.listen((event) {
      statuses.add(event.status);
    });

    await session.seek(const Duration(hours: 1));
    expect(session.position, session.duration);
    await session.play();
    await Future<void>.delayed(Duration.zero);
    expect(statuses, contains(PlayerStatus.playing));
    await session.pause();
    expect(statuses, contains(PlayerStatus.paused));

    await subscription.cancel();
    await session.dispose();
  });

  test('recent watch progress is ordered by most recently updated', () {
    final snapshot = LibrarySnapshot(
      progressByWorkId: {
        'older-work': WatchProgress(
          workId: 'older-work',
          episodeId: 'older-episode',
          position: const Duration(seconds: 10),
          duration: const Duration(seconds: 45),
          updatedAt: DateTime(2026, 12, 10),
        ),
        'newer-work': WatchProgress(
          workId: 'newer-work',
          episodeId: 'newer-episode',
          position: const Duration(seconds: 20),
          duration: const Duration(seconds: 45),
          updatedAt: DateTime(2026, 12, 11),
        ),
      },
    );

    expect(snapshot.recentProgress.map((item) => item.workId), [
      'newer-work',
      'older-work',
    ]);
  });

  test('followed works persist with an episode count', () async {
    final store = _FollowStore();
    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(() => LibraryController(store: store)),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(libraryProvider.notifier);

    await controller.toggleFollow('summer-letter', availableEpisodeCount: 3);
    expect(container.read(libraryProvider).followedWorkIds, {'summer-letter'});
    expect(container.read(libraryProvider).followedEpisodeCounts, {
      'summer-letter': 3,
    });

    final restored = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(
          () => LibraryController(store: _FollowStore()..data = store.data),
        ),
      ],
    );
    addTearDown(restored.dispose);
    await restored.read(libraryProvider.notifier).ensureReady();
    expect(restored.read(libraryProvider).followedWorkIds, {'summer-letter'});
    expect(restored.read(libraryProvider).followedEpisodeCounts, {
      'summer-letter': 3,
    });
    await restored.read(libraryProvider.notifier).recordFollowedEpisodeCounts({
      'summer-letter': 5,
    });
    expect(restored.read(libraryProvider).followedLatestEpisodeCounts, {
      'summer-letter': 5,
    });
  });

  test('local storage write errors are surfaced', () async {
    const channel = MethodChannel('reelo.storage.write-failure-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'writeState') {
        throw PlatformException(code: 'storage_unavailable');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await expectLater(
      LocalStateStore(channel: channel).write({'schemaVersion': 1}),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'storage_unavailable',
        ),
      ),
    );
  });

  test('library mutations propagate local persistence errors', () async {
    const channel = MethodChannel('reelo.storage.library-write-failure-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'writeState') {
        throw PlatformException(code: 'disk_full');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(
          () => LibraryController(store: LocalStateStore(channel: channel)),
        ),
      ],
    );
    addTearDown(container.dispose);

    await expectLater(
      container.read(libraryProvider.notifier).toggleFavorite('sample-work'),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'disk_full',
        ),
      ),
    );
    expect(container.read(libraryProvider).isFavorite('sample-work'), isFalse);
  });

  test('local storage read errors block mutations until retry', () async {
    const channel = MethodChannel('reelo.storage.read-failure-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var writeCount = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'readState') {
        throw PlatformException(code: 'storage_unavailable');
      }
      if (call.method == 'writeState') writeCount++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(
          () => LibraryController(store: LocalStateStore(channel: channel)),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(libraryProvider.notifier);

    await expectLater(
      controller.toggleFavorite('new-work'),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'storage_unavailable',
        ),
      ),
    );

    expect(writeCount, 0);
    expect(container.read(libraryProvider).favoriteWorkIds, isEmpty);
  });

  test('a missing native store rejects both reads and writes', () async {
    const channel = MethodChannel('reelo.storage.missing-plugin-test');
    final store = LocalStateStore(channel: channel);
    await expectLater(store.read(), throwsA(isA<MissingPluginException>()));
    await expectLater(store.write({}), throwsA(isA<MissingPluginException>()));
  });

  test('preview storage round trips a snapshot', () async {
    final store = PreviewStateStore();
    final snapshot = {
      'schemaVersion': 1,
      'favoriteWorkIds': ['fallback'],
    };

    await store.write(snapshot);

    expect(await store.read(), snapshot);
  });

  test('an empty native store does not restore the preview fallback', () async {
    await PreviewStateStore().write({
      'schemaVersion': 1,
      'favoriteWorkIds': ['preview-only'],
    });

    const nativeChannel = MethodChannel('reelo.storage.empty-native-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(nativeChannel, (call) async => '');
    addTearDown(() => messenger.setMockMethodCallHandler(nativeChannel, null));

    expect(await LocalStateStore(channel: nativeChannel).read(), isNull);
  });

  test('library mutations wait for the saved snapshot to hydrate', () async {
    const channel = MethodChannel('reelo.storage.hydration-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final readStarted = Completer<void>();
    final releaseRead = Completer<void>();
    String? persistedState;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'readState') {
        if (!readStarted.isCompleted) readStarted.complete();
        await releaseRead.future;
        return jsonEncode({
          'schemaVersion': 1,
          'favoriteWorkIds': ['saved-work'],
          'progress': [],
        });
      }
      if (call.method == 'writeState') {
        persistedState = call.arguments as String;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(
          () => LibraryController(store: LocalStateStore(channel: channel)),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(libraryProvider);
    await readStarted.future;

    final toggle = container
        .read(libraryProvider.notifier)
        .toggleFavorite('saved-work');
    releaseRead.complete();
    await toggle;

    expect(container.read(libraryProvider).isFavorite('saved-work'), isFalse);
    expect(jsonDecode(persistedState!)['favoriteWorkIds'], isEmpty);
  });

  test(
    'library writes remain ordered and persist the latest snapshot',
    () async {
      const channel = MethodChannel('reelo.storage.write-order-test');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final writes = <Map<String, dynamic>>[];
      final firstWriteStarted = Completer<void>();
      final releaseFirstWrite = Completer<void>();
      Map<String, dynamic>? persistedState;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'readState') return null;
        if (call.method == 'writeState') {
          final snapshot =
              jsonDecode(call.arguments as String) as Map<String, dynamic>;
          writes.add(snapshot);
          if (writes.length == 1) {
            firstWriteStarted.complete();
            await releaseFirstWrite.future;
          }
          persistedState = snapshot;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final container = ProviderContainer(
        overrides: [
          libraryProvider.overrideWith(
            () => LibraryController(store: LocalStateStore(channel: channel)),
          ),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(libraryProvider.notifier);

      final first = controller.toggleFavorite('saved-work');
      await firstWriteStarted.future;
      final second = controller.saveProgress(
        workId: 'saved-work',
        episodeId: 'episode-2',
        position: const Duration(seconds: 12),
        duration: const Duration(seconds: 45),
      );
      await Future<void>.delayed(Duration.zero);
      expect(writes, hasLength(1));
      releaseFirstWrite.complete();
      await Future.wait([first, second]);

      expect(writes, hasLength(2));
      expect(writes.first['favoriteWorkIds'], ['saved-work']);
      expect(writes.first['progress'], isEmpty);
      expect(writes.last['progress'], hasLength(1));
      expect(persistedState, writes.last);
      expect(
        container
            .read(libraryProvider)
            .progressByWorkId['saved-work']
            ?.episodeId,
        'episode-2',
      );
    },
  );

  test(
    'library snapshot restores favorites and progress in a new container',
    () async {
      const channel = MethodChannel('reelo.storage.round-trip-test');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? persistedState;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'readState') return persistedState ?? '';
        if (call.method == 'writeState') {
          persistedState = call.arguments as String;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final original = ProviderContainer(
        overrides: [
          libraryProvider.overrideWith(
            () => LibraryController(store: LocalStateStore(channel: channel)),
          ),
        ],
      );
      final controller = original.read(libraryProvider.notifier);
      await controller.toggleFavorite('summer-letter');
      await controller.saveProgress(
        workId: 'summer-letter',
        episodeId: 'summer-letter-02',
        position: const Duration(seconds: 17),
        duration: const Duration(seconds: 45),
      );
      original.dispose();

      final restored = ProviderContainer(
        overrides: [
          libraryProvider.overrideWith(
            () => LibraryController(store: LocalStateStore(channel: channel)),
          ),
        ],
      );
      addTearDown(restored.dispose);
      await restored.read(libraryProvider.notifier).ensureReady();
      final snapshot = restored.read(libraryProvider);
      expect(snapshot.isFavorite('summer-letter'), isTrue);
      final progress = snapshot.progressByWorkId['summer-letter']!;
      expect(progress.episodeId, 'summer-letter-02');
      expect(progress.position, const Duration(seconds: 17));
      expect(progress.duration, const Duration(seconds: 45));
    },
  );

  test('corrupt saved state hydrates as an empty library', () async {
    const channel = MethodChannel('reelo.storage.corrupt-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var readCount = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'readState') {
        readCount++;
        return '{invalid-json';
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(
          () => LibraryController(store: LocalStateStore(channel: channel)),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(libraryProvider);
    expect(
      await container.read(libraryProvider.notifier).ensureReady(),
      isTrue,
    );
    await container.read(libraryProvider.notifier).toggleFavorite('new-work');

    expect(container.read(libraryProvider).favoriteWorkIds, {'new-work'});
    expect(readCount, 1);
  });

  test('OHOS invalid texture releases only a valid player ID', () async {
    const channel = MethodChannel('reelo.player.invalid-texture-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final backend = OhosPlayerBackend(methodChannel: channel);
    final released = <int>[];
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    for (final response in [
      {'playerId': 5},
      {'playerId': 6, 'textureId': 'unavailable'},
      {'playerId': 7, 'textureId': -1},
      {'playerId': 0, 'textureId': 42},
      {'textureId': 42},
    ]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'create') return response;
        expect(call.method, 'dispose');
        released.add(call.arguments['playerId'] as int);
        return null;
      });
      await expectLater(
        backend.open(_testAsset()),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'invalid_player_session',
          ),
        ),
      );
    }
    expect(released, [5, 6, 7]);
  });

  test('OHOS open failure disposes the allocated native player', () async {
    const methodChannel = MethodChannel('reelo.player.open-failure-test');
    const eventChannel = EventChannel('reelo.player/events/open-failure-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(methodChannel, (call) async {
      calls.add(call.method);
      if (call.method == 'create') {
        return {'playerId': 7, 'textureId': 42};
      }
      if (call.method == 'open') {
        throw PlatformException(code: 'open_failed');
      }
      return null;
    });
    messenger.setMockStreamHandler(
      eventChannel,
      MockStreamHandler.inline(onListen: (_, __) {}),
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(methodChannel, null);
      messenger.setMockStreamHandler(eventChannel, null);
    });

    await expectLater(
      OhosPlayerBackend(
        methodChannel: methodChannel,
        eventChannelFactory: (_) => eventChannel,
      ).open(_testAsset()),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'open_failed',
        ),
      ),
    );

    expect(calls, ['create', 'open', 'dispose']);
  });

  test(
    'OHOS disposal follows native release even when unsubscribe stalls',
    () async {
      const methods = MethodChannel('reelo.player.slow-cancel');
      const events = EventChannel('reelo.player/events/slow-cancel');
      const control = MethodChannel('reelo.player/events/slow-cancel');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final cancel = Completer<void>();
      final release = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(control, (call) async {
        calls.add(call.method);
        if (call.method == 'cancel') await cancel.future;
        return null;
      });
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call.method);
        await release.future;
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(control, null);
        messenger.setMockMethodCallHandler(methods, null);
      });
      final session = OhosPlayerSession(
        channel: methods,
        eventChannel: events,
        playerId: 3,
        textureId: 13,
      );
      await Future<void>.delayed(Duration.zero);
      final stopped = session.dispose();
      expect(session.dispose(), same(stopped));
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['listen', 'cancel', 'dispose']);
      expect(session.currentEvent.status, isNot(PlayerStatus.disposed));
      release.complete();
      await Future<void>.delayed(Duration.zero);
      expect(session.currentEvent.status, PlayerStatus.disposed);
      cancel.complete();
      await stopped;
    },
  );

  test(
    'OHOS propagates the same failed stop to all disposal callers',
    () async {
      const methods = MethodChannel('reelo.player.failed-dispose');
      const events = EventChannel('reelo.player/events/failed-dispose');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final released = <int>[];
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, __) {}),
      );
      messenger.setMockMethodCallHandler(methods, (call) async {
        released.add(call.arguments['playerId'] as int);
        throw PlatformException(code: 'player_stopping');
      });
      addTearDown(() {
        messenger.setMockStreamHandler(events, null);
        messenger.setMockMethodCallHandler(methods, null);
      });
      final session = OhosPlayerSession(
        channel: methods,
        eventChannel: events,
        playerId: 9,
        textureId: 19,
      );
      final failure = throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'player_stopping',
        ),
      );
      await expectLater(session.dispose(), failure);
      await expectLater(session.dispose(), failure);
      expect(released, [9]);
    },
  );

  test(
    'OHOS session disposal is idempotent and closes event delivery',
    () async {
      const methodChannel = MethodChannel('reelo.player.dispose-test');
      const eventChannel = EventChannel('reelo.player/events/dispose-test');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      MockStreamHandlerEventSink? eventSink;
      messenger.setMockMethodCallHandler(methodChannel, (call) async {
        calls.add(call.method);
        if (call.method == 'create') {
          return {'playerId': 8, 'textureId': 43};
        }
        return null;
      });
      messenger.setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(onListen: (_, events) => eventSink = events),
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(methodChannel, null);
        messenger.setMockStreamHandler(eventChannel, null);
      });

      final session = await OhosPlayerBackend(
        methodChannel: methodChannel,
        eventChannelFactory: (_) => eventChannel,
      ).open(_testAsset());
      await Future<void>.delayed(Duration.zero);
      eventSink!.success({
        'status': 'playing',
        'positionMs': 1000,
        'durationMs': 45000,
      });
      await Future<void>.delayed(Duration.zero);
      expect(session.currentEvent.status, PlayerStatus.playing);
      expect(session.currentEvent.position, const Duration(seconds: 1));

      final statuses = <PlayerStatus>[];
      final subscription = session.events.listen(
        (event) => statuses.add(event.status),
      );

      await session.dispose();
      await session.dispose();
      expect(session.currentEvent.status, PlayerStatus.disposed);
      await session.play();
      await subscription.cancel();

      expect(statuses, [PlayerStatus.disposed]);
      expect(statuses.last, PlayerStatus.disposed);
      expect(calls.where((method) => method == 'dispose'), hasLength(1));
      expect(calls, isNot(contains('play')));
    },
  );
}

MediaAsset _testAsset() => const MediaAsset(
  id: 'sample',
  workId: 'sample-work',
  episodeId: 'sample-episode',
  displayName: 'Offline sample',
  path: 'assets/demo/reelo-synthetic.mp4',
  mimeType: 'video/mp4',
  duration: Duration(seconds: 45),
  redistributable: true,
);
