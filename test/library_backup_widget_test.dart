import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/data/library_backup.dart';
import 'package:reelo/data/library_repository.dart';
import 'package:reelo/data/local_state_store.dart';
import 'package:reelo/domain/models.dart';
import 'package:reelo/features/library_backup.dart';

class _BackupStore extends LocalStateStore {
  Map<String, dynamic>? data;
  bool failWrites = false;

  @override
  Future<Map<String, dynamic>?> read() async => data;

  @override
  Future<void> write(Map<String, dynamic> value) async {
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
  await tester.tap(find.text('恢复备份'));
  await _pumpDialogTransition(tester);
  await tester.tap(find.text('恢复'));
  await _pumpDialogTransition(tester);
}

void main() {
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
