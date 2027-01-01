import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter/gestures.dart' as gestures;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/app.dart';
import 'package:reelo/core/cancellation_token.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/core/router.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/data/library_repository.dart';
import 'package:reelo/data/local_state_store.dart';
import 'package:reelo/domain/models.dart';
import 'package:reelo/playback/player_backend.dart';

class _PreparingCatalog extends DemoCatalogRepository
    implements PreparableCatalog {
  String? prepared;

  @override
  Future<void> prepareAsset(String assetId) async {
    prepared = assetId;
  }

  @override
  void cancelPreparation({String? keep}) {
    if (keep != prepared) prepared = null;
  }
}

class _PendingAssetCatalog extends _PreparingCatalog {
  final lookup = Completer<MediaAsset?>();
  CancellationToken? token;

  @override
  Future<MediaAsset?> findAsset(
    String assetId, {
    CancellationToken? cancellation,
  }) {
    token = cancellation;
    return lookup.future;
  }
}

class _SeriesCatalog extends _PreparingCatalog {
  _SeriesCatalog({int count = 4})
    : work = Work(
        id: 'summer-letter',
        title: '夏风有信',
        tagline: '',
        description: '',
        genres: const [],
        posterColors: const [0xff77402f, 0xff321e24],
        accentColor: 0xffdb4269,
        badge: '',
        episodes: List.generate(count, (index) {
          final number = index + 1;
          final id = 'summer-letter-${number.toString().padLeft(2, '0')}';
          return Episode(
            id: id,
            workId: 'summer-letter',
            number: number,
            title: '片段 $number',
            duration: const Duration(seconds: 45),
            assetId: id,
          );
        }),
      );

  final Work work;
  Completer<void>? thirdLookup;
  CancellationToken? thirdToken;
  final lookups = <String>[];

  @override
  Future<Work?> findWork(String workId) async =>
      workId == work.id ? work : super.findWork(workId);

  @override
  Future<MediaAsset?> findAsset(
    String assetId, {
    CancellationToken? cancellation,
  }) async {
    final episode = work.episodes.firstWhere((item) => item.assetId == assetId);
    lookups.add(episode.id);
    if (episode.number == 3) {
      thirdToken = cancellation;
      await thirdLookup?.future;
    }
    return MediaAsset(
      id: assetId,
      workId: work.id,
      episodeId: episode.id,
      displayName: episode.title,
      path: 'https://example.test/$assetId.mp4',
      mimeType: 'video/mp4',
      duration: episode.duration,
      redistributable: false,
      isRemote: true,
    );
  }
}

class _LimitedCatalog extends DemoCatalogRepository {
  @override
  Future<Work?> findWork(String workId) async {
    final work = await super.findWork(workId);
    if (work == null) return null;
    return Work(
      id: work.id,
      title: work.title,
      tagline: work.tagline,
      description: work.description,
      genres: work.genres,
      episodes: work.episodes,
      posterColors: work.posterColors,
      accentColor: work.accentColor,
      badge: work.badge,
      isRemote: true,
      totalEpisodeCount: 88,
    );
  }
}

class _VariantCatalog extends DemoCatalogRepository {
  _VariantCatalog({this.backupExpiry});

  final DateTime? backupExpiry;
  Completer<MediaAsset?>? refresh;
  CancellationToken? refreshToken;

  @override
  Future<MediaAsset?> findAsset(
    String assetId, {
    CancellationToken? cancellation,
  }) async {
    if (assetId != 'summer-letter-01') {
      return super.findAsset(assetId, cancellation: cancellation);
    }
    final pending = refresh;
    if (pending != null) {
      refreshToken = cancellation;
      return pending.future;
    }
    return MediaAsset(
      id: 'summer-letter-01',
      workId: 'summer-letter',
      episodeId: 'summer-letter-01',
      displayName: '夏风有信 第1集',
      path: 'https://example.test/main.mp4',
      mimeType: 'video/mp4',
      duration: const Duration(seconds: 45),
      redistributable: false,
      isRemote: true,
      variants: [
        const MediaVariant(
          id: 'main',
          label: '主线路',
          path: 'https://example.test/main.mp4',
          mimeType: 'video/mp4',
          headers: {},
        ),
        MediaVariant(
          id: 'backup',
          label: '备用线路',
          path: 'https://example.test/backup.mp4',
          mimeType: 'video/mp4',
          headers: const {},
          quality: 720,
          validUntil: backupExpiry,
        ),
      ],
    );
  }
}

const _remoteWorkId = 'hg:7714345386122431512';
const _remoteFirstEpisodeId = '$_remoteWorkId:v1_first';
const _remoteSecondEpisodeId = '$_remoteWorkId:v1_second';

class _MixedCatalog extends DemoCatalogRepository {
  final remoteWork = Work(
    id: _remoteWorkId,
    title: '与君朝朝赴明月',
    tagline: '古风爱情',
    description: '一段旧演示记录与线上续播并存的测试作品。',
    genres: const ['爱情'],
    posterColors: const [0xff77402f, 0xff321e24],
    accentColor: 0xffdb4269,
    badge: '热播',
    isRemote: true,
    totalEpisodeCount: 79,
    sourceName: '红果短剧',
    episodes: const [
      Episode(
        id: _remoteFirstEpisodeId,
        workId: _remoteWorkId,
        number: 1,
        title: '第 1 集',
        duration: Duration.zero,
        assetId: _remoteFirstEpisodeId,
      ),
      Episode(
        id: _remoteSecondEpisodeId,
        workId: _remoteWorkId,
        number: 2,
        title: '第 2 集',
        duration: Duration.zero,
        assetId: _remoteSecondEpisodeId,
      ),
    ],
  );

  @override
  Future<List<Work>> featured() async => [
    remoteWork,
    ...(await super.featured()),
  ];

  @override
  Future<Work?> findWork(String workId) => workId == _remoteWorkId
      ? Future.value(remoteWork)
      : super.findWork(workId);

  @override
  Future<MediaAsset?> findAsset(
    String assetId, {
    CancellationToken? cancellation,
  }) async {
    if (assetId == _remoteFirstEpisodeId || assetId == _remoteSecondEpisodeId) {
      return MediaAsset(
        id: assetId,
        workId: _remoteWorkId,
        episodeId: assetId,
        displayName: '与君朝朝赴明月',
        path: 'https://example.test/$assetId.mp4',
        mimeType: 'video/mp4',
        duration: Duration.zero,
        redistributable: false,
        isRemote: true,
      );
    }
    return super.findAsset(assetId, cancellation: cancellation);
  }
}

class _DelayedRestoreSession extends FakePlayerSession {
  _DelayedRestoreSession({required super.duration, required super.label});

  final restore = Completer<void>();
  final speeds = <double>[];
  int pauses = 0;

  @override
  Future<void> pause() async {
    pauses++;
    await super.pause();
  }

  @override
  Future<void> setSpeed(double speed) async {
    speeds.add(speed);
    if (speed == 1) await restore.future;
    await super.setSpeed(speed);
  }
}

class _InterruptedSession extends FakePlayerSession {
  _InterruptedSession({required super.duration, required super.label});

  final resume = Completer<void>();
  bool reportDuration = true;

  @override
  Future<void> play() {
    if (currentEvent.status == PlayerStatus.ready) return super.play();
    return resume.future;
  }

  @override
  Stream<PlaybackEvent> get events => super.events.map((event) {
    if (reportDuration) return event;
    return PlaybackEvent(
      status: event.status,
      position: event.position,
      duration: Duration.zero,
    );
  });
}

class _LifecycleSession extends FakePlayerSession {
  _LifecycleSession()
    : super(duration: const Duration(seconds: 45), label: 'test');

  int pauses = 0;
  bool ignorePause = false;
  Completer<void>? pendingPause;
  bool failCleanup = false;
  Completer<void>? release;
  int disposals = 0;
  Completer<void>? replaySeek;
  Completer<void>? pendingSeek;
  final seeks = <Duration>[];
  Completer<void>? pendingPlay;

  @override
  Future<void> play() => pendingPlay?.future ?? super.play();

  @override
  Future<void> pause() {
    pauses++;
    if (ignorePause) return Future.value();
    return pendingPause?.future ?? super.pause();
  }

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    final pending = pendingSeek;
    pendingSeek = null;
    if (pending != null) await pending.future;
    if (position == Duration.zero) await replaySeek?.future;
    await super.seek(position);
  }

  @override
  Future<void> dispose() async {
    disposals++;
    try {
      if (release != null) await release!.future;
    } finally {
      await super.dispose();
    }
    if (failCleanup) throw PlatformException(code: 'release_failed');
  }
}

class _Sessions implements PlayerBackend {
  final opened = <FakePlayerSession>[];
  final openedAssets = <MediaAsset>[];
  final previousStatesAtOpen = <PlayerStatus>[];
  FakePlayerSession? firstSession;
  bool fail = false;
  bool delayRestore = false;

  @override
  Future<PlayerSession> open(
    MediaAsset asset, {
    CancellationToken? cancellation,
  }) async {
    if (fail) throw TimeoutException('offline');
    openedAssets.add(asset);
    // Capture synchronously, then assert outside the async player callback.
    // The page catches open errors and would hide a failure inside this fake.
    previousStatesAtOpen.addAll(opened.map((s) => s.currentEvent.status));
    if (opened.isEmpty && firstSession != null) {
      opened.add(firstSession!);
      return firstSession!;
    }
    final session = delayRestore
        ? _DelayedRestoreSession(
            duration: asset.duration,
            label: asset.displayName,
          )
        : FakePlayerSession(duration: asset.duration, label: asset.displayName);
    opened.add(session);
    return session;
  }
}

class _NativePlayback {
  _NativePlayback({this.stall}) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const methods = MethodChannel('reelo.player');
    messenger.setMockMethodCallHandler(methods, (call) async {
      final id = call.method == 'create'
          ? ++_nextId
          : call.arguments['playerId'] as int;
      calls.add('${call.method}:$id');
      if (id == 2 && call.method == stall) await pending.future;
      switch (call.method) {
        case 'create':
          createArguments.add(call.arguments);
          return {'playerId': id, 'textureId': id + 40};
        case 'open':
          sources[id] = call.arguments['source'] as String;
        case 'seek':
          seekPositions[id] = call.arguments['positionMs'] as int;
          return call.arguments['positionMs'];
        case 'play':
          emit(id, 0, frame: stall != null);
        case 'pause':
          emit(id, 0, status: 'paused');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(methods, null));
    for (var id = 1; id <= 3; id++) {
      final channel = EventChannel('reelo.player/events/$id');
      messenger.setMockStreamHandler(
        channel,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            _events[id] = sink;
          },
        ),
      );
      addTearDown(() => messenger.setMockStreamHandler(channel, null));
    }
  }

  final String? stall;
  final pending = Completer<void>();
  final calls = <String>[];
  final createArguments = <Object?>[];
  final sources = <int, String>{};
  final seekPositions = <int, int>{};
  final _events = <int, MockStreamHandlerEventSink>{};
  int _nextId = 0;

  void emit(
    int id,
    int seconds, {
    bool frame = false,
    String status = 'playing',
  }) {
    _events[id]!.success({
      'status': status,
      'hasFrame': frame,
      'durationMs': 45000,
      'positionMs': seconds * 1000,
    });
  }
}

