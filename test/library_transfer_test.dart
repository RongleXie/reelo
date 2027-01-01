import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/app.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/data/library_repository.dart';
import 'package:reelo/data/library_transfer.dart';
import 'package:reelo/data/local_state_store.dart';
import 'package:reelo/domain/models.dart';
import 'package:reelo/features/library_transfer.dart';

class _MemoryStore extends LocalStateStore {
  Map<String, dynamic>? data;
  bool fail = false;
  bool failRead = false;
  bool conflict = false;
  int reads = 0;
  int writes = 0;
  Completer<void>? pendingRead;
  Completer<void>? pendingWrite;

  @override
  Future<Map<String, dynamic>?> read() async {
    reads++;
    await pendingRead?.future;
    if (failRead) throw StateError('read failed');
    return data;
  }

  @override
  Future<void> write(Map<String, dynamic> value) async {
    writes++;
    await pendingWrite?.future;
    if (conflict) throw const LocalStateConflict();
    if (fail) throw StateError('storage unavailable');
    data = value;
  }
}

const _id = 'hg:7712756416481610777';
late String _transferChannel;

LibrarySnapshot _snapshot(int day, String token, String favorite) =>
    LibrarySnapshot(
      favoriteWorkIds: {favorite},
      followedWorkIds: {favorite},
      followedEpisodeCounts: {favorite: day + 2},
      searchHistory: ['private terms'],
      autoPlay: false,
      lightTheme: true,
      playbackSpeed: 1.5,
      progressByWorkId: {
        _id: WatchProgress(
          workId: _id,
          episodeId: '$_id:v1_$token',
          position: Duration(seconds: day),
          duration: const Duration(minutes: 2),
          updatedAt: DateTime.utc(2024, 1, day),
        ),
      },
    );

ProviderContainer _container(_MemoryStore store) => ProviderContainer(
  overrides: [
    libraryProvider.overrideWith(() => LibraryController(store: store)),
  ],
);

List<String> _captureClipboardWrites() {
  final copies = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copies.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return copies;
}

List<String> _captureClipboardMethods() {
  final calls = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method.startsWith('Clipboard.')) calls.add(call.method);
    if (call.method == 'Clipboard.hasStrings') return {'value': false};
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return calls;
}

Future<void> _openTransferDialog(
  WidgetTester tester,
  ProviderContainer container,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: LibraryTransferTile())),
    ),
  );
  await tester.tap(find.text('手动同步片库'));
  await tester.pump();
  if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
    await tester.pumpAndSettle();
  }
}

Future<void> _openNativeTransferDialog(
  WidgetTester tester,
  ProviderContainer container,
) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
    call,
  ) async {
    if (call.method == 'create') {
      final args = call.arguments as Map<Object?, Object?>;
      expect(args['viewType'], 'reelo.secure_paste_button');
      _transferChannel = 'reelo.transfer/${args['id']}';
      return 1;
    }
    return null;
  });
  addTearDown(
    () =>
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null),
  );
  await _openTransferDialog(tester, container);
  await tester.pumpAndSettle();
}

Future<void> _emitNativePaste(
  String method,
  Object arguments, {
  String? channel,
}) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  await messenger.handlePlatformMessage(
    channel ?? _transferChannel,
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
    null,
  );
}

