import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/app.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/core/router.dart';
import 'package:reelo/core/theme.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/domain/models.dart';
import 'package:reelo/features/pages.dart';
import 'package:reelo/playback/player_backend.dart';
import 'package:reelo/shared/app_shell.dart';

Future<ProviderContainer> _container(
  WidgetTester tester,
  CatalogRepository source,
) async {
  const channel = MethodChannel('reelo.storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (_) async => null);
  final container = ProviderContainer(
    overrides: [
      catalogRepositoryProvider.overrideWithValue(source),
      playerBackendProvider.overrideWithValue(FakePlayerBackend()),
    ],
  );
  await container.read(libraryProvider.notifier).savedSnapshot();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });
  return container;
}

Widget _home(ProviderContainer container, {bool visible = true}) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: reeloTheme,
        home: Scaffold(body: visible ? const HomePage() : const SizedBox()),
      ),
    );

class _CachedCatalog extends DemoCatalogRepository
    implements CachedFeaturedCatalog, RefreshableCatalog {
  _CachedCatalog(this.works, {bool warm = false})
    : cachedFeatured = warm ? works : null;

  final List<Work> works;
  @override
  List<Work>? cachedFeatured;
  Completer<List<Work>>? pending;
  int loads = 0;

  @override
  Future<List<Work>> featured() async {
    loads++;
    final result = await (pending?.future ?? Future.value(works));
    cachedFeatured = result;
    return result;
  }

  @override
  Future<List<Work>> refreshFeatured() {
    cachedFeatured = null;
    return featured();
  }

  @override
  Future<Work?> refreshWork(String workId) => findWork(workId);
}

class _SavedCatalog extends _CachedCatalog implements CachedWorkCatalog {
  _SavedCatalog(super.works) : super(warm: true);

  final resolved = <String, Work>{};
  Completer<Work?>? detail;
  int refreshes = 0;

  @override
  Work? cachedWork(String workId) => resolved[workId];

  @override
  Future<Work?> findWork(String workId) async =>
      detail == null ? resolved[workId] : await detail!.future;

  @override
  Future<Work?> refreshWork(String workId) {
    refreshes++;
    resolved.remove(workId);
    return findWork(workId);
  }
}

