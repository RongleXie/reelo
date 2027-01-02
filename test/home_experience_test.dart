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

double _detailOpacity(WidgetTester tester, String label) {
  final text = find.descendant(
    of: find.byType(DetailPage),
    matching: find.text(label),
  );
  final layers = find.ancestor(of: text, matching: find.byType(Opacity));
  return tester.widget<Opacity>(layers.first).opacity;
}

void main() {
  for (final width in [320.0, 390.0]) {
    for (final reduced in [false, true]) {
      testWidgets(
        'light featured actions are readable at 176ms: $width / $reduced',
        (tester) async {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              FakeAccessibilityFeatures(disableAnimations: reduced);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
          final container = await _openHome(
            tester,
            size: Size(width, width == 320 ? 700 : 844),
          );
          await container
              .read(libraryProvider.notifier)
              .setAppearance(lightTheme: true);
          await tester.pumpAndSettle();
          final source = tester.getRect(
            find.byKey(const ValueKey('summer-letter-mobile')),
          );
          await tester.tap(find.text('查看详情'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 176));
          expect(_detailOpacity(tester, '开始观看'), greaterThanOrEqualTo(.7));
          final detail = find.byType(DetailPage);
          final preview = tester.widget<DetailPage>(detail).poster!;
          expect(preview.sourceEdge!.bottom, closeTo(source.bottom, .001));
          final hero = find.descendant(
            of: detail,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Hero && widget.tag == 'poster-summer-letter',
            ),
          );
          final landed = tester.getRect(hero);
          final animation = ModalRoute.of(tester.element(detail))!.animation!;
          final progress = Curves.fastOutSlowIn.transform(animation.value);
          final bottom =
              source.bottom + (landed.bottom - source.bottom) * progress;
          expect(bottom, lessThan(tester.getTopLeft(find.text('开始观看')).dy));
          if (!reduced) expect(find.text('开始观看').hitTestable(), findsNothing);
          await tester.pumpAndSettle();
          expect(find.text('开始观看').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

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
      Color glow() {
        final dock = tester.widget<AnimatedContainer>(
          find.ancestor(
            of: find.byKey(const ValueKey('floating-dock-首页')),
            matching: find.byType(AnimatedContainer),
          ),
        );
        return (dock.decoration! as BoxDecoration).boxShadow!.last.color;
      }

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
      expect(glow(), original);
    },
  );

  testWidgets('short featured titles keep a single-line title slot', (
    tester,
  ) async {
    await _openHome(tester);
    expect(
      tester.getSize(find.byKey(const ValueKey('featured-title-slot'))).height,
      closeTo(tester.getSize(find.text('夏风有信')).height, .01),
    );
    expect(find.bySemanticsLabel('观看进度'), findsNothing);
  });

  for (final (size, scale) in [
    (const Size(390, 844), 1.0),
    (const Size(320, 700), 1.0),
    (const Size(320, 700), 2.0),
  ]) {
    testWidgets(
      'mixed title and progress states keep the feature steady at ${size.width} / $scale',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final works = await DemoCatalogRepository().featured();
        final second = works[1];
        const longTitle = '雨夜之后我们终于等到那封迟来的回信';
        final longWork = Work(
          id: second.id,
          title: longTitle,
          tagline: second.tagline,
          description: second.description,
          genres: second.genres,
          episodes: second.episodes,
          posterColors: second.posterColors,
          accentColor: second.accentColor,
          badge: second.badge,
          posterAsset: second.posterAsset,
        );
        await _openHome(
          tester,
          source: _ChangingCatalog([works.first, longWork, works.last]),
          saved: 'summer-letter-02',
          size: size,
        );
        final initial = tester.getRect(find.byType(CoverLight));
        final actionOffset =
            tester.getTopLeft(find.text('查看详情')).dy - initial.top;
        final titleHeight = tester
            .getSize(find.byKey(const ValueKey('featured-title-slot')))
            .height;

        void expectSteady() {
          final current = tester.getRect(find.byType(CoverLight));
          expect(current.height, closeTo(initial.height, .01));
          expect(
            tester.getTopLeft(find.text('查看详情')).dy - current.top,
            closeTo(actionOffset, .01),
          );
          expect(tester.takeException(), isNull);
        }

        for (final title in [longTitle, works.first.title]) {
          final indicator = find.byTooltip(title);
          await tester.ensureVisible(indicator);
          await tester.pumpAndSettle();
          await tester.tap(indicator);
          await tester.pump();
          for (final elapsed in [16, 74, 130]) {
            await tester.pump(Duration(milliseconds: elapsed));
            expectSteady();
          }
          await tester.pumpAndSettle();
          expectSteady();
        }
        expect(
          titleHeight,
          greaterThan(tester.getSize(find.text(works.first.title)).height),
        );
      },
    );
  }

  testWidgets(
    'only the centered poster opens details and survives a quick pop',
    (tester) async {
      final container = await _openHome(tester);
      final center = tester.getCenter(
        find.byKey(const ValueKey('summer-letter-mobile')),
      );
      await tester.tapAt(center + const Offset(137, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(
        find.byKey(const ValueKey('summer-letter-featured-copy')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('rain-echo-featured-copy')),
        findsOneWidget,
      );
      expect(find.byType(DetailPage), findsNothing);
      await tester.pumpAndSettle();
      final active = find.byKey(const ValueKey('rain-echo-mobile'));
      expect(tester.getCenter(active), center);
      final heroes = tester
          .widgetList<Hero>(find.byType(Hero))
          .map((hero) => hero.tag);
      expect(heroes.toSet().length, heroes.length);
      expect(heroes, contains('poster-rain-echo'));
      await tester.tap(active);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(
        tester.widget<DetailPage>(find.byType(DetailPage)).workId,
        'rain-echo',
      );
      expect(find.text('查看详情').hitTestable(), findsNothing);
      expect(find.text('返回').hitTestable(), findsOneWidget);
      expect(find.text('开始观看').hitTestable(), findsNothing);
      container.read(routerProvider).pop();
      await tester.pumpAndSettle();
      expect(find.byType(DetailPage), findsNothing);
      expect(active.hitTestable(), findsOneWidget);
      expect(find.text('查看详情').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('dock returns after a settled featured poster round trip', (
    tester,
  ) async {
    await _openHome(tester);
    const labels = ['首页', '发现', '片库', '我的'];
    Finder dockItem(String label) =>
        find.byKey(ValueKey('floating-dock-$label'));
    final poster = find.byKey(const ValueKey('summer-letter-mobile'));
    final hero = find.byWidgetPredicate(
      (widget) => widget is Hero && widget.tag == 'poster-summer-letter',
    );
    expect(hero, findsOneWidget);
    await tester.tap(poster);
    await tester.pumpAndSettle();
    final detail = find.byType(DetailPage);
    expect(tester.widget<DetailPage>(detail).poster?.sourceEdge, isNotNull);
    expect(find.descendant(of: detail, matching: hero), findsOneWidget);

    await tester.tap(find.text('返回'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(detail, findsOneWidget);
    for (final label in labels) {
      expect(dockItem(label), findsNothing);
      expect(find.semantics.byLabel(label), findsNothing);
    }

    await tester.pumpAndSettle();
    expect(detail, findsNothing);
    expect(poster.hitTestable(), findsOneWidget);
    for (final label in labels) {
      final text = find.descendant(
        of: dockItem(label),
        matching: find.text(label),
      );
      expect(text.hitTestable(), findsOneWidget);
      expect(
        find.semantics.byLabel(label).evaluate().single,
        containsSemantics(isButton: true, hasTapAction: true),
      );
    }
    final discover = dockItem('发现');
    await tester.tap(discover);
    await tester.pumpAndSettle();
    expect(find.byType(DiscoverPage), findsOneWidget);
    expect(tester.widget<Container>(discover).decoration, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail copy clears the poster path on push and pop', (
    tester,
  ) async {
    final container = await _openHome(tester);
    final poster = find.byKey(const ValueKey('summer-letter-mobile'));
    final source = tester.getRect(poster);
    await tester.tap(poster);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));

    final play = find.text('开始观看');
    final body = find.ancestor(of: play, matching: find.byType(Opacity));
    final synopsis = find.ancestor(
      of: find.text('剧情简介'),
      matching: find.byType(Opacity),
    );
    final detail = find.byType(DetailPage);
    final light = find.descendant(
      of: detail,
      matching: find.byType(CoverLight),
    );
    final preview = tester.widget<DetailPage>(detail).poster!;
    expect(preview.sourceEdge?.right, closeTo(source.right, .001));
    final tint = preview.featuredTint;
    expect(tint, isNotNull);
    expect(tester.widget<CoverLight>(light).initialTint, tint);
    expect(_detailOpacity(tester, '夏风有信'), 0);
    void expectActionsClearPoster() {
      final landed = tester.getRect(
        find.descendant(
          of: detail,
          matching: find.byWidgetPredicate(
            (widget) => widget is Hero && widget.tag == 'poster-summer-letter',
          ),
        ),
      );
      final route = ModalRoute.of(tester.element(detail))!.animation!;
      final progress = Curves.fastOutSlowIn.transform(route.value);
      final movingBottom =
          source.bottom + (landed.bottom - source.bottom) * progress;
      if (tester.widget<Opacity>(body.first).opacity > 0) {
        expect(movingBottom, lessThanOrEqualTo(tester.getTopLeft(play).dy));
      }
    }

    expectActionsClearPoster();
    expect(
      tester.widget<Opacity>(synopsis.first).opacity,
      inExclusiveRange(0, 1),
    );
    expect(find.text('倒序').hitTestable(), findsNothing);
    expect(play.hitTestable(), findsNothing);
    expect(find.text('返回').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 40));
    expect(_detailOpacity(tester, '夏风有信'), inExclusiveRange(0, 1));
    expectActionsClearPoster();
    expect(play.hitTestable(), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.widget<Opacity>(synopsis.first).opacity, 1);
    expect(find.text('倒序').hitTestable(), findsOneWidget);
    expect(play.hitTestable(), findsOneWidget);
    final playStyle = DefaultTextStyle.of(tester.element(play)).style;
    expect(playStyle.fontFamily, 'NotoSansSC');
    expect(
      playStyle.fontSize,
      Theme.of(tester.element(play)).textTheme.labelLarge?.fontSize,
    );

    final hero = find.descendant(
      of: find.byType(DetailPage),
      matching: find.byWidgetPredicate(
        (widget) => widget is Hero && widget.tag == 'poster-summer-letter',
      ),
    );
    final target = tester.getRect(hero);
    final flight = tester.widget<Hero>(hero).createRectTween!(source, target);
    for (final t in [.25, .5, .75]) {
      final frame = flight.transform(t)!;
      expect(frame.width / frame.height, closeTo(2 / 3, .001));
    }
    container.read(routerProvider).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(_detailOpacity(tester, '夏风有信'), 0);
    expect(tester.widget<Opacity>(body.first).opacity, 0);
    // Lower copy stays visible through the first half of route exit time.
    expect(tester.widget<Opacity>(synopsis.first).opacity, 1);
    expect(
      tester
          .widgetList<ColoredBox>(
            find.ancestor(of: detail, matching: find.byType(ColoredBox)),
          )
          .any((surface) => surface.color.a == 1),
      isTrue,
    );
    expect(find.text('倒序').hitTestable(), findsNothing);
    expect(play.hitTestable(), findsNothing);
    await tester.pump(const Duration(milliseconds: 70));
    expect(
      tester.widget<Opacity>(synopsis.first).opacity,
      inExclusiveRange(0, 1),
    );
    expect(find.text('倒序').hitTestable(), findsNothing);
    expect(play.hitTestable(), findsNothing);
    await tester.pumpAndSettle();
    expect(tester.getRect(poster), source);
    expect(detail, findsNothing);
    expect(
      find.byKey(const ValueKey('floating-dock-首页')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening a moving feature waits for the new poster to clear', (
    tester,
  ) async {
    final container = await _openHome(tester);
    await tester.tap(find.byTooltip('雨夜回声'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));
    await tester.tap(find.text('查看详情'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    final detail = find.byType(DetailPage);
    final preview = tester.widget<DetailPage>(detail).poster!;
    expect(preview.work.id, 'rain-echo');
    expect(preview.sourceEdge, isNull);
    expect(_detailOpacity(tester, '雨夜回声'), 0);
    expect(_detailOpacity(tester, '开始观看'), 0);
    expect(find.text('开始观看').hitTestable(), findsNothing);
    container.read(routerProvider).pop();
    await tester.pumpAndSettle();
    final active = find.byKey(const ValueKey('rain-echo-mobile'));
    expect(tester.getCenter(active).dx, closeTo(195, .001));
    expect(active.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide feature without a poster shows detail copy immediately', (
    tester,
  ) async {
    await _openHome(tester, size: const Size(1024, 768));
    await tester.tap(find.text('查看详情'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final detail = tester.widget<DetailPage>(find.byType(DetailPage));
    expect(detail.preview?.id, 'summer-letter');
    expect(detail.poster, isNull);
    expect(find.text('开始观看').hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('shelf reveal keeps titles clear of diagonal poster flights', (
    tester,
  ) async {
    final container = await _openHome(tester);
    double opacity(String label) => _detailOpacity(tester, label);

    for (final (width, index) in [
      (390.0, 0),
      (390.0, 1),
      (480.0, 0),
      (480.0, 1),
    ]) {
      tester.view.physicalSize = Size(width, 844);
      await tester.pumpAndSettle();
      final card = find.byType(PosterCard).at(index);
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      final title = tester.widget<PosterCard>(card).work.title;
      await tester.tap(card);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      expect(opacity(title), index == 0 ? inExclusiveRange(0, 1) : equals(0));
      expect(opacity('选集'), inExclusiveRange(0, 1));
      expect(opacity('剧情简介'), 0);
      expect(opacity('开始观看'), 0);
      expect(find.text('倒序').hitTestable(), findsNothing);
      // The diagonal poster has now cleared the title, but still crosses
      // the primary action. Neither control should accept input in flight.
      await tester.pump(const Duration(milliseconds: 40));
      expect(opacity(title), inExclusiveRange(0, 1));
      expect(opacity('开始观看'), 0);
      expect(find.text('开始观看').hitTestable(), findsNothing);
      await tester.pumpAndSettle();
      expect(opacity(title), 1);
      expect(find.text('开始观看').hitTestable(), findsOneWidget);
      container.read(routerProvider).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(opacity(title), index == 0 ? inExclusiveRange(0, 1) : equals(0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('remote detail preserves its cover and compact genre label', (
    tester,
  ) async {
    final source = _PendingDetailCatalog();
    const work = Work(
      id: 'summer-letter',
      title: '夏风有信',
      tagline: '',
      description: '',
      genres: ['爱情', '都市爱情', '先婚后爱'],
      episodes: [],
      isRemote: true,
      posterColors: [0xFF303349, 0xFF1D1D1E],
      accentColor: 0xFF6633EE,
      badge: '',
    );
    source.recommendations = [work];
    await _openHome(tester, source: source, size: const Size(320, 700));
    await tester.tap(find.byKey(const ValueKey('summer-letter-mobile')));
    await tester.pumpAndSettle();
    final cover = find.descendant(
      of: find.byType(DetailPage),
      matching: find.byType(Hero),
    );
    final preview = tester.getRect(cover);
    expect(find.byTooltip('复制作品链接'), findsNothing);
    source.pending.complete(work);
    await tester.pumpAndSettle();
    expect(find.byTooltip('复制作品链接'), findsOneWidget);
    expect(tester.getRect(cover), preview);
    const all = '爱情 · 都市爱情 · 先婚后爱';
    final genres = tester.widget<Text>(find.text('爱情 · 都市爱情'));
    expect(genres.semanticsLabel, all);
    expect(genres.maxLines, 1);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.text(all), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing cover settles on its own accent after a swipe', (
    tester,
  ) async {
    final work = (await _FeaturedMetadataCatalog().featured()).single;
    const initial = Color(0xFFBB8866);
    late Color displayed;
    await tester.pumpWidget(
      MaterialApp(
        home: CoverLight(
          work: work,
          initialTint: initial,
          builder: (context, color) {
            displayed = color;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(displayed, initial);
    await tester.pumpAndSettle();
    expect(displayed, Color(work.accentColor));
  });

  testWidgets(
    'a drag can reverse an indicator change and wrap in both directions',
    (tester) async {
      await _openHome(tester, saved: 'summer-letter-02');
      final active = find.byKey(const ValueKey('summer-letter-mobile'));
      final center = tester.getCenter(active);
      final drag = await tester.startGesture(center);
      await drag.moveBy(const Offset(-70, 0));
      await tester.pump();
      expect(tester.getCenter(active).dx, lessThan(center.dx));
      expect(find.text('续看第 2 集'), findsOneWidget);
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(tester.getCenter(active), center);
      await tester.tap(find.byTooltip('雨夜回声'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 45));
      await tester.dragFrom(center, const Offset(105, 0));
      await tester.pumpAndSettle();
      expect(tester.getCenter(active), center);
      expect(find.text('续看第 2 集'), findsOneWidget);
      await tester.dragFrom(center, const Offset(110, 0));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('city-blueprint-mobile')),
        findsOneWidget,
      );
      expect(find.text('续看第 2 集'), findsNothing);
      await tester.dragFrom(center, const Offset(-110, 0));
      await tester.pumpAndSettle();
      expect(active, findsOneWidget);
      await tester.tap(find.text('续看第 2 集'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<PlayerPage>(find.byType(PlayerPage)).episodeId,
        'summer-letter-02',
      );
    },
  );

  for (final reducedMotion in const [false, true]) {
    testWidgets(
      'refresh can reorder and shrink posters with ${reducedMotion ? 'reduced' : 'standard'} motion',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reducedMotion);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final works = await DemoCatalogRepository().featured();
        final source = _ChangingCatalog(works);
        await _openHome(tester, source: source);
        final center = tester.getCenter(
          find.byKey(const ValueKey('summer-letter-mobile')),
        );
        await tester.tap(find.byTooltip('雨夜回声'));
        await tester.pump();
        if (!reducedMotion) await tester.pumpAndSettle();
        expect(
          tester.getCenter(find.byKey(const ValueKey('rain-echo-mobile'))),
          center,
        );
        await tester.pumpAndSettle();
        Future<void> refresh(List<Work> next) async {
          source.items = next;
          await tester.drag(find.text('本期主推'), const Offset(0, 360));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        await refresh(works.reversed.toList());
        expect(
          find.byKey(const ValueKey('city-blueprint-mobile')),
          findsOneWidget,
        );
        await refresh(works.take(2).toList());
        await tester.dragFrom(center, const Offset(-85, 0));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('rain-echo-mobile')), findsOneWidget);
        await refresh([works.first]);
        await tester.dragFrom(center, const Offset(-85, 0));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('summer-letter-mobile')),
          findsOneWidget,
        );
        expect(find.byTooltip('夏风有信'), findsNothing);
        await refresh([]);
        expect(find.text('好戏正在准备'), findsOneWidget);
      },
    );
  }

  testWidgets(
    'a fourth work can be chosen while the first play request is pending',
    (tester) async {
      final source = _PendingDetailCatalog();
      final works = await DemoCatalogRepository().featured();
      final extra = (await _FeaturedMetadataCatalog().featured()).single;
      source.recommendations = [...works, extra];
      await _openHome(tester, source: source);
      await tester.tap(find.text('立即播放'));
      await tester.pump();
      await tester.tap(find.byTooltip(extra.title));
      await tester.pumpAndSettle();
      source.pending.complete(works.first);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsNothing);
      expect(find.byKey(const ValueKey('featured-mobile')), findsOneWidget);
      expect(
        tester.widget<CoverLight>(find.byType(CoverLight)).work.id,
        extra.id,
      );
      expect(
        find.byKey(const ValueKey('summer-letter-mobile-ambient')),
        findsNothing,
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
    await tester.pumpAndSettle();
    final cover = find.descendant(
      of: find.byType(DetailPage),
      matching: heroes,
    );
    final landing = tester.getRect(cover);
    expect(find.text('开始观看'), findsNothing);
    expect(find.text('收藏'), findsNothing);
    expect(find.text('返回').hitTestable(), findsOneWidget);
    source.pending.complete(
      await DemoCatalogRepository().findWork('rain-echo'),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(cover), landing);
    expect(find.text('开始观看').hitTestable(), findsOneWidget);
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

  for (final scale in [1.0, 2.0]) {
    testWidgets('genre recovery preserves local state at scale $scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final source = _RecoveringGenresCatalog();
      final container = await _openHome(
        tester,
        source: source,
        saved: 'a-1',
        savedWorkId: 'a',
        size: const Size(320, 700),
      );
      expect(find.text('正在加载题材…'), findsOneWidget);
      final feature = find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_FeaturedStage',
      );
      final initialRect = tester.getRect(feature);
      source.requests.single.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('题材加载失败'), findsOneWidget);
      expect(tester.getRect(feature), initialRect);
      await tester.ensureVisible(find.byTooltip('a'));
      await tester.tap(find.byTooltip('a'));
      await tester.pumpAndSettle();
      final state = tester.state(feature);
      final progress = container.read(libraryProvider).progressByWorkId['a'];
      final router = container.read(routerProvider);
      final uri = router.routerDelegate.currentConfiguration.uri;
      for (var attempt = 0; attempt < 2; attempt++) {
        final retry = find.widgetWithText(TextButton, '重试');
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        await tester.tap(retry);
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(source.requests, hasLength(attempt + 2));
        expect(find.text('正在加载题材…'), findsOneWidget);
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
        final rect = tester.getRect(feature);
        if (attempt == 0) {
          source.requests.last.completeError(StateError('still offline'));
        } else {
          source.requests.last.complete(['悬疑', '甜宠']);
        }
        await tester.pumpAndSettle();
        expect(scroll.pixels, closeTo(offset, .01));
        expect(tester.getRect(feature), rect);
        expect(tester.state(feature), same(state));
        expect(tester.widget<CoverLight>(find.byType(CoverLight)).work.id, 'a');
        expect(container.read(libraryProvider).progressByWorkId['a'], progress);
        expect(router.routerDelegate.currentConfiguration.uri, uri);
        expect(source.featuredLoads, 1);
        expect(source.refreshes, 0);
        expect(tester.takeException(), isNull);
      }
      expect(source.requests, hasLength(3));
      expect(find.text('悬疑精选'), findsOneWidget);
      final genre = find.widgetWithText(TextButton, '悬疑');
      await tester.ensureVisible(genre);
      await tester.tap(genre);
      await tester.pumpAndSettle();
      expect(
        router.routerDelegate.currentConfiguration.uri.queryParameters['genre'],
        '悬疑',
      );
    });
  }

  testWidgets('empty genres succeed and small catalogs skip genres', (
    tester,
  ) async {
    final source = _RecoveringGenresCatalog();
    await _openHome(tester, source: source);
    source.requests.single.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('题材加载失败'), findsNothing);
    expect(find.text('正在加载题材…'), findsNothing);
    expect(find.text('重试'), findsNothing);
    expect(find.text('本期主推'), findsOneWidget);
    source.limit = 3;
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(source.requests, hasLength(1));
    expect(find.text('本期主推'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final failLate in [false, true]) {
    testWidgets('refresh isolates late genre retry failure=$failLate', (
      tester,
    ) async {
      final source = _RecoveringGenresCatalog();
      await _openHome(tester, source: source);
      source.requests.single.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '重试'));
      await tester.pumpAndSettle();
      final stale = source.requests.last;
      await tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pumpAndSettle();
      source.requests.last.complete(['甜宠']);
      await tester.pumpAndSettle();
      if (failLate) {
        stale.completeError(StateError('late failure'));
      } else {
        stale.complete(['悬疑']);
      }
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextButton, '甜宠'), findsOneWidget);
      expect(find.widgetWithText(TextButton, '悬疑'), findsNothing);
      expect(find.text('题材加载失败'), findsNothing);
      expect(source.refreshes, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('genre retry completion is safe after disposal', (tester) async {
    final source = _RecoveringGenresCatalog();
    await _openHome(tester, source: source);
    source.requests.single.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '重试'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    source.requests.last.completeError(StateError('after disposal'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new source supersedes an in-flight genre retry', (
    tester,
  ) async {
    final source = _RecoveringGenresCatalog();
    final container = await _openHome(tester, source: source);
    source.requests.single.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '重试'));
    await tester.pumpAndSettle();
    final stale = source.requests.last;
    final replacement = _RecoveringGenresCatalog();
    final backend = container.read(playerBackendProvider);
    container.updateOverrides([
      catalogRepositoryProvider.overrideWithValue(replacement),
      playerBackendProvider.overrideWithValue(backend),
    ]);
    await tester.pumpAndSettle();
    replacement.requests.single.complete(['甜宠']);
    await tester.pumpAndSettle();
    stale.completeError(StateError('old source'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextButton, '甜宠'), findsOneWidget);
    expect(find.text('题材加载失败'), findsNothing);
    expect(replacement.featuredLoads, 1);
    expect(source.requests, hasLength(2));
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

class _ChangingCatalog extends DemoCatalogRepository
    implements RefreshableCatalog {
  _ChangingCatalog(this.items);
  List<Work> items;

  @override
  Future<List<Work>> featured() async => items;

  @override
  Future<List<Work>> refreshFeatured() => featured();

  @override
  Future<Work?> refreshWork(String workId) => findWork(workId);
}

class _PendingDetailCatalog extends DemoCatalogRepository {
  final pending = Completer<Work?>();
  List<Work>? recommendations;

  @override
  Future<List<Work>> featured() async =>
      recommendations ?? await super.featured();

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

class _RecoveringGenresCatalog extends _ShelfCatalog {
  final requests = <Completer<List<String>>>[];
  int featuredLoads = 0;
  int? limit;

  @override
  Future<List<String>> genres() {
    final request = Completer<List<String>>();
    requests.add(request);
    return request.future;
  }

  @override
  Future<List<Work>> featured() async {
    featuredLoads++;
    final works = [
      ...await super.featured(),
      const Work(
        id: 'extra-suspense',
        title: '另一条线索',
        tagline: '',
        description: '',
        genres: ['悬疑'],
        episodes: [],
        posterColors: [0xFF303349, 0xFF1D1D1E],
        accentColor: 0xFF6633EE,
        badge: '',
      ),
    ];
    return limit == null ? works : works.take(limit!).toList();
  }
}