Future<void> _tapNativePasteButton(WidgetTester tester) async {
  await tester.tap(find.byType(OhosView));
  await tester.pump();
  await _emitNativePaste('pasteRequested', 1);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final older = _snapshot(1, 'oldoldold', 'summer-letter');
  final newer = _snapshot(2, 'newnewnew', _id);
  final code = LibraryTransfer.encode(newer);
  final transfer = LibraryTransfer.decode(code);

  for (final dismissedCorruption in [false, true]) {
    testWidgets('sync launcher preserves no-read hydration '
        '(dismissed corruption: $dismissedCorruption)', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _MemoryStore();
      if (dismissedCorruption) store.data = {'schemaVersion': 999};
      final container = ProviderContainer(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(DemoCatalogRepository()),
          libraryProvider.overrideWith(() => LibraryController(store: store)),
        ],
      );
      addTearDown(container.dispose);
      final clipboard = _captureClipboardMethods();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ReeloApp(),
        ),
      );
      await tester.pumpAndSettle();
      final hydration = container.read(libraryHydrationProvider);
      expect(hydration.asData?.value, dismissedCorruption);
      if (dismissedCorruption) {
        await tester.tap(find.byTooltip('关闭提示'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      for (var attempt = 0; attempt < 2; attempt++) {
        await tester.ensureVisible(find.byType(LibraryTransferTile));
        expect(
          container.read(libraryProvider.notifier).needsHydrationRecovery,
          isFalse,
        );
        await tester.tap(find.text('手动同步片库'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(container.read(libraryHydrationProvider), same(hydration));
        expect(find.byTooltip('关闭提示'), findsNothing);
        expect(store.reads, 1);
        expect(store.writes, 0);
      }
      await tester.tap(find.text('片库'));
      await tester.pumpAndSettle();
      expect(container.read(libraryHydrationProvider), same(hydration));
      expect(find.byTooltip('关闭提示'), findsNothing);
      expect(clipboard, everyElement('Clipboard.hasStrings'));
      expect(tester.takeException(), isNull);
    });
  }

  for (final (dismissedCorruption, completion) in [
    for (final dismissed in [false, true])
      for (final completion in [
        'failure',
        'corrupt',
        'late failure',
        'late success',
        'joined failure',
        'joined success',
      ])
        (dismissed, completion),
  ]) {
    final name = 'sync launcher publishes $completion';
    testWidgets('$name (dismissed corruption: $dismissedCorruption)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _MemoryStore();
      if (dismissedCorruption) store.data = {'schemaVersion': 999};
      final container = ProviderContainer(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(DemoCatalogRepository()),
          libraryProvider.overrideWith(() => LibraryController(store: store)),
        ],
      );
      addTearDown(container.dispose);
      final clipboard = _captureClipboardMethods();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ReeloApp(),
        ),
      );
      await tester.pumpAndSettle();
      final cachedHydration = container.read(libraryHydrationProvider);
      expect(cachedHydration.asData?.value, dismissedCorruption);
      const corruptNotice = '本地观看数据损坏，已使用空记录继续。收藏和观看进度需要重新建立。';
      if (dismissedCorruption) {
        expect(find.text(corruptNotice), findsOneWidget);
        await tester.tap(find.byTooltip('关闭提示'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      store.data = {
        'schemaVersion': 1,
        'favoriteWorkIds': ['summer-letter'],
      };
      store.conflict = true;
      final appearance = find.widgetWithText(SwitchListTile, '浅色外观');
      await tester.ensureVisible(appearance);
      await tester.tap(appearance);
      await tester.pumpAndSettle();
      final controller = container.read(libraryProvider.notifier);
      expect(controller.hasStorageConflict, isTrue);
      expect(controller.needsHydrationRecovery, isTrue);
      expect(container.read(libraryProvider).lightTheme, isFalse);
      expect(container.read(libraryHydrationProvider), same(cachedHydration));
      expect(find.text('重新读取'), findsOneWidget);
      expect(store.writes, 1);
      final writes = store.writes;
      final late = completion.startsWith('late');
      final joined = completion.startsWith('joined');
      final fails = completion.endsWith('failure');
      final corrupt = completion == 'corrupt';
      store.failRead = fails;
      if (corrupt) store.data = {'schemaVersion': 999};
      final durable = jsonEncode(store.data);
      if (late || joined) store.pendingRead = Completer<void>();
      if (joined) {
        await tester.tap(find.widgetWithText(TextButton, '重新读取'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(store.reads, 2);
        expect(controller.hasStorageConflict, isFalse);
        expect(controller.needsHydrationRecovery, isTrue);
      }
      await tester.ensureVisible(find.byType(LibraryTransferTile));
      await tester.tap(find.text('手动同步片库'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      if (late || joined) {
        expect(find.byType(AlertDialog), findsNothing);
        expect(store.reads, 2);
        if (late) {
          await tester.tap(find.text('片库'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byType(LibraryTransferTile), findsNothing);
        }
        store.pendingRead!.complete();
      }
      await tester.pumpAndSettle();
      expect(store.reads, 2);
      expect(
        identical(container.read(libraryHydrationProvider), cachedHydration),
        isFalse,
      );
      expect(controller.needsHydrationRecovery, fails);
      expect(store.writes, writes);
      expect(jsonEncode(store.data), durable);
      expect(clipboard, everyElement('Clipboard.hasStrings'));
      if (!fails && !late) {
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
      } else {
        expect(find.byType(AlertDialog), findsNothing);
      }
      if (!late) {
        await tester.tap(find.text('片库'));
        await tester.pumpAndSettle();
      }
      const readFailure = '本地观看数据暂时无法读取。重试成功前，收藏和进度无法保存。';
      expect(find.text(readFailure), fails ? findsOneWidget : findsNothing);
      expect(container.read(libraryHydrationProvider).hasError, fails);
      expect(controller.hasStorageConflict, isFalse);
      if (fails) {
        final retry = find.widgetWithText(TextButton, '重试');
        expect(retry, findsOneWidget);
        expect(tester.widget<TextButton>(retry).onPressed, isNotNull);
        expect(find.semantics.byLabel('重试'), findsOneWidget);
        store.failRead = false;
        store.conflict = false;
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(store.reads, 3);
        expect(find.text(readFailure), findsNothing);
      }
      expect(container.read(libraryHydrationProvider).asData?.value, corrupt);
      if (corrupt) {
        expect(find.text(corruptNotice), findsOneWidget);
        expect(find.semantics.byLabel(corruptNotice), findsOneWidget);
        await tester.tap(find.text('知道了'));
        await tester.pumpAndSettle();
      }
      expect(
        container.read(libraryProvider).favoriteWorkIds,
        corrupt ? isEmpty : {'summer-letter'},
      );
      expect(store.writes, writes);
      expect(jsonEncode(store.data), durable);
      expect(clipboard, everyElement('Clipboard.hasStrings'));
      store.conflict = false;
      final recoveredReads = store.reads;
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(LibraryTransferTile));
      await tester.tap(find.text('手动同步片库'));
      await tester.pumpAndSettle();
      expect(store.reads, recoveredReads);
      await tester.enterText(find.byType(TextField), code);
      await tester.pump();
      await tester.tap(find.text('预览合并'));
      await tester.pumpAndSettle();
      expect(find.text('确认合并'), findsOneWidget);
      final merge = find.widgetWithText(FilledButton, '合并片库');
      expect(tester.widget<FilledButton>(merge).onPressed, isNotNull);
      expect(store.writes, writes);
      await tester.tap(merge);
      await tester.pumpAndSettle();
      expect(store.writes, writes + 1);
      expect(container.read(libraryProvider).favoriteWorkIds, {
        if (!corrupt) 'summer-letter',
        _id,
      });
      expect(
        store.data?['favoriteWorkIds'],
        unorderedEquals([if (!corrupt) 'summer-letter', _id]),
      );
      expect(clipboard, everyElement('Clipboard.hasStrings'));
      expect(tester.takeException(), isNull);
    });
  }

  for (final (dismissCorruptNotice, completion) in [
    for (final dismissed in [false, true])
      for (final completion in [
        'failure before close',
        'failure after close',
        'success after close',
      ])
        (dismissed, completion),
  ]) {
    final initialState = dismissCorruptNotice
        ? ' after dismissed corruption'
        : '';
    final name = 'sync reread synchronizes shell on $completion';
    testWidgets('$name$initialState', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _MemoryStore();
      if (dismissCorruptNotice) store.data = {'schemaVersion': 999};
      final container = ProviderContainer(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(DemoCatalogRepository()),
          libraryProvider.overrideWith(() => LibraryController(store: store)),
        ],
      );
      addTearDown(container.dispose);
      final clipboardCalls = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method.startsWith('Clipboard.')) {
          clipboardCalls.add(call.method);
        }
        // EditableText probes availability when its state is initialized.
        if (call.method == 'Clipboard.hasStrings') return {'value': false};
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ReeloApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        await container.read(libraryHydrationProvider.future),
        dismissCorruptNotice,
      );
      if (dismissCorruptNotice) {
        const corrupt = '本地观看数据损坏，已使用空记录继续。收藏和观看进度需要重新建立。';
        expect(find.text(corrupt), findsOneWidget);
        await tester.tap(find.byTooltip('关闭提示'));
        await tester.pumpAndSettle();
        expect(find.text(corrupt), findsNothing);
      }
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(LibraryTransferTile));
      await tester.tap(find.text('手动同步片库'));
      await tester.pumpAndSettle();
      expect(clipboardCalls, everyElement('Clipboard.hasStrings'));
      await tester.enterText(find.byType(TextField), code);
      await tester.pump();
      await tester.tap(find.text('预览合并'));
      await tester.pumpAndSettle();
      expect(find.textContaining('新增 1 部收藏'), findsOneWidget);
      expect(clipboardCalls, everyElement('Clipboard.hasStrings'));
      final merge = find.widgetWithText(FilledButton, '合并片库');
      expect(tester.widget<FilledButton>(merge).onPressed, isNotNull);
      store.conflict = true;
      store.data = {
        'schemaVersion': 1,
        'favoriteWorkIds': ['summer-letter'],
      };
      await tester.tap(merge);
      await tester.pumpAndSettle();
      expect(find.text('其他标签页已更新片库，请重新读取后重做操作。'), findsOneWidget);
      final writes = store.writes;
      expect(clipboardCalls, everyElement('Clipboard.hasStrings'));
      final callsBeforeRecovery = clipboardCalls.length;
      final late = completion != 'failure before close';
      final fails = completion != 'success after close';
      store.failRead = fails;
      if (late) store.pendingRead = Completer<void>();
      final reload = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('重新读取'),
      );
      await tester.ensureVisible(reload);
      await tester.tap(reload);
      await tester.pump();
      if (late) {
        expect(find.text('正在读取'), findsOneWidget);
      }
      if (!late) {
        await tester.pumpAndSettle();
        expect(find.text('片库读取失败，请重新读取后重试'), findsOneWidget);
        expect(tester.widget<FilledButton>(merge).onPressed, isNull);
        expect(find.text('确认合并'), findsOneWidget);
        expect(find.textContaining('新增 1 部收藏'), findsOneWidget);
      }
      await tester.tap(find.text('取消'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.text('片库'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      if (late) store.pendingRead!.complete();
      await tester.pumpAndSettle();
      const readFailure = '本地观看数据暂时无法读取。重试成功前，收藏和进度无法保存。';
      expect(
        container.read(libraryProvider.notifier).hasStorageConflict,
        isFalse,
      );
      expect(find.text(readFailure), fails ? findsOneWidget : findsNothing);
      expect(container.read(libraryHydrationProvider).hasError, fails);
      if (fails) {
        final retry = find.widgetWithText(TextButton, '重试');
        expect(retry, findsOneWidget);
        expect(tester.widget<TextButton>(retry).onPressed, isNotNull);
        expect(find.semantics.byLabel('重试'), findsOneWidget);
        store.failRead = false;
        store.conflict = false;
        await tester.tap(retry);
        await tester.pumpAndSettle();
      }
      expect(find.text(readFailure), findsNothing);
      expect(container.read(libraryHydrationProvider).asData?.value, isFalse);
      expect(container.read(libraryProvider).favoriteWorkIds, {
        'summer-letter',
      });
      expect(store.data?['favoriteWorkIds'], ['summer-letter']);
      expect(store.writes, writes);
      expect(clipboardCalls.length, callsBeforeRecovery);
      expect(tester.takeException(), isNull);
      store.conflict = false;
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(LibraryTransferTile));
      expect(clipboardCalls.length, callsBeforeRecovery);
      await tester.tap(find.text('手动同步片库'));
      await tester.pumpAndSettle();
      // Reopening creates another EditableText and may probe availability.
      expect(clipboardCalls, everyElement('Clipboard.hasStrings'));
      await tester.enterText(find.byType(TextField), code);
      await tester.pump();
      await tester.tap(find.text('预览合并'));
      await tester.pumpAndSettle();
      expect(find.text('确认合并'), findsOneWidget);
      expect(tester.widget<FilledButton>(merge).onPressed, isNotNull);
      expect(store.writes, writes);
      await tester.tap(merge);
      await tester.pumpAndSettle();
      expect(store.writes, writes + 1);
      expect(container.read(libraryProvider).favoriteWorkIds, {
        'summer-letter',
        _id,
      });
      expect(clipboardCalls, everyElement('Clipboard.hasStrings'));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'late clipboard completion cannot announce sync success in a newer dialog',
    (tester) async {
      final store = _MemoryStore();
      final container = _container(store);
      addTearDown(container.dispose);
      await container
          .read(libraryProvider.notifier)
          .toggleFavorite('summer-letter');
      final completion = Completer<void>();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') await completion.future;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _openTransferDialog(tester, container);
      await tester.tap(find.text('复制本机同步码'));
      await tester.pump();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动同步片库'));
      await tester.pumpAndSettle();
      completion.complete();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('同步码已复制，请发送到自己的另一台设备'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'closed conflicting merge keeps a newer dialog and durable snapshot',
    (tester) async {
      final store = _MemoryStore();
      final container = _container(store);
      addTearDown(container.dispose);
      await _openTransferDialog(tester, container);
      await tester.enterText(find.byType(TextField), code);
      await tester.tap(find.text('预览合并'));
      await tester.pumpAndSettle();
      store.pendingWrite = Completer<void>();
      store.conflict = true;
      store.data = {
        'schemaVersion': 1,
        'favoriteWorkIds': ['summer-letter'],
      };
      await tester.tap(find.text('合并片库'));
      await tester.pump();
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(LibraryTransferTile));
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('新窗口')),
      );
      await tester.pumpAndSettle();
      store.pendingWrite!.complete();
      await tester.pumpAndSettle();
      expect(find.text('新窗口'), findsOneWidget);
      expect(find.textContaining('保存失败'), findsNothing);
      expect(store.data?['favoriteWorkIds'], ['summer-letter']);
      expect(store.writes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'merge conflicts reread without replay and recompute preview twice',
    (tester) async {
      final store = _MemoryStore();
      final container = _container(store);
      addTearDown(container.dispose);
      await _openTransferDialog(tester, container);
      await tester.enterText(find.byType(TextField), code);
      await tester.tap(find.text('预览合并'));
      await tester.pumpAndSettle();
      for (var attempt = 0; attempt < 2; attempt++) {
        store.conflict = true;
        store.data = {
          'schemaVersion': 1,
          'favoriteWorkIds': ['summer-letter', _id],
          'searchHistory': ['本地'],
        };
        await tester.tap(find.text('合并片库'));
        await tester.pumpAndSettle();
        expect(find.textContaining('其他标签页已更新片库'), findsOneWidget);
        expect(find.textContaining('保存失败'), findsNothing);
        expect(store.data?['favoriteWorkIds'], ['summer-letter', _id]);
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '合并片库'))
              .onPressed,
          isNull,
        );
        final writes = store.writes;
        store.failRead = true;
        await tester.tap(find.text('重新读取'));
        await tester.pumpAndSettle();
        expect(find.text('片库读取失败，请重新读取后重试'), findsOneWidget);
        store.failRead = false;
        await tester.tap(find.text('重新读取'));
        await tester.pumpAndSettle();
        expect(store.writes, writes);
        expect(find.text('确认合并'), findsOneWidget);
        expect(find.textContaining('新增 0 部收藏'), findsOneWidget);
        expect(container.read(libraryProvider).favoriteWorkIds, {
          'summer-letter',
          _id,
        });
      }
      store.conflict = false;
      await tester.tap(find.text('合并片库'));
      await tester.pumpAndSettle();
      expect(container.read(libraryProvider).favoriteWorkIds, {
        'summer-letter',
        _id,
      });
      expect(container.read(libraryProvider).searchHistory, ['本地']);
    },
  );

  testWidgets(
    'sync copy waiting for conflict offers reread and explicit export',
    (tester) async {
      final store = _MemoryStore();
      final container = _container(store);
      addTearDown(container.dispose);
      final library = container.read(libraryProvider.notifier);
      await library.toggleFavorite('summer-letter');
      final copies = _captureClipboardWrites();
      await _openTransferDialog(tester, container);
      await tester.enterText(find.byType(TextField), code);
      store.pendingWrite = Completer<void>();
      store.conflict = true;
      final write = expectLater(
        library.toggleFavorite(_id),
        throwsA(isA<LocalStateConflict>()),
      );
      await tester.pump();
      await tester.tap(find.text('复制本机同步码'));
      await tester.pump();
      store.pendingWrite!.complete();
      await tester.pumpAndSettle();
      await write;
      expect(copies, isEmpty);
      expect(find.textContaining('其他标签页已更新片库'), findsOneWidget);
      expect(find.textContaining('剪贴板权限'), findsNothing);
      final writes = store.writes;
      store.data = {
        'schemaVersion': 1,
        'favoriteWorkIds': ['rain-echo'],
      };
      store.failRead = true;
      await tester.tap(find.text('重新读取'));
      await tester.pumpAndSettle();
      expect(find.text('片库读取失败，请重新读取后重试'), findsOneWidget);
      store.failRead = false;
      await tester.tap(find.text('重新读取'));
      await tester.pumpAndSettle();
      expect(copies, isEmpty);
      expect(store.writes, writes);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        code,
      );
      await tester.tap(find.text('复制本机同步码'));
      await tester.pumpAndSettle();
      expect(LibraryTransfer.decode(copies.single).favorites, {'rain-echo'});
    },
  );

  testWidgets('closing sync during reread preserves a newer dialog', (
    tester,
  ) async {
    final store = _MemoryStore();
    final container = _container(store);
    addTearDown(container.dispose);
    await _openTransferDialog(tester, container);
    await tester.enterText(find.byType(TextField), code);
    await tester.tap(find.text('预览合并'));
    await tester.pumpAndSettle();
    store.conflict = true;
    await tester.tap(find.text('合并片库'));
    await tester.pumpAndSettle();
    store.pendingRead = Completer<void>();
    await tester.tap(find.text('重新读取'));
    await tester.pump();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '合并片库'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(LibraryTransferTile));
    showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(title: Text('新窗口')),
    );
    await tester.pumpAndSettle();
    store.pendingRead!.complete();
    await tester.pumpAndSettle();
    expect(find.text('新窗口'), findsOneWidget);
    expect(find.textContaining('已重新读取'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sync clipboard failure retains clipboard feedback', (
    tester,
  ) async {
    final store = _MemoryStore();
    final container = _container(store);
    addTearDown(container.dispose);
    await container
        .read(libraryProvider.notifier)
        .toggleFavorite('summer-letter');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        throw PlatformException(code: 'denied');
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await _openTransferDialog(tester, container);
    await tester.tap(find.text('复制本机同步码'));
    await tester.pumpAndSettle();
    expect(find.text('复制失败，请检查剪贴板权限'), findsOneWidget);
    expect(find.text('重新读取'), findsNothing);
  });

  test(
    'both directions merge favorites, use newer progress and keep local preferences',
    () {
      final first = transfer.mergeInto(
        older.copyWith(
          lightTheme: false,
          searchHistory: ['本地'],
          playbackSpeed: 1.25,
        ),
      );
      final other = LibraryTransfer.decode(
        LibraryTransfer.encode(older),
      ).mergeInto(newer);
      expect(first.favoriteWorkIds, {'summer-letter', _id});
      expect(first.followedWorkIds, {'summer-letter', _id});
      expect(other.favoriteWorkIds, first.favoriteWorkIds);
      expect(first.progressByWorkId[_id]?.episodeId, '$_id:v1_newnewnew');
      expect(other.progressByWorkId[_id]?.episodeId, '$_id:v1_newnewnew');
      expect(first.playbackSpeed, 1.25);
      expect(first.searchHistory, ['本地']);
      expect(first.lightTheme, isFalse);
      expect(first.followedEpisodeCounts, {'summer-letter': 3, _id: 4});
      expect(
        utf8.decode(base64Url.decode(code.split('.').last)),
        isNot(contains('private terms')),
      );
    },
  );

  test(
    'unknown versions, invalid dates, unrelated episodes and addresses fail validation',
    () {
      for (final malformed in [
        'Reelo2.a',
        'Reelo1.@',
        'Reelo1.A',
        'bad',
        'x' * (LibraryTransfer.maxLength + 1),
      ]) {
        expect(() => LibraryTransfer.decode(malformed), throwsFormatException);
      }
      for (final payload in [
        [
          ['https://example.com/media'],
          [],
        ],
        [
          ['summer-letter', 'summer-letter'],
          [],
        ],
        [
          [],
          [
            ['summer-letter', 'rain-echo-01', 0, 10, 10],
          ],
        ],
        [
          [],
          [
            [_id, '$_id:v1_abcdefgh', 15, 10, 10],
          ],
        ],
        [
          [],
          [
            [_id, '$_id:v1_abcdefgh', 5, 10, -1],
          ],
        ],
        [
          [],
          [
            [
              _id,
              '$_id:v1_abcdefgh',
              5,
              10,
              DateTime.utc(2099).microsecondsSinceEpoch,
            ],
          ],
        ],
        [
          [],
          [
            [_id, 'https://example.com/media', 5, 10, 10],
          ],
        ],
      ]) {
        final invalid =
            'Reelo1.${base64Url.encode(utf8.encode(jsonEncode(payload)))}';
        expect(() => LibraryTransfer.decode(invalid), throwsFormatException);
      }
    },
  );

  test('legacy transfer codes import without follow state', () {
    final legacyPayload = [
      ['summer-letter'],
      [
        [
          'summer-letter',
          'summer-letter-01',
          5000,
          45000,
          DateTime.utc(2026, 12, 18).microsecondsSinceEpoch,
        ],
      ],
    ];
    final code =
        'Reelo1.${base64Url.encode(utf8.encode(jsonEncode(legacyPayload)))}';
    final transfer = LibraryTransfer.decode(code);
    expect(transfer.favorites, {'summer-letter'});
    expect(transfer.followed, isEmpty);
    expect(transfer.followedEpisodeCounts, isEmpty);
    expect(
      transfer.progress['summer-letter']?.position,
      const Duration(seconds: 5),
    );
  });

  testWidgets(
    'follow-only codes copy, preview, merge and disable duplicate imports',
    (tester) async {
      final store = _MemoryStore();
      final container = _container(store);
      addTearDown(container.dispose);
      final copies = _captureClipboardWrites();
      final controller = container.read(libraryProvider.notifier);
      await controller.toggleFollow('summer-letter', availableEpisodeCount: 3);
      await _openTransferDialog(tester, container);
      await tester.tap(find.text('复制本机同步码'));
      await tester.pumpAndSettle();
      expect(LibraryTransfer.decode(copies.single).followed, {'summer-letter'});
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await controller.removeFollowed({'summer-letter'});
      Future<void> preview(String code) async {
        await _openTransferDialog(tester, container);
        await tester.enterText(find.byType(TextField), code);
        await tester.tap(find.text('预览合并'));
        await tester.pumpAndSettle();
      }

      await preview(copies.single);
      expect(find.textContaining('1 部追剧，'), findsOneWidget);
      await tester.tap(find.text('合并片库'));
      await tester.pumpAndSettle();
      final updated = LibraryTransfer.encode(
        const LibrarySnapshot(
          followedWorkIds: {'summer-letter'},
          followedEpisodeCounts: {'summer-letter': 5},
        ),
      );
      await preview(updated);
      expect(find.textContaining('更新 1 部追剧集数'), findsOneWidget);
      await tester.tap(find.text('合并片库'));
      await tester.pumpAndSettle();
      expect(
        container.read(libraryProvider).followedEpisodeCounts['summer-letter'],
        5,
      );
      await preview(updated);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '合并片库'))
            .onPressed,
        isNull,
      );
    },
  );

  test('follow updates carry episode counts between devices', () {
    final source = LibrarySnapshot(
      followedWorkIds: {'summer-letter'},
      followedEpisodeCounts: {'summer-letter': 8},
    );
    final merged = LibraryTransfer.decode(
      LibraryTransfer.encode(source),
    ).mergeInto(const LibrarySnapshot());
    expect(merged.followedWorkIds, {'summer-letter'});
    expect(merged.followedEpisodeCounts, {'summer-letter': 8});
  });

  test(
    'queued local changes survive import, write failure rolls back and retry persists',
    () async {
      final store = _MemoryStore();
      final container = _container(store);
      addTearDown(container.dispose);
      final controller = container.read(libraryProvider.notifier);
      await controller.toggleFavorite('rain-echo');
      store.fail = true;
      await expectLater(controller.mergeTransfer(transfer), throwsStateError);
      expect(container.read(libraryProvider).favoriteWorkIds, {'rain-echo'});
      store.fail = false;
      await Future.wait([
        controller.rememberSearch('本机'),
        controller.mergeTransfer(transfer),
      ]);
      final copy = _container(store);
      addTearDown(copy.dispose);
      await copy.read(libraryProvider.notifier).ensureReady();
      final result = copy.read(libraryProvider);
      expect(result.favoriteWorkIds, {'rain-echo', _id});
      expect(result.searchHistory, ['本机']);
      expect(
        result.progressByWorkId[_id]?.position,
        const Duration(seconds: 2),
      );
    },
  );

  test(
    'restart keeps newest progress across time zones and skips invalid rows',
    () async {
      final recent = {
        'workId': _id,
        'episodeId': '$_id:v1_newnewnew',
        'positionMs': 61000,
        'durationMs': 0,
        'updatedAt': '2025-01-01T00:00:01.123456Z',
      };
      final store = _MemoryStore()
        ..data = {
          'schemaVersion': 1,
          'favoriteWorkIds': ['summer-letter', _id],
          'progress': [
            recent,
            {
              ...recent,
              'positionMs': 1200,
              'updatedAt': '2025-01-01T08:00:01+08:00',
            },
            {
              ...recent,
              'workId': 'summer-letter',
              'episodeId': 'summer-letter-02',
              'positionMs': 12000,
              'updatedAt': '2024-11-02T14:30:00',
            },
            {
              ...recent,
              'workId': 'rain-echo',
              'episodeId': 'rain-echo-01',
              'positionMs': double.infinity,
            },
            {...recent, 'workId': 'city-blueprint', 'durationMs': 1e100},
          ],
        };
      final container = _container(store);
      addTearDown(container.dispose);
      final controller = container.read(libraryProvider.notifier);
      await controller.ensureReady();
      final library = container.read(libraryProvider);
      expect(
        library.progressByWorkId.keys,
        unorderedEquals([_id, 'summer-letter']),
      );
      expect(library.progressByWorkId[_id]?.position.inSeconds, 61);
      await controller.rememberSearch('本地');
      final rows = store.data!['progress'] as List;
      expect(
        rows.last['updatedAt'],
        DateTime(2024, 11, 2, 14, 30).toUtc().toIso8601String(),
      );
      final imported = LibraryTransfer.decode(LibraryTransfer.encode(library));
      expect(
        imported.progress[_id]?.updatedAt,
        DateTime.parse('2025-01-01T00:00:01.123456Z'),
      );
    },
  );

  test(
    'reimporting identical or older progress skips storage entirely',
    () async {
      final store = _MemoryStore();
      final container = _container(store);
      addTearDown(container.dispose);
      final controller = container.read(libraryProvider.notifier);
      await controller.mergeTransfer(transfer);
      final before = container.read(libraryProvider);
      store.fail = true;
      await controller.mergeTransfer(transfer);
      await controller.mergeTransfer(
        LibraryTransfer.decode(
          LibraryTransfer.encode(
            older.copyWith(
              favoriteWorkIds: {_id},
              followedWorkIds: const {},
              followedEpisodeCounts: const {},
            ),
          ),
        ),
      );
      expect(container.read(libraryProvider), same(before));
    },
  );

  testWidgets('copy waits for rollback and excludes unsaved favorites', (
    tester,
  ) async {
    final store = _MemoryStore();
    final container = _container(store);
    addTearDown(container.dispose);
    final controller = container.read(libraryProvider.notifier);
    await controller.toggleFavorite('summer-letter');
    final copies = _captureClipboardWrites();
    await _openTransferDialog(tester, container);
    store.pendingWrite = Completer<void>();
    store.fail = true;
    final failure = expectLater(
      controller.toggleFavorite(_id),
      throwsStateError,
    );
    await tester.pumpAndSettle();
    expect(container.read(libraryProvider).isFavorite(_id), isTrue);
    await tester.tap(find.text('复制本机同步码'));
    await tester.pump();
    final prematureCopies = copies.length;
    store.pendingWrite!.complete();
    await tester.pumpAndSettle();
    await failure;
    expect(prematureCopies, 0);
    expect(LibraryTransfer.decode(copies.single).favorites, {'summer-letter'});
  });

  testWidgets('closing during a pending copy cancels the clipboard write', (
    tester,
  ) async {
    final store = _MemoryStore()..pendingWrite = Completer<void>();
    final container = _container(store);
    addTearDown(container.dispose);
    final copies = _captureClipboardWrites();
    final write = container.read(libraryProvider.notifier).toggleFavorite(_id);
    await _openTransferDialog(tester, container);
    await tester.tap(find.text('复制本机同步码'));
    await tester.pump();
    await tester.tap(find.text('取消'));
    store.pendingWrite!.complete();
    await tester.pumpAndSettle();
    await write;
    expect(copies, isEmpty);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('a stalled copy can be retried after all queued changes settle', (
    tester,
  ) async {
    final store = _MemoryStore()..pendingWrite = Completer<void>();
    final container = _container(store);
    addTearDown(container.dispose);
    final copies = _captureClipboardWrites();
    final controller = container.read(libraryProvider.notifier);
    final writes = Future.wait([
      controller.toggleFavorite('summer-letter'),
      controller.toggleFavorite(_id),
    ]);
    await _openTransferDialog(tester, container);
    await tester.tap(find.text('复制本机同步码'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('片库仍在保存，请稍后重试'), findsOneWidget);
    store.pendingWrite!.complete();
    await tester.pumpAndSettle();
    await writes;
    expect(copies, isEmpty);
    await tester.tap(find.text('复制本机同步码'));
    await tester.pumpAndSettle();
    expect(LibraryTransfer.decode(copies.single).favorites, {
      'summer-letter',
      _id,
    });
  });

  testWidgets('retrying sync recovers the library and clears the read error', (
    tester,
  ) async {
    final store = _MemoryStore()..failRead = true;
    final container = _container(store);
    addTearDown(container.dispose);
    await expectLater(
      container.read(libraryHydrationProvider.future),
      throwsStateError,
    );
    await _openTransferDialog(tester, container);
    expect(find.text('片库读取失败，请重试'), findsOneWidget);
    store.failRead = false;
    store.data = {
      'schemaVersion': 1,
      'favoriteWorkIds': [_id],
    };
    await tester.tap(find.text('手动同步片库'));
    await tester.pumpAndSettle();
    expect(find.textContaining('本机有 1 部收藏'), findsOneWidget);
    expect(await container.read(libraryHydrationProvider.future), isFalse);
  });

  testWidgets('a slow read opens only one dialog after repeated taps', (
    tester,
  ) async {
    final store = _MemoryStore()..pendingRead = Completer<void>();
    final container = _container(store);
    addTearDown(container.dispose);
    await _openTransferDialog(tester, container);
    await tester.tap(find.text('手动同步片库'));
    store.pendingRead!.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  for (final fail in [true, false]) {
    testWidgets(
      'closing a slow merge keeps the next route and reports its result (fail=$fail)',
      (tester) async {
        final store = _MemoryStore()
          ..pendingWrite = Completer<void>()
          ..fail = fail;
        final container = _container(store);
        addTearDown(container.dispose);
        await _openTransferDialog(tester, container);
        await tester.enterText(find.byType(TextField), code);
        await tester.tap(find.text('预览合并'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('合并片库'));
        await tester.tap(find.text('合并片库'));
        await tester.pump(const Duration(seconds: 6));
        expect(find.textContaining('新增 0 部收藏'), findsNothing);
        if (fail) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.tap(find.text('手动同步片库'));
          await tester.pumpAndSettle();
          expect(find.byType(TextField), findsOneWidget);
        } else {
          await tester.tap(find.text('关闭'));
        }
        store.pendingWrite!.complete();
        await tester.pumpAndSettle();
        expect(store.writes, 1);
        expect(find.textContaining(fail ? '保存失败' : '片库已合并'), findsOneWidget);
        expect(container.read(libraryProvider).isFavorite(_id), !fail);
        expect(find.byType(AlertDialog), fail ? findsOneWidget : findsNothing);
      },
    );
  }

  testWidgets('failed import keeps the preview for a single successful retry', (
    tester,
  ) async {
    final store = _MemoryStore()..fail = true;
    final container = _container(store);
    addTearDown(container.dispose);
    await _openTransferDialog(tester, container);
    await tester.enterText(find.byType(TextField), code);
    await tester.tap(find.text('预览合并'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('合并片库'));
    await tester.pumpAndSettle();
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(find.textContaining('新增 1 部收藏'), findsOneWidget);
    expect(container.read(libraryProvider).favoriteWorkIds, isEmpty);
    store.fail = false;
    await tester.tap(find.text('合并片库'));
    await tester.pumpAndSettle();
    expect(find.text('片库已合并'), findsOneWidget);
    expect(store.data!['favoriteWorkIds'], [_id]);
  });

  testWidgets('preview leaves state untouched until explicit confirmation', (
    tester,
  ) async {
    final store = _MemoryStore();
    final container = _container(store);
    addTearDown(container.dispose);
    await _openTransferDialog(tester, container);
    await tester.enterText(find.byType(TextField), 'bad');
    await tester.tap(find.text('预览合并'));
    await tester.pumpAndSettle();
    expect(find.textContaining('同步码无效'), findsOneWidget);
    await tester.enterText(find.byType(TextField), code);
    await tester.tap(find.text('预览合并'));
    await tester.pumpAndSettle();
    expect(find.textContaining('新增 1 部收藏'), findsOneWidget);
    expect(store.data, isNull);
    await tester.tap(find.text('合并片库'));
    await tester.pumpAndSettle();
    expect(find.text('片库已合并'), findsOneWidget);
    expect(container.read(libraryProvider).isFavorite(_id), isTrue);
  });

  testWidgets('OHOS secure paste validates the code before preview', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final store = _MemoryStore();
    final container = _container(store);
    addTearDown(container.dispose);

    await _openNativeTransferDialog(tester, container);
    expect(find.byType(OhosView), findsOneWidget);
    await _tapNativePasteButton(tester);
    await _emitNativePaste('pasteCode', [1, code]);
    await tester.pumpAndSettle();

    expect(find.text('确认合并'), findsOneWidget);
    expect(find.textContaining('新增 1 部收藏'), findsOneWidget);
    expect(find.text(code), findsNothing);
    expect(store.data, isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'cancelling the OHOS paste action leaves manual entry available',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final container = _container(_MemoryStore());
      addTearDown(container.dispose);
      await _openNativeTransferDialog(tester, container);
      // System paste cancellation produces no native callback.
      await tester.tap(find.byType(OhosView));
      await tester.pumpAndSettle();

      expect(find.text('确认合并'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('同步码无效，请检查是否完整'), findsNothing);
      expect(find.text('粘贴授权未通过，请手动输入同步码'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('an authorized result is ignored after the user edits manually', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final container = _container(_MemoryStore());
    addTearDown(container.dispose);

    await _openNativeTransferDialog(tester, container);
    await _tapNativePasteButton(tester);
    await tester.enterText(find.byType(TextField), 'manual entry');
    await _emitNativePaste('pasteCode', [1, code]);
    await tester.pumpAndSettle();

    expect(find.text('确认合并'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'manual entry',
    );
    debugDefaultTargetPlatformOverride = null;
  });

  for (final error in {
    'pasteDenied': '粘贴授权未通过',
    'pasteEmpty': '剪贴板为空',
    'pasteOversized': '同步码过长',
    'pasteInvalid': '剪贴板内容不是有效同步码',
    'pasteFailed': '读取剪贴板失败',
  }.entries) {
    testWidgets('${error.key} reports a safe paste error', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final container = _container(_MemoryStore());
      addTearDown(container.dispose);
      await _openNativeTransferDialog(tester, container);
      await _tapNativePasteButton(tester);
      await _emitNativePaste(error.key, 1);
      await tester.pumpAndSettle();

      expect(find.textContaining(error.value), findsOneWidget);
      expect(find.text('确认合并'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a stale native paste cannot replace a newer request', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final container = _container(_MemoryStore());
    addTearDown(container.dispose);

    await _openNativeTransferDialog(tester, container);
    await _tapNativePasteButton(tester);
    await _emitNativePaste('pasteRequested', 2);
    await _emitNativePaste('pasteCode', [1, code]);
    await tester.pumpAndSettle();
    expect(find.text('确认合并'), findsNothing);
    await _emitNativePaste('pasteCode', [2, code]);
    await tester.pumpAndSettle();
    expect(find.text('确认合并'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'reopening ignores the previous view and rejects malformed codes',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.ohos;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final store = _MemoryStore();
      final container = _container(store);
      addTearDown(container.dispose);
      await _openNativeTransferDialog(tester, container);
      await _tapNativePasteButton(tester);
      final oldChannel = _transferChannel;
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动同步片库'));
      await tester.pumpAndSettle();
      expect(_transferChannel, isNot(oldChannel));
      await _tapNativePasteButton(tester);
      await _emitNativePaste('pasteCode', [1, code], channel: oldChannel);
      await _emitNativePaste('pasteCode', [1, 'Reelo1.@']);
      await _emitNativePaste('pasteCode', [1, code]);
      await tester.pumpAndSettle();
      expect(find.textContaining('同步码无效'), findsOneWidget);
      expect(find.text('确认合并'), findsNothing);
      expect(store.data, isNull);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('other platforms read clipboard only when paste is requested', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final container = _container(_MemoryStore());
    addTearDown(container.dispose);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call.method);
      if (call.method == 'Clipboard.getData') return {'text': code};
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await _openTransferDialog(tester, container);
    expect(calls, isNot(contains('Clipboard.getData')));
    await tester.tap(find.text('粘贴同步码并预览'));
    await tester.pumpAndSettle();

    expect(
      calls.where((method) => method == 'Clipboard.getData'),
      hasLength(1),
    );
    expect(find.text('确认合并'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('unrelated clipboard contents are never shown to the user', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final container = _container(_MemoryStore());
    addTearDown(container.dispose);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        return {'text': 'private clipboard text'};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await _openTransferDialog(tester, container);
    await tester.tap(find.text('粘贴同步码并预览'));
    await tester.pumpAndSettle();

    expect(find.text('同步码无效，请检查是否完整'), findsOneWidget);
    expect(find.textContaining('private clipboard text'), findsNothing);
    expect(find.text('确认合并'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