Future<List<Map<String, String>>> _capturePlaybackTrace(
  Future<void> Function() action,
) async {
  final previous = foundation.debugPrint;
  final lines = <String>[];
  foundation.debugPrint = (message, {wrapWidth}) {
    if (message != null && message.startsWith('ReeloPlayer ')) {
      lines.add(message);
    } else {
      previous(message, wrapWidth: wrapWidth);
    }
  };
  try {
    await action();
  } finally {
    foundation.debugPrint = previous;
  }
  if (!const bool.fromEnvironment('REELO_PLAYBACK_TRACE')) {
    expect(lines, isEmpty);
    return [];
  }
  expect(lines, isNotEmpty);
  final events = <Map<String, String>>[];
  for (final line in lines) {
    expect(line, isNot(contains('summer-letter')));
    expect(line, isNot(contains('.mp4')));
    final fields = <String, String>{};
    for (final pair in line.split(' ').skip(1)) {
      final parts = pair.split('=');
      fields[parts.first] = parts.last;
    }
    expect(int.parse(fields['elapsedMs']!), greaterThanOrEqualTo(0));
    events.add(fields);
  }
  return events;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late _Sessions backend;

  void setupPlayer({
    CatalogRepository? catalog,
    PlayerBackend? player,
    LocalStateStore? store,
  }) {
    const storage = MethodChannel('reelo.storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(storage, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(storage, null));
    backend = _Sessions();
    addTearDown(() {
      expect(backend.previousStatesAtOpen, everyElement(PlayerStatus.disposed));
    });
    container = ProviderContainer(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(
          catalog ?? DemoCatalogRepository(),
        ),
        playerBackendProvider.overrideWithValue(player ?? backend),
        if (store != null)
          libraryProvider.overrideWith(() => LibraryController(store: store)),
      ],
    );
    addTearDown(container.dispose);
  }

  Future<void> openHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    String query = '',
    String episode = '01',
  }) async {
    await openHome(tester);
    container
        .read(routerProvider)
        .go('/play/summer-letter/summer-letter-$episode$query');
    await tester.pumpAndSettle();
  }

  Future<void> swipeOnce(WidgetTester tester, {bool back = false}) async {
    await tester.fling(
      find.byKey(const ValueKey('player-video')),
      Offset(0, back ? 260 : -260),
      1200,
    );
    await tester.pump();
  }

  testWidgets(
    'playback trace links both swipes to the same release and retry',
    (tester) async {
      final release = Completer<void>();
      setupPlayer(catalog: _SeriesCatalog());
      backend.firstSession = _LifecycleSession()..release = release;
      final events = await _capturePlaybackTrace(() async {
        await open(tester, episode: '02');
        await swipeOnce(tester);
        await swipeOnce(tester);
        await tester.pump(const Duration(seconds: 5));
        release.complete();
        await tester.pumpAndSettle();
        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('选集'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('3'));
        await tester.pumpAndSettle();
      });
      expect(backend.openedAssets.map((asset) => asset.episodeId), [
        'summer-letter-02',
        'summer-letter-04',
        'summer-letter-03',
      ]);
      if (events.isEmpty) return;
      final accepted = events
          .where((event) => event['phase'] == 'intent.accepted')
          .toList();
      expect(accepted.map((event) => event['input']), [
        'route',
        'swipe',
        'swipe',
        'selection',
      ]);
      final timeout = events.singleWhere(
        (event) => event['phase'] == 'release.timeout',
      );
      for (final event in [accepted[1], accepted[2], timeout]) {
        expect(event['releasingTraceId'], accepted.first['traceId']);
        expect(event['releasingAttempt'], accepted.first['attempt']);
      }
      expect(accepted[1]['traceId'], isNot(accepted[2]['traceId']));
      expect(timeout['traceId'], accepted[2]['traceId']);
      final retry = events.singleWhere(
        (event) => event['phase'] == 'retry.accepted',
      );
      expect(retry['traceId'], timeout['traceId']);
      expect(retry['attempt'], isNot(timeout['attempt']));
      expect(retry['episodeKey'], 'e4');
      expect(retry, isNot(contains('releasingTraceId')));
    },
  );

  testWidgets('playback trace distinguishes a pre-frame line switch and exit', (
    tester,
  ) async {
    final native = _NativePlayback();
    setupPlayer(catalog: _VariantCatalog(), player: OhosPlayerBackend());
    await container
        .read(libraryProvider.notifier)
        .saveProgress(
          workId: 'summer-letter',
          episodeId: 'summer-letter-01',
          position: const Duration(seconds: 18),
          duration: const Duration(seconds: 45),
        );
    final events = await _capturePlaybackTrace(() async {
      await open(tester);
      native.emit(1, 23);
      await tester.pump();
      await tester.tap(find.byTooltip('线路与画质'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('备用线路'));
      await tester.pumpAndSettle();
      container.read(routerProvider).go('/');
      await tester.pumpAndSettle();
    });
    expect(native.seekPositions, {1: 18000, 2: 18000});
    if (events.isEmpty) {
      expect(native.createArguments, [null, null]);
      return;
    }
    final resumes = events
        .where((event) => event['phase'] == 'resume.saved')
        .toList();
    expect(resumes, hasLength(2));
    expect(native.createArguments, [
      for (final event in resumes)
        {
          'traceId': int.parse(event['traceId']!),
          'attempt': int.parse(event['attempt']!),
          'episodeNumber': 1,
        },
    ]);
    final switched = events.singleWhere(
      (event) => event['phase'] == 'variant.beforeFrame',
    );
    expect(switched['traceId'], resumes.first['traceId']);
    final exit = events.singleWhere(
      (event) => event['phase'] == 'exit.beforeFrame',
    );
    expect(exit['traceId'], resumes.last['traceId']);
    expect(
      events.map((event) => event['phase']),
      isNot(contains('cover.removed')),
    );
  });

  for (final back in [false, true]) {
    testWidgets('latest swipe owns one pending disposal (reverse: $back)', (
      tester,
    ) async {
      final catalog = _SeriesCatalog();
      final release = Completer<void>();
      final old = _LifecycleSession()..release = release;
      setupPlayer(catalog: catalog);
      backend.firstSession = old;
      await open(tester, episode: '02');
      await old.seek(const Duration(seconds: 26));
      await tester.pump();
      await swipeOnce(tester);
      expect(find.text('正在进入第 3 集'), findsOneWidget);
      await swipeOnce(tester, back: back);
      final target = back ? 2 : 4;
      expect(find.text('正在进入第 $target 集'), findsOneWidget);
      expect(old.disposals, 1);
      expect(backend.opened, hasLength(1));
      expect(catalog.lookups, ['summer-letter-02']);
      expect(
        container
            .read(libraryProvider)
            .progressByWorkId['summer-letter']!
            .position
            .inSeconds,
        26,
      );
      release.complete();
      await tester.pumpAndSettle();
      expect(backend.opened, hasLength(2));
      expect(backend.opened.last.label, '片段 $target');
      expect(backend.opened.last.currentEvent.status, PlayerStatus.playing);
      expect(backend.opened.last.position, Duration.zero);
      expect(find.text('第 $target 集 · 片段 $target'), findsOneWidget);
      await backend.opened.last.seek(const Duration(seconds: 7));
      await tester.pump();
      final saved = await container
          .read(libraryProvider.notifier)
          .savedSnapshot();
      expect(
        saved.progressByWorkId['summer-letter']!.episodeId,
        'summer-letter-0$target',
      );
    });
  }

  testWidgets(
    'paused wide selection can supersede a slow lookup exactly once',
    (tester) async {
      final catalog = _SeriesCatalog()..thirdLookup = Completer<void>();
      setupPlayer(catalog: catalog);
      await open(tester, episode: '02');
      await tester.tap(find.byTooltip('暂停'));
      tester.view.physicalSize = const Size(1080, 760);
      await tester.pumpAndSettle();
      await tester.tap(find.text('3'));
      await tester.pump();
      await tester.pump();
      expect(catalog.thirdToken?.isCancelled, isFalse);
      expect(find.text('正在进入第 3 集'), findsOneWidget);
      await tester.tap(find.text('3'));
      await tester.tap(find.text('4'));
      await tester.pumpAndSettle();
      expect(catalog.thirdToken?.isCancelled, isTrue);
      catalog.thirdLookup!.completeError(TimeoutException('superseded'));
      await tester.pump();
      expect(catalog.lookups, [
        'summer-letter-02',
        'summer-letter-03',
        'summer-letter-04',
      ]);
      expect(backend.opened.last.label, '片段 4');
      expect(backend.opened.last.currentEvent.status, PlayerStatus.ready);
      expect(find.text('重试'), findsNothing);
    },
  );

  testWidgets(
    'a stalled release keeps the target and waits for the same stop before retry',
    (tester) async {
      final release = Completer<void>();
      final session = _LifecycleSession()..release = release;
      setupPlayer(catalog: _SeriesCatalog());
      backend.firstSession = session;
      await open(tester, episode: '02');
      await tester.tap(find.byTooltip('暂停'));
      await tester.pumpAndSettle();
      await swipeOnce(tester);
      await tester.pump(const Duration(seconds: 5));
      expect(find.textContaining('第 3 集'), findsOneWidget);
      expect(find.text('返回'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pump();
      expect(backend.opened, hasLength(1));
      release.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试'));
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(session.disposals, 1);
      expect(backend.opened, hasLength(2));
      expect(backend.opened.last.label, '片段 3');
      expect(backend.opened.last.currentEvent.status, PlayerStatus.ready);
      expect(backend.opened.last.position, Duration.zero);
    },
  );

  testWidgets(
    'exiting a fullscreen handoff cancels prefetch and ignores a late stop',
    (tester) async {
      final catalog = _SeriesCatalog();
      final release = Completer<void>();
      final session = _LifecycleSession()..release = release;
      setupPlayer(catalog: catalog);
      backend.firstSession = session;
      await open(tester, episode: '02', query: '?fullscreen=1');
      await swipeOnce(tester);
      expect(catalog.prepared, 'summer-letter-03');
      container.read(routerProvider).go('/');
      await tester.pumpAndSettle();
      expect(catalog.prepared, isNull);
      release.completeError(PlatformException(code: 'late_stop'));
      await tester.pump(const Duration(seconds: 6));
      expect(session.disposals, 1);
      expect(backend.opened, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a delayed old write cannot become progress or an error on the new episode',
    (tester) async {
      setupPlayer(catalog: _SeriesCatalog());
      final pending = Completer<void>();
      final writes = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('reelo.storage'), (
            call,
          ) async {
            if (call.method == 'writeState') {
              final payload = jsonDecode(call.arguments as String) as Map;
              final progress = (payload['progress'] as List).single as Map;
              writes.add(progress['episodeId'] as String);
              if (writes.length == 1) await pending.future;
            }
            return null;
          });
      await open(tester, episode: '02');
      await backend.opened.single.seek(const Duration(seconds: 3));
      await tester.pump();
      await swipeOnce(tester);
      expect(writes, ['summer-letter-02']);
      pending.completeError(PlatformException(code: 'late_write'));
      await tester.pumpAndSettle();
      await backend.opened.last.seek(const Duration(seconds: 8));
      await tester.pump();
      final saved = await container
          .read(libraryProvider.notifier)
          .savedSnapshot();
      expect(writes, ['summer-letter-02', 'summer-letter-03']);
      expect(
        saved.progressByWorkId['summer-letter']!.episodeId,
        'summer-letter-03',
      );
      expect(find.textContaining('本地数据保存失败'), findsNothing);
    },
  );

  testWidgets(
    'portrait fills the width, previews the adjacent episode and springs back',
    (tester) async {
      setupPlayer();
      await open(tester);
      final frame = find.byKey(const ValueKey('episode-frame'));
      for (final width in [360.0, 390.0, 399.0, 400.0, 430.0]) {
        tester.view.physicalSize = Size(width, 844);
        await tester.pumpAndSettle();
        expect(tester.getSize(frame).width, width);
        expect(tester.getSize(frame).height, closeTo(width * 16 / 9, .01));
        expect(find.byTooltip('选集'), findsOneWidget);
      }
      final origin = tester.getCenter(frame);
      final drag = await tester.startGesture(origin);
      await drag.moveBy(const Offset(0, -70));
      await tester.pump();
      expect(tester.getCenter(frame).dy, closeTo(origin.dy - 70, .01));
      expect(find.text('第 2 集'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      expect(backend.opened, hasLength(1));
      expect(tester.getCenter(frame).dy, closeTo(origin.dy, .01));
      await tester.timedDrag(
        frame,
        const Offset(0, -280),
        const Duration(seconds: 2),
      );
      await tester.pump();
      expect(
        backend.opened.first.currentEvent.status,
        PlayerStatus.disposed,
        reason: 'the old session must stop on release of the second drag',
      );
      await tester.pumpAndSettle();
      expect(find.text('重试'), findsNothing, reason: 'slow drag failed to open');
      expect(
        backend.opened,
        hasLength(2),
        reason: '280px slow drag after snap-back',
      );
      expect(backend.openedAssets.last.episodeId, 'summer-letter-02');
      expect(find.text('第 2 集 · 旧相机里的秘密'), findsOneWidget);
    },
  );

  testWidgets(
    'direct source aliases resolve to canonical playback and history IDs',
    (tester) async {
      setupPlayer(catalog: _MixedCatalog());
      backend.firstSession = FakePlayerSession(
        duration: const Duration(seconds: 90),
        label: 'alias',
      );
      await openHome(tester);
      container
          .read(routerProvider)
          .go(
            '/play/hongguo:7714345386122431512/hg-series-v1:7714345386122431512:v1_second',
          );
      await tester.pumpAndSettle();
      expect(backend.opened, hasLength(1));
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(
        container
            .read(libraryProvider)
            .progressByWorkId[_remoteWorkId]
            ?.episodeId,
        _remoteSecondEpisodeId,
      );
    },
  );

  testWidgets('leaving while resolving an asset cancels the lookup', (
    tester,
  ) async {
    final catalog = _PendingAssetCatalog();
    setupPlayer(catalog: catalog);
    await openHome(tester);
    final router = container.read(routerProvider);
    router.go('/play/summer-letter/summer-letter-01');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(catalog.token?.isCancelled, isFalse);
    final events = await _capturePlaybackTrace(() async {
      router.go('/');
      await tester.pumpAndSettle();
    });
    if (events.isNotEmpty) {
      expect(events.map((event) => event['phase']), contains('exit.loading'));
    }
    expect(catalog.token?.isCancelled, isTrue);
    catalog.lookup.completeError(TimeoutException('late failure'));
    await tester.pump();
    expect(backend.opened, isEmpty);
    expect(find.text('重试'), findsNothing);
  });

  for (final stall in ['create', 'open']) {
    testWidgets('a second swipe revokes a pending native $stall before play', (
      tester,
    ) async {
      final native = _NativePlayback(stall: stall);
      setupPlayer(catalog: _SeriesCatalog(), player: OhosPlayerBackend());
      await open(tester, episode: '02');
      await swipeOnce(tester);
      await tester.pump();
      expect(native.calls, contains('$stall:2'));
      await swipeOnce(tester);
      await tester.pumpAndSettle();
      expect(native.sources[3], endsWith('summer-letter-04.mp4'));
      expect(native.calls.where((call) => call.startsWith('play:')), [
        'play:1',
        'play:3',
      ]);
      if (stall == 'create') {
        native.pending.complete();
      } else {
        native.pending.completeError(PlatformException(code: 'superseded'));
      }
      await tester.pump();
      await tester.pump();
      expect(native.calls.where((call) => call == 'dispose:2'), hasLength(1));
      expect(native.calls, isNot(contains('dispose:3')));
      expect(find.text('第 4 集 · 片段 4'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
    });

    testWidgets('abandoned native $stall releases only its own session', (
      tester,
    ) async {
      const methods = MethodChannel('reelo.player');
      const first = EventChannel('reelo.player/events/1');
      const second = EventChannel('reelo.player/events/2');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final pending = Completer<void>();
      final calls = <String>[];
      var nextId = 0;
      messenger.setMockMethodCallHandler(methods, (call) async {
        final id = call.method == 'create'
            ? ++nextId
            : call.arguments['playerId'] as int;
        calls.add('${call.method}:$id');
        if (id == 1 && call.method == stall) await pending.future;
        if (call.method == 'create') {
          return {'playerId': id, 'textureId': id + 10};
        }
        return null;
      });
      for (final channel in [first, second]) {
        messenger.setMockStreamHandler(
          channel,
          MockStreamHandler.inline(onListen: (_, __) {}),
        );
      }
      addTearDown(() {
        messenger.setMockMethodCallHandler(methods, null);
        messenger.setMockStreamHandler(first, null);
        messenger.setMockStreamHandler(second, null);
      });
      setupPlayer(catalog: _MixedCatalog(), player: HybridPlayerBackend());
      await openHome(tester);
      container
          .read(routerProvider)
          .go('/play/$_remoteWorkId/$_remoteSecondEpisodeId');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(calls, contains('$stall:1'));
      await tester.pump(const Duration(seconds: 31));
      await tester.pump();
      await tester.pump();
      expect(find.text('重试'), findsOneWidget);
      if (stall == 'open') expect(calls, contains('dispose:1'));
      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump();
      expect(calls, contains('play:2'));
      pending.complete();
      await tester.pump();
      await tester.pump();
      expect(calls.where((call) => call == 'dispose:1'), hasLength(1));
      if (stall == 'create') expect(calls, isNot(contains('open:1')));
      expect(calls, isNot(contains('play:1')));
      expect(calls, isNot(contains('dispose:2')));
      expect(find.text('重试'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(calls.where((call) => call == 'dispose:2'), hasLength(1));
    });
  }

  testWidgets(
    'advancing audio cannot extend the frame deadline or overwrite a bookmark',
    (tester) async {
      final native = _NativePlayback();
      setupPlayer(catalog: _SeriesCatalog(), player: OhosPlayerBackend());
      await container
          .read(libraryProvider.notifier)
          .saveProgress(
            workId: 'summer-letter',
            episodeId: 'summer-letter-02',
            position: const Duration(seconds: 18),
            duration: const Duration(seconds: 45),
          );
      await open(tester, episode: '02');
      for (var second = 1; second <= 10; second++) {
        native.emit(1, 18 + second);
        await tester.pump(const Duration(seconds: 1));
        if (second == 3) expect(find.text('正在加载画面'), findsOneWidget);
      }
      await tester.pumpAndSettle();
      expect(find.text('画面加载超时，请重试'), findsOneWidget);
      expect(native.calls.where((call) => call == 'dispose:1'), hasLength(1));
      expect(
        container
            .read(libraryProvider)
            .progressByWorkId['summer-letter']!
            .position
            .inSeconds,
        18,
      );
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(native.sources[2], endsWith('summer-letter-02.mp4'));
      native.emit(1, 28, frame: true);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('正在加载画面'), findsOneWidget);
      native.emit(2, 21, frame: true);
      await tester.pumpAndSettle();
      expect(find.text('正在加载画面'), findsNothing);
      await tester.pump(const Duration(seconds: 11));
      expect(find.text('重试'), findsNothing);
      expect(find.byType(Texture), findsOneWidget);
    },
  );

  testWidgets(
    'background and pause disarm the first frame deadline until explicit play',
    (tester) async {
      final native = _NativePlayback();
      setupPlayer(catalog: _SeriesCatalog(), player: OhosPlayerBackend());
      await open(tester);
      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.byTooltip('暂停'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 12));
      expect(find.text('正在加载画面'), findsNothing);
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 12));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byTooltip('播放'), findsOneWidget);
      expect(native.calls.where((call) => call == 'play:1'), hasLength(2));
      expect(find.text('重试'), findsNothing);
    },
  );

  testWidgets('retry after pending storage restores the saved position once', (
    tester,
  ) async {
    setupPlayer();
    await openHome(tester);
    final pending = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('reelo.storage'), (
          call,
        ) async {
          if (call.method == 'writeState') await pending.future;
          return null;
        });
    final save = container
        .read(libraryProvider.notifier)
        .saveProgress(
          workId: 'summer-letter',
          episodeId: 'summer-letter-01',
          position: const Duration(seconds: 3),
          duration: const Duration(seconds: 45),
        );
    container.read(routerProvider).go('/play/summer-letter/summer-letter-01');
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    final shown = find.text('片库仍在保存，请稍后重试').evaluate().isNotEmpty;
    pending.complete();
    await tester.pumpAndSettle();
    await save;
    expect(shown, isTrue);
    expect(backend.opened, isEmpty);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(backend.opened.single.position.inSeconds, 3);
  });

  testWidgets('late hydration cannot replace a successful shared retry', (
    tester,
  ) async {
    setupPlayer();
    final stale = Completer<String>();
    var reads = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('reelo.storage'), (
          call,
        ) async {
          if (call.method != 'readState') return null;
          if (++reads == 1) return stale.future;
          return jsonEncode({
            'schemaVersion': 1,
            'favoriteWorkIds': ['summer-letter'],
          });
        });
    final library = container.read(libraryProvider.notifier);
    final timeout = expectLater(
      library.ensureReady(),
      throwsA(isA<TimeoutException>()),
    );
    await tester.pump(const Duration(seconds: 6));
    await timeout;
    await Future.wait([library.retryHydration(), library.retryHydration()]);
    await library.toggleFavorite('rain-echo');
    stale.complete(
      jsonEncode({
        'schemaVersion': 1,
        'favoriteWorkIds': ['city-blueprint'],
      }),
    );
    await tester.pump();
    expect(reads, 2);
    expect((await library.savedSnapshot()).favoriteWorkIds, {
      'summer-letter',
      'rain-echo',
    });
  });

  testWidgets('mixed records survive restart and resume from home', (
    tester,
  ) async {
    setupPlayer(catalog: _MixedCatalog());
    const storage = MethodChannel('reelo.storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var persisted = jsonEncode({
      'schemaVersion': 1,
      'favoriteWorkIds': ['summer-letter'],
      'progress': [
        {
          'workId': 'summer-letter',
          'episodeId': 'summer-letter-02',
          'positionMs': 17000,
          'durationMs': 45000,
          'updatedAt': '2026-12-13T11:00:00.000',
        },
      ],
    });
    messenger.setMockMethodCallHandler(storage, (call) async {
      if (call.method == 'readState') return persisted;
      if (call.method == 'writeState') persisted = call.arguments as String;
      return null;
    });
    final original = ProviderContainer();
    final library = original.read(libraryProvider.notifier);
    await library.toggleFavorite(_remoteWorkId);
    await library.saveProgress(
      workId: _remoteWorkId,
      episodeId: _remoteSecondEpisodeId,
      position: const Duration(seconds: 61),
      duration: const Duration(seconds: 127),
    );
    original.dispose();

    backend.firstSession = FakePlayerSession(
      duration: const Duration(seconds: 127),
      label: 'remote episode',
    );
    await openHome(tester);
    final snapshot = container.read(libraryProvider);
    expect(snapshot.favoriteWorkIds, {'summer-letter', _remoteWorkId});
    expect(snapshot.progressByWorkId, hasLength(2));
    expect(snapshot.progressByWorkId['summer-letter']!.position.inSeconds, 17);
    expect(
      snapshot.progressByWorkId[_remoteWorkId]!.episodeId,
      _remoteSecondEpisodeId,
    );
    await tester.tap(find.text('续看第 2 集'));
    await tester.pumpAndSettle();
    expect(backend.opened.single.position.inSeconds, 61);
    expect(find.text('第 2 集'), findsOneWidget);
    expect(find.byTooltip('取消收藏'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 61000);
    expect(persisted, isNot(contains('https://')));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('paused rewind to zero survives reopening the library', (
    tester,
  ) async {
    setupPlayer();
    String? persisted;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('reelo.storage'), (
          call,
        ) async {
          if (call.method == 'readState') return persisted;
          if (call.method == 'writeState') persisted = call.arguments as String;
          return null;
        });
    await open(tester);
    await backend.opened.single.seek(const Duration(seconds: 21));
    await tester.pump();
    await tester.tap(find.byTooltip('暂停'));
    await tester.pumpAndSettle();
    expect(persisted, contains('"positionMs":21000'));
    tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(0);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final reopened = ProviderContainer();
    addTearDown(reopened.dispose);
    final library = await reopened
        .read(libraryProvider.notifier)
        .savedSnapshot();
    final saved = library.progressByWorkId['summer-letter']!;
    expect(saved.position, Duration.zero);
    expect(saved.duration, const Duration(seconds: 45));
    expect(saved.episodeId, 'summer-letter-01');
  });

  testWidgets('failed automatic checkpoint retries on the next playing event', (
    tester,
  ) async {
    setupPlayer();
    final written = <int>[];
    String? persisted;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('reelo.storage'), (
          call,
        ) async {
          if (call.method == 'readState') return persisted;
          if (call.method == 'writeState') {
            final payload = call.arguments as String;
            final progress = (jsonDecode(payload) as Map)['progress'] as List;
            written.add((progress.single as Map)['positionMs'] as int);
            if (written.length == 1) {
              throw PlatformException(code: 'storage_error');
            }
            persisted = payload;
          }
          return null;
        });
    await open(tester);
    final session = backend.opened.single;
    await session.seek(const Duration(seconds: 5));
    await tester.pump();
    expect(written, [5000]);
    await session.seek(const Duration(seconds: 6));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(written, [5000, 6000]);
    expect(persisted, contains('"positionMs":6000'));
    final saved = await container
        .read(libraryProvider.notifier)
        .savedSnapshot();
    expect(saved.progressByWorkId['summer-letter']!.position.inSeconds, 6);
  });
  testWidgets('explicit rewind replaces unflushed progress on exit', (
    tester,
  ) async {
    setupPlayer();
    await open(tester);
    await backend.opened.single.seek(const Duration(seconds: 3));
    await tester.pump();
    tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(0);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final saved = await container
        .read(libraryProvider.notifier)
        .savedSnapshot();
    expect(saved.progressByWorkId['summer-letter']!.position, Duration.zero);
  });

  testWidgets('transient zero and failed or abandoned rewinds keep progress', (
    tester,
  ) async {
    setupPlayer();
    final session = _LifecycleSession();
    backend.firstSession = session;
    await open(tester);
    const previous = Duration(seconds: 18);
    await session.seek(previous);
    await tester.pump();
    await session.seek(Duration.zero);
    await tester.pump();
    final library = container.read(libraryProvider.notifier);
    final saved = await library.savedSnapshot();
    expect(saved.progressByWorkId['summer-letter']!.position, previous);
    await session.seek(previous);
    await session.pause();
    await tester.pumpAndSettle();
    session.replaySeek = Completer<void>();
    tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(0);
    session.replaySeek!.completeError(PlatformException(code: 'seek_failed'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('进度调整失败，请重试'), findsOneWidget);
    final failed = await library.savedSnapshot();
    expect(failed.progressByWorkId['summer-letter']!.position, previous);
    session.replaySeek = Completer<void>();
    tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(0);
    await tester.pumpWidget(const SizedBox.shrink());
    session.replaySeek!.complete();
    await tester.pump();
    final restored = await library.savedSnapshot();
    expect(restored.progressByWorkId['summer-letter']!.position, previous);
  });

  testWidgets('seeks keep the latest preview and skip intermediate targets', (
    tester,
  ) async {
    setupPlayer();
    final session = _LifecycleSession();
    backend.firstSession = session;
    await open(tester);
    await session.pause();
    await tester.pump();
    final slider = tester.widget<Slider>(find.byType(Slider));
    final pending = Completer<void>();
    session.pendingSeek = pending;
    slider.onChangeEnd!(10000);
    slider.onChangeEnd!(20000);
    slider.onChangeEnd!(30000);
    await tester.pump();
    expect(session.seeks, [const Duration(seconds: 10)]);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 30000);
    pending.completeError(PlatformException(code: 'old_seek'));
    await tester.pumpAndSettle();
    expect(session.seeks, [
      const Duration(seconds: 10),
      const Duration(seconds: 30),
    ]);
    expect(find.text('进度调整失败，请重试'), findsNothing);
    expect(session.position.inSeconds, 30);
    final saved = await container
        .read(libraryProvider.notifier)
        .savedSnapshot();
    expect(saved.progressByWorkId['summer-letter']!.position.inSeconds, 30);
  });

  testWidgets('failed queued seek retains the confirmed rewind to zero', (
    tester,
  ) async {
    setupPlayer();
    final session = _LifecycleSession();
    backend.firstSession = session;
    await open(tester);
    await session.seek(const Duration(seconds: 12));
    await session.pause();
    await tester.pumpAndSettle();
    final slider = tester.widget<Slider>(find.byType(Slider));
    final rewind = Completer<void>();
    session.pendingSeek = rewind;
    slider.onChangeEnd!(0);
    final jump = Completer<void>();
    session.pendingSeek = jump;
    slider.onChangeEnd!(30000);
    rewind.complete();
    await tester.pump();
    expect(session.position, Duration.zero);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 30000);
    jump.completeError(PlatformException(code: 'seek_failed'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('进度调整失败，请重试'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 0);
    final saved = await container
        .read(libraryProvider.notifier)
        .savedSnapshot();
    expect(saved.progressByWorkId['summer-letter']!.position, Duration.zero);
  });

  testWidgets('earlier seek completion keeps a newer drag preview', (
    tester,
  ) async {
    setupPlayer();
    final session = _LifecycleSession();
    backend.firstSession = session;
    await open(tester);
    final pending = Completer<void>();
    session.pendingSeek = pending;
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChangeEnd!(8000);
    slider.onChangeStart!(8000);
    slider.onChanged!(32000);
    pending.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).value, 32000);
    slider.onChangeEnd!(32000);
    await tester.pump();
    expect(session.position.inSeconds, 32);
  });

  testWidgets('fast forward accumulates while the first seek is pending', (
    tester,
  ) async {
    setupPlayer();
    final session = _LifecycleSession();
    backend.firstSession = session;
    await open(tester, query: '?fullscreen=1');
    await session.pause();
    await tester.pumpAndSettle();
    final pending = Completer<void>();
    session.pendingSeek = pending;
    final video = tester.getRect(find.byKey(const ValueKey('player-video')));
    final point = Offset(video.right - video.width * 0.1, video.center.dy);
    for (var i = 0; i < 2; i++) {
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 350));
    }
    expect(session.seeks, [const Duration(seconds: 15)]);
    pending.complete();
    await tester.pumpAndSettle();
    expect(session.position.inSeconds, 30);
  });

  testWidgets('switching episodes discards queued seeks and their timeout', (
    tester,
  ) async {
    setupPlayer();
    final session = _LifecycleSession();
    backend.firstSession = session;
    await open(tester);
    final pending = Completer<void>();
    session.pendingSeek = pending;
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChangeEnd!(8000);
    slider.onChangeEnd!(18000);
    await tester.tap(find.byTooltip('下一集'));
    await tester.pumpAndSettle();
    expect(backend.opened, hasLength(2));
    pending.completeError(PlatformException(code: 'old_seek'));
    await tester.pump(const Duration(seconds: 6));
    expect(session.seeks, [const Duration(seconds: 8)]);
    expect(find.text('进度调整失败，请重试'), findsNothing);
    expect(find.text('重试'), findsNothing);
    expect(backend.opened.last.currentEvent.status, PlayerStatus.playing);
  });

  testWidgets('stalled paused seek retries from the confirmed checkpoint', (
    tester,
  ) async {
    setupPlayer();
    final session = _LifecycleSession();
    backend.firstSession = session;
    await open(tester);
    await session.seek(const Duration(seconds: 12));
    await session.pause();
    await tester.pumpAndSettle();
    final pending = Completer<void>();
    session.pendingSeek = pending;
    tester.widget<Slider>(find.byType(Slider)).onChangeEnd!(35000);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('进度调整超时，请重试'), findsOneWidget);
    expect(session.currentEvent.status, PlayerStatus.disposed);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    pending.complete();
    await tester.pump();
    expect(backend.opened.last.position.inSeconds, 12);
  });

  testWidgets('narrow preview shows the first row and a single play state', (
    tester,
  ) async {
    setupPlayer();
    await open(tester, query: '?fullscreen=0');
    tester.view.physicalSize = const Size(320, 700);
    await tester.pumpAndSettle();
    expect(find.byTooltip('暂停'), findsOneWidget);
    expect(find.byIcon(Icons.play_circle_fill_rounded), findsNothing);
    final episode = find.ancestor(
      of: find.text('3'),
      matching: find.byType(InkWell),
    );
    expect(tester.getBottomLeft(episode).dy, lessThanOrEqualTo(700));
    await tester.tap(find.text('倒序'));
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('3')).dx,
      lessThan(tester.getCenter(find.text('1')).dx),
    );
  });

  testWidgets('playback prepares only the next episode and cancels on exit', (
    tester,
  ) async {
    final catalog = _PreparingCatalog();
    setupPlayer(catalog: catalog);
    await open(tester);
    expect(catalog.prepared, 'summer-letter-02');
    expect(backend.opened, hasLength(1));
    await backend.opened.single.seek(const Duration(seconds: 44));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(catalog.prepared, 'summer-letter-03');
    expect(backend.opened, hasLength(2));
    container.read(routerProvider).go('/');
    await tester.pumpAndSettle();
    expect(catalog.prepared, isNull);
    expect(backend.opened.last.currentEvent.status, PlayerStatus.disposed);
  });

  testWidgets('autoplay carries the fullscreen lock to the next episode', (
    tester,
  ) async {
    setupPlayer();
    await open(tester, query: '?fullscreen=1');
    await tester.tap(find.byTooltip('锁定屏幕'));
    await tester.pumpAndSettle();
    await backend.opened.single.seek(const Duration(seconds: 44));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(backend.opened, hasLength(2));
    expect(find.byTooltip('解除锁定'), findsOneWidget);
    expect(find.byTooltip('暂停'), findsNothing);
  });

  testWidgets('closing settings resolves deferred autoplay exactly once', (
    tester,
  ) async {
    setupPlayer();
    await open(tester);
    await tester.tap(find.byTooltip('播放设置'));
    await tester.pumpAndSettle();
    await backend.opened.single.seek(const Duration(seconds: 44));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(backend.opened, hasLength(1));
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(backend.opened, hasLength(2));
    expect(find.text('第 2 集 · 旧相机里的秘密'), findsOneWidget);
  });

  testWidgets('episode panel slides over an opaque surface without fading', (
    tester,
  ) async {
    setupPlayer();
    await open(tester, query: '?fullscreen=1');
    await tester.tap(find.byTooltip('选集'));
    await tester.pump();

    final heading = find.text('选集');
    expect(heading, findsOneWidget);
    expect(
      find.ancestor(of: heading, matching: find.byType(FadeTransition)),
      findsNothing,
    );
    expect(
      find.ancestor(of: heading, matching: find.byType(SlideTransition)),
      findsOneWidget,
    );

    final surface = Theme.of(tester.element(heading)).colorScheme.surface;
    final panel = find.ancestor(
      of: heading,
      matching: find.byWidgetPredicate(
        (widget) => widget is Material && widget.color == surface,
      ),
    );
    expect(panel, findsOneWidget);
    final initialTop = tester.getTopLeft(panel).dy;
    expect(initialTop, greaterThanOrEqualTo(844));
    await tester.pump(const Duration(milliseconds: 100));
    final enteringTop = tester.getTopLeft(panel).dy;
    expect(enteringTop, lessThan(initialTop));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(panel).dy, lessThan(enteringTop));
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    expect(tester.getTopLeft(panel).dy, greaterThan(enteringTop));
    await tester.pumpAndSettle();
    expect(heading, findsNothing);
    await tester.tap(find.byTooltip('播放设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(find.text('播放倍速'), findsOneWidget);
    expect(heading, findsNothing);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('播放倍速'), findsNothing);
    expect(backend.opened, hasLength(1));
  });

  testWidgets('fading controls stop taking taps before removal and wake once', (
    tester,
  ) async {
    setupPlayer();
    await open(tester, query: '?fullscreen=1');
    final settings = find.byTooltip('播放设置');
    final target = tester.getCenter(settings);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 60));
    expect(settings, findsOneWidget);
    expect(settings.hitTestable(), findsNothing);
    await tester.tapAt(target);
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pumpAndSettle();
    expect(find.text('播放倍速'), findsNothing);
    expect(settings.hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(settings, findsNothing);
  });

  testWidgets('episode panel skips its slide with reduced motion', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    setupPlayer();
    await open(tester, query: '?fullscreen=1');
    await tester.tap(find.byTooltip('选集'));
    await tester.pump();

    final heading = find.text('选集');
    expect(heading, findsOneWidget);
    expect(
      find.ancestor(of: heading, matching: find.byType(SlideTransition)),
      findsNothing,
    );
    await tester.pumpAndSettle();
  });

  for (final target in [30, 31, 32]) {
    testWidgets(
      'episode 30 ends with a reversed 120-episode panel, target $target',
      (tester) async {
        final catalog = _SeriesCatalog(count: 120);
        setupPlayer(catalog: catalog);
        if (target == 30) {
          await container
              .read(libraryProvider.notifier)
              .setPlaybackPreferences(autoPlay: false);
        }
        await open(tester, episode: '30');
        await tester.tap(find.byTooltip('选集'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('倒序'));
        await tester.pumpAndSettle();
        await backend.opened.single.seek(const Duration(seconds: 44));
        await tester.pump(const Duration(seconds: 1));
        expect(backend.opened, hasLength(1));
        if (target == 32) {
          await tester.ensureVisible(find.text('60–31'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('60–31'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('32'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('32'));
        } else {
          await tester.tap(find.byTooltip('关闭'));
        }
        await tester.pumpAndSettle();
        expect(catalog.lookups, [
          'summer-letter-30',
          if (target != 30) 'summer-letter-$target',
        ]);
        expect(backend.opened.last.label, '片段 $target');
        await tester.tap(find.byTooltip('选集'));
        await tester.pumpAndSettle();
        expect(find.text('$target'), findsOneWidget);
        await tester.tap(find.byTooltip('关闭'));
        await tester.pumpAndSettle();
        expect(backend.opened, hasLength(target == 30 ? 1 : 2));
      },
    );
  }

  testWidgets('manual episode choice wins over a deferred autoplay', (
    tester,
  ) async {
    setupPlayer();
    await open(tester, query: '?fullscreen=1');
    await tester.tap(find.byTooltip('选集'));
    await tester.pumpAndSettle();
    await backend.opened.single.seek(const Duration(seconds: 44));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3'));
    await tester.pumpAndSettle();
    expect(backend.opened, hasLength(2));
    expect(backend.opened.last.label, contains('夏风有信'));
    await tester.tap(find.byTooltip('退出全屏'));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 3 集 ·'), findsOneWidget);
  });

  testWidgets('short landscape side panel scrolls to the last public episode', (
    tester,
  ) async {
    setupPlayer(catalog: _LimitedCatalog());
    await open(tester, query: '?fullscreen=1');
    tester.view.physicalSize = const Size(740, 220);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('选集'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('选集')).dx, greaterThan(370));
    expect(find.text('公开 3 集'), findsOneWidget);
    await tester.ensureVisible(find.text('3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3'));
    await tester.pumpAndSettle();
    expect(find.text('夏风有信 · 第 3 集'), findsOneWidget);
    expect(find.byTooltip('退出全屏'), findsOneWidget);
    await backend.opened.last.seek(const Duration(seconds: 44));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('已看完当前公开剧集'), findsOneWidget);
    expect(find.text('全剧已看完'), findsNothing);
    expect(backend.opened, hasLength(2));
  });

  testWidgets(
    'disabling autoplay while the episode ends cancels pending next',
    (tester) async {
      setupPlayer();
      await open(tester, query: '?fullscreen=1');
      await tester.tap(find.byTooltip('播放设置'));
      await tester.pumpAndSettle();
      final session = backend.opened.single;
      await session.seek(const Duration(seconds: 44));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('自动连播'));
      await tester.pumpAndSettle();
      expect(container.read(libraryProvider).autoPlay, isFalse);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('本集已播完'), findsOneWidget);
      expect(backend.opened.single.currentEvent.status, PlayerStatus.completed);
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(backend.opened.single.currentEvent.status, PlayerStatus.playing);
      expect(session.position, lessThan(const Duration(seconds: 2)));
    },
  );

  testWidgets(
    'slow drag, fling thresholds and direction resolve once with reduced motion',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      setupPlayer(catalog: _SeriesCatalog());
      await open(tester, episode: '02');
      final video = find.byKey(const ValueKey('player-video'));
      final height = tester.getSize(video).height;
      // Deliver exact drag endpoints. Real pointer dispatch is covered
      // by the pending-release and repeated-swipe tests.
      Future<void> drag(
        double distance,
        double velocity,
        int episode,
        int count,
      ) async {
        final previous = backend.opened.last;
        final shouldSwitch = count > backend.opened.length;
        final detector = tester.widget<GestureDetector>(video);
        detector.onVerticalDragStart!(
          gestures.DragStartDetails(globalPosition: tester.getCenter(video)),
        );
        detector.onVerticalDragUpdate!(
          gestures.DragUpdateDetails(
            globalPosition: tester.getCenter(video) + Offset(0, distance),
            delta: Offset(0, distance),
            primaryDelta: distance,
          ),
        );
        await tester.pump();
        final frame = find.byKey(const ValueKey('episode-frame'));
        final travel = tester.getCenter(frame).dy - tester.getCenter(video).dy;
        final atEnd = previous.label == '片段 4' && distance < 0;
        expect(travel, closeTo(atEnd ? distance * .12 : distance, .01));
        detector.onVerticalDragEnd!(
          gestures.DragEndDetails(
            velocity: gestures.Velocity(pixelsPerSecond: Offset(0, velocity)),
            primaryVelocity: velocity,
          ),
        );
        await tester.pump();
        expect(
          previous.currentEvent.status,
          shouldSwitch ? PlayerStatus.disposed : PlayerStatus.playing,
          reason: 'release after $travel px at $velocity px/s',
        );
        await tester.pumpAndSettle();
        expect(
          find.text('重试'),
          findsNothing,
          reason: 'drag $distance failed to open',
        );
        expect(
          backend.opened,
          hasLength(count),
          reason: 'drag $distance px at $velocity px/s',
        );
        expect(backend.opened.last.label, '片段 $episode');
        expect(
          tester.getCenter(frame).dy,
          closeTo(tester.getCenter(video).dy, .01),
        );
      }

      await drag(-height * .21, 0, 2, 1);
      await drag(-height * .23, 650, 2, 1);
      await drag(-31, -550, 2, 1);
      await drag(-32, -549, 2, 1);
      await drag(-32, -550, 3, 2);
      await drag(-height * .23, 0, 4, 3);
      await drag(-height * .23, -900, 4, 3);
      await drag(height * .23, 0, 3, 4);
    },
  );

  testWidgets(
    'consecutive swipes stop at either boundary and release on exit',
    (tester) async {
      setupPlayer();
      await open(tester, query: '?fullscreen=1');
      Future<void> swipe(double dy, int episode, int sessions) async {
        await tester.fling(
          find.byKey(const ValueKey('player-video')),
          Offset(0, dy),
          1000,
        );
        await tester.pumpAndSettle();
        expect(find.text('夏风有信 · 第 $episode 集'), findsOneWidget);
        expect(backend.opened, hasLength(sessions));
        expect(backend.opened.last.currentEvent.status, PlayerStatus.playing);
      }

      await swipe(250, 1, 1);
      await swipe(-250, 2, 2);
      await swipe(-250, 3, 3);
      await swipe(-250, 3, 3);
      await swipe(250, 2, 4);
      await swipe(250, 1, 5);
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('返回详情'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player-video')), findsNothing);
      expect(
        backend.opened.map((session) => session.currentEvent.status),
        everyElement(PlayerStatus.disposed),
      );
    },
  );

  testWidgets(
    'double taps seek on the sides and pause or resume in the middle',
    (tester) async {
      setupPlayer();
      await open(tester, query: '?fullscreen=1');
      final session = backend.opened.single;
      final video = tester.getRect(find.byKey(const ValueKey('player-video')));
      Future<void> doubleTap(double fraction) async {
        final point = Offset(
          video.left + video.width * fraction,
          video.center.dy,
        );
        await tester.tapAt(point);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(point);
        await tester.pumpAndSettle();
      }

      await doubleTap(0.5);
      expect(session.currentEvent.status, PlayerStatus.paused);
      await session.seek(const Duration(seconds: 6));
      await tester.pump();
      await doubleTap(0.9);
      expect(session.position, const Duration(seconds: 21));
      expect(find.text('+15  ·  00:21'), findsOneWidget);
      await doubleTap(0.1);
      expect(session.position, const Duration(seconds: 6));
      expect(find.text('-15  ·  00:06'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('-15  ·  00:06'), findsNothing);
      await doubleTap(0.5);
      expect(session.currentEvent.status, PlayerStatus.playing);
      await tester.tap(find.byTooltip('锁定屏幕'));
      await tester.pumpAndSettle();
      await doubleTap(0.5);
      await doubleTap(0.9);
      expect(session.currentEvent.status, PlayerStatus.playing);
      expect(session.position, lessThan(const Duration(seconds: 10)));
    },
  );

  testWidgets('holding to boost blocks swipes and restores the saved speed', (
    tester,
  ) async {
    setupPlayer();
    await container
        .read(libraryProvider.notifier)
        .setPlaybackPreferences(playbackSpeed: 1.5);
    await open(tester, query: '?fullscreen=1');
    final video = find.byKey(const ValueKey('player-video'));
    final session = backend.opened.single;
    final press = await tester.startGesture(tester.getCenter(video));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('2× 加速中'), findsOneWidget);
    final beforeBoost = session.position;
    await tester.pump(const Duration(seconds: 1));
    expect(session.position - beforeBoost, const Duration(seconds: 2));
    await press.moveBy(const Offset(0, -250));
    await press.up();
    await tester.pump();
    expect(find.text('2× 加速中'), findsNothing);
    expect(backend.opened, hasLength(1));
    final afterBoost = session.position;
    await tester.pump(const Duration(seconds: 1));
    expect(session.position - afterBoost, const Duration(milliseconds: 1500));
    expect(container.read(libraryProvider).playbackSpeed, 1.5);
  });

  testWidgets('locking, opening settings or leaving fullscreen stops boost', (
    tester,
  ) async {
    setupPlayer();
    await open(tester, query: '?fullscreen=1');
    final video = find.byKey(const ValueKey('player-video'));
    final session = backend.opened.single;
    Future<void> interruptBoost(String action) async {
      final press = await tester.startGesture(tester.getCenter(video));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('2× 加速中'), findsOneWidget);
      await tester.tap(find.byTooltip(action));
      await tester.pumpAndSettle();
      expect(find.text('2× 加速中'), findsNothing);
      final start = session.position;
      await tester.pump(const Duration(seconds: 1));
      expect(session.position - start, const Duration(seconds: 1));
      await press.up();
      await tester.pump();
    }

    await interruptBoost('锁定屏幕');
    expect(find.byTooltip('解除锁定'), findsOneWidget);
    await tester.tap(find.byTooltip('解除锁定'));
    await tester.pumpAndSettle();
    await interruptBoost('播放设置');
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await interruptBoost('退出全屏');
    expect(find.byTooltip('全屏播放'), findsOneWidget);
  });

  testWidgets(
    'failed speed restore keeps the badge until teardown and allows retry',
    (tester) async {
      setupPlayer();
      backend.delayRestore = true;
      await open(tester, query: '?fullscreen=1');
      final session = backend.opened.single as _DelayedRestoreSession;
      await session.seek(const Duration(seconds: 12));
      await tester.pump();
      final video = find.byKey(const ValueKey('player-video'));
      await tester.longPress(video);
      await tester.pump();
      expect(session.speeds, [2, 1]);
      expect(find.text('2× 加速中'), findsOneWidget);
      await tester.longPress(video);
      await tester.pump();
      expect(session.speeds, [2, 1]);
      final position = session.position;
      session.restore.completeError(PlatformException(code: 'player_error'));
      await tester.pumpAndSettle();
      expect(find.text('倍速恢复失败，请重试'), findsOneWidget);
      expect(session.currentEvent.status, PlayerStatus.disposed);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(backend.opened, hasLength(2));
      expect(backend.opened.last.currentEvent.status, PlayerStatus.playing);
      expect(backend.opened.last.position, position);
      expect(find.text('2× 加速中'), findsNothing);
    },
  );

  testWidgets('a late speed restore failure leaves the next episode playing', (
    tester,
  ) async {
    setupPlayer();
    backend.delayRestore = true;
    await open(tester, query: '?fullscreen=1');
    final first = backend.opened.single as _DelayedRestoreSession;
    await tester.longPress(find.byKey(const ValueKey('player-video')));
    await tester.pump();
    await tester.tap(find.byTooltip('下一集'));
    await tester.pumpAndSettle();
    first.restore.completeError(PlatformException(code: 'player_error'));
    await tester.pumpAndSettle();
    expect(first.currentEvent.status, PlayerStatus.disposed);
    expect(backend.opened.last.currentEvent.status, PlayerStatus.playing);
    expect(find.text('夏风有信 · 第 2 集'), findsOneWidget);
    expect(find.text('倍速恢复失败，请重试'), findsNothing);
  });

  testWidgets('changing permanent speed waits for a pending boost restore', (
    tester,
  ) async {
    setupPlayer();
    backend.delayRestore = true;
    await open(tester, query: '?fullscreen=1');
    final session = backend.opened.single as _DelayedRestoreSession;
    await tester.longPress(find.byKey(const ValueKey('player-video')));
    await tester.pump();
    expect(session.speeds, [2, 1]);
    await tester.tap(find.byTooltip('播放设置'));
    await tester.pumpAndSettle();
    expect(find.text('1.25×').hitTestable(), findsOneWidget);
    await tester.tap(find.text('1.25×'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(session.speeds, [2, 1]);
    expect(container.read(libraryProvider).playbackSpeed, 1);
    session.restore.complete();
    await tester.pumpAndSettle();
    expect(session.speeds, [2, 1, 1.25]);
    expect(container.read(libraryProvider).playbackSpeed, 1.25);
    expect(find.text('2× 加速中'), findsNothing);
    final start = session.position;
    await tester.pump(const Duration(seconds: 1));
    expect(session.position - start, const Duration(milliseconds: 1250));
  });
  testWidgets('boost restore failure blocks a later permanent speed change', (
    tester,
  ) async {
    setupPlayer();
    backend.delayRestore = true;
    await open(tester, query: '?fullscreen=1');
    final session = backend.opened.single as _DelayedRestoreSession;
    await tester.longPress(find.byKey(const ValueKey('player-video')));
    await tester.pump();
    await tester.tap(find.byTooltip('播放设置'));
    await tester.pumpAndSettle();
    expect(find.text('1.25×').hitTestable(), findsOneWidget);
    await tester.tap(find.text('1.25×'));
    await tester.pump(const Duration(milliseconds: 300));
    session.restore.completeError(PlatformException(code: 'player_error'));
    await tester.pumpAndSettle();
    expect(find.text('倍速恢复失败，请重试'), findsOneWidget);
    expect(session.speeds, [2, 1]);
    expect(container.read(libraryProvider).playbackSpeed, 1);
  });
  testWidgets('pausing during boost restores speed before staying paused', (
    tester,
  ) async {
    setupPlayer();
    await open(tester, query: '?fullscreen=1');
    final session = backend.opened.single;
    final press = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('player-video'))),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('2× 加速中'), findsOneWidget);
    await tester.tap(find.byTooltip('暂停'));
    await tester.pumpAndSettle();
    expect(find.text('2× 加速中'), findsNothing);
    expect(session.currentEvent.status, PlayerStatus.paused);
    await tester.tap(find.byTooltip('播放'));
    await tester.pumpAndSettle();
    final start = session.position;
    await tester.pump(const Duration(seconds: 1));
    expect(session.position - start, const Duration(seconds: 1));
    await press.up();
    await tester.pump();
  });
  testWidgets('repeated pause taps wait once for boost restore', (
    tester,
  ) async {
    setupPlayer();
    backend.delayRestore = true;
    await open(tester, query: '?fullscreen=1');
    final session = backend.opened.single as _DelayedRestoreSession;
    await tester.longPress(find.byKey(const ValueKey('player-video')));
    await tester.pump();
    expect(session.speeds, [2, 1]);
    await tester.tap(find.byTooltip('暂停'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('暂停'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(session.pauses, 0);
    session.restore.complete();
    await tester.pumpAndSettle();
    expect(session.pauses, 1);
    expect(session.currentEvent.status, PlayerStatus.paused);
    expect(find.text('2× 加速中'), findsNothing);
  });
  testWidgets('background during boost restore pauses once after returning', (
    tester,
  ) async {
    setupPlayer();
    backend.delayRestore = true;
    await open(tester, query: '?fullscreen=1');
    final session = backend.opened.single as _DelayedRestoreSession;
    await tester.longPress(find.byKey(const ValueKey('player-video')));
    await tester.pump();
    expect(session.speeds, [2, 1]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(session.pauses, 0);
    session.restore.complete();
    await tester.pump();
    expect(session.pauses, 1);
    expect(session.currentEvent.status, PlayerStatus.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(session.pauses, 1);
    expect(session.speeds, [2, 1]);
    expect(find.text('2× 加速中'), findsNothing);
    await tester.tap(find.byTooltip('播放'));
    await tester.pumpAndSettle();
    final start = session.position;
    await tester.pump(const Duration(seconds: 1));
    expect(session.position - start, const Duration(seconds: 1));
  });
  testWidgets('fullscreen locks gestures and switches episodes in place', (
    tester,
  ) async {
    setupPlayer();
    await open(tester, query: '?fullscreen=0');
    await tester.tap(find.byTooltip('全屏播放'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('锁定屏幕'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('暂停'), findsNothing);
    await tester.fling(
      find.byKey(const ValueKey('player-video')),
      const Offset(0, -300),
      900,
    );
    await tester.pumpAndSettle();
    expect(backend.opened, hasLength(1));
    await tester.tap(find.byTooltip('解除锁定'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('选集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();
    expect(backend.opened.first.currentEvent.status, PlayerStatus.disposed);
    expect(backend.opened, hasLength(2));
    expect(find.byTooltip('退出全屏'), findsOneWidget);
    await tester.fling(
      find.byKey(const ValueKey('player-video')),
      const Offset(0, -300),
      900,
    );
    await tester.pumpAndSettle();
    expect(backend.opened, hasLength(3));
    await tester.tap(find.byTooltip('退出全屏'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('全屏播放'), findsOneWidget);
    await backend.opened.last.seek(const Duration(seconds: 44));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('全剧已看完'), findsOneWidget);
    expect(backend.opened, hasLength(3));
  });

  testWidgets('all six speed choices drive playback and rewind stops at zero', (
    tester,
  ) async {
    setupPlayer();
    await open(tester);
    final session = backend.opened.single;
    await tester.tap(find.byTooltip('播放设置'));
    await tester.pumpAndSettle();
    for (final rate in [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]) {
      final label = '${rate == rate.round() ? rate.toInt() : rate}×';
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(container.read(libraryProvider).playbackSpeed, rate);
      await session.seek(Duration.zero);
      await tester.pump(const Duration(seconds: 2));
      expect(session.position.inMilliseconds, (2000 * rate).round());
    }
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('回退 15 秒'));
    await tester.pump();
    expect(session.position, Duration.zero);
  });

  for (final conflict in [true, false]) {
    for (final setting in [false, true]) {
      testWidgets('player ${setting ? 'speed' : 'favorite'} UI handles '
          '${conflict ? 'conflict' : 'write failure'} and explicit retry', (
        tester,
      ) async {
        final store = _PlayerWriteFailureStore();
        setupPlayer(store: store);
        await open(tester);
        store.failure = conflict
            ? const LocalStateConflict()
            : StateError('Storage unavailable');
        if (setting) {
          await tester.tap(find.byTooltip('播放设置'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('1.5×'));
          await tester.pumpAndSettle();
        } else {
          await tester.tap(find.byTooltip('收藏'));
          await tester.pumpAndSettle();
        }
        expect(store.rejected, greaterThan(0));
        expect(container.read(libraryProvider).playbackSpeed, 1);
        expect(
          container.read(libraryProvider).isFavorite('summer-letter'),
          isFalse,
        );
        if (conflict) {
          expect(find.textContaining('本地数据保存失败'), findsNothing);
          expect(find.text('播放设置未能保存'), findsNothing);
        } else {
          expect(
            find.textContaining(setting ? '播放设置未能保存' : '本地数据保存失败'),
            findsOneWidget,
          );
        }
        if (setting) {
          // Native speed must roll back alongside the persisted preference.
          final session = backend.opened.single;
          await session.seek(Duration.zero);
          await tester.pump(const Duration(seconds: 2));
          expect(session.position.inMilliseconds, 2000);
          await tester.tap(find.byTooltip('关闭'));
          await tester.pumpAndSettle();
        }
        if (conflict) {
          expect(find.text('重新读取'), findsOneWidget);
          await tester.tap(find.text('重新读取'));
          await tester.pumpAndSettle();
          expect(find.text('重新读取'), findsNothing);
        } else {
          store.failure = null;
        }
        // Recovery alone has not replayed either user action.
        expect(container.read(libraryProvider).playbackSpeed, 1);
        expect(
          container.read(libraryProvider).isFavorite('summer-letter'),
          isFalse,
        );
        if (setting) {
          await tester.tap(find.byTooltip('播放设置'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('1.5×'));
          await tester.pumpAndSettle();
          expect(container.read(libraryProvider).playbackSpeed, 1.5);
          final session = backend.opened.single;
          await session.seek(Duration.zero);
          await tester.pump(const Duration(seconds: 2));
          expect(session.position.inMilliseconds, 3000);
          await tester.tap(find.byTooltip('关闭'));
          await tester.pumpAndSettle();
        } else {
          await tester.tap(find.byTooltip('收藏'));
          await tester.pumpAndSettle();
          expect(
            container.read(libraryProvider).isFavorite('summer-letter'),
            isTrue,
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('a failed speed write cannot undo the next saved speed', (
    tester,
  ) async {
    setupPlayer();
    await open(tester);
    final session = backend.opened.single;
    final delayed = Completer<void>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var rejected = false;
    messenger.setMockMethodCallHandler(const MethodChannel('reelo.storage'), (
      call,
    ) async {
      if (call.method == 'writeState' &&
          !rejected &&
          jsonDecode(call.arguments as String)['playbackSpeed'] == 1.25) {
        rejected = true;
        await delayed.future;
        throw PlatformException(code: 'storage_error');
      }
      return null;
    });
    await tester.tap(find.byTooltip('播放设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.25×'));
    await tester.pump();
    await tester.tap(find.text('1.75×'));
    await tester.pump();
    expect(rejected, isTrue);
    delayed.complete();
    await tester.pumpAndSettle();
    expect(container.read(libraryProvider).playbackSpeed, 1.75);
    await session.seek(Duration.zero);
    await tester.pump(const Duration(seconds: 2));
    expect(session.position.inMilliseconds, 3500);
  });

  testWidgets(
    'player settings, favorite, speed, rewind and automatic next episode',
    (tester) async {
      setupPlayer();
      await open(tester);
      await tester.tap(find.byTooltip('收藏'));
      await tester.pumpAndSettle();
      expect(
        container.read(libraryProvider).isFavorite('summer-letter'),
        isTrue,
      );
      await tester.tap(find.byTooltip('播放设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1.5×'));
      await tester.pumpAndSettle();
      expect(container.read(libraryProvider).playbackSpeed, 1.5);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      final session = backend.opened.single;
      await session.seek(const Duration(seconds: 20));
      await tester.pump(const Duration(seconds: 2));
      expect(session.position, const Duration(seconds: 23));
      await tester.tap(find.byTooltip('回退 15 秒'));
      await tester.pump();
      expect(session.position, const Duration(seconds: 8));
      await session.seek(const Duration(seconds: 44));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(backend.opened, hasLength(2));
      expect(session.currentEvent.status, PlayerStatus.disposed);
      expect(find.text('第 2 集 · 旧相机里的秘密'), findsOneWidget);
      await container
          .read(libraryProvider.notifier)
          .setPlaybackPreferences(autoPlay: false);
      await backend.opened.last.seek(const Duration(seconds: 44));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(backend.opened, hasLength(2));
      expect(find.text('本集已播完'), findsOneWidget);
    },
  );

  testWidgets(
    'switching lines before the first frame keeps the saved bookmark',
    (tester) async {
      final native = _NativePlayback();
      setupPlayer(catalog: _VariantCatalog(), player: OhosPlayerBackend());
      final library = container.read(libraryProvider.notifier);
      const bookmark = Duration(seconds: 18);
      await library.saveProgress(
        workId: 'summer-letter',
        episodeId: 'summer-letter-01',
        position: bookmark,
        duration: const Duration(seconds: 45),
      );
      await open(tester);
      native.emit(1, 23);
      await tester.pump();
      await tester.tap(find.byTooltip('线路与画质'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('备用线路'));
      await tester.pumpAndSettle();
      expect(native.sources[2], endsWith('/backup.mp4'));
      expect(native.seekPositions, {1: 18000, 2: 18000});
      final saved = await library.savedSnapshot();
      expect(saved.progressByWorkId['summer-letter']!.position, bookmark);
      native.emit(2, 19, frame: true);
      await tester.pumpAndSettle();
      expect(find.byType(Texture), findsOneWidget);
    },
  );

  testWidgets(
    'exiting during a line refresh cancels it and ignores late failure',
    (tester) async {
      final catalog = _VariantCatalog(backupExpiry: DateTime.utc(2000));
      setupPlayer(catalog: catalog);
      await open(tester);
      final refresh = catalog.refresh = Completer<MediaAsset?>();
      await tester.tap(find.byTooltip('线路与画质'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('备用线路'));
      await tester.pumpAndSettle();
      expect(catalog.refreshToken?.isCancelled, isFalse);
      container.read(routerProvider).go('/');
      await tester.pumpAndSettle();
      expect(catalog.refreshToken?.isCancelled, isTrue);
      refresh.completeError(TimeoutException('late refresh'));
      await tester.pumpAndSettle();
      expect(backend.opened.single.currentEvent.status, PlayerStatus.disposed);
      expect(find.textContaining('线路已失效'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('variant switch preserves a paused playback checkpoint', (
    tester,
  ) async {
    setupPlayer(catalog: _VariantCatalog());
    await open(tester);
    expect(find.byTooltip('线路与画质'), findsOneWidget);
    final firstSession = backend.opened.single;
    await firstSession.seek(const Duration(seconds: 12));
    await firstSession.pause();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('线路与画质'));
    await tester.pumpAndSettle();
    expect(find.text('播放线路与画质'), findsOneWidget);
    await tester.tap(find.text('备用线路'));
    await tester.pumpAndSettle();

    expect(backend.opened, hasLength(2));
    expect(backend.openedAssets.last.path, 'https://example.test/backup.mp4');
    expect(backend.opened.last.position, const Duration(seconds: 12));
    expect(backend.opened.last.currentEvent.status, PlayerStatus.ready);
  });

  testWidgets(
    'resume times out despite late pause and isolates the old request',
    (tester) async {
      setupPlayer();
      final session = _InterruptedSession(
        duration: const Duration(seconds: 45),
        label: 'test',
      );
      backend.firstSession = session;
      await open(tester);
      await session.seek(const Duration(seconds: 17));
      await tester.pump();
      await tester.tap(find.byTooltip('暂停'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 31));
      await tester.tap(find.byTooltip('播放'));
      await tester.pump();
      await session.pause();
      await tester.pump();
      await tester.pump(const Duration(seconds: 29));
      expect(find.text('重试'), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('加载超时，请检查网络后重试'), findsOneWidget);
      expect(session.currentEvent.status, PlayerStatus.disposed);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      session.resume.completeError(TimeoutException('late'));
      await tester.pump();
      expect(backend.opened.last.position.inSeconds, 17);
      expect(find.byTooltip('暂停'), findsOneWidget);
    },
  );

  testWidgets(
    'replay waits for actual playback and recovers from a stalled seek',
    (tester) async {
      setupPlayer();
      final session = _InterruptedSession(
        duration: const Duration(seconds: 45),
        label: 'test',
      );
      backend.firstSession = session;
      await container
          .read(libraryProvider.notifier)
          .setPlaybackPreferences(autoPlay: false);
      await open(tester);
      await session.seek(const Duration(seconds: 44));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('本集已播完'), findsOneWidget);
      await tester.tap(find.byTooltip('播放'));
      await tester.pump();
      expect(session.position, Duration.zero);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      // A late time update can carry the completed state from the last run.
      await session.seek(session.duration);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pump(const Duration(seconds: 31));
      expect(find.text('重试'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(backend.opened.last.position, Duration.zero);
      expect(find.byTooltip('暂停'), findsOneWidget);
    },
  );

  testWidgets(
    'background during lookup requires manual play even after return',
    (tester) async {
      final catalog = _PendingAssetCatalog();
      setupPlayer(catalog: catalog);
      await openHome(tester);
      container.read(routerProvider).go('/play/summer-letter/summer-letter-01');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(catalog.token, isNotNull);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 35));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final demo = DemoCatalogRepository();
      final episode = await demo.findEpisode('summer-letter-01');
      catalog.lookup.complete(await demo.findAsset(episode!.assetId));
      await tester.pumpAndSettle();
      expect(backend.opened.single.currentEvent.status, PlayerStatus.ready);
      expect(catalog.prepared, isNull);
      await tester.pump(const Duration(seconds: 31));
      expect(find.text('重试'), findsNothing);
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(backend.opened.single.currentEvent.status, PlayerStatus.playing);
      expect(catalog.prepared, 'summer-letter-02');
    },
  );

  testWidgets(
    'one background transition pauses only once and preserves manual pause',
    (tester) async {
      setupPlayer();
      final session = _LifecycleSession();
      backend.firstSession = session;
      await open(tester);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
      }
      expect(session.pauses, 1);
      expect(find.byTooltip('播放'), findsOneWidget);
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('暂停'));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(session.pauses, 2);
      expect(find.byTooltip('播放'), findsOneWidget);
    },
  );

  testWidgets(
    'manual pause at the end prevents auto advance and duplicate pause',
    (tester) async {
      setupPlayer();
      final session = _LifecycleSession()..ignorePause = true;
      backend.firstSession = session;
      await open(tester);
      await session.seek(const Duration(seconds: 44));
      await tester.pump();
      await tester.tap(find.byTooltip('暂停'));
      await tester.pump();
      await tester.tap(find.byTooltip('暂停'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(backend.opened, hasLength(1));
      expect(session.pauses, 1);
      expect(find.byTooltip('播放'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('重试'), findsNothing);
    },
  );

  for (final background in [false, true]) {
    testWidgets(
      'unconfirmed pause releases the player (background: $background)',
      (tester) async {
        setupPlayer();
        final pending = Completer<void>();
        final session = _LifecycleSession()
          ..ignorePause = !background
          ..pendingPause = pending;
        backend.firstSession = session;
        await open(tester);
        await tester.pump(const Duration(seconds: 2));
        final position = session.position;
        if (background) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        } else {
          await tester.tap(find.byTooltip('暂停'));
        }
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(session.currentEvent.status, PlayerStatus.disposed);
        expect(find.text('暂停失败，请重试'), findsOneWidget);
        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        expect(backend.opened.last.position, position);
        if (background) pending.completeError(PlatformException(code: 'late'));
        await tester.pump();
        expect(backend.opened.last.currentEvent.status, PlayerStatus.ready);
        expect(find.byTooltip('播放'), findsOneWidget);
        await tester.tap(find.byTooltip('播放'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('暂停'), findsOneWidget);
      },
    );
  }

  testWidgets('background interrupts replay before its delayed seek returns', (
    tester,
  ) async {
    setupPlayer();
    final session = _LifecycleSession();
    backend.firstSession = session;
    await container
        .read(libraryProvider.notifier)
        .setPlaybackPreferences(autoPlay: false);
    await open(tester);
    await session.seek(const Duration(seconds: 44));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final pending = Completer<void>();
    session.replaySeek = pending;
    await tester.tap(find.byTooltip('播放'));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.byTooltip('播放'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.tap(find.byTooltip('播放'));
    await tester.pumpAndSettle();
    expect(session.currentEvent.status, PlayerStatus.playing);
  });

  testWidgets('a delayed initial play failure cannot end a newer manual play', (
    tester,
  ) async {
    final catalog = _PreparingCatalog();
    setupPlayer(catalog: catalog);
    final pending = Completer<void>();
    final session = _LifecycleSession()..pendingPlay = pending;
    backend.firstSession = session;
    await openHome(tester);
    container.read(routerProvider).go('/play/summer-letter/summer-letter-01');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(backend.opened.single, session);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(session.pauses, 1);
    expect(catalog.prepared, isNull);
    session.pendingPlay = null;
    await tester.tap(find.byTooltip('播放'));
    await tester.pumpAndSettle();
    expect(catalog.prepared, 'summer-letter-02');
    pending.completeError(PlatformException(code: 'stale_play'));
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsNothing);
    expect(session.currentEvent.status, PlayerStatus.playing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(catalog.prepared, isNull);
    await tester.tap(find.byTooltip('播放'));
    await tester.pumpAndSettle();
    expect(catalog.prepared, 'summer-letter-02');
  });

  testWidgets('release errors on switch offer a retry', (tester) async {
    setupPlayer();
    backend.firstSession = _LifecycleSession()..failCleanup = true;
    await open(tester);
    await tester.tap(find.byTooltip('下一集'));
    await tester.pumpAndSettle();
    expect(find.text('切集失败，请重试'), findsOneWidget);
    expect(find.textContaining('第 2 集'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(backend.openedAssets.last.episodeId, 'summer-letter-02');
    expect(backend.opened.last.position, Duration.zero);
    expect(find.byTooltip('暂停'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a native release failure on exit does not escape the route', (
    tester,
  ) async {
    setupPlayer();
    backend.firstSession = _LifecycleSession()..failCleanup = true;
    await open(tester);
    container.read(routerProvider).go('/');
    await tester.pumpAndSettle();
    expect(backend.opened.single.currentEvent.status, PlayerStatus.disposed);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown duration keeps elapsed time and background checkpoint', (
    tester,
  ) async {
    setupPlayer();
    final session = _InterruptedSession(
      duration: const Duration(seconds: 45),
      label: 'test',
    )..reportDuration = false;
    backend.firstSession = session;
    await open(tester);
    await session.seek(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('00:03'), findsOneWidget);
    expect(find.text('--:--'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 35));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    final saved = container
        .read(libraryProvider)
        .progressByWorkId['summer-letter']!;
    expect(saved.position.inSeconds, 3);
    expect(saved.duration, Duration.zero);
    await tester.tap(find.byTooltip('播放'));
    session.resume.complete();
    await tester.pump(const Duration(seconds: 31));
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(backend.opened.last.position.inSeconds, 3);
  });

  testWidgets(
    'timeout keeps progress for retry and explicit restart ignores saved position',
    (tester) async {
      setupPlayer();
      await container
          .read(libraryProvider.notifier)
          .saveProgress(
            workId: 'summer-letter',
            episodeId: 'summer-letter-01',
            position: const Duration(seconds: 26),
            duration: const Duration(seconds: 45),
          );
      backend.fail = true;
      await open(tester);
      expect(find.text('加载超时，请检查网络后重试'), findsOneWidget);
      expect(
        container
            .read(libraryProvider)
            .progressByWorkId['summer-letter']!
            .position
            .inSeconds,
        26,
      );
      backend.fail = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(backend.opened.single.position.inSeconds, 26);
      container
          .read(routerProvider)
          .go('/play/summer-letter/summer-letter-01?start=0');
      await tester.pumpAndSettle();
      expect(backend.opened.last.position, Duration.zero);
      final snapshot = await container
          .read(libraryProvider.notifier)
          .savedSnapshot();
      expect(
        snapshot.progressByWorkId['summer-letter']!.position,
        Duration.zero,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(backend.opened.last.currentEvent.status, PlayerStatus.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(backend.opened.last.currentEvent.status, PlayerStatus.paused);
    },
  );

  test(
    'OHOS ignores seek replies older than native time or a newer seek',
    () async {
      const methods = MethodChannel('reelo.player.seek-test');
      const events = EventChannel('reelo.player/events/seek-test');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final first = Completer<void>();
      final second = Completer<void>();
      late MockStreamHandlerEventSink sink;
      messenger.setMockMethodCallHandler(methods, (call) async {
        if (call.method == 'seek') {
          if (call.arguments['positionMs'] == 10000) await first.future;
          if (call.arguments['positionMs'] == 20000) await second.future;
          if (call.arguments['positionMs'] == 0) return null;
          return (call.arguments['positionMs'] as int) + 125;
        }
        return null;
      });
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, events) => sink = events),
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(methods, null);
        messenger.setMockStreamHandler(events, null);
      });
      final session = OhosPlayerSession(
        channel: methods,
        eventChannel: events,
        playerId: 12,
        textureId: 32,
      );
      final earlier = session.seek(const Duration(seconds: 10));
      await session.seek(const Duration(seconds: 15));
      first.complete();
      await earlier;
      expect(session.position.inMilliseconds, 15125);
      await expectLater(session.seek(Duration.zero), throwsStateError);
      expect(session.position.inMilliseconds, 15125);
      final later = session.seek(const Duration(seconds: 20));
      sink.success({
        'status': 'playing',
        'positionMs': 20750,
        'durationMs': 45000,
      });
      await Future<void>.delayed(Duration.zero);
      second.complete();
      await later;
      expect(session.position.inMilliseconds, 20750);
      await session.dispose();
    },
  );

  test(
    'OHOS forwards media headers, speed and keeps actual duration on transient zero',
    () async {
      const methods = MethodChannel('reelo.player.remote-speed-test');
      const events = EventChannel('reelo.player/events/remote-speed-test');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      late MockStreamHandlerEventSink sink;
      messenger.setMockMethodCallHandler(methods, (call) async {
        calls.add(call);
        if (call.method == 'create') return {'playerId': 12, 'textureId': 32};
        return null;
      });
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(onListen: (_, events) => sink = events),
      );
      addTearDown(() {
        messenger.setMockMethodCallHandler(methods, null);
        messenger.setMockStreamHandler(events, null);
      });
      final session =
          await OhosPlayerBackend(
            methodChannel: methods,
            eventChannelFactory: (_) => events,
          ).open(
            const MediaAsset(
              id: 'm',
              workId: 'w',
              episodeId: 'e',
              displayName: 'test',
              path: 'https://example.test/sample.mp4',
              mimeType: 'video/mp4',
              duration: Duration.zero,
              redistributable: false,
              isRemote: true,
              headers: {'Referer': 'https://example.test/'},
            ),
          );
      expect(calls.last.arguments['isRemote'], true);
      expect(calls.last.arguments['headers'], {
        'Referer': 'https://example.test/',
      });
      await session.setSpeed(1.5);
      expect(calls.last.method, 'setSpeed');
      expect(calls.last.arguments, {'playerId': 12, 'speed': 1.5});
      await expectLater(session.setSpeed(-1), throwsArgumentError);
      sink.success({
        'status': 'playing',
        'durationMs': 145833,
        'positionMs': 2000,
      });
      sink.success({'status': 'playing', 'durationMs': 0, 'positionMs': 2100});
      await Future<void>.delayed(Duration.zero);
      expect(session.duration.inMilliseconds, 145833);
      await session.dispose();
    },
  );
}

class _PlayerWriteFailureStore extends PreviewStateStore {
  Object? failure;
  int rejected = 0;

  @override
  Future<Map<String, dynamic>?> read() async {
    failure = null;
    return super.read();
  }

  @override
  Future<void> write(Map<String, dynamic> value) async {
    final error = failure;
    if (error != null) {
      rejected++;
      throw error;
    }
    return super.write(value);
  }
}
