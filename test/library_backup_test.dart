import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reelo/core/providers.dart';
import 'package:reelo/data/library_backup.dart';
import 'package:reelo/data/library_repository.dart';
import 'package:reelo/data/local_state_store.dart';
import 'package:reelo/domain/models.dart';

class _BackupStore extends LocalStateStore {
  Map<String, dynamic>? data;

  @override
  Future<Map<String, dynamic>?> read() async => data;

  @override
  Future<void> write(Map<String, dynamic> value) async => data = value;
}

void main() {
  test(
    'bulk unfollow can be backed up, restored and restarted immediately',
    () async {
      final store = _BackupStore();
      ProviderContainer start() {
        final container = ProviderContainer(
          overrides: [
            libraryProvider.overrideWith(() => LibraryController(store: store)),
          ],
        );
        addTearDown(container.dispose);
        return container;
      }

      final library = start().read(libraryProvider.notifier);
      await library.toggleFollow('summer-letter', availableEpisodeCount: 3);
      await library.toggleFollow('rain-echo', availableEpisodeCount: 4);
      await library.recordFollowedEpisodeCounts({
        'summer-letter': 5,
        'rain-echo': 2,
      });
      await library.removeFollowed({'summer-letter'});
      final code = LibraryBackup.encode(await library.savedSnapshot());
      await library.replaceBackup(LibraryBackup.decode(code).snapshot);
      final restored = await start()
          .read(libraryProvider.notifier)
          .savedSnapshot();
      expect(restored.followedWorkIds, {'rain-echo'});
      expect(restored.followedEpisodeCounts, {'rain-echo': 4});
      expect(restored.followedLatestEpisodeCounts, {'rain-echo': 2});
      await library.markFollowedSeen('summer-letter', 5);
      expect((await library.savedSnapshot()).followedWorkIds, {'rain-echo'});
    },
  );
  test('complete backup round trips library state without media paths', () {
    final snapshot = LibrarySnapshot(
      favoriteWorkIds: {'summer-letter'},
      followedWorkIds: {'summer-letter'},
      followedEpisodeCounts: {'summer-letter': 3},
      followedLatestEpisodeCounts: {'summer-letter': 5},
      searchHistory: ['夏风', '悬疑'],
      autoPlay: false,
      playbackSpeed: 1.5,
      compactPosters: true,
      lightTheme: true,
      progressByWorkId: {
        'summer-letter': WatchProgress(
          workId: 'summer-letter',
          episodeId: 'summer-letter-02',
          position: const Duration(seconds: 12),
          duration: const Duration(seconds: 45),
          updatedAt: DateTime.now().toUtc(),
        ),
      },
    );

    final encoded = LibraryBackup.encode(snapshot);
    expect(encoded, startsWith('ReeloBackup1.'));
    expect(encoded, isNot(contains('example.com')));
    final restored = LibraryBackup.decode(encoded).snapshot;
    expect(restored.favoriteWorkIds, snapshot.favoriteWorkIds);
    expect(restored.followedWorkIds, snapshot.followedWorkIds);
    expect(restored.followedEpisodeCounts, snapshot.followedEpisodeCounts);
    expect(
      restored.followedLatestEpisodeCounts,
      snapshot.followedLatestEpisodeCounts,
    );
    expect(restored.searchHistory, snapshot.searchHistory);
    expect(restored.autoPlay, isFalse);
    expect(restored.playbackSpeed, 1.5);
    expect(restored.compactPosters, isTrue);
    expect(restored.lightTheme, isTrue);
    expect(
      restored.progressByWorkId['summer-letter']?.position,
      const Duration(seconds: 12),
    );
  });

  test('backup rejects media addresses and unknown IDs', () {
    final invalid = [
      'ReeloBackup1.eyJmb3JtYXQiOiJyZWVsby1saWJyYXJ5LWJhY2t1cCIsInZlcnNpb24iOjF9',
    ];
    for (final value in invalid) {
      expect(() => LibraryBackup.decode(value), throwsFormatException);
    }
    final snapshot = LibrarySnapshot(
      favoriteWorkIds: {'https://media.invalid'},
    );
    expect(() => LibraryBackup.encode(snapshot), throwsFormatException);

    final mismatched = LibrarySnapshot(
      progressByWorkId: {
        'hg:123456': WatchProgress(
          workId: 'hg:654321',
          episodeId: 'hg:654321:v1_episode01',
          position: Duration.zero,
          duration: const Duration(minutes: 1),
          updatedAt: DateTime.now().toUtc(),
        ),
      },
    );
    expect(() => LibraryBackup.encode(mismatched), throwsFormatException);

    final invalidSearchHistories = <List<String>>[
      const [''],
      const ['悬疑', '悬疑'],
      List.generate(11, (index) => '剧名$index'),
    ];
    for (final searchHistory in invalidSearchHistories) {
      expect(
        () =>
            LibraryBackup.encode(LibrarySnapshot(searchHistory: searchHistory)),
        throwsFormatException,
      );
    }
  });

  test('backup rejects missing or invalid boolean preferences', () {
    final payload = <String, Object>{
      'format': 'reelo-library-backup',
      'version': 1,
      'favoriteWorkIds': <String>[],
      'followedWorkIds': <String>[],
      'followedEpisodeCounts': <String, int>{},
      'followedLatestEpisodeCounts': <String, int>{},
      'searchHistory': <String>[],
      'autoPlay': true,
      'playbackSpeed': 1.0,
      'compactPosters': false,
      'lightTheme': false,
      'progress': <Object>[],
    };

    for (final field in ['autoPlay', 'compactPosters', 'lightTheme']) {
      final missing = Map<String, Object>.from(payload)..remove(field);
      for (final malformed in [
        missing,
        {...payload, field: 'invalid'},
      ]) {
        final encoded =
            'ReeloBackup1.${base64Url.encode(utf8.encode(jsonEncode(malformed)))}';
        expect(() => LibraryBackup.decode(encoded), throwsFormatException);
      }
    }
  });

  test('replaceBackup persists the complete snapshot', () async {
    final store = _BackupStore();
    final container = ProviderContainer(
      overrides: [
        libraryProvider.overrideWith(() => LibraryController(store: store)),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(libraryProvider.notifier)
        .replaceBackup(
          LibrarySnapshot(
            favoriteWorkIds: const {'summer-letter'},
            followedWorkIds: const {'summer-letter'},
          ),
        );
    expect(store.data?['favoriteWorkIds'], ['summer-letter']);
    expect(store.data?['followedWorkIds'], ['summer-letter']);
  });
}
