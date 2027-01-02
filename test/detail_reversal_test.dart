import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/app.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/core/router.dart';
import 'package:reelo/core/theme.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/features/pages.dart';

double _sectionOpacity(WidgetTester tester, String title) => tester
    .widget<Opacity>(
      find.ancestor(of: find.text(title), matching: find.byType(Opacity)).first,
    )
    .opacity;

void main() {
  for (final width in [320.0, 390.0]) {
    for (final quickBack in [false, true]) {
      testWidgets('featured detail retains lower content on return at $width '
          '(interrupted entry: $quickBack)', (tester) async {
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const storage = MethodChannel('reelo.storage');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(storage, (_) async => null);
        addTearDown(() => messenger.setMockMethodCallHandler(storage, null));
        final container = ProviderContainer(
          overrides: [
            catalogRepositoryProvider.overrideWithValue(
              DemoCatalogRepository(),
            ),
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
        await tester.tap(find.text('查看详情'));
        await tester.pump();
        if (quickBack) {
          await tester.pump(const Duration(milliseconds: 176));
        } else {
          await tester.pumpAndSettle();
        }
        final before = {
          for (final title in ['剧情简介', '选集'])
            title: _sectionOpacity(tester, title),
        };
        final route = ModalRoute.of(tester.element(find.byType(DetailPage)))!;
        var completed = false;
        route.completed.then((_) => completed = true);
        void expectReadableFrame(int elapsed) {
          final detail = find.byType(DetailPage);
          final alphas = {
            for (final title in before.keys)
              title: detail.evaluate().isEmpty
                  ? null
                  : _sectionOpacity(tester, title),
          };
          debugPrint(
            'detailReturn width=$width interrupted=$quickBack '
            'elapsedMs=$elapsed status=${route.animation!.status} '
            'value=${route.animation!.value} completed=$completed '
            'alpha=$alphas',
          );
          if (detail.evaluate().isEmpty) {
            expect(find.text('查看详情').hitTestable(), findsOneWidget);
            return;
          }
          expect(completed, isFalse);
          expect(
            find.descendant(
              of: detail,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Hero && widget.tag == 'poster-summer-letter',
              ),
            ),
            findsOneWidget,
          );
          for (final title in before.keys) {
            expect(alphas[title], greaterThan(.15));
            expect(alphas[title], lessThanOrEqualTo(before[title]! + .001));
            if (quickBack && elapsed >= 136) {
              expect(alphas[title], closeTo(before[title]! * .2, .001));
            }
            expect(
              find.ancestor(
                of: find.text(title),
                matching: find.byWidgetPredicate(
                  (widget) => widget is IgnorePointer && widget.ignoring,
                ),
              ),
              findsWidgets,
            );
            expect(
              find.ancestor(
                of: find.text(title),
                matching: find.byWidgetPredicate(
                  (widget) => widget is ExcludeFocus && widget.excluding,
                ),
              ),
              findsWidgets,
            );
          }
          expect(
            find.ancestor(
              of: detail,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is ColoredBox && widget.color == reeloBackground,
              ),
            ),
            findsOneWidget,
          );
          expect(find.text('片库'), findsNothing);
        }

        container.read(routerProvider).pop();
        await tester.pump();
        for (final title in before.keys) {
          expect(
            _sectionOpacity(tester, title),
            closeTo(before[title]!, .001),
            reason: '$title must remain continuous when direction changes',
          );
        }
        await tester.pump(const Duration(milliseconds: 112));
        expect(find.byType(DetailPage), findsOneWidget);
        expectReadableFrame(112);
        var elapsed = 112;
        for (final delta in [8, 8, 8, 7, 1]) {
          elapsed += delta;
          await tester.pump(Duration(milliseconds: delta));
          expectReadableFrame(elapsed);
        }
        if (quickBack) {
          expect(route.animation!.value, 0);
          // The pinned simulation finishes only at time > duration. Advance
          // one microsecond past the endpoint, checking every cleanup frame.
          await tester.pump(const Duration(microseconds: 1));
          expect(route.animation!.status, AnimationStatus.dismissed);
          expectReadableFrame(144);
          await tester.pump();
          expectReadableFrame(144);
        } else {
          await tester.pump(const Duration(microseconds: 36001));
          await tester.pump();
        }
        expect(find.byType(DetailPage), findsNothing);
        await tester.pump();
        expect(completed, isTrue);
        expect(find.text('查看详情').hitTestable(), findsOneWidget);
        expect(
          find.byKey(const ValueKey('floating-dock-片库')).hitTestable(),
          findsOneWidget,
        );
        await tester.tap(find.text('片库'));
        await tester.pumpAndSettle();
        expect(find.byType(LibraryPage), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
