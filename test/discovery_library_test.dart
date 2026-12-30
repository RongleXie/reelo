import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/app.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/core/router.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/domain/models.dart';
import 'package:reelo/features/pages.dart';

class _PagedSource extends DemoCatalogRepository
    implements PaginatedCatalogRepository {
  int loads = 0;
  bool failNext = true;

  @override
  String? get searchScopeNotice => null;

  @override
  Future<List<Work>> moreByGenre(String genre, int page) async {
    loads++;
    if (failNext) {
      failNext = false;
      throw StateError('offline');
    }
    if (page > 2) return [];
    return [
      (await featured()).first,
      for (var i = 0; i < 12; i++) _sample('extra-$i'),
    ];
  }

  @override
  Future<Work?> findWork(String workId) async =>
      workId.startsWith('extra-') ? _sample(workId) : super.findWork(workId);
}

class _LibrarySource extends _PagedSource implements RefreshableCatalog {
  final requests = <String>[];
  bool refreshed = false;

  @override
  Future<List<Work>> refreshFeatured() => featured();

  @override
  Future<Work?> refreshWork(String workId) {
    refreshed = true;
    return findWork(workId);
  }

  @override
  Future<Work?> findWork(String workId) async {
    requests.add(workId);
    if (requests.length == 1) {
      if (workId == 'extra-0') throw StateError('offline');
    }
    if (workId == 'extra-1' && !refreshed) return _sample(workId, count: 2);
    return super.findWork(workId);
  }
}

class _DiscoverySource extends DemoCatalogRepository {
  final results = [
    _sample('hg:7714345386122431512', count: 2),
    for (int i = 0; i < 11; i++) _sample('hg:91000$i', count: 2),
  ];

  @override
  Future<List<String>> genres() async => ['悬疑'];

  @override
  Future<List<Work>> featured() async => results.take(2).toList();

  @override
  Future<List<Work>> byGenre(String genre) async =>
      genre == '悬疑' ? results : featured();

  @override
  Future<List<Work>> search(String query) async =>
      results.where((work) => work.title.contains(query)).toList();

  @override
  Future<Work?> findWork(String workId) async =>
      results.singleWhere((work) => work.id == workId);
}

class _ProgressSource extends DemoCatalogRepository {
  _ProgressSource({this.count = 2, this.total = 88});
  final int count;
  final int? total;

  Work get work => _sample(
    'progress',
    count: count,
    total: total,
    episodeDuration: const Duration(seconds: 100),
  );

  @override
  Future<List<Work>> featured() async => [work];

  @override
  Future<Work?> findWork(String workId) async =>
      workId == 'progress' ? work : null;
}

class _RecoveringRelatedSource extends _DiscoverySource {
  final requests = <Completer<List<Work>>>[];
  int detailLoads = 0;
  bool relatedRequests = false;

  @override
  Future<List<Work>> featured() {
    if (!relatedRequests) return super.featured();
    final request = Completer<List<Work>>();
    requests.add(request);
    return request.future;
  }

  @override
  Future<Work?> findWork(String workId) async {
    detailLoads++;
    return super.findWork(workId);
  }
}

class _PendingActionSource extends _ProgressSource {
  _PendingActionSource({super.total = 88, this.resolved});

  final pending = Completer<Work?>();
  final Work? resolved;

  @override
  Work get work => resolved ?? super.work;

  @override
  Future<Work?> findWork(String workId) => pending.future;
}

