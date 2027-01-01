import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/app.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/data/catalog_repository.dart';
import 'package:reelo/data/library_backup.dart';
import 'package:reelo/data/library_repository.dart';
import 'package:reelo/data/local_state_store.dart';
import 'package:reelo/domain/models.dart';
import 'package:reelo/features/library_backup.dart';

class _BackupStore extends LocalStateStore {
  Map<String, dynamic>? data;
  bool failWrites = false;
  bool conflict = false;
  bool failRead = false;
  int writes = 0;
  Completer<void>? pendingRead;
  Completer<void>? pendingWrite;

  @override
  Future<Map<String, dynamic>?> read() async {
    await pendingRead?.future;
    if (failRead) throw StateError('read failed');
    return data;
  }

  @override
  Future<void> write(Map<String, dynamic> value) async {
    writes++;
    await pendingWrite?.future;
    if (conflict) throw const LocalStateConflict();
    if (failWrites) throw StateError('storage unavailable');
    data = Map<String, dynamic>.from(value);
  }
}

Future<void> _openBackupDialog(
  WidgetTester tester,
  ProviderContainer container,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(body: ListView(children: [const LibraryBackupTile()])),
      ),
    ),
  );
  await tester.tap(find.text('完整备份与恢复'));
  await _pumpDialogTransition(tester);
}

