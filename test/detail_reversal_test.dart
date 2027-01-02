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
        expect(find.text('片库'), findsNothing);
        for (final title in before.keys) {
          expect(_sectionOpacity(tester, title), greaterThan(.15));
          expect(
            find.ancestor(
              of: find.text(title),
              matching: find.byWidgetPredicate(
                (widget) => widget is IgnorePointer && widget.ignoring,
              ),
            ),
            findsWidgets,
          );
        }
        expect(
          find.ancestor(
            of: find.byType(DetailPage),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is ColoredBox && widget.color == reeloBackground,
            ),
          ),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 32));
        if (find.byType(DetailPage).evaluate().isNotEmpty) {
          for (final title in before.keys) {
            expect(_sectionOpacity(tester, title), greaterThan(.15));
          }
        }
        await tester.pumpAndSettle();
        expect(find.byType(DetailPage), findsNothing);
        await tester.tap(find.text('片库'));
        await tester.pumpAndSettle();
        expect(find.byType(LibraryPage), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