Work _sample(
  String id, {
  int count = 65,
  int? total = 88,
  String? posterUrl,
  String? title,
  List<String> genres = const ['悬疑'],
  Duration episodeDuration = Duration.zero,
}) => Work(
  id: id,
  title: title ?? '嫌疑人的秘密2藏金生死线 · $id',
  tagline: '悬疑',
  description: '神秘的线索引导他们重新走回了雨夜。' * 6,
  genres: genres,
  posterColors: const [0xff223344, 0xff334455],
  accentColor: 0xff223344,
  badge: '新剧',
  posterUrl: posterUrl,
  isRemote: true,
  totalEpisodeCount: total,
  episodes: [
    for (int i = 1; i <= count; i++)
      Episode(
        id: '$id-$i',
        workId: id,
        number: i,
        title: '第 $i 集',
        duration: episodeDuration,
        assetId: '$id-$i',
      ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('reelo.storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  String? saved;
  setUp(() {
    saved = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'readState') return saved;
      if (call.method == 'writeState') saved = call.arguments as String;
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  ProviderContainer create(CatalogRepository source) {
    final container = ProviderContainer(
      overrides: [catalogRepositoryProvider.overrideWithValue(source)],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> showPage(
    WidgetTester tester,
    ProviderContainer container,
    String path,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(path);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  test(
    'internal upgrade preserves the v1 library across failed write and restart',
    () async {
      const demo = 'summer-letter';
      const remote = 'hg:7714345386122431512';
      const second = '$remote:v1_second';
      const demoTime = '2026-12-12T09:00:01.123456Z';
      const remoteTime = '2026-12-13T10:10:10.456Z';
      final source = DemoCatalogRepository();

      // Keep the 0.1.0+1 snapshot independent of the current encoder.
      final baseline = jsonEncode({
        'schemaVersion': 1,
        'favoriteWorkIds': [demo, remote],
        'searchHistory': ['与君朝朝赴明月', '夏风'],
        'autoPlay': false,
        'playbackSpeed': 1.5,
        'compactPosters': true,
        'lightTheme': true,
        'progress': [
          {
            'workId': demo,
            'episodeId': 'summer-letter-02',
            'positionMs': 17000,
            'durationMs': 45000,
            'updatedAt': demoTime,
          },
          {
            'workId': remote,
            'episodeId': second,
            'positionMs': 61000,
            'durationMs': 127000,
            'updatedAt': remoteTime,
          },
        ],
      });

      void checkLibrary(
        LibrarySnapshot snapshot,
        int remoteSeconds, {
        String expectedTime = remoteTime,
      }) {
        expect(snapshot.favoriteWorkIds, {demo, remote});
        expect(snapshot.searchHistory, ['与君朝朝赴明月', '夏风']);
        expect(snapshot.autoPlay, isFalse);
        expect(snapshot.playbackSpeed, 1.5);
        expect(snapshot.compactPosters, isTrue);
        expect(snapshot.lightTheme, isTrue);
        expect(snapshot.progressByWorkId, hasLength(2));
        final legacy = snapshot.progressByWorkId[demo]!;
        expect(legacy.episodeId, 'summer-letter-02');
        expect(legacy.position, const Duration(seconds: 17));
        expect(legacy.duration, const Duration(seconds: 45));
        expect(legacy.updatedAt.toUtc().toIso8601String(), demoTime);
        final current = snapshot.progressByWorkId[remote]!;
        expect(current.episodeId, second);
        expect(current.position, Duration(seconds: remoteSeconds));
        expect(current.duration, const Duration(seconds: 127));
        expect(current.updatedAt.toUtc().toIso8601String(), expectedTime);
      }

      saved = baseline;
      var reads = 0;
      var writes = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'readState') {
          reads++;
          return saved;
        }
        if (call.method == 'writeState') {
          if (++writes == 1) throw PlatformException(code: 'storage_error');
          saved = call.arguments as String;
        }
        return null;
      });
      final upgraded = create(source).read(libraryProvider.notifier);
      checkLibrary(await upgraded.savedSnapshot(), 61);
      expect(reads, 1);
      expect(writes, 0);
      Future<void> advance() => upgraded.saveProgress(
        workId: remote,
        episodeId: second,
        position: const Duration(seconds: 74),
        duration: const Duration(seconds: 127),
      );
      await expectLater(advance(), throwsA(isA<PlatformException>()));
      expect(saved, baseline);
      checkLibrary(await upgraded.savedSnapshot(), 61);
      final afterFailure = create(source).read(libraryProvider.notifier);
      checkLibrary(await afterFailure.savedSnapshot(), 61);
      expect(reads, 2);
      await advance();
      final committed = await upgraded.savedSnapshot();
      final writtenAt = committed.progressByWorkId[remote]!.updatedAt
          .toUtc()
          .toIso8601String();
      expect(writtenAt, isNot(remoteTime));
      final restarted = create(source).read(libraryProvider.notifier);
      checkLibrary(
        await restarted.savedSnapshot(),
        74,
        expectedTime: writtenAt,
      );
      expect(reads, 3);
      expect(writes, 2);
    },
  );

  test(
    'schema one preserves unknown duration, preferences and independent history clearing',
    () async {
      saved = jsonEncode({
        'schemaVersion': 1,
        'favoriteWorkIds': ['summer-letter'],
        'progress': [],
      });
      final source = DemoCatalogRepository();
      final first = create(source);
      final store = first.read(libraryProvider.notifier);
      await store.ensureReady();
      expect(first.read(libraryProvider).autoPlay, isTrue);
      await store.saveProgress(
        workId: 'hg:123',
        episodeId: 'hg:123:1',
        position: const Duration(seconds: 34),
        duration: Duration.zero,
      );
      await store.setAppearance(compactPosters: true, lightTheme: true);
      await store.setPlaybackPreferences(autoPlay: false, playbackSpeed: 1.75);
      for (final word in ['夏风', '回声', ' 夏风 ']) {
        await store.rememberSearch(word);
      }
      final restored = create(source);
      final writer = restored.read(libraryProvider.notifier);
      await writer.ensureReady();
      final state = restored.read(libraryProvider);
      expect(state.progressByWorkId['hg:123']!.position.inSeconds, 34);
      expect(state.searchHistory, ['夏风', '回声']);
      expect(state.autoPlay, isFalse);
      expect(state.playbackSpeed, 1.75);
      expect(state.compactPosters && state.lightTheme, isTrue);
      await writer.clear(historyOnly: true);
      expect(restored.read(libraryProvider).favoriteWorkIds, {'summer-letter'});
      expect(restored.read(libraryProvider).progressByWorkId, isEmpty);
      await writer.forgetSearch('夏风');
      expect(restored.read(libraryProvider).searchHistory, ['回声']);
      await writer.clear();
      expect(restored.read(libraryProvider).favoriteWorkIds, isEmpty);
      expect(restored.read(libraryProvider).lightTheme, isTrue);
    },
  );

  testWidgets(
    'mood filters have matches, can be undone and recommendations repeat searches',
    (tester) async {
      final container = create(DemoCatalogRepository());
      await showPage(tester, container, '/discover');
      expect(find.byType(PosterCard), findsNWidgets(3));
      await tap(tester, find.widgetWithText(InkWell, '想磕糖'));
      expect(find.byType(PosterCard), findsOneWidget);
      expect(
        tester.widget<PosterCard>(find.byType(PosterCard)).work.title,
        '夏风有信',
      );
      await tap(tester, find.widgetWithText(InkWell, '想磕糖'));
      await tap(tester, find.widgetWithText(TextButton, '夏风有信'));
      expect(find.byType(PosterCard), findsOneWidget);
      expect(container.read(libraryProvider).searchHistory, ['夏风有信']);
      await tap(tester, find.byTooltip('清空搜索'));
      await tap(tester, find.widgetWithText(InputChip, '夏风有信'));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '夏风有信',
      );
      await tap(tester, find.byTooltip('清空搜索'));
      await tap(tester, find.text('清空'));
      expect(find.byType(InputChip), findsNothing);
    },
  );

  testWidgets(
    'pagination retries, deduplicates, and retains results and scroll across tabs',
    (tester) async {
      final source = _PagedSource();
      final container = create(source);
      await showPage(tester, container, '/discover');
      await tap(tester, find.text('加载更多'));
      await tap(tester, find.text('加载失败，重试'));
      expect(find.byType(PosterCard), findsNWidgets(15));
      await tap(tester, find.text('加载更多'));
      expect(find.text('加载更多'), findsNothing);
      expect(source.loads, 3);
      double offset() =>
          tester.widget<ReeloPage>(find.byType(ReeloPage)).controller!.offset;
      final savedOffset = offset();
      expect(savedOffset, greaterThan(200));
      final router = container.read(routerProvider);
      router.go('/profile');
      await tester.pumpAndSettle();
      router.go('/discover');
      await tester.pumpAndSettle();
      expect(find.byType(PosterCard), findsNWidgets(15));
      expect(offset(), closeTo(savedOffset, 1));
      expect(source.loads, 3);
    },
  );

  testWidgets(
    'genre and search restore scrolled results after detail and tab changes',
    (tester) async {
      final source = _DiscoverySource();
      final container = create(source);
      await showPage(tester, container, '/discover');
      final router = container.read(routerProvider);
      double offset() =>
          tester.widget<ReeloPage>(find.byType(ReeloPage)).controller!.offset;

      Future<void> roundTrip() async {
        expect(find.byType(PosterCard), findsNWidgets(12));
        final target = find.byType(PosterCard).at(9);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        final before = offset();
        expect(before, greaterThan(200));
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(
          tester.widget<DetailPage>(find.byType(DetailPage)).workId,
          source.results[9].id,
        );
        await tap(tester, find.text('返回'));
        expect(offset(), closeTo(before, 1));
        router.go('/profile');
        await tester.pumpAndSettle();
        router.go('/discover');
        await tester.pumpAndSettle();
        expect(find.byType(PosterCard), findsNWidgets(12));
        expect(offset(), closeTo(before, 1));
      }

      final genre = find.widgetWithText(InkWell, '悬疑').first;
      await tap(tester, genre);
      await roundTrip();
      expect(
        find.descendant(of: genre, matching: find.byIcon(Icons.check_rounded)),
        findsOneWidget,
      );
      final field = find.byType(TextField);
      await tester.ensureVisible(field);
      await tester.enterText(field, '秘密');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await roundTrip();
      expect(tester.widget<TextField>(field).controller!.text, '秘密');
      expect(find.text('搜索结果'), findsOneWidget);
    },
  );

  testWidgets('only the chosen poster pairs across nested detail routes', (
    tester,
  ) async {
    final source = _DiscoverySource();
    final container = create(source);
    await showPage(tester, container, '/');

    Set<Object> tags() => tester
        .widgetList<Hero>(find.byType(Hero))
        .map((hero) => hero.tag)
        .toSet();

    final home = tags();
    final first = source.results.first.id;
    final second = source.results[1].id;
    expect(home, contains('poster-$second'));
    await tap(tester, find.byKey(ValueKey('$first-mobile')));
    final detail = tags();
    expect(home.intersection(detail), {'poster-$first'});

    final related = find.byType(PosterCard);
    final nextTag = tester
        .widget<Hero>(find.descendant(of: related, matching: find.byType(Hero)))
        .tag;
    await tap(tester, related);
    expect(tags().intersection(detail), {nextTag});
    expect(tester.widget<DetailPage>(find.byType(DetailPage)).workId, second);
    await tap(tester, find.text('返回'));
    expect(tags(), detail);
    expect(find.text('片库'), findsNothing);
    await tap(tester, find.text('返回'));
    expect(tags(), home);
    expect(find.text('片库').hitTestable(), findsOneWidget);
  });

  testWidgets(
    'related detail returns to expanded synopsis and copies the selected series URL',
    (tester) async {
      final source = _DiscoverySource();
      final container = create(source);
      final first = source.results.first;
      await showPage(tester, container, '/detail/${first.id}');
      await tap(tester, find.text('展开简介'));
      expect(find.text('同题材好剧'), findsOneWidget);
      final related = find.byType(PosterCard);
      expect(tester.widget<PosterCard>(related).work.id, source.results[1].id);
      await tap(tester, related);
      expect(
        tester.widget<DetailPage>(find.byType(DetailPage)).workId,
        source.results[1].id,
      );
      await tap(tester, find.text('返回'));
      expect(
        tester.widget<DetailPage>(find.byType(DetailPage)).workId,
        first.id,
      );
      expect(find.text('收起'), findsOneWidget);
      String? copied;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = call.arguments['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tap(tester, find.byTooltip('复制作品链接'));
      expect(
        copied,
        'https://hongguoduanju.com/detail?series_id=7714345386122431512',
      );
      expect(find.text('作品链接已复制'), findsOneWidget);
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets('related retries retain detail state at scale $scale', (
      tester,
    ) async {
      final source = _RecoveringRelatedSource();
      source.results[0] = _sample(source.results.first.id);
      final container = create(source);
      await showPage(tester, container, '/');
      tester.view.physicalSize = const Size(320, 700);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final first = source.results.first;
      await container
          .read(libraryProvider.notifier)
          .saveProgress(
            workId: first.id,
            episodeId: first.episodes[1].id,
            position: const Duration(seconds: 21),
            duration: const Duration(seconds: 45),
          );
      source.relatedRequests = true;
      final router = container.read(routerProvider);
      router.go('/detail/${first.id}');
      await tester.pumpAndSettle();
      expect(find.text('正在加载同题材好剧…'), findsOneWidget);
      source.requests.single.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      await tap(tester, find.text('展开简介'));
      await tap(tester, find.text('倒序'));
      await tap(tester, find.text('65–36'));
      final selection = find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_EpisodeSelection',
      );
      final selectionState = tester.state(selection);
      final progress = container
          .read(libraryProvider)
          .progressByWorkId[first.id];
      final detailLoads = source.detailLoads;
      final uri = router.routerDelegate.currentConfiguration.uri;
      for (var attempt = 0; attempt < 2; attempt++) {
        expect(find.text('同题材好剧加载失败'), findsOneWidget);
        final retry = find.widgetWithText(TextButton, '重试');
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        await tester.tap(retry);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(source.requests, hasLength(attempt + 2));
        expect(find.text('正在加载同题材好剧…'), findsOneWidget);
        expect(find.text('重试'), findsNothing);
        final scroll = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(ReeloPage),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        final offset = scroll.pixels;
        if (attempt == 0) {
          source.requests.last.completeError(StateError('still offline'));
        } else {
          source.requests.last.complete(source.results.take(2).toList());
        }
        await tester.pumpAndSettle();
        expect(scroll.pixels, closeTo(offset, .01));
        expect(tester.state(selection), same(selectionState));
        expect(find.text('收起'), findsOneWidget);
        expect(find.text('恢复正序'), findsOneWidget);
        expect(find.byKey(ValueKey(first.episodes.last.id)), findsOneWidget);
        expect(find.byKey(ValueKey(first.episodes.first.id)), findsNothing);
        expect(
          container.read(libraryProvider).progressByWorkId[first.id],
          progress,
        );
        expect(router.routerDelegate.currentConfiguration.uri, uri);
        expect(source.detailLoads, detailLoads);
        expect(tester.takeException(), isNull);
      }
      expect(source.requests, hasLength(3));
      final related = find.byType(PosterCard);
      expect(tester.widget<PosterCard>(related).work.id, source.results[1].id);
      source.relatedRequests = false;
      await tap(tester, related);
      await tap(tester, find.text('返回'));
      expect(router.routerDelegate.currentConfiguration.uri, uri);
      expect(find.text('收起'), findsOneWidget);
      expect(find.text('恢复正序'), findsOneWidget);
      expect(
        container.read(libraryProvider).progressByWorkId[first.id],
        progress,
      );
    });
  }

  testWidgets('related empty success differs from a failed request', (
    tester,
  ) async {
    final source = _RecoveringRelatedSource();
    final container = create(source);
    await showPage(tester, container, '/');
    source.relatedRequests = true;
    container.read(routerProvider).go('/detail/${source.results.first.id}');
    await tester.pumpAndSettle();
    source.requests.single.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('正在加载同题材好剧…'), findsNothing);
    expect(find.text('同题材好剧加载失败'), findsNothing);
    expect(find.text('同题材好剧'), findsNothing);
    expect(find.text('重试'), findsNothing);
    expect(find.text('选集'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final failLate in [false, true]) {
    testWidgets(
      'related retry ignores old work after navigation failure=$failLate',
      (tester) async {
        final source = _RecoveringRelatedSource();
        final container = create(source);
        await showPage(tester, container, '/');
        source.relatedRequests = true;
        final router = container.read(routerProvider);
        router.go('/detail/${source.results.first.id}');
        await tester.pumpAndSettle();
        source.requests.single.completeError(StateError('offline'));
        await tester.pumpAndSettle();
        await tap(tester, find.widgetWithText(TextButton, '重试'));
        final stale = source.requests.last;
        final second = source.results[1];
        router.go('/detail/${second.id}');
        await tester.pumpAndSettle();
        source.requests.last.complete(source.results.take(2).toList());
        await tester.pumpAndSettle();
        if (failLate) {
          stale.completeError(StateError('old work'));
        } else {
          stale.complete([source.results[2]]);
        }
        await tester.pumpAndSettle();
        expect(
          tester.widget<DetailPage>(find.byType(DetailPage)).workId,
          second.id,
        );
        expect(
          tester.widget<PosterCard>(find.byType(PosterCard)).work.id,
          source.results.first.id,
        );
        expect(find.text('同题材好剧加载失败'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('related retry completion is safe after disposal', (
    tester,
  ) async {
    final source = _RecoveringRelatedSource();
    final container = create(source);
    await showPage(tester, container, '/');
    source.relatedRequests = true;
    container.read(routerProvider).go('/detail/${source.results.first.id}');
    await tester.pumpAndSettle();
    source.requests.single.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    await tap(tester, find.widgetWithText(TextButton, '重试'));
    await tester.pumpWidget(const SizedBox.shrink());
    source.requests.last.completeError(StateError('after disposal'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a source change supersedes an in-flight related retry', (
    tester,
  ) async {
    final source = _RecoveringRelatedSource();
    final container = create(source);
    await showPage(tester, container, '/');
    source.relatedRequests = true;
    final first = source.results.first;
    container.read(routerProvider).go('/detail/${first.id}');
    await tester.pumpAndSettle();
    source.requests.single.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    await tap(tester, find.widgetWithText(TextButton, '重试'));
    final stale = source.requests.last;
    final replacement = _RecoveringRelatedSource()..relatedRequests = true;
    container.updateOverrides([
      catalogRepositoryProvider.overrideWithValue(replacement),
    ]);
    await tester.pumpAndSettle();
    replacement.requests.single.complete([first, replacement.results[2]]);
    await tester.pumpAndSettle();
    stale.completeError(StateError('previous source'));
    await tester.pumpAndSettle();
    expect(find.text('同题材好剧加载失败'), findsNothing);
    expect(
      tester.widget<PosterCard>(find.byType(PosterCard)).work.id,
      replacement.results[2].id,
    );
    expect(replacement.detailLoads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('profile counts, about and clear confirm preserve preferences', (
    tester,
  ) async {
    final container = create(DemoCatalogRepository());
    final store = container.read(libraryProvider.notifier);
    await store.toggleFavorite('summer-letter');
    await store.toggleFavorite('extra-1');
    await store.saveProgress(
      workId: 'extra-1',
      episodeId: 'extra-1-2',
      position: const Duration(seconds: 33),
      duration: const Duration(minutes: 1),
    );
    await store.setPlaybackPreferences(autoPlay: false);
    await showPage(tester, container, '/profile');
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('收藏与观看进度保存在本机'), findsOneWidget);
    await tap(tester, find.text('关于 Reelo'));
    expect(find.byType(AboutDialog), findsOneWidget);
    final app = jsonDecode(
      File('ohos/AppScope/app.json5').readAsStringSync(),
    )['app'];
    final versionName = app['versionName'] as String;
    expect(
      File('pubspec.yaml').readAsLinesSync(),
      contains('version: $versionName+${app['versionCode']}'),
    );
    expect(find.text(versionName), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final original = saved;
    await tap(tester, find.text('清除观看数据'));
    await tap(tester, find.text('取消'));
    expect(saved, original);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    await tap(tester, find.text('清除观看数据'));
    await tap(tester, find.text('清除'));
    expect(find.text('观看数据已清除'), findsOneWidget);
    expect(find.text('0'), findsNWidgets(3));
    final restored = create(DemoCatalogRepository());
    await restored.read(libraryProvider.notifier).ensureReady();
    expect(restored.read(libraryProvider).favoriteWorkIds, isEmpty);
    expect(restored.read(libraryProvider).progressByWorkId, isEmpty);
    expect(restored.read(libraryProvider).autoPlay, isFalse);
  });

  testWidgets('a failed network poster keeps the gradient and episode label', (
    tester,
  ) async {
    final work = _sample(
      'extra-1',
      posterUrl: 'https://example.invalid/missing.jpg',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PosterArtwork(work: work)),
      ),
    );
    await tester.pumpAndSettle();
    final image = find.byType(Image);
    expect(tester.widget<Image>(image).image, isA<NetworkImage>());
    final fallback = find.descendant(
      of: image,
      matching: find.byType(DecoratedBox),
    );
    final decoration =
        tester.widget<DecoratedBox>(fallback).decoration as BoxDecoration;
    expect(decoration.gradient!.colors, work.posterColors.map(Color.new));
    expect(find.text('共 88 集'), findsOneWidget);
    expect(find.text(work.title), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('library batches lookups and confirms bulk removal', (
    tester,
  ) async {
    final source = _LibrarySource();
    final container = create(source);
    final store = container.read(libraryProvider.notifier);
    for (var index = 0; index < 15; index++) {
      await store.toggleFavorite('extra-$index');
    }
    await showPage(tester, container, '/library');
    expect(source.requests, hasLength(12));
    expect(find.text('作品暂时无法读取，记录已保留。'), findsOneWidget);
    await tap(tester, find.text('重试'));
    expect(source.requests.last, 'extra-0');
    expect(source.requests, hasLength(13));
    await tap(tester, find.text('加载更多'));
    expect(source.requests, hasLength(16));
    expect(find.byType(PosterCard), findsNWidgets(15));
    await tap(tester, find.text('管理'));
    await tap(tester, find.byType(Checkbox).first);
    await tap(tester, find.byType(Checkbox).at(1));
    await tap(tester, find.text('移除 (2)'));
    await tap(tester, find.text('取消'));
    expect(container.read(libraryProvider).favoriteWorkIds, hasLength(15));
    await tap(tester, find.text('移除 (2)'));
    await tap(tester, find.text('确认'));
    expect(container.read(libraryProvider).favoriteWorkIds, hasLength(13));
    expect(find.byType(PosterCard), findsNWidgets(13));
  });

  testWidgets('withdrawn episode refresh retains progress', (tester) async {
    final container = create(_LibrarySource());
    final store = container.read(libraryProvider.notifier);
    await store.saveProgress(
      workId: 'extra-1',
      episodeId: 'extra-1-44',
      position: const Duration(seconds: 31),
      duration: Duration.zero,
    );
    await showPage(tester, container, '/detail/extra-1');
    expect(find.text('暂无可续播剧集'), findsOneWidget);
    await tap(tester, find.text('刷新选集'));
    expect(find.text('续看第 44 集'), findsOneWidget);
    expect(
      container.read(libraryProvider).recentProgress.single.position.inSeconds,
      31,
    );
    expect(find.text('44'), findsOneWidget);
  });

  testWidgets(
    'large Chinese titles fit narrow light layouts with reduced motion',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final container = create(_PagedSource());
      final store = container.read(libraryProvider.notifier);
      await store.setAppearance(compactPosters: true, lightTheme: true);
      await showPage(tester, container, '/detail/extra-1');
      tester.view.physicalSize = const Size(320, 700);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is HeroMode && !widget.enabled,
        ),
        findsWidgets,
      );
      await tap(tester, find.text('收藏'));
      expect(find.text('已收藏'), findsOneWidget);
      await store.saveProgress(
        workId: 'extra-1',
        episodeId: 'extra-1-44',
        position: const Duration(seconds: 31),
        duration: Duration.zero,
      );
      container.read(routerProvider).go('/library');
      await tester.pumpAndSettle();
      expect(find.byType(PosterCard), findsOneWidget);
      await tap(tester, find.text('观看历史'));
      expect(find.text('继续第 44 集'), findsOneWidget);
      await tap(tester, find.text('清空历史'));
      await tap(tester, find.text('确认'));
      expect(find.text('还没有观看记录'), findsOneWidget);
      expect(container.read(libraryProvider).favoriteWorkIds, {'extra-1'});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'long episode lists locate saved episode across groups in both orders',
    (tester) async {
      final container = create(_PagedSource());
      await container
          .read(libraryProvider.notifier)
          .saveProgress(
            workId: 'extra-1',
            episodeId: 'extra-1-44',
            position: const Duration(seconds: 11),
            duration: Duration.zero,
          );
      await showPage(tester, container, '/detail/extra-1');
      expect(find.text('44'), findsOneWidget);
      expect(find.text('1'), findsNothing);
      await tap(tester, find.text('1–30'));
      expect(find.text('44'), findsNothing);
      await tap(tester, find.text('定位当前集'));
      expect(find.text('44'), findsOneWidget);
      await tap(tester, find.text('倒序'));
      expect(find.text('65'), findsOneWidget);
      expect(find.text('44'), findsOneWidget);
      await tap(tester, find.text('展开简介'));
      expect(find.text('收起'), findsOneWidget);
      expect(find.text('从第 1 集看'), findsOneWidget);
    },
  );

  testWidgets('follow action persists in the follow library tab', (
    tester,
  ) async {
    final source = _DiscoverySource();
    final work = source.results.first;
    final container = create(source);
    await showPage(tester, container, '/detail/${work.id}');
    await tap(tester, find.byTooltip('追剧'));
    expect(container.read(libraryProvider).followedWorkIds, {work.id});
    expect(container.read(libraryProvider).followedEpisodeCounts[work.id], 2);
    await container
        .read(libraryProvider.notifier)
        .saveProgress(
          workId: work.id,
          episodeId: '${work.id}-1',
          position: const Duration(seconds: 25),
          duration: const Duration(seconds: 100),
        );

    container.read(routerProvider).go('/library');
    await tester.pumpAndSettle();
    await tap(tester, find.text('我的追剧'));
    expect(find.textContaining('当前公开 2 集'), findsOneWidget);
    expect(find.text('已看到 25% · 00:25'), findsOneWidget);
    final progressBar = tester
        .widgetList<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        )
        .single;
    expect(progressBar.value, closeTo(.25, .001));
  });

  for (final (available, total, label) in [
    (2, 88, '公开 2 / 共 88 集'),
    (2, 2, '全 2 集'),
    (2, null, '已公开 2 集'),
    (0, 88, '公开 0 / 共 88 集'),
  ]) {
    testWidgets(
      'detail shows one accurate availability label for $available of $total',
      (tester) async {
        final container = create(
          _ProgressSource(count: available, total: total),
        );
        await showPage(tester, container, '/detail/progress');
        expect(find.text(label), findsOneWidget);
        expect(find.text('当前公开 $available 集'), findsNothing);
        expect(find.textContaining('全剧共'), findsNothing);
        if (available == 0) {
          expect(find.text('当前暂无公开剧集。'), findsOneWidget);
          expect(find.text('刷新选集'), findsOneWidget);
          expect(find.text('开始观看'), findsNothing);
        } else {
          expect(find.text('开始观看'), findsOneWidget);
        }
      },
    );
  }

  for (final (trajectory, previewLong, previewGenres, previewKnown) in [
    ('short-empty-unknown to long-genres-known', false, false, false),
    ('long-genres-known to short-empty-unknown', true, true, true),
    ('short-genres-known to long-empty-unknown', false, true, true),
    ('long-empty-unknown to short-genres-known', true, false, false),
  ]) {
    for (final (size, scale) in [
      (const Size(320, 700), 1.0),
      (const Size(390, 844), 1.0),
      (const Size(320, 700), 2.0),
      (const Size(390, 844), 2.0),
    ]) {
      testWidgets(
        'metadata replacement preserves detail geometry: $trajectory at ${size.width} / $scale',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          const shortTitle = '归途';
          const longTitle = '嫌疑人的秘密藏金生死线雨夜归来之后的最后一次告白';
          final preview = _sample(
            'progress',
            count: 0,
            total: previewKnown ? 88 : null,
            title: previewLong ? longTitle : shortTitle,
            genres: previewGenres ? const ['悬疑', '都市', '情感'] : const [],
          );
          final resolved = _sample(
            'progress',
            count: 2,
            total: previewKnown ? null : 88,
            title: previewLong ? shortTitle : longTitle,
            genres: previewGenres ? const [] : const ['悬疑', '都市', '情感'],
            episodeDuration: const Duration(seconds: 100),
          );
          final source = _PendingActionSource(resolved: resolved);
          final container = create(source);
          await container
              .read(libraryProvider.notifier)
              .saveProgress(
                workId: 'progress',
                episodeId: 'progress-1',
                position: const Duration(seconds: 35),
                duration: const Duration(seconds: 100),
              );
          await showPage(tester, container, '/');
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          final router = container.read(routerProvider);
          router.push('/detail/progress', extra: preview);
          await tester.pumpAndSettle();
          await tester.pump(const Duration(milliseconds: 1050));
          Finder headerTitle(String title) => find.byWidgetPredicate(
            (widget) =>
                widget is Text && widget.data == title && widget.maxLines == 3,
          );
          expect(headerTitle(preview.title), findsOneWidget);
          final scroll = tester.state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(DetailPage),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          scroll.position.jumpTo(
            24.0.clamp(0.0, scroll.position.maxScrollExtent),
          );
          await tester.pump();
          final poster = find.descendant(
            of: find.byType(DetailPage),
            matching: find.byType(PosterArtwork),
          );
          final primary = find.ancestor(
            of: find.text('续看第 1 集'),
            matching: find.bySubtype<FilledButton>(),
          );
          Map<String, List<double>> geometry({required bool pending}) {
            List<double> edges(Finder finder) {
              final rect = tester.getRect(finder);
              return [rect.left, rect.top, rect.right, rect.bottom];
            }

            return {
              'cover': edges(poster),
              'primary': edges(
                pending
                    ? find.byKey(const ValueKey('detail-primary-preview'))
                    : primary,
              ),
              'favorite': edges(
                pending
                    ? find.byKey(const ValueKey('detail-favorite-preview'))
                    : find.widgetWithText(TextButton, '收藏'),
              ),
              'scrollOffset': [scroll.position.pixels],
            };
          }

          final waiting = geometry(pending: true);
          debugPrint(
            jsonEncode({
              'detailMetadataWaiting': trajectory,
              'width': size.width,
              'textScale': scale,
              'geometry': waiting,
            }),
          );
          expect(primary, findsNothing);
          source.pending.complete(resolved);
          // Complete the Future microtask before drawing its first frame.
          await tester.idle();
          await tester.pump();
          expect(headerTitle(resolved.title), findsOneWidget);
          final arrived = geometry(pending: false);
          await tester.pumpAndSettle();
          final settled = geometry(pending: false);
          debugPrint(
            jsonEncode({
              'detailMetadataGeometry': trajectory,
              'width': size.width,
              'textScale': scale,
              'waiting': waiting,
              'arrived': arrived,
              'settled': settled,
            }),
          );
          final countLabel = previewKnown ? '已公开 2 集' : '公开 2 / 共 88 集';
          expect(find.text(countLabel), findsOneWidget);
          final genre = find.byWidgetPredicate(
            (widget) =>
                widget is Text && widget.semanticsLabel == '悬疑 · 都市 · 情感',
          );
          expect(genre, previewGenres ? findsNothing : findsOneWidget);
          expect(tester.takeException(), isNull);
          for (final stage in [arrived, settled]) {
            for (final key in waiting.keys) {
              for (var edge = 0; edge < waiting[key]!.length; edge++) {
                expect(
                  stage[key]![edge],
                  closeTo(waiting[key]![edge], 1),
                  reason: '$trajectory $key edge $edge changed during load',
                );
              }
            }
          }
          expect(tester.widget<FilledButton>(primary).onPressed, isNotNull);
          await tester.ensureVisible(primary);
          await tester.pumpAndSettle();
          await tester.tap(primary);
          await tester.pumpAndSettle();
          // An imperative push can leave the platform URL at the base route.
          // Verify the page actually mounted by the action and its identity.
          expect(find.byType(PlayerPage), findsOneWidget);
          final player = tester.widget<PlayerPage>(find.byType(PlayerPage));
          expect(player.workId, resolved.id);
          expect(player.episodeId, resolved.episodes.first.id);
          expect(player.preview, same(resolved));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final total in <int?>[88, null]) {
    for (final (size, scale) in [
      (const Size(320, 700), 1.0),
      (const Size(390, 844), 1.0),
      (const Size(320, 700), 2.0),
    ]) {
      testWidgets(
        'late detail keeps action geometry at ${size.width} / $scale, total=$total',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final source = _PendingActionSource(total: total);
          final container = create(source);
          await showPage(tester, container, '/');
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          container
              .read(routerProvider)
              .push(
                '/detail/progress',
                extra: _sample('progress', count: 0, total: total),
              );
          await tester.pumpAndSettle();
          expect(find.text(source.work.sourceName), findsOneWidget);
          expect(find.text(total == null ? '查看选集' : '共 88 集'), findsOneWidget);
          final previewPrimary = tester.getRect(
            find.byKey(const ValueKey('detail-primary-preview')),
          );
          final previewFavorite = tester.getRect(
            find.byKey(const ValueKey('detail-favorite-preview')),
          );
          final poster = find.descendant(
            of: find.byType(DetailPage),
            matching: find.byType(PosterArtwork),
          );
          final cover = tester.getRect(poster);
          source.pending.complete(source.work);
          await tester.pumpAndSettle();
          expect(find.text(source.work.sourceName), findsOneWidget);
          final count = find.text(total == null ? '已公开 2 集' : '公开 2 / 共 88 集');
          expect(count, findsOneWidget);
          if (total == null) {
            expect(tester.widget<Text>(count).maxLines, 1);
            expect(tester.widget<Text>(count).semanticsLabel, '已公开 2 集');
          }
          final primary = find.ancestor(
            of: find.text('开始观看'),
            matching: find.bySubtype<FilledButton>(),
          );
          expect(tester.getRect(primary), previewPrimary);
          expect(tester.widget<FilledButton>(primary).onPressed, isNotNull);
          expect(
            tester.getRect(find.widgetWithText(TextButton, '收藏')),
            previewFavorite,
          );
          expect(tester.getRect(poster), cover);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final total in <int?>[88, null]) {
    for (final complete in [false, true]) {
      for (final available in [false, true]) {
        testWidgets(
          'late detail preserves saved header at 320 / 2x, total=$total, complete=$complete, available=$available',
          (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = 2;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            final source = _PendingActionSource(total: total);
            final container = create(source);
            await container
                .read(libraryProvider.notifier)
                .saveProgress(
                  workId: 'progress',
                  episodeId: available ? 'progress-1' : 'removed-episode',
                  position: Duration(seconds: complete ? 100 : 25),
                  duration: const Duration(seconds: 100),
                );
            await showPage(tester, container, '/');
            tester.view.physicalSize = const Size(320, 700);
            await tester.pumpAndSettle();
            container
                .read(routerProvider)
                .push(
                  '/detail/progress',
                  extra: _sample('progress', count: 0, total: total),
                );
            await tester.pumpAndSettle();
            final previewPrimary = find.byKey(
              const ValueKey('detail-primary-preview'),
            );
            final primaryRect = tester.getRect(previewPrimary);
            final favoriteRect = tester.getRect(
              find.byKey(const ValueKey('detail-favorite-preview')),
            );
            final poster = find.descendant(
              of: find.byType(DetailPage),
              matching: find.byType(PosterArtwork),
            );
            final coverRect = tester.getRect(poster);
            final scroll = tester.state<ScrollableState>(
              find.byType(Scrollable).first,
            );
            final scrollOffset = scroll.position.pixels;
            expect(find.text('已保存观看记录'), findsOneWidget);
            expect(find.textContaining('看到第'), findsNothing);
            if (!complete) {
              expect(find.text('已看到 25% · 00:25 / 01:40'), findsOneWidget);
            }
            expect(
              find.descendant(
                of: find.byType(DetailPage),
                matching: find.bySubtype<FilledButton>(),
              ),
              findsNothing,
            );
            final router = container.read(routerProvider);
            final detailLocation = router.routeInformationProvider.value.uri;
            await tester.ensureVisible(previewPrimary);
            await tester.pumpAndSettle();
            await tester.tap(previewPrimary);
            await tester.pumpAndSettle();
            expect(router.routeInformationProvider.value.uri, detailLocation);
            // Compare in the same scroll coordinate system as the first frame.
            scroll.position.jumpTo(scrollOffset);
            await tester.pumpAndSettle();
            source.pending.complete(source.work);
            await tester.pumpAndSettle();
            final label = available
                ? complete
                      ? '重看第 1 集'
                      : '续看第 1 集'
                : '暂无可续播剧集';
            final primary = find.ancestor(
              of: find.text(label),
              matching: find.bySubtype<FilledButton>(),
            );
            expect(tester.getRect(primary), primaryRect);
            expect(
              tester.getRect(find.widgetWithText(TextButton, '收藏')),
              favoriteRect,
            );
            expect(tester.getRect(poster), coverRect);
            expect(
              tester.widget<FilledButton>(primary).onPressed != null,
              available,
            );
            if (!available) {
              expect(find.text('原剧集已不可用，已保留观看记录。请刷新或重新选集。'), findsOneWidget);
              expect(find.text('刷新选集'), findsOneWidget);
              expect(find.textContaining('看到第'), findsNothing);
            }
            if (!complete) {
              expect(find.text('已看到 25% · 00:25 / 01:40'), findsOneWidget);
            }
            if (total == null) {
              expect(find.text('已保存观看记录'), findsOneWidget);
              expect(find.textContaining('看到第'), findsNothing);
            } else if (available) {
              expect(
                find.text('看到第 1 集 · ${complete ? '已看完' : '已保存进度'}'),
                findsOneWidget,
              );
            }
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('long saved episode action fits a regular phone row', (
    tester,
  ) async {
    final container = create(_ProgressSource(count: 10000, total: 10000));
    await container
        .read(libraryProvider.notifier)
        .saveProgress(
          workId: 'progress',
          episodeId: 'progress-10000',
          position: const Duration(seconds: 25),
          duration: const Duration(seconds: 100),
        );
    await showPage(tester, container, '/detail/progress');
    final primary = find.ancestor(
      of: find.text('续看第 10000 集'),
      matching: find.bySubtype<FilledButton>(),
    );
    final favorite = find.widgetWithText(TextButton, '收藏');
    expect(
      tester.getCenter(primary).dy,
      closeTo(tester.getCenter(favorite).dy, .5),
    );
    expect(tester.getSize(find.text('续看第 10000 集')).height, lessThan(30));
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail cover shows saved watch percentage', (tester) async {
    final container = create(_ProgressSource());
    await container
        .read(libraryProvider.notifier)
        .saveProgress(
          workId: 'progress',
          episodeId: 'progress-1',
          position: const Duration(seconds: 25),
          duration: const Duration(seconds: 100),
        );
    await showPage(tester, container, '/detail/progress');

    expect(find.text('公开 2 / 共 88 集'), findsOneWidget);
    expect(find.text('已看到 25% · 00:25 / 01:40'), findsOneWidget);
    expect(find.bySemanticsLabel('详情观看进度'), findsOneWidget);
  });
}