Future<void> _pumpDialogTransition(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

String _backupCode() => LibraryBackup.encode(
  LibrarySnapshot(
    favoriteWorkIds: const {'rain-echo'},
    followedWorkIds: const {'rain-echo'},
    followedEpisodeCounts: const {'rain-echo': 3},
    searchHistory: const ['雨声'],
    autoPlay: false,
    playbackSpeed: 1.5,
  ),
);

Future<void> _confirmRestore(WidgetTester tester) async {
  await tester.pump();
  expect(find.textContaining('已解析 1 部收藏'), findsOneWidget);
  final restore = find.widgetWithText(FilledButton, '恢复备份');
  expect(restore, findsOneWidget);
  expect(tester.widget<FilledButton>(restore).onPressed, isNotNull);
  await tester.tap(restore);
  await _pumpDialogTransition(tester);
  final confirmation = find.ancestor(
    of: find.text('覆盖本机片库？'),
    matching: find.byType(AlertDialog),
  );
  expect(confirmation, findsOneWidget);
  final confirm = find.descendant(
    of: confirmation,
    matching: find.widgetWithText(FilledButton, '恢复'),
  );
  expect(confirm, findsOneWidget);
  expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
  await tester.tap(confirm);
  await _pumpDialogTransition(tester);
}

void main() {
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
    final name = 'backup reread synchronizes shell on $completion';
    testWidgets('$name$initialState', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _BackupStore();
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
      await tester.ensureVisible(find.byType(LibraryBackupTile));
      await tester.tap(find.text('完整备份与恢复'));
      // The launching tile stays busy until this dialog closes.
      await _pumpDialogTransition(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(clipboardCalls, everyElement('Clipboard.hasStrings'));
      final code = _backupCode();
      await tester.enterText(find.byType(TextField), code);
      await _pumpDialogTransition(tester);
      expect(clipboardCalls, everyElement('Clipboard.hasStrings'));
      store.conflict = true;
      store.data = {
        'schemaVersion': 1,
        'favoriteWorkIds': ['summer-letter'],
      };
      await _confirmRestore(tester);
      expect(find.textContaining('其他标签页已更新片库，'), findsOneWidget);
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
        await _pumpDialogTransition(tester);
        expect(find.text('片库读取失败，请重新读取后重试'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, '恢复备份'))
              .onPressed,
          isNull,
        );
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          code,
        );
        expect(find.textContaining('已解析 1 部收藏'), findsOneWidget);
      }
      await tester.tap(find.text('关闭'));
      await _pumpDialogTransition(tester);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.text('片库'));
      await _pumpDialogTransition(tester);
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
      await tester.ensureVisible(find.byType(LibraryBackupTile));
      expect(clipboardCalls.length, callsBeforeRecovery);
      await tester.tap(find.text('完整备份与恢复'));
      await _pumpDialogTransition(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      // Reopening creates another EditableText and may probe availability.
      expect(clipboardCalls, everyElement('Clipboard.hasStrings'));
      await tester.enterText(find.byType(TextField), code);
      await tester.pump();
      expect(find.text('覆盖本机片库？'), findsNothing);
      expect(store.writes, writes);
      await _confirmRestore(tester);
      expect(store.writes, writes + 1);
      expect(store.data?['favoriteWorkIds'], ['rain-echo']);
      expect(clipboardCalls, everyElement('Clipboard.hasStrings'));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'backup stalled copy retains pending feedback and explicit retry',
    (tester) async {
      final store = _BackupStore();
      final container = ProviderContainer(
        overrides: [
          libraryProvider.overrideWith(() => LibraryController(store: store)),
        ],
      );
      addTearDown(container.dispose);
      final library = container.read(libraryProvider.notifier);
      await library.ensureReady();
      await _openBackupDialog(tester, container);
      var copies = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copies++;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      store.pendingWrite = Completer<void>();
      final write = library.toggleFavorite('summer-letter');
      await tester.tap(find.text('复制完整备份'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('片库仍在保存，请稍后重试'), findsOneWidget);
      expect(find.text('重新读取'), findsNothing);
      store.pendingWrite!.complete();
      await _pumpDialogTransition(tester);
      await write;
      expect(copies, 0);
      await tester.tap(find.text('复制完整备份'));
      await _pumpDialogTransition(tester);
      expect(copies, 1);
      expect(find.text('完整备份已复制到剪贴板'), findsOneWidget);
    },
  );

  testWidgets(
    'late clipboard completion cannot announce backup success in a newer dialog',
    (tester) async {
      final container = ProviderContainer(
        overrides: [
          libraryProvider.overrideWith(
            () => LibraryController(store: _BackupStore()),
          ),
        ],
      );
      addTearDown(container.dispose);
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
      await _openBackupDialog(tester, container);
      await tester.tap(find.text('复制完整备份'));
      await tester.pump();
      await tester.tap(find.text('关闭'));
      await _pumpDialogTransition(tester);
      await tester.tap(find.text('完整备份与恢复'));
      await _pumpDialogTransition(tester);
      completion.complete();
      await _pumpDialogTransition(tester);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('完整备份已复制到剪贴板'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('backup conflicts require reread and fresh confirmation twice', (
    tester,
  ) async {
    final store = _BackupStore();
    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(() => LibraryController(store: store)),
      ],
    );
    addTearDown(container.dispose);
    await _openBackupDialog(tester, container);
    final code = _backupCode();
    await tester.enterText(find.byType(TextField), code);
    for (var attempt = 0; attempt < 2; attempt++) {
      store.conflict = true;
      store.data = {
        'schemaVersion': 1,
        'favoriteWorkIds': ['summer-letter'],
      };
      await _confirmRestore(tester);
      expect(find.textContaining('其他标签页已更新片库'), findsOneWidget);
      expect(find.text('备份恢复失败，请检查设备存储'), findsNothing);
      expect(store.data?['favoriteWorkIds'], ['summer-letter']);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '恢复备份'))
            .onPressed,
        isNull,
      );
      final writes = store.writes;
      store.failRead = true;
      await tester.ensureVisible(find.text('重新读取'));
      await tester.tap(find.text('重新读取'));
      await _pumpDialogTransition(tester);
      expect(find.text('片库读取失败，请重新读取后重试'), findsOneWidget);
      store.failRead = false;
      await tester.tap(find.text('重新读取'));
      await _pumpDialogTransition(tester);
      expect(store.writes, writes);
      expect(container.read(libraryProvider).favoriteWorkIds, {
        'summer-letter',
      });
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        code,
      );
      expect(find.textContaining('已解析 1 部收藏'), findsOneWidget);
      expect(find.text('覆盖本机片库？'), findsNothing);
    }
    store.conflict = false;
    await tester.tap(find.text('恢复备份'));
    await _pumpDialogTransition(tester);
    expect(find.text('覆盖本机片库？'), findsOneWidget);
    expect(store.data?['favoriteWorkIds'], ['summer-letter']);
    await tester.tap(find.text('恢复'));
    await _pumpDialogTransition(tester);
    expect(store.data?['favoriteWorkIds'], ['rain-echo']);
  });

  testWidgets(
    'backup copy waiting on a conflicting write offers explicit reread',
    (tester) async {
      final store = _BackupStore();
      final container = ProviderContainer(
        overrides: [
          libraryProvider.overrideWith(() => LibraryController(store: store)),
        ],
      );
      addTearDown(container.dispose);
      final library = container.read(libraryProvider.notifier);
      await library.ensureReady();
      await _openBackupDialog(tester, container);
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
      store.pendingWrite = Completer<void>();
      store.conflict = true;
      final write = expectLater(
        library.toggleFavorite('rain-echo'),
        throwsA(isA<LocalStateConflict>()),
      );
      await tester.pump();
      await tester.tap(find.text('复制完整备份'));
      await tester.pump();
      store.pendingWrite!.complete();
      await _pumpDialogTransition(tester);
      await write;
      expect(copies, isEmpty);
      expect(find.textContaining('其他标签页已更新片库'), findsOneWidget);
      expect(find.textContaining('剪贴板权限'), findsNothing);
      final writes = store.writes;
      await tester.ensureVisible(find.text('重新读取'));
      await tester.tap(find.text('重新读取'));
      await _pumpDialogTransition(tester);
      expect(copies, isEmpty);
      expect(store.writes, writes);
      await tester.ensureVisible(find.text('复制完整备份'));
      await tester.tap(find.text('复制完整备份'));
      await _pumpDialogTransition(tester);
      expect(copies, hasLength(1));
      expect(
        LibraryBackup.decode(copies.single).snapshot.favoriteWorkIds,
        isEmpty,
      );
    },
  );

  for (final operation in ['copy', 'reload', 'restore']) {
    testWidgets('closing backup during $operation ignores late completion', (
      tester,
    ) async {
      final store = _BackupStore();
      final container = ProviderContainer(
        overrides: [
          libraryProvider.overrideWith(() => LibraryController(store: store)),
        ],
      );
      addTearDown(container.dispose);
      final library = container.read(libraryProvider.notifier);
      await library.ensureReady();
      await _openBackupDialog(tester, container);
      var copies = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copies++;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      Future<void>? write;
      if (operation == 'reload') {
        store.conflict = true;
        await tester.enterText(find.byType(TextField), _backupCode());
        await _confirmRestore(tester);
        store.pendingRead = Completer<void>();
        await tester.ensureVisible(find.text('重新读取'));
        await tester.tap(find.text('重新读取'));
      } else {
        store.pendingWrite = Completer<void>();
        if (operation == 'copy') {
          write = library.toggleFavorite('summer-letter');
          await tester.tap(find.text('复制完整备份'));
        } else {
          await tester.enterText(find.byType(TextField), _backupCode());
          await _confirmRestore(tester);
        }
      }
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '恢复备份'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('关闭'));
      await _pumpDialogTransition(tester);
      await tester.tap(find.text('完整备份与恢复'));
      await _pumpDialogTransition(tester);
      store.pendingRead?.complete();
      store.pendingWrite?.complete();
      await _pumpDialogTransition(tester);
      if (write != null) await write;
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('完整备份已恢复'), findsNothing);
      expect(find.text('完整备份已复制到剪贴板'), findsNothing);
      expect(copies, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('backup clipboard failure retains clipboard feedback', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(
          () => LibraryController(store: _BackupStore()),
        ),
      ],
    );
    addTearDown(container.dispose);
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
    await _openBackupDialog(tester, container);
    await tester.tap(find.text('复制完整备份'));
    await _pumpDialogTransition(tester);
    expect(find.text('备份复制失败，请检查剪贴板权限'), findsOneWidget);
    expect(find.text('重新读取'), findsNothing);
  });

  testWidgets('backup preview confirms replacement and persists the snapshot', (
    tester,
  ) async {
    final store = _BackupStore();
    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(() => LibraryController(store: store)),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(libraryProvider.notifier);
    await controller.ensureReady();
    await controller.toggleFavorite('summer-letter');

    await _openBackupDialog(tester, container);
    expect(find.text('备份码未加密，请只保存到可信位置。'), findsOneWidget);
    await tester.enterText(find.byType(TextField), _backupCode());
    await _pumpDialogTransition(tester);
    expect(find.textContaining('已解析 1 部收藏'), findsOneWidget);

    await _confirmRestore(tester);

    final restored = container.read(libraryProvider);
    expect(restored.favoriteWorkIds, {'rain-echo'});
    expect(restored.followedWorkIds, {'rain-echo'});
    expect(restored.searchHistory, ['雨声']);
    expect(restored.autoPlay, isFalse);
    expect(restored.playbackSpeed, 1.5);
    expect(store.data?['favoriteWorkIds'], ['rain-echo']);
  });

  testWidgets(
    'backup copies and reads the complete snapshot through clipboard',
    (tester) async {
      final store = _BackupStore();
      final container = ProviderContainer(
        overrides: [
          libraryProvider.overrideWith(() => LibraryController(store: store)),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(libraryProvider.notifier);
      await controller.ensureReady();
      await controller.toggleFavorite('summer-letter');
      await controller.rememberSearch('夏风');

      String? clipboardText;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String;
        } else if (call.method == 'Clipboard.getData') {
          return {'text': clipboardText};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await _openBackupDialog(tester, container);
      await tester.tap(find.text('复制完整备份'));
      await _pumpDialogTransition(tester);
      expect(clipboardText, isNotNull);
      final exported = LibraryBackup.decode(clipboardText!).snapshot;
      expect(exported.favoriteWorkIds, {'summer-letter'});
      expect(exported.searchHistory, ['夏风']);

      clipboardText = _backupCode();
      await tester.tap(find.text('从剪贴板读取备份'));
      await _pumpDialogTransition(tester);
      expect(find.textContaining('已解析 1 部收藏'), findsOneWidget);

      await _confirmRestore(tester);
      expect(container.read(libraryProvider).favoriteWorkIds, {'rain-echo'});
    },
  );

  testWidgets('closing while reading backup clipboard ignores late response', (
    tester,
  ) async {
    final store = _BackupStore();
    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(() => LibraryController(store: store)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(libraryProvider.notifier).ensureReady();

    final clipboardRead = Completer<Object?>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return clipboardRead.future;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await _openBackupDialog(tester, container);
    await tester.tap(find.text('从剪贴板读取备份'));
    await tester.pump();
    await tester.tap(find.text('关闭'));
    await _pumpDialogTransition(tester);
    expect(find.byType(AlertDialog), findsNothing);

    clipboardRead.complete({'text': _backupCode()});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed backup restore rolls back and can be retried', (
    tester,
  ) async {
    final store = _BackupStore();
    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(() => LibraryController(store: store)),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(libraryProvider.notifier);
    await controller.ensureReady();
    await controller.toggleFavorite('summer-letter');
    final previousData = Map<String, dynamic>.from(store.data!);

    await _openBackupDialog(tester, container);
    await tester.enterText(find.byType(TextField), _backupCode());
    await _pumpDialogTransition(tester);
    store.failWrites = true;
    await _confirmRestore(tester);

    expect(container.read(libraryProvider).favoriteWorkIds, {'summer-letter'});
    expect(store.data, previousData);
    expect(find.text('备份恢复失败，请检查设备存储'), findsOneWidget);

    store.failWrites = false;
    await _confirmRestore(tester);
    expect(container.read(libraryProvider).favoriteWorkIds, {'rain-echo'});
    expect(store.data?['favoriteWorkIds'], ['rain-echo']);
  });
}
