import 'dart:async';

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
import 'package:reelo/playback/player_backend.dart';
import 'package:reelo/shared/app_shell.dart';

Future<ProviderContainer> _openHome(
  WidgetTester tester, {
  CatalogRepository? source,
  String? saved,
  String savedWorkId = 'summer-letter',
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  const channel = MethodChannel('reelo.storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async => null);
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  final container = ProviderContainer(
    overrides: [
      catalogRepositoryProvider.overrideWithValue(
        source ?? DemoCatalogRepository(),
      ),
      playerBackendProvider.overrideWithValue(FakePlayerBackend()),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  if (saved != null) {
    await container
        .read(libraryProvider.notifier)
        .saveProgress(
          workId: savedWorkId,
          episodeId: saved,
          position: const Duration(seconds: 21),
          duration: const Duration(seconds: 45),
        );
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const ReeloApp()),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('mobile feature keeps large text below the poster', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _openHome(
      tester,
      saved: 'summer-letter-02',
      size: const Size(320, 700),
    );
    final poster = tester.getRect(
      find.byKey(const ValueKey('summer-letter-mobile')),
    );
    expect(tester.getTopLeft(find.text('本期主推')).dy, greaterThan(poster.bottom));
    expect(
      tester.getTopLeft(find.text('续看第 2 集')).dy,
      greaterThan(tester.getBottomLeft(find.text('已看到 47%')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'swiping updates the featured work, shelf exclusions and dock tint',
    (tester) async {
      await _openHome(tester);
      Color glow() => tester
          .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
          .map((widget) => widget.decoration)
          .whereType<BoxDecoration>()
          .firstWhere((decoration) => decoration.boxShadow != null)
          .boxShadow!
          .first
          .color;
      final original = glow();
      expect(
        tester.widget<CoverLight>(find.byType(CoverLight)).work.id,
        'summer-letter',
      );
      await tester.drag(find.text('夏风有信'), const Offset(-165, 0));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CoverLight>(find.byType(CoverLight)).work.id,
        'rain-echo',
      );
      expect(find.text('雨夜回声'), findsOneWidget);
      expect(glow(), isNot(original));
      await tester.tap(find.byTooltip('夏风有信'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CoverLight>(find.byType(CoverLight)).work.id,
        'summer-letter',
      );
    },
  );

  testWidgets('featured copy shows the catalog total and saved progress', (
    tester,
  ) async {
    final source = _FeaturedMetadataCatalog();
    await _openHome(
      tester,
      source: source,
      saved: 'featured-02',
      savedWorkId: 'featured',
    );

    expect(find.textContaining('共 12 集'), findsOneWidget);
    expect(find.text('已看到 47%'), findsOneWidget);
    expect(find.bySemanticsLabel('观看进度'), findsOneWidget);
    final indicator = tester
        .widgetList<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        )
        .single;
    expect(indicator.value, closeTo(21 / 45, .001));
  });

  testWidgets('poster flies into a pending detail and favorite animates', (
    tester,
  ) async {
    final source = _PendingDetailCatalog();
    final container = await _openHome(tester, source: source);
    final card = find.byType(PosterCard).first;
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final heroes = find.byWidgetPredicate(
      (widget) => widget is Hero && widget.tag == 'poster-rain-echo',
      skipOffstage: false,
    );
    expect(heroes, findsNWidgets(2));
    expect(
      find.descendant(of: heroes, matching: find.byType(PosterArtwork)),
      findsNothing,
    );
    expect(find.text('开始观看'), findsNothing);
    source.pending.complete(
      await DemoCatalogRepository().findWork('rain-echo'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('收藏'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(find.byIcon(Icons.bookmark_rounded), findsOneWidget);
    expect(find.byIcon(Icons.bookmark_border_rounded), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('已收藏'), findsOneWidget);
    expect(find.byIcon(Icons.bookmark_border_rounded), findsNothing);
    expect(container.read(libraryProvider).isFavorite('rain-echo'), isTrue);
    container.read(routerProvider).pop();
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
  });

  testWidgets(
    'a short catalog preview resolves the saved episode before reselection',
    (tester) async {
      final source = _ShortPreviewCatalog();
      await _openHome(tester, source: source, saved: 'summer-letter-03');
      expect(find.text('继续观看'), findsOneWidget);
      expect(find.text('重新选集'), findsNothing);
      source.pending.complete(
        await DemoCatalogRepository().findWork('summer-letter'),
      );
      await tester.pumpAndSettle();
      expect(find.text('续看第 3 集'), findsOneWidget);
      await tester.tap(find.text('续看第 3 集'));
      await tester.pumpAndSettle();
      final player = tester.widget<PlayerPage>(find.byType(PlayerPage));
      expect(player.episodeId, 'summer-letter-03');
      expect(tester.widget<Slider>(find.byType(Slider)).value, 21000);
    },
  );

  testWidgets('late episode availability cannot replace a new featured work', (
    tester,
  ) async {
    final source = _ShortPreviewCatalog();
    await _openHome(tester, source: source, saved: 'summer-letter-03');
    await tester.tap(find.byTooltip('雨夜回声'));
    await tester.pumpAndSettle();
    source.pending.complete(
      await DemoCatalogRepository().findWork('summer-letter'),
    );
    await tester.pumpAndSettle();
    expect(find.text('立即播放'), findsOneWidget);
    expect(find.text('续看第 3 集'), findsNothing);
    expect(
      tester.widget<CoverLight>(find.byType(CoverLight)).work.id,
      'rain-echo',
    );
  });

  testWidgets('stalled progress save allows a fresh resume after rollback', (
    tester,
  ) async {
    final container = await _openHome(tester, saved: 'summer-letter-02');
    final gate = Completer<void>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('reelo.storage'), (
      call,
    ) async {
      if (!gate.isCompleted) {
        await gate.future;
        throw PlatformException(code: 'storage_unavailable');
      }
      return null;
    });
    final failed = expectLater(
      container
          .read(libraryProvider.notifier)
          .saveProgress(
            workId: 'summer-letter',
            episodeId: 'summer-letter-03',
            position: const Duration(seconds: 3),
            duration: const Duration(seconds: 45),
          ),
      throwsA(isA<PlatformException>()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('续看第 3 集'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    final timeoutShown = find.text('片库仍在保存，请稍后重试').evaluate().isNotEmpty;
    gate.complete();
    await tester.pumpAndSettle();
    await failed;
    expect(timeoutShown, isTrue);
    expect(find.byType(PlayerPage), findsNothing);
    await tester.tap(find.text('续看第 2 集'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PlayerPage>(find.byType(PlayerPage)).episodeId,
      'summer-letter-02',
    );
  });

  testWidgets('one tap resumes the exact saved episode', (tester) async {
    await _openHome(tester, saved: 'summer-letter-02');
    expect(
      find.descendant(
        of: find.bySubtype<FilledButton>(),
        matching: find.byIcon(Icons.play_arrow_rounded),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.replay_rounded), findsNothing);
    await tester.tap(find.text('续看第 2 集'));
    await tester.pumpAndSettle();
    final player = tester.widget<PlayerPage>(find.byType(PlayerPage));
    expect(player.workId, 'summer-letter');
    expect(player.episodeId, 'summer-letter-02');
    expect(find.text('模拟播放预览'), findsOneWidget);
  });

  testWidgets('completed progress offers replay instead of resume', (
    tester,
  ) async {
    final container = await _openHome(tester);
    await container
        .read(libraryProvider.notifier)
        .saveProgress(
          workId: 'summer-letter',
          episodeId: 'summer-letter-02',
          position: const Duration(seconds: 45),
          duration: const Duration(seconds: 45),
        );
    await tester.pumpAndSettle();

    expect(find.text('重看第 2 集'), findsOneWidget);
    expect(find.text('续看第 2 集'), findsNothing);
    final replayButtonIcon = find.descendant(
      of: find.bySubtype<FilledButton>(),
      matching: find.byIcon(Icons.replay_rounded),
    );
    expect(replayButtonIcon, findsOneWidget);

    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.text('重看第 2 集'), findsOneWidget);
    expect(replayButtonIcon, findsOneWidget);

    container.read(routerProvider).go('/library?tab=history');
    await tester.pumpAndSettle();
    expect(find.text('已看完第 2 集'), findsOneWidget);
    expect(find.byIcon(Icons.replay_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.replay_rounded));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PlayerPage>(find.byType(PlayerPage)).episodeId,
      'summer-letter-02',
    );
    expect(tester.widget<Slider>(find.byType(Slider)).value, lessThan(2000));
  });

  testWidgets(
    'a withdrawn episode offers reselection, then opens the history tab',
    (tester) async {
      final container = await _openHome(
        tester,
        saved: 'missing-episode',
        savedWorkId: 'rain-echo',
      );
      final router = container.read(routerProvider);
      expect(find.byIcon(Icons.playlist_play_rounded), findsOneWidget);
      await tester.tap(find.text('原集已失效，重新选集'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<DetailPage>(find.byType(DetailPage)).workId,
        'rain-echo',
      );
      expect(
        container
            .read(libraryProvider)
            .progressByWorkId['rain-echo']
            ?.episodeId,
        'missing-episode',
      );
      router.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('观看记录'));
      await tester.pumpAndSettle();
      expect(
        router.routerDelegate.currentConfiguration.uri.queryParameters['tab'],
        'history',
      );
      expect(find.text('还没有收藏的短剧'), findsNothing);
    },
  );

  testWidgets('recent viewing fits long times at double text scale', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final container = await _openHome(tester, size: const Size(320, 700));
    await container
        .read(libraryProvider.notifier)
        .saveProgress(
          workId: 'rain-echo',
          episodeId: 'rain-echo-01',
          position: const Duration(minutes: 32, seconds: 12),
          duration: const Duration(minutes: 48, seconds: 30),
        );
    await tester.pumpAndSettle();
    final elapsed = find.text('32:12 / 48:30');
    await tester.ensureVisible(elapsed);
    await tester.pumpAndSettle();
    expect(elapsed, findsOneWidget);
    expect(tester.takeException(), isNull);
    container.read(routerProvider).go('/profile');
    await tester.pumpAndSettle();
    expect(elapsed, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shelves use supported genres, deduplicate and navigate to their category',
    (tester) async {
      final catalog = _ShelfCatalog();
      final container = await _openHome(
        tester,
        source: catalog,
        size: const Size(1024, 768),
      );
      expect(find.text('悬疑精选'), findsOneWidget);
      expect(find.text('跟着线索找真相，猜猜谁在说谎'), findsOneWidget);
      expect(find.text('更多短剧'), findsOneWidget);
      final cards = tester.widgetList<PosterCard>(find.byType(PosterCard));
      expect(cards.map((card) => card.work.id).toSet(), {'a', 'b', 'c', 'd'});
      expect(cards.length, 4);
      await tester.drag(find.text('本期主推'), const Offset(0, 360));
      await tester.pumpAndSettle();
      expect(catalog.refreshes, 1);
      await tester.tap(find.text('全部').first);
      await tester.pumpAndSettle();
      expect(
        container
            .read(routerProvider)
            .routerDelegate
            .currentConfiguration
            .uri
            .queryParameters['genre'],
        '悬疑',
      );
    },
  );
}

class _PendingDetailCatalog extends DemoCatalogRepository {
  final pending = Completer<Work?>();

  @override
  Future<Work?> findWork(String workId) => pending.future;
}

class _ShortPreviewCatalog extends _PendingDetailCatalog {
  @override
  Future<List<Work>> featured() async {
    final works = await super.featured();
    final first = works.first;
    return [
      Work(
        id: first.id,
        title: first.title,
        tagline: first.tagline,
        description: first.description,
        genres: first.genres,
        episodes: first.episodes.take(1).toList(),
        totalEpisodeCount: first.episodeCount,
        posterColors: first.posterColors,
        accentColor: first.accentColor,
        posterAsset: first.posterAsset,
        badge: first.badge,
        isRemote: true,
      ),
      ...works.skip(1),
    ];
  }
}

class _FeaturedMetadataCatalog extends DemoCatalogRepository {
  @override
  Future<List<Work>> featured() async => [
    Work(
      id: 'featured',
      title: '当前主推',
      tagline: '主推测试',
      description: '主推测试简介',
      genres: const ['悬疑'],
      badge: '测试主推',
      accentColor: 0xFF6688AA,
      episodes: const [
        Episode(
          id: 'featured-01',
          workId: 'featured',
          number: 1,
          title: '第一集',
          duration: Duration(seconds: 50),
          assetId: 'featured-01',
        ),
        Episode(
          id: 'featured-02',
          workId: 'featured',
          number: 2,
          title: '第二集',
          duration: Duration(seconds: 50),
          assetId: 'featured-02',
        ),
        Episode(
          id: 'featured-03',
          workId: 'featured',
          number: 3,
          title: '第三集',
          duration: Duration(seconds: 50),
          assetId: 'featured-03',
        ),
      ],
      totalEpisodeCount: 12,
      isRemote: true,
      posterColors: const [0xFF334455, 0xFF556677],
    ),
  ];
}

class _ShelfCatalog extends DemoCatalogRepository
    implements RefreshableCatalog {
  int refreshes = 0;

  @override
  Future<List<Work>> refreshFeatured() {
    refreshes++;
    return featured();
  }

  @override
  Future<Work?> refreshWork(String workId) => findWork(workId);

  @override
  Future<List<Work>> featured() async => [
    (await super.featured()).first,
    for (final id in ['a', 'a', 'b', 'c', 'd'])
      Work(
        id: id,
        title: id,
        tagline: '',
        description: '',
        genres: id == 'd' ? const ['甜宠'] : const ['悬疑'],
        episodes: const [],
        posterColors: const [0xFF303349, 0xFF1D1D1E],
        accentColor: 0xFF6633EE,
        badge: '',
      ),
  ];
}
