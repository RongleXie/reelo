import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/app.dart';
import 'package:reelo/core/cancellation_token.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/core/router.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/domain/models.dart';
import 'package:reelo/playback/player_backend.dart';
import 'package:reelo/shared/app_shell.dart';

class _TestBackend extends FakePlayerBackend {
  final sessions = <PlayerSession>[];

  @override
  Future<PlayerSession> open(
    MediaAsset asset, {
    CancellationToken? cancellation,
  }) async {
    final session = await super.open(asset, cancellation: cancellation);
    sessions.add(session);
    return session;
  }
}

void main() {
  late _TestBackend backend;
  late ProviderContainer container;

  Future<void> launch(WidgetTester tester, Future<String> type) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger = tester.binding.defaultBinaryMessenger;
    const device = MethodChannel('reelo.device');
    const storage = MethodChannel('reelo.storage');
    messenger.setMockMethodCallHandler(device, (call) async {
      expect(call.method, 'deviceType');
      return type;
    });
    messenger.setMockMethodCallHandler(storage, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(device, null);
      messenger.setMockMethodCallHandler(storage, null);
    });
    backend = _TestBackend();
    container = ProviderContainer(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(DemoCatalogRepository()),
        playerBackendProvider.overrideWithValue(backend),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const ReeloApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    // goBack has a logical key code but no matching physical key in tests.
    await tester.sendKeyEvent(
      key,
      physicalKey: key == LogicalKeyboardKey.goBack
          ? PhysicalKeyboardKey.escape
          : null,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('delayed TV detection preserves the current destination', (
    tester,
  ) async {
    final pending = Completer<String>();
    await launch(tester, pending.future);
    final router = container.read(routerProvider);
    router.go('/discover');
    await tester.pumpAndSettle();
    pending.complete('tv');
    await tester.pumpAndSettle();
    expect(container.read(routerProvider), same(router));
    expect(tester.widget<AppShell>(find.byType(AppShell)).television, isTrue);
    expect(find.text('全部短剧'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, '发现');
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.text('观看历史'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, '片库');
    await press(tester, LogicalKeyboardKey.escape);
    expect(find.text('查看详情'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, '首页');
  });

  testWidgets('TV starts playback using only remote keys', (tester) async {
    await launch(tester, Future.value('tv'));
    expect(FocusManager.instance.primaryFocus?.debugLabel, '首页');
    await press(tester, LogicalKeyboardKey.arrowDown);
    final play = Focus.of(tester.element(find.text('立即播放')));
    expect(play.hasFocus, isTrue);
    await press(tester, LogicalKeyboardKey.select);
    final session = backend.sessions.single;
    expect(session.currentEvent.status, PlayerStatus.playing);
    await press(tester, LogicalKeyboardKey.select);
    expect(session.currentEvent.status, PlayerStatus.paused);
    await press(tester, LogicalKeyboardKey.goBack);
    expect(play.hasFocus, isTrue);
  });

  testWidgets(
    'TV remote selects an episode, seeks, leaves slider and restores focus',
    (tester) async {
      await launch(tester, Future.value('tv'));
      final details = Focus.of(tester.element(find.text('查看详情')));
      details.requestFocus();
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.enter);
      final episode = Focus.of(tester.element(find.text('2')));
      episode.requestFocus();
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.select);
      expect(find.textContaining('第 2 集'), findsWidgets);
      final session = backend.sessions.single;
      await session.pause();
      await tester.pumpAndSettle();
      final slider = find.byType(Slider);
      expect(
        MediaQuery.navigationModeOf(tester.element(slider)),
        NavigationMode.directional,
      );
      final sliderFocus = find
          .descendant(of: slider, matching: find.byType(Focus))
          .last;
      final node = tester.widget<Focus>(sliderFocus).focusNode!;
      node.requestFocus();
      await tester.pumpAndSettle();
      final position = session.position;
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(session.position, greaterThan(position));
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(node.hasFocus, isFalse);
      await press(tester, LogicalKeyboardKey.goBack);
      expect(episode.hasFocus, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(details.hasFocus, isTrue);
    },
  );

  testWidgets(
    'TV wakes hidden controls and backs out of fullscreen before direct link',
    (tester) async {
      await launch(tester, Future.value('tv'));
      container
          .read(routerProvider)
          .go('/play/summer-letter/summer-letter-01?fullscreen=1');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      expect(find.byTooltip('退出全屏'), findsNothing);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(find.byTooltip('退出全屏'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.goBack);
      expect(find.byTooltip('全屏播放'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('选集'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('查看详情'), findsOneWidget);
    },
  );

  testWidgets('TV hidden controls regain a usable focus after wake', (
    tester,
  ) async {
    await launch(tester, Future.value('tv'));
    container
        .read(routerProvider)
        .go('/play/summer-letter/summer-letter-01?fullscreen=1');
    await tester.pumpAndSettle();
    final pauseElement = tester.element(find.byTooltip('暂停'));
    var pauseHasFocus = Focus.of(pauseElement).hasFocus;
    pauseElement.visitAncestorElements((ancestor) {
      if (identical(ancestor, FocusManager.instance.primaryFocus?.context)) {
        pauseHasFocus = true;
      }
      return true;
    });
    expect(pauseHasFocus, isTrue);
    await tester.pump(const Duration(seconds: 5));
    expect(find.byTooltip('暂停'), findsNothing);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(find.byTooltip('暂停'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.select);
    final session = backend.sessions.single;
    expect(session.currentEvent.status, PlayerStatus.paused);
  });
  testWidgets('TV reaches settings and episode panel with remote keys', (
    tester,
  ) async {
    await launch(tester, Future.value('tv'));
    container
        .read(routerProvider)
        .go('/play/summer-letter/summer-letter-01?fullscreen=1');
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('播放倍速'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('播放倍速'), findsNothing);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(backend.sessions.single.currentEvent.status, PlayerStatus.paused);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(backend.sessions.single.currentEvent.status, PlayerStatus.playing);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('选集'), findsWidgets);
    await press(tester, LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('选集'), findsNothing);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(backend.sessions.single.currentEvent.status, PlayerStatus.paused);
  });
  testWidgets('TV changes speed and autoplay from the settings panel', (
    tester,
  ) async {
    await launch(tester, Future.value('tv'));
    container
        .read(routerProvider)
        .go('/play/summer-letter/summer-letter-01?fullscreen=1');
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('播放倍速'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(container.read(libraryProvider).playbackSpeed, 1.25);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(container.read(libraryProvider).autoPlay, isFalse);
    await press(tester, LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('播放倍速'), findsNothing);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(backend.sessions.single.currentEvent.status, PlayerStatus.paused);
  });
  testWidgets('TV selects the next episode from the episode panel', (
    tester,
  ) async {
    await launch(tester, Future.value('tv'));
    container
        .read(routerProvider)
        .go('/play/summer-letter/summer-letter-01?fullscreen=1');
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('选集'), findsWidgets);
    expect(FocusManager.instance.primaryFocus?.debugLabel, '当前集');
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.textContaining('第 2 集'), findsWidgets);
    expect(backend.sessions, hasLength(2));
    expect(backend.sessions.last.currentEvent.status, PlayerStatus.playing);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(backend.sessions.last.currentEvent.status, PlayerStatus.paused);
  });
  testWidgets(
    'TV traverses both rows, skips disabled actions and reaches lock',
    (tester) async {
      await launch(tester, Future.value('tv'));
      container
          .read(routerProvider)
          .go('/play/summer-letter/summer-letter-02?fullscreen=1');
      await tester.pumpAndSettle();
      Future<void> move(LogicalKeyboardKey key, String label) async {
        await press(tester, key);
        expect(FocusManager.instance.primaryFocus?.debugLabel, label);
      }

      await move(LogicalKeyboardKey.arrowLeft, '上一集');
      await move(LogicalKeyboardKey.arrowLeft, '回退');
      await move(LogicalKeyboardKey.arrowUp, '播放设置');
      await move(LogicalKeyboardKey.arrowLeft, '收藏');
      await press(tester, LogicalKeyboardKey.select);
      expect(
        container.read(libraryProvider).isFavorite('summer-letter'),
        isTrue,
      );
      await move(LogicalKeyboardKey.arrowLeft, '返回');
      await move(LogicalKeyboardKey.arrowDown, '播放控制');
      await move(LogicalKeyboardKey.arrowRight, '下一集');
      await move(LogicalKeyboardKey.arrowUp, '播放设置');
      await move(LogicalKeyboardKey.arrowRight, '锁定');
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byTooltip('解除锁定'), findsOneWidget);
    },
  );

  testWidgets(
    'TV keeps the episode identity when reversed and wakes without activating it',
    (tester) async {
      await launch(tester, Future.value('tv'));
      container
          .read(routerProvider)
          .go('/play/summer-letter/summer-letter-01?fullscreen=1');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await press(tester, LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(backend.sessions.single.currentEvent.status, PlayerStatus.playing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, '播放控制');
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, '当前集');
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('恢复正序'), findsOneWidget);
      final first = find
          .ancestor(of: find.text('1'), matching: find.byType(InkWell))
          .first;
      final selected = tester.widget<InkWell>(first).focusNode!;
      expect(selected.debugLabel, '当前集');
      expect(selected.hasPrimaryFocus, isTrue);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await press(tester, LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('夏风有信 · 第 2 集'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, '播放控制');
      await press(tester, LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byTooltip('全屏播放'), findsOneWidget);
    },
  );

  testWidgets('TV seeks from the slider and returns to playback control', (
    tester,
  ) async {
    await launch(tester, Future.value('tv'));
    container
        .read(routerProvider)
        .go('/play/summer-letter/summer-letter-01?fullscreen=1');
    await tester.pumpAndSettle();
    final session = backend.sessions.single;
    await session.pause();
    await session.seek(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(session.position, greaterThan(const Duration(seconds: 10)));
    await press(tester, LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(session.currentEvent.status, PlayerStatus.playing);
  });
  testWidgets('TV unlocks locked fullscreen with the select key', (
    tester,
  ) async {
    await launch(tester, Future.value('tv'));
    container
        .read(routerProvider)
        .go('/play/summer-letter/summer-letter-01?fullscreen=1&locked=1');
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出全屏'), findsNothing);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byTooltip('退出全屏'), findsOneWidget);
    expect(find.byTooltip('解除锁定'), findsNothing);
  });
  testWidgets('TV locked fullscreen ignores directional playback keys', (
    tester,
  ) async {
    await launch(tester, Future.value('tv'));
    container
        .read(routerProvider)
        .go('/play/summer-letter/summer-letter-01?fullscreen=1&locked=1');
    await tester.pumpAndSettle();
    expect(backend.sessions.single.currentEvent.status, PlayerStatus.playing);
    for (final key in [
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowDown,
    ]) {
      await press(tester, key);
    }
    expect(backend.sessions, hasLength(1));
    expect(backend.sessions.single.currentEvent.status, PlayerStatus.playing);
    expect(find.byTooltip('解除锁定'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.select);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byTooltip('解除锁定'), findsNothing);
  });
  for (final type in ['tablet', '2in1']) {
    testWidgets(
      '$type keeps one session through landscape, portrait and split view',
      (tester) async {
        await launch(tester, Future.value(type));
        expect(
          tester.widget<AppShell>(find.byType(AppShell)).television,
          isFalse,
        );
        await tester.tap(find.text('立即播放'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        final session = backend.sessions.single;
        await session.pause();
        await session.seek(const Duration(seconds: 21));
        for (final size in [
          const Size(768, 1024),
          const Size(490, 768),
          const Size(1024, 768),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(backend.sessions.single, same(session));
          expect(session.position.inSeconds, 21);
          expect(session.currentEvent.status, PlayerStatus.paused);
          expect(tester.takeException(), isNull);
        }
        Focus.of(
          tester.element(
            find.descendant(
              of: find.byTooltip('播放'),
              matching: find.byIcon(Icons.play_circle_fill_rounded),
            ),
          ),
        ).requestFocus();
        await tester.pumpAndSettle();
        await press(tester, LogicalKeyboardKey.enter);
        expect(session.currentEvent.status, PlayerStatus.playing);
        await tester.tap(find.byTooltip('播放设置'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        await tester.tap(find.text('1.5×'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        for (final size in [
          const Size(768, 1024),
          const Size(490, 768),
          const Size(1024, 768),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(find.byTooltip('关闭'), findsOneWidget);
          expect(backend.sessions.single, same(session));
          expect(container.read(libraryProvider).playbackSpeed, 1.5);
          final start = session.position;
          await tester.pump(const Duration(seconds: 2));
          expect(session.position - start, const Duration(seconds: 3));
          expect(session.currentEvent.status, PlayerStatus.playing);
        }
        await tester.tap(find.byTooltip('关闭'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(find.byTooltip('暂停'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}