void main() {
  for (final width in [320.0, 390.0]) {
    for (final available in [true, false]) {
      testWidgets(
        'warm tab return paints saved identity before async completion: $width / $available',
        (tester) async {
          tester.view.physicalSize = Size(width, 700);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final works = await DemoCatalogRepository().featured();
          final work = works.last;
          final episode = work.episodes[1];
          final source = _SavedCatalog(works)..resolved[work.id] = work;
          final container = await _container(tester, source);
          await container
              .read(libraryProvider.notifier)
              .saveProgress(
                workId: work.id,
                episodeId: available ? episode.id : 'removed-episode',
                position: const Duration(seconds: 21),
                duration: const Duration(seconds: 45),
              );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const ReeloApp(),
            ),
          );
          await tester.pumpAndSettle();
          final router = container.read(routerProvider);
          await tester.tap(find.byKey(const ValueKey('floating-dock-片库')));
          await tester.pumpAndSettle();
          source.detail = Completer<Work?>();
          await tester.tap(find.byKey(const ValueKey('floating-dock-首页')));
          await tester.pump();
          final label = available ? '继续第 2 集' : '原集已失效，重新选集';
          for (final delta in [
            Duration.zero,
            const Duration(milliseconds: 16),
            const Duration(milliseconds: 16),
            const Duration(milliseconds: 32),
          ]) {
            await tester.pump(delta);
            expect(find.text(label), findsOneWidget);
            final card = find
                .ancestor(of: find.text(label), matching: find.byType(InkWell))
                .first;
            expect(
              tester
                  .widget<PosterArtwork>(
                    find.descendant(
                      of: card,
                      matching: find.byType(PosterArtwork),
                    ),
                  )
                  .work,
              same(work),
            );
          }
          await tester.ensureVisible(find.text(label));
          await tester.tap(find.text(label));
          await tester.pump();
          if (available) {
            expect(router.state.uri.path, '/play/${work.id}/${episode.id}');
            final player = tester.widget<PlayerPage>(find.byType(PlayerPage));
            expect(player.workId, work.id);
            expect(player.episodeId, episode.id);
          } else {
            expect(router.state.uri.path, '/detail/${work.id}');
            // HeroController measures a newly pushed PageRoute offstage for
            // one frame, then restores it from its post-frame callback.
            final mountedDetail = find.byType(DetailPage, skipOffstage: false);
            expect(mountedDetail, findsOneWidget);
            expect(tester.widget<DetailPage>(mountedDetail).workId, work.id);
            expect(source.detail!.isCompleted, isFalse);
            await tester.pump();
            expect(find.byType(DetailPage), findsOneWidget);
            expect(source.detail!.isCompleted, isFalse);
          }
          source.detail!.complete(work);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'saved first frame rejects invalidated cache, old source and late results, then retries fresh',
    (tester) async {
      final works = await DemoCatalogRepository().featured();
      final work = works.last;
      final source = _SavedCatalog(works)..resolved[work.id] = work;
      final container = await _container(tester, source);
      await container
          .read(libraryProvider.notifier)
          .saveProgress(
            workId: work.id,
            episodeId: work.episodes[1].id,
            position: const Duration(seconds: 21),
            duration: const Duration(seconds: 45),
          );
      await tester.pumpWidget(_home(container));
      await tester.pumpAndSettle();
      expect(find.text('继续第 2 集'), findsOneWidget);
      await tester.pumpWidget(_home(container, visible: false));
      source.resolved.clear();
      final old = source.detail = Completer<Work?>();
      await tester.pumpWidget(_home(container));
      expect(find.text('继续第 2 集'), findsNothing);
      final replacement = _SavedCatalog(works)..detail = Completer<Work?>();
      container.updateOverrides([
        catalogRepositoryProvider.overrideWithValue(replacement),
        playerBackendProvider.overrideWithValue(FakePlayerBackend()),
      ]);
      await tester.pump();
      old.complete(work);
      await tester.pump();
      expect(find.text('继续第 2 集'), findsNothing);
      replacement.detail!.complete(null);
      await tester.pumpAndSettle();
      expect(find.text('继续第 2 集'), findsNothing);
      final fresh = replacement.detail = Completer<Work?>();
      await tester.ensureVisible(find.text('重试'));
      await tester.tap(find.text('重试'));
      await tester.pump();
      expect(replacement.refreshes, 1);
      expect(find.text('继续第 2 集'), findsNothing);
      fresh.completeError(StateError('failed detail'));
      await tester.pumpAndSettle();
      expect(find.text('继续第 2 集'), findsNothing);
      final retry = replacement.detail = Completer<Work?>();
      await tester.ensureVisible(find.text('重试'));
      await tester.tap(find.text('重试'));
      await tester.pump();
      expect(replacement.refreshes, 2);
      replacement.resolved[work.id] = work;
      retry.complete(work);
      await tester.pumpAndSettle();
      expect(find.text('继续第 2 集'), findsOneWidget);
      await tester.pumpWidget(_home(container, visible: false));
      replacement.detail = Completer<Work?>();
      await tester.pumpWidget(_home(container));
      expect(find.text('继续第 2 集'), findsOneWidget);
      replacement.detail!.complete(work);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('warm home paints its catalog on the first remounted frame', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final works = await DemoCatalogRepository().featured();
    final source = _CachedCatalog(works);
    final container = await _container(tester, source);
    await tester.pumpWidget(_home(container));
    await tester.pumpAndSettle();
    expect(source.loads, 1);
    await tester.pumpWidget(_home(container, visible: false));
    await tester.pumpWidget(_home(container));
    expect(find.byType(CoverLight), findsOneWidget);
    expect(find.byType(ReeloLoading), findsNothing);
    expect(find.text(works.first.title), findsOneWidget);
    final stage = tester.element(find.byType(CoverLight));
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first);
    scroll.position.jumpTo(24);
    await tester.pump();
    expect(tester.element(find.byType(CoverLight)), same(stage));
    expect(scroll.position.pixels, 24);
    await tester.tap(find.byTooltip(works[1].title));
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(CoverLight)), same(stage));
    expect(
      tester.widget<CoverLight>(find.byType(CoverLight)).work.id,
      works[1].id,
    );
    expect(source.loads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tab return paints a warm catalog before the next async frame', (
    tester,
  ) async {
    final works = await DemoCatalogRepository().featured();
    final source = _CachedCatalog(works);
    final container = await _container(tester, source);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
    final router = container.read(routerProvider);
    router.go('/library');
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsNothing);
    router.go('/');
    await tester.pump();
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(CoverLight), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(HomePage),
        matching: find.byType(ReeloLoading),
      ),
      findsNothing,
    );
    await tester.pumpAndSettle();
    expect(source.loads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('source replacement rejects the previous warm first frame', (
    tester,
  ) async {
    final works = await DemoCatalogRepository().featured();
    final oldSource = _CachedCatalog(works, warm: true);
    final newSource = _CachedCatalog(works.reversed.toList())
      ..pending = Completer<List<Work>>();
    final container = await _container(tester, oldSource);
    await tester.pumpWidget(_home(container));
    await tester.pumpAndSettle();
    container.updateOverrides([
      catalogRepositoryProvider.overrideWithValue(newSource),
      playerBackendProvider.overrideWithValue(FakePlayerBackend()),
    ]);
    await tester.pump();
    expect(find.byType(CoverLight), findsNothing);
    expect(find.byType(ReeloLoading), findsOneWidget);
    newSource.pending!.completeError(StateError('unavailable'));
    await tester.pumpAndSettle();
    expect(find.byType(CoverLight), findsNothing);
    expect(find.text('内容加载失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed refresh keeps the page and invalidates a remount seed', (
    tester,
  ) async {
    final works = await DemoCatalogRepository().featured();
    final source = _CachedCatalog(works, warm: true);
    final container = await _container(tester, source);
    await tester.pumpWidget(_home(container));
    await tester.pumpAndSettle();
    final stage = tester.element(find.byType(CoverLight));
    source.pending = Completer<List<Work>>();
    final refresh = tester.widget<RefreshIndicator>(
      find.byType(RefreshIndicator),
    );
    final refreshed = refresh.onRefresh();
    source.pending!.completeError(StateError('refresh failed'));
    await refreshed;
    await tester.pump();
    expect(tester.element(find.byType(CoverLight)), same(stage));
    expect(source.cachedFeatured, isNull);
    await tester.pumpWidget(_home(container, visible: false));
    source.pending = Completer<List<Work>>();
    await tester.pumpWidget(_home(container));
    expect(find.byType(CoverLight), findsNothing);
    expect(find.byType(ReeloLoading), findsOneWidget);
    source.pending!.complete(works.reversed.toList());
    await tester.pumpAndSettle();
    expect(
      tester.widget<CoverLight>(find.byType(CoverLight)).work.id,
      works.last.id,
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(320, 700), const Size(390, 844)]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
        'home continuation remains reachable at $size with $scale text',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final works = await DemoCatalogRepository().featured();
          final first = works.first;
          final continuationWork = works.last;
          final continuationEpisode = continuationWork.episodes[1];
          final savedFeature = Work(
            id: first.id,
            title: first.title,
            tagline: first.tagline,
            description: first.description,
            genres: first.genres,
            episodes: [
              Episode(
                id: first.episodes[1].id,
                workId: first.id,
                number: 99999,
                title: first.episodes[1].title,
                duration: first.episodes[1].duration,
                assetId: first.episodes[1].assetId,
              ),
            ],
            posterColors: first.posterColors,
            accentColor: first.accentColor,
            badge: first.badge,
            posterAsset: first.posterAsset,
          );
          final source = _CachedCatalog([
            savedFeature,
            const Work(
              id: 'long-feature',
              title: '雨夜之后我们终于等到那封迟来的回信',
              tagline: '',
              description: '',
              genres: ['悬疑', '都市'],
              episodes: [],
              posterColors: [0xFF122C4A, 0xFF8CD7D7],
              accentColor: 0xFF67D7E9,
              badge: '本周热播',
            ),
            works[1],
            works.last,
          ]);
          final container = await _container(tester, source);
          await container
              .read(libraryProvider.notifier)
              .saveProgress(
                workId: savedFeature.id,
                episodeId: savedFeature.episodes.single.id,
                position: const Duration(seconds: 21),
                duration: const Duration(seconds: 45),
              );
          await container
              .read(libraryProvider.notifier)
              .saveProgress(
                workId: continuationWork.id,
                episodeId: continuationEpisode.id,
                position: const Duration(seconds: 21),
                duration: const Duration(seconds: 45),
              );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const ReeloApp(),
            ),
          );
          await tester.pumpAndSettle();
          final dock = find.byKey(const ValueKey('floating-dock-首页'));
          final detailAction = find.widgetWithText(TextButton, '查看详情');
          expect(tester.getSize(detailAction).height, greaterThanOrEqualTo(44));
          if (scale == 1) {
            for (final increasedScale in [1.1, 1.2, 1.35]) {
              tester.platformDispatcher.textScaleFactorTestValue =
                  increasedScale;
              await tester.pumpAndSettle();
              expect(find.text('查看详情'), findsOneWidget);
              expect(
                tester.getSize(detailAction).height,
                greaterThanOrEqualTo(44),
              );
              expect(tester.takeException(), isNull);
            }
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            await tester.pumpAndSettle();
          }
          final continuation = find.text('继续第 ${continuationEpisode.number} 集');
          final card = find.ancestor(
            of: continuation,
            matching: find.widgetWithText(InkWell, continuationWork.title),
          );
          expect(card, findsOneWidget);
          if (size.width == 320 && scale == 1) {
            expect(
              tester.getRect(card).bottom,
              lessThan(tester.getRect(dock).top),
            );
            expect(card.hitTestable(), findsOneWidget);
          }
          final poster = tester.getRect(
            find.byKey(ValueKey('${works.first.id}-mobile')),
          );
          expect(poster.width / poster.height, closeTo(2 / 3, .001));
          final primary = find.bySubtype<FilledButton>().first;
          expect(tester.getSize(primary).height, greaterThanOrEqualTo(44));
          expect(find.text('续看第 99999 集'), findsOneWidget);
          final initialStageHeight = tester
              .getSize(find.byType(CoverLight))
              .height;
          await tester.ensureVisible(find.byTooltip(source.works[1].title));
          await tester.tap(find.byTooltip(source.works[1].title));
          await tester.pumpAndSettle();
          expect(
            tester.widget<CoverLight>(find.byType(CoverLight)).work.id,
            source.works[1].id,
          );
          expect(
            tester.getSize(find.byType(CoverLight)).height,
            closeTo(initialStageHeight, .01),
          );
          for (final candidate in source.works.skip(2)) {
            await tester.ensureVisible(find.byTooltip(candidate.title));
            await tester.tap(find.byTooltip(candidate.title));
            await tester.pumpAndSettle();
            expect(
              tester.widget<CoverLight>(find.byType(CoverLight)).work.id,
              candidate.id,
            );
            expect(
              tester.getSize(find.byType(CoverLight)).height,
              closeTo(initialStageHeight, .01),
            );
          }
          await tester.ensureVisible(find.byTooltip(source.works[1].title));
          await tester.tap(find.byTooltip(source.works[1].title));
          await tester.pumpAndSettle();
          expect(
            tester.getSize(find.byType(CoverLight)).height,
            closeTo(initialStageHeight, .01),
          );
          final scroll = find
              .descendant(
                of: find.byType(HomePage),
                matching: find.byType(Scrollable),
              )
              .first;
          final position = tester.state<ScrollableState>(scroll).position;
          position.jumpTo(position.maxScrollExtent);
          await tester.pumpAndSettle();
          final lastCard = find.byType(PosterCard).first;
          final lastWork = tester.widget<PosterCard>(lastCard).work;
          final lastAction = find
              .descendant(of: lastCard, matching: find.byType(InkWell))
              .first;
          expect(
            tester.getRect(lastAction).bottom,
            lessThan(tester.getRect(dock).top),
          );
          expect(lastAction.hitTestable(), findsOneWidget);
          await tester.tap(lastAction);
          await tester.pumpAndSettle();
          expect(
            container.read(routerProvider).state.uri.path,
            '/detail/${lastWork.id}',
          );
          final detail = tester.widget<DetailPage>(find.byType(DetailPage));
          expect(detail.workId, lastWork.id);
          expect(detail.preview, same(lastWork));
          expect(detail.poster?.work, same(lastWork));
          container.read(routerProvider).pop();
          await tester.pumpAndSettle();
          expect(card, findsOneWidget);
          await tester.ensureVisible(card);
          await tester.pumpAndSettle();
          expect(
            tester.getRect(card).bottom,
            lessThan(tester.getRect(dock).top),
          );
          expect(card.hitTestable(), findsOneWidget);
          final continuationArtwork = tester.widget<PosterArtwork>(
            find.descendant(of: card, matching: find.byType(PosterArtwork)),
          );
          expect(continuationArtwork.work, same(continuationWork));
          await tester.tap(card);
          await tester.pumpAndSettle();
          expect(
            container.read(routerProvider).state.uri.path,
            '/play/${continuationWork.id}/${continuationEpisode.id}',
          );
          final player = tester.widget<PlayerPage>(find.byType(PlayerPage));
          expect(player.workId, continuationWork.id);
          expect(player.episodeId, continuationEpisode.id);
          expect(player.preview, same(continuationWork));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
