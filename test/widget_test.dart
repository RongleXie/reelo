import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/app.dart';
import 'package:reelo/core/router.dart';

void main() {
  testWidgets('phone navigation and library tabs work at narrow width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const ProviderScope(child: ReeloApp()));
    await tester.pumpAndSettle();

    expect(find.text('好戏，即刻入场。'), findsOneWidget);
    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(find.text('下一场好戏，即将相遇'), findsOneWidget);
    await tester.tap(find.text('片库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('观看历史'));
    await tester.pumpAndSettle();
    expect(find.text('还没有观看记录'), findsOneWidget);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('欢迎来到 Reelo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('television navigation responds to directional keys and enter', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [televisionProvider.overrideWithValue(true)],
        child: const ReeloApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('下一场好戏，即将相遇'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
