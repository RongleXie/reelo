import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/app.dart';
import 'package:reelo/core/motion.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/core/router.dart';
import 'package:reelo/core/theme.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/data/library_repository.dart';
import 'package:reelo/data/local_state_store.dart';
import 'package:reelo/domain/models.dart';
import 'package:reelo/features/pages.dart';
import 'package:reelo/playback/player_backend.dart';
import 'package:reelo/shared/app_shell.dart';

final _demoCatalog = catalogRepositoryProvider.overrideWithValue(
  DemoCatalogRepository(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    // Layout tests start with an empty library and no native storage host.
    const storage = MethodChannel('reelo.storage');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(storage, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(storage, null));
  });

  testWidgets('merge feedback leaves the floating dock tappable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(overrides: [_demoCatalog], child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    final library = find.text('片库');
    ScaffoldMessenger.of(
      tester.element(library),
    ).showSnackBar(const SnackBar(content: Text('片库已合并')));
    await tester.pumpAndSettle();
    expect(find.text('片库已合并'), findsOneWidget);
    expect(library.hitTestable(), findsOneWidget);
    await tester.tap(library);
    await tester.pumpAndSettle();
    expect(find.text('观看历史'), findsOneWidget);
  });

  for (final reducedMotion in [false, true]) {
    testWidgets('dock keeps one full-width selection during rapid taps '
        '(reduced motion: $reducedMotion)', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reducedMotion);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pumpWidget(
        ProviderScope(overrides: [_demoCatalog], child: const ReeloApp()),
      );
      await tester.pumpAndSettle();

      const destinations = ['首页', '发现', '片库', '我的'];
      for (final label in ['发现', '片库', '我的', '首页', '片库']) {
        final current = find.byKey(ValueKey('floating-dock-$label'));
        await tester.tap(current);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 32));
        final selected = destinations.where((destination) {
          final capsule = tester.widget<Container>(
            find.byKey(ValueKey('floating-dock-$destination')),
          );
          return capsule.decoration != null;
        });
        expect(selected, [label]);
        final button = find.ancestor(
          of: current,
          matching: find.byType(TextButton),
        );
        expect(
          tester.getSize(button).width - tester.getSize(current).width,
          closeTo(8, .01),
        );
        expect(tester.getSize(current).height, greaterThanOrEqualTo(44));
        expect(
          tester.widget<TextButton>(button).style?.splashFactory,
          NoSplash.splashFactory,
        );
        final iconMotion = tester.widget<AnimatedScale>(
          find.descendant(of: current, matching: find.byType(AnimatedScale)),
        );
        expect(
          iconMotion.duration,
          reducedMotion ? Duration.zero : ReeloMotion.standard,
        );
        expect(tester.takeException(), isNull);
      }
      await tester.pumpAndSettle();
    });
  }

  testWidgets('detail route slides over an opaque surface without fading', (
    tester,
  ) async {
    final container = ProviderContainer(overrides: [_demoCatalog]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();

    unawaited(
      container.read(routerProvider).push<void>('/detail/summer-letter'),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    final detailPage = find.byType(DetailPage);
    expect(detailPage, findsOneWidget);
    expect(
      find.ancestor(of: detailPage, matching: find.byType(FadeTransition)),
      findsNothing,
    );
    expect(
      find.ancestor(of: detailPage, matching: find.byType(SlideTransition)),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: detailPage,
        matching: find.byWidgetPredicate(
          (widget) => widget is ColoredBox && widget.color == reeloBackground,
        ),
      ),
      findsOneWidget,
    );

    await tester.pumpAndSettle();
  });

  for (final quickBack in [false, true]) {
    testWidgets('dock waits for detail exit (quick back: $quickBack)', (
      tester,
    ) async {
      final container = ProviderContainer(overrides: [_demoCatalog]);
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ReeloApp(),
        ),
      );
      await tester.pumpAndSettle();
      final router = container.read(routerProvider);
      final dockButton = find.text('片库');
      expect(dockButton.hitTestable(), findsOneWidget);
      unawaited(router.push<void>('/detail/summer-letter'));
      await tester.pump();
      if (quickBack) {
        await tester.pump(const Duration(milliseconds: 100));
      } else {
        await tester.pumpAndSettle();
      }

      router.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.byType(DetailPage), findsOneWidget);
      expect(dockButton, findsNothing);
      expect(dockButton.hitTestable(), findsNothing);

      await tester.pumpAndSettle();
      expect(find.byType(DetailPage), findsNothing);
      expect(dockButton.hitTestable(), findsOneWidget);
      await tester.tap(dockButton);
      await tester.pumpAndSettle();
      expect(find.byType(LibraryPage), findsOneWidget);
    });
  }

  testWidgets('detail route keeps reduced-motion behavior', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final container = ProviderContainer(overrides: [_demoCatalog]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();

    unawaited(
      container.read(routerProvider).push<void>('/detail/summer-letter'),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    final detailPage = find.byType(DetailPage);
    expect(detailPage, findsOneWidget);
    expect(
      find.ancestor(of: detailPage, matching: find.byType(SlideTransition)),
      findsNothing,
    );

    await tester.pumpAndSettle();
  });

  testWidgets('enabling reduced motion on detail keeps the exit opaque', (
    tester,
  ) async {
    final container = ProviderContainer(overrides: [_demoCatalog]);
    addTearDown(container.dispose);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    final detail = find.byType(DetailPage);
    final original = tester.state(detail);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    await tester.pumpAndSettle();
    expect(tester.state(detail), same(original));
    final surface = find.ancestor(
      of: detail,
      matching: find.byWidgetPredicate(
        (widget) => widget is ColoredBox && widget.color == reeloBackground,
      ),
    );
    expect(surface, findsOneWidget);
    await tester.tap(find.text('返回'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    if (detail.evaluate().isNotEmpty) {
      expect(surface, findsOneWidget);
      expect(find.text('片库'), findsNothing);
    }
    await tester.pumpAndSettle();
    expect(detail, findsNothing);
    expect(find.text('片库').hitTestable(), findsOneWidget);
  });

  testWidgets('detail Hero uses the shared poster artwork', (tester) async {
    final container = ProviderContainer(overrides: [_demoCatalog]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();

    unawaited(
      container.read(routerProvider).push<void>('/detail/summer-letter'),
    );
    await tester.pumpAndSettle();

    final detailPage = find.byType(DetailPage);
    final posterHero = find.descendant(
      of: detailPage,
      matching: find.byWidgetPredicate(
        (widget) => widget is Hero && widget.tag == 'poster-summer-letter',
      ),
    );
    expect(posterHero, findsOneWidget);

    final posterArtwork = find.descendant(
      of: posterHero,
      matching: find.byType(PosterArtwork),
    );
    expect(posterArtwork, findsOneWidget);
    expect(tester.widget<PosterArtwork>(posterArtwork).showMetadata, isFalse);

    await tester.pumpAndSettle();
  });

  testWidgets('top-level destinations slide without fading', (tester) async {
    final container = ProviderContainer(overrides: [_demoCatalog]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();

    container.read(routerProvider).go('/discover');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    final discoverPage = find.byType(DiscoverPage);
    expect(find.byType(HomePage), findsNothing);
    expect(discoverPage, findsOneWidget);
    expect(
      find.ancestor(of: discoverPage, matching: find.byType(FadeTransition)),
      findsNothing,
    );
    expect(
      find.ancestor(of: discoverPage, matching: find.byType(SlideTransition)),
      findsOneWidget,
    );

    container.read(routerProvider).go('/library');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(discoverPage, findsNothing);
    expect(find.byType(LibraryPage), findsOneWidget);
    container.read(routerProvider).go('/profile');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 45));
    expect(find.byType(ProfilePage), findsOneWidget);
    expect(find.byType(LibraryPage), findsNothing);
    expect(discoverPage, findsNothing);
    container.read(routerProvider).go('/');
    await tester.pumpAndSettle();
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(LibraryPage), findsNothing);
    expect(find.byType(ProfilePage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow layouts support enlarged text and missing content back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final container = ProviderContainer(
      overrides: [
        _demoCatalog,
        playerBackendProvider.overrideWithValue(FakePlayerBackend()),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final router = container.read(routerProvider);
    for (final path in [
      '/detail/summer-letter',
      '/discover',
      '/profile',
      '/play/summer-letter/summer-letter-01',
    ]) {
      router.go(path);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull, reason: path);
    }
    router.go('/detail/missing-work');
    await tester.pumpAndSettle();
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    expect(find.text('查看详情'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('phone navigation and library tabs work at narrow width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(overrides: [_demoCatalog], child: const ReeloApp()),
    );
    await tester.pumpAndSettle();

    expect(find.text('夏风有信'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('雨夜回声'));
    await tester.pumpAndSettle();
    expect(find.text('查看详情').hitTestable(), findsOneWidget);
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.text('选集'), findsOneWidget);
    expect(find.text('雨夜回声'), findsWidgets);
    expect(find.text('片库'), findsNothing);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(find.text('全部短剧'), findsOneWidget);
    final sweetGenre = find.text('甜宠').first;
    expect(sweetGenre, findsOneWidget);
    final colors = Theme.of(tester.element(sweetGenre)).colorScheme;
    expect(
      tester.widget<Text>(sweetGenre).style?.color,
      colors.onSurfaceVariant,
    );
    await tester.tap(sweetGenre);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(sweetGenre).style?.color, colors.onSurface);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('片库'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('观看历史'));
    await tester.pumpAndSettle();
    expect(find.text('还没有观看记录'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('欢迎来到 Reelo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('television navigation responds to directional keys and enter', (
    tester,
  ) async {
    for (final size in [const Size(1280, 720), const Size(1920, 1080)]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [_demoCatalog, televisionProvider.overrideWithValue(true)],
          child: const ReeloApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('发现'), findsWidgets);
      expect(find.text('全部短剧'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });

  testWidgets('tablet layout keeps content and floating navigation visible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(overrides: [_demoCatalog], child: const ReeloApp()),
    );
    await tester.pumpAndSettle();

    expect(find.text('夏风有信'), findsWidgets);
    expect(find.text('首页'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('catalog errors are distinct from empty results', (tester) async {
    final container = ProviderContainer(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(
          _FailingCatalogRepository(),
        ),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(find.text('内容加载失败'), findsOneWidget);
    expect(find.text('没有找到相关短剧'), findsNothing);

    await tester.tap(find.text('片库'));
    await tester.pumpAndSettle();
    expect(find.text('还没有收藏的短剧'), findsOneWidget);

    container.read(routerProvider).go('/detail/failing-work');
    await tester.pumpAndSettle();
    expect(find.text('读取短剧信息失败，请返回后重试。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  void expectNotice(String message, String action) {
    expect(
      find.semantics.byLabel(message).evaluate().single,
      containsSemantics(isLiveRegion: true),
    );
    for (final label in [action, '关闭提示']) {
      expect(
        find.semantics.byLabel(label).evaluate().single,
        containsSemantics(isButton: true, hasTapAction: true),
      );
    }
  }

  void expectNoticeAbsent(String message, String action) {
    for (final label in [message, action, '关闭提示']) {
      expect(find.semantics.byLabel(label), findsNothing);
    }
  }

  testWidgets('detail conflict uses reread and retries from a UI action', (
    tester,
  ) async {
    final store = _ConflictingStateStore();
    final container = ProviderContainer(
      overrides: [
        _demoCatalog,
        libraryProvider.overrideWith(() => LibraryController(store: store)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已收藏'));
    await tester.pumpAndSettle();
    const message = '其他标签页已更新片库。请重新读取后重做操作；完整恢复需要重新确认。';
    expectNotice(message, '重新读取');
    expect(find.textContaining('本地数据保存失败'), findsNothing);
    expect(container.read(libraryProvider).isFavorite('summer-letter'), isTrue);
    await tester.tap(find.byTooltip('关闭提示'));
    await tester.pumpAndSettle();
    expectNoticeAbsent(message, '重新读取');

    await tester.tap(find.text('已收藏'));
    await tester.pumpAndSettle();
    expectNotice(message, '重新读取');
    expect(find.textContaining('本地数据保存失败'), findsNothing);
    expect(store.writes, 1);
    await tester.tap(find.text('重新读取'));
    await tester.pumpAndSettle();
    expectNoticeAbsent(message, '重新读取');
    expect(container.read(libraryProvider).favoriteWorkIds, {'rain-echo'});
    expect(store.writes, 1);
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(container.read(libraryProvider).favoriteWorkIds, {
      'rain-echo',
      'summer-letter',
    });
    expect(store.writes, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('appearance conflict uses reread before an explicit UI retry', (
    tester,
  ) async {
    final store = _ConflictingStateStore();
    final container = ProviderContainer(
      overrides: [
        _demoCatalog,
        libraryProvider.overrideWith(() => LibraryController(store: store)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    final appearance = find.widgetWithText(SwitchListTile, '浅色外观');
    await tester.ensureVisible(appearance);
    await tester.tap(appearance);
    await tester.pumpAndSettle();
    expect(find.text('重新读取'), findsOneWidget);
    expect(find.textContaining('本地数据保存失败'), findsNothing);
    expect(container.read(libraryProvider).lightTheme, isFalse);
    expect(store.writes, 1);
    await tester.tap(find.text('重新读取'));
    await tester.pumpAndSettle();
    expect(container.read(libraryProvider).favoriteWorkIds, {'rain-echo'});
    expect(store.writes, 1);
    await tester.ensureVisible(appearance);
    await tester.tap(appearance);
    await tester.pumpAndSettle();
    expect(container.read(libraryProvider).lightTheme, isTrue);
    expect(container.read(libraryProvider).favoriteWorkIds, {'rain-echo'});
    expect(store.writes, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('storage read errors are visible and recoverable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const channel = MethodChannel('reelo.storage.widget-read-failure-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var allowRead = false;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'readState' && !allowRead) {
        throw PlatformException(code: 'storage_unavailable');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final container = ProviderContainer(
      overrides: [
        _demoCatalog,
        libraryProvider.overrideWith(
          () => LibraryController(store: LocalStateStore(channel: channel)),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
    const message = '本地观看数据暂时无法读取。重试成功前，收藏和进度无法保存。';
    expect(find.text(message), findsOneWidget);
    expectNotice(message, '重试');

    await tester.tap(find.byKey(const ValueKey('summer-letter-mobile')));
    await tester.pumpAndSettle();
    expect(find.byType(DetailPage), findsOneWidget);
    expect(find.textContaining('本地数据保存失败'), findsNothing);
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    expect(find.byType(DetailPage), findsNothing);
    expect(find.textContaining('本地数据保存失败'), findsNothing);
    expectNotice(message, '重试');
    expect(calls, ['readState']);

    allowRead = true;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(calls, ['readState', 'readState']);
    expect(find.text(message), findsNothing);
    expectNoticeAbsent(message, '重试');
    expect(tester.takeException(), isNull);
  });

  testWidgets('detail reports and rolls back a failed follow update', (
    tester,
  ) async {
    const channel = MethodChannel('reelo.storage.widget-seen-failure-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const id = 'summer-letter';
    final writes = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'readState') {
        return jsonEncode({
          'schemaVersion': 1,
          'followedWorkIds': [id],
          'followedEpisodeCounts': {id: 1},
          'followedLatestEpisodeCounts': {id: 2},
        });
      }
      if (call.method == 'writeState') {
        writes.add(call.arguments as String);
        throw PlatformException(code: 'storage_unavailable');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final container = ProviderContainer(
      overrides: [
        _demoCatalog,
        libraryProvider.overrideWith(
          () => LibraryController(store: LocalStateStore(channel: channel)),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();

    final attempted = jsonDecode(writes.single) as Map<String, dynamic>;
    expect(attempted['followedEpisodeCounts'], {id: 3});
    expect(attempted['followedLatestEpisodeCounts'], {id: 3});
    expect(find.textContaining('本地数据保存失败'), findsOneWidget);
    final library = container.read(libraryProvider);
    expect(library.followedEpisodeCounts, {id: 1});
    expect(library.followedLatestEpisodeCounts, {id: 2});
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'corrupt library notice respects root modal semantics and dismissal',
    (tester) async {
      const channel = MethodChannel('reelo.storage.widget-corrupt-test');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'readState' ? '{broken' : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            _demoCatalog,
            libraryProvider.overrideWith(
              () => LibraryController(store: LocalStateStore(channel: channel)),
            ),
          ],
          child: const ReeloApp(),
        ),
      );
      await tester.pumpAndSettle();
      const message = '本地观看数据损坏，已使用空记录继续。收藏和观看进度需要重新建立。';
      expectNotice(message, '知道了');
      final dialog = showDialog<void>(
        context: tester.element(find.text(message)),
        builder: (_) => const AlertDialog(content: Text('对话框')),
      );
      await tester.pumpAndSettle();
      expect(find.semantics.byLabel('对话框'), findsOne);
      expectNoticeAbsent(message, '知道了');
      Navigator.of(tester.element(find.text('对话框'))).pop();
      await tester.pumpAndSettle();
      await dialog;
      expectNotice(message, '知道了');
      await tester.tap(find.byTooltip('关闭提示'));
      await tester.pumpAndSettle();
      expectNoticeAbsent(message, '知道了');
      expect(find.text(message), findsNothing);
    },
  );

  for (final readError in [false, true]) {
    testWidgets(
      'notice dismissal follows hydration identity (error: $readError)',
      (tester) async {
        final error = StateError('repeated read failure');
        var reads = 0;
        final container = ProviderContainer(
          overrides: [
            _demoCatalog,
            libraryHydrationProvider.overrideWith((ref) async {
              reads++;
              if (readError) throw error;
              return true;
            }),
          ],
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const ReeloApp(),
          ),
        );
        await tester.pumpAndSettle();
        final message = readError
            ? '本地观看数据暂时无法读取。重试成功前，收藏和进度无法保存。'
            : '本地观看数据损坏，已使用空记录继续。收藏和观看进度需要重新建立。';
        final action = readError ? '重试' : '知道了';
        expectNotice(message, action);
        final originalHydration = container.read(libraryHydrationProvider);
        if (readError) {
          expect(originalHydration.error, same(error));
        } else {
          expect(originalHydration.asData?.value, isTrue);
        }
        await tester.tap(find.byTooltip('关闭提示'));
        await tester.pumpAndSettle();
        tester.element(find.byType(AppShell)).markNeedsBuild();
        await tester.pumpAndSettle();
        expectNoticeAbsent(message, action);
        await tester.tap(find.text('片库'));
        await tester.pumpAndSettle();
        expect(find.text('观看历史'), findsOneWidget);
        expectNoticeAbsent(message, action);
        await tester.tap(find.text('我的'));
        await tester.pumpAndSettle();
        expectNoticeAbsent(message, action);
        expect(
          container.read(libraryHydrationProvider),
          same(originalHydration),
        );
        expect(reads, 1);

        container.invalidate(libraryHydrationProvider);
        await tester.pumpAndSettle();
        expect(reads, 2);
        final nextHydration = container.read(libraryHydrationProvider);
        expect(identical(nextHydration, originalHydration), isFalse);
        if (readError) {
          expect(nextHydration.error, same(error));
        } else {
          expect(nextHydration.asData?.value, isTrue);
        }
        expectNotice(message, action);

        // A callback from the rendered result must not dismiss an unseen result.
        final close = tester
            .widget<IconButton>(
              find.descendant(
                of: find.byTooltip('关闭提示'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed!;
        container.invalidate(libraryHydrationProvider);
        final nextRead = container.read(libraryHydrationProvider.future);
        if (readError) {
          await expectLater(nextRead, throwsA(same(error)));
        } else {
          expect(await nextRead, isTrue);
        }
        expect(
          identical(container.read(libraryHydrationProvider), nextHydration),
          isFalse,
        );
        close();
        await tester.pumpAndSettle();
        expect(reads, 3);
        expectNotice(message, action);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('player restores progress after library hydration', (
    tester,
  ) async {
    const channel = MethodChannel('reelo.storage.player-hydration-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final readStarted = Completer<void>();
    final releaseRead = Completer<void>();
    var failWritesOnDispose = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'readState') {
        readStarted.complete();
        await releaseRead.future;
        return jsonEncode({
          'schemaVersion': 1,
          'favoriteWorkIds': [],
          'progress': [
            {
              'workId': 'summer-letter',
              'episodeId': 'summer-letter-01',
              'positionMs': 30000,
              'durationMs': 45000,
              'updatedAt': '2026-12-11T10:00:00.000',
            },
          ],
        });
      }
      if (call.method == 'writeState' && failWritesOnDispose) {
        throw PlatformException(code: 'storage_unavailable');
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final container = ProviderContainer(
      overrides: [
        _demoCatalog,
        libraryProvider.overrideWith(
          () => LibraryController(store: LocalStateStore(channel: channel)),
        ),
        playerBackendProvider.overrideWithValue(FakePlayerBackend()),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pump();
    await readStarted.future;
    container.read(routerProvider).go('/play/summer-letter/summer-letter-01');
    await tester.pump();
    expect(find.byType(Slider), findsNothing);

    releaseRead.complete();
    await tester.pumpAndSettle();

    expect(find.text('第 1 集 · 海风吹来的重逢'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 30000);
    failWritesOnDispose = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('direct player and detail links have working back actions', (
    tester,
  ) async {
    const channel = MethodChannel('reelo.storage.direct-link-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => '');
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final container = ProviderContainer(
      overrides: [
        _demoCatalog,
        libraryProvider.overrideWith(
          () => LibraryController(store: LocalStateStore(channel: channel)),
        ),
        playerBackendProvider.overrideWithValue(FakePlayerBackend()),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();

    final router = container.read(routerProvider);
    router.go('/play/summer-letter/summer-letter-01');
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).max, 45000);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.text('选集'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.text('查看详情'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline watch path saves favorite and viewing history', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const channel = MethodChannel('reelo.storage.watch-path-test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final container = ProviderContainer(
      overrides: [
        _demoCatalog,
        libraryProvider.overrideWith(
          () => LibraryController(store: LocalStateStore(channel: channel)),
        ),
        playerBackendProvider.overrideWithValue(FakePlayerBackend()),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('查看详情'));
    await tester.pumpAndSettle();
    expect(find.text('选集'), findsOneWidget);

    await tester.ensureVisible(find.text('收藏'));
    await tester.tap(find.text('收藏'));
    await tester.pumpAndSettle();
    expect(find.text('已收藏'), findsOneWidget);

    await tester.tap(find.text('开始观看'));
    await tester.pumpAndSettle();
    expect(find.text('模拟播放预览'), findsOneWidget);
    expect(find.text('第 1 集 · 海风吹来的重逢'), findsOneWidget);
    expect(find.byType(Slider).hitTestable(), findsOneWidget);
    expect(find.byTooltip('暂停').hitTestable(), findsOneWidget);

    await tester.drag(find.byType(Slider), const Offset(90, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.pause_circle_filled_rounded));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithIcon(IconButton, Icons.play_circle_fill_rounded),
      findsOneWidget,
    );

    await tester.tap(find.byIcon(Icons.skip_next_rounded));
    await tester.pumpAndSettle();
    expect(find.text('第 2 集 · 旧相机里的秘密'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.text('选集'), findsOneWidget);

    expect(find.text('片库'), findsNothing);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('片库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的收藏'));
    await tester.pumpAndSettle();
    expect(find.text('夏风有信'), findsWidgets);

    await tester.tap(find.text('观看历史'));
    await tester.pumpAndSettle();
    expect(find.text('夏风有信'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('profile stats open the matching library tabs', (tester) async {
    final container = ProviderContainer(overrides: [_demoCatalog]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('我的收藏'), findsOneWidget);
    expect(find.text('观看历史'), findsOneWidget);

    await tester.tap(find.text('我的收藏'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryPage), findsOneWidget);
    expect(find.text('还没有收藏的短剧'), findsOneWidget);

    container.read(routerProvider).go('/profile');
    await tester.pumpAndSettle();
    await tester.tap(find.text('观看历史'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryPage), findsOneWidget);
    expect(find.text('还没有观看记录'), findsOneWidget);

    container.read(routerProvider).go('/profile');
    await tester.pumpAndSettle();
    await tester.tap(find.text('追剧'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryPage), findsOneWidget);
    expect(find.text('还没有追剧'), findsOneWidget);
  });
}

class _FailingCatalogRepository extends DemoCatalogRepository {
  @override
  Future<Work?> findWork(String workId) async {
    throw StateError('catalog unavailable');
  }

  @override
  Future<List<Work>> byGenre(String genre) async {
    throw StateError('catalog unavailable');
  }

  @override
  Future<List<Work>> featured() async {
    throw StateError('catalog unavailable');
  }
}

class _ConflictingStateStore extends LocalStateStore {
  int reads = 0;
  int writes = 0;

  @override
  Future<Map<String, dynamic>?> read() async {
    reads++;
    return {
      'schemaVersion': 1,
      'favoriteWorkIds': [reads == 1 ? 'summer-letter' : 'rain-echo'],
      'progress': <Object>[],
    };
  }

  @override
  Future<void> write(Map<String, dynamic> value) async {
    writes++;
    if (reads == 1) throw const LocalStateConflict();
  }
}
