import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' as gestures;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/cancellation_token.dart';
import '../core/playback_request.dart';
import '../core/providers.dart';
import '../core/router.dart';
import '../core/theme.dart';
import '../core/motion.dart';
import '../data/catalog_repository.dart';
import '../data/library_repository.dart';
import '../data/local_state_store.dart';
import '../domain/models.dart';
import '../playback/player_backend.dart';
import '../shared/app_shell.dart';
import 'library_transfer.dart';
import 'library_backup.dart';

part 'home_page.dart';
part 'player_page.dart';

class DiscoverPage extends ConsumerStatefulWidget {
  const DiscoverPage({super.key, this.genre = ''});
  final String genre;

  @override
  ConsumerState<DiscoverPage> createState() => _DiscoverPageState();
}

final _discoveryProvider = Provider((ref) => _DiscoverySession());

class _DiscoverySession {
  String genre = '';
  String query = '';
  String mood = '';
  int page = 1;
  bool hasMore = true;
  double offset = 0;
  List<Work>? results;
}

const _moodGenres = {
  '想磕糖': {'甜宠', '爱情', '青春', '浪漫'},
  '放松一下': {'治愈', '喜剧', '搞笑', '萌宝'},
  '烧脑追凶': {'悬疑', '推理', '犯罪', '探案'},
  '痛快逆袭': {'逆袭', '复仇', '重生', '战神'},
};

bool _matchesMood(Work work, String mood) =>
    work.genres.any((genre) => _moodGenres[mood]!.any(genre.contains));

String _formatWatchTime(Duration value) {
  final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
  final hours = value.inHours;
  return hours == 0 ? '$minutes:$seconds' : '$hours:$minutes:$seconds';
}

class _DiscoverPageState extends ConsumerState<DiscoverPage> {
  late final CatalogRepository _catalog;
  late final _DiscoverySession _session;
  late final ScrollController _scroll;
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  String _queryText = '';
  String _query = '';
  String _genre = '';
  String _mood = '';
  int _page = 1;
  final _moreWorks = <Work>[];
  bool _loadingMore = false;
  bool _moreFailed = false;
  bool _hasMore = true;
  late Future<List<Work>> _results;
  late Future<List<String>> _genres;

  @override
  void initState() {
    super.initState();
    _catalog = ref.read(catalogRepositoryProvider);
    _genres = _catalog.genres();
    _session = ref.read(_discoveryProvider);
    final restore = widget.genre.isEmpty && _session.results != null;
    _scroll = ScrollController(
      initialScrollOffset: restore ? _session.offset : 0,
      keepScrollOffset: false,
    );
    _scroll.addListener(() => _session.offset = _scroll.offset);
    if (restore) {
      _query = _session.query;
      _genre = _session.genre;
      _mood = _session.mood;
      _page = _session.page;
      _queryText = _session.query;
      _hasMore = _session.hasMore;
      _searchController.text = _query;
      _results = Future.value(_session.results);
    } else {
      _genre = widget.genre;
      _reload();
    }
  }

  @override
  void didUpdateWidget(DiscoverPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.genre != widget.genre) _selectGenre(widget.genre);
  }

  void _rememberResults(List<Work> works) {
    _session
      ..genre = _genre
      ..mood = _mood
      ..query = _query
      ..page = _page
      ..hasMore = _hasMore
      ..results = works;
  }

  void _reload() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _session.offset = 0;
    _session.results = null;
    _page = 1;
    _moreWorks.clear();
    _loadingMore = false;
    _moreFailed = false;
    _hasMore = true;
    final catalog = ref.read(catalogRepositoryProvider);
    final request = _query.isNotEmpty
        ? catalog.search(_query)
        : catalog.byGenre(_genre);
    late final Future<List<Work>> result;
    result = request.then((works) {
      if (mounted && identical(_results, result)) _rememberResults(works);
      return works;
    });
    _results = result;
  }

  Future<void> _loadMore(List<Work> firstPage) async {
    if (_loadingMore || !_hasMore) return;
    final request = _results;
    final nextPage = _page + 1;
    final catalog = ref.read(catalogRepositoryProvider);
    setState(() {
      _loadingMore = true;
      _moreFailed = false;
    });
    try {
      final works = _query.isEmpty
          ? await catalog.moreByGenre(_genre, nextPage)
          : await catalog.searchMore(_query);
      if (!mounted || !identical(request, _results)) return;
      final known = {
        ...firstPage.map((work) => work.id),
        ..._moreWorks.map((work) => work.id),
      };
      final added = works.where((work) => known.add(work.id)).toList();
      setState(() {
        _page = nextPage;
        _hasMore = _query.isEmpty ? added.isNotEmpty : catalog.canSearchMore;
        _moreWorks.addAll(added);
        _rememberResults([...firstPage, ..._moreWorks]);
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || !identical(request, _results)) return;
      setState(() {
        _loadingMore = false;
        _moreFailed = true;
      });
    }
  }

  void _setSearch(String value, {bool immediate = false}) {
    _searchDebounce?.cancel();
    _catalog.cancelSearch();
    if (_queryText != value) {
      setState(() => _queryText = value);
    }
    if (immediate && value.trim().isNotEmpty) {
      _saveLibraryChange(
        context,
        ref.read(libraryProvider.notifier).rememberSearch(value),
      );
    }
    void commit() {
      if (!mounted) return;
      setState(() {
        _query = value.trim();
        _genre = '';
        _mood = '';
        _reload();
      });
    }

    if (immediate) {
      commit();
    } else {
      _searchDebounce = Timer(const Duration(milliseconds: 350), commit);
    }
  }

  void _selectGenre(String genre) {
    _searchDebounce?.cancel();
    _catalog.cancelSearch();
    _searchController.clear();
    setState(() {
      _queryText = '';
      _query = '';
      _genre = genre;
      _mood = '';
      _reload();
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _catalog.cancelSearch();
    _scroll.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.read(catalogRepositoryProvider);
    final discoverMotion =
        MediaQuery.navigationModeOf(context) != NavigationMode.directional &&
        !MediaQuery.disableAnimationsOf(context);
    return ReeloPage(
      controller: _scroll,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '发现好戏',
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.6,
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '按题材和心情，找到下一部短剧',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.surface.withValues(alpha: .82),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withValues(alpha: .48),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: TextField(
                controller: _searchController,
                onChanged: _setSearch,
                onSubmitted: (value) => _setSearch(value, immediate: true),
                maxLength: 100,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  counterText: '',
                  hintText: '搜索剧名、题材或关键词',
                  prefixIcon: Padding(
                    padding: EdgeInsets.only(left: 14, right: 6),
                    child: Icon(
                      Icons.search_rounded,
                      size: 21,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  suffixIcon: _queryText.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空搜索',
                          onPressed: () {
                            _searchController.clear();
                            _setSearch('', immediate: true);
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
          ),
          if (_query.isEmpty && _genre.isEmpty)
            _RecentSearches(
              onSelect: (value) {
                _searchController.text = value;
                _setSearch(value, immediate: true);
              },
            ),
          const SizedBox(height: 12),
          FutureBuilder<List<String>>(
            future: _genres,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _CatalogLoadFailure(
                  onRetry: () => setState(() {
                    _genres = catalog.genres();
                  }),
                );
              }
              final genres = snapshot.data ?? const <String>[];
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _GenreFilterChip(
                      label: '全部',
                      selected:
                          _genre.isEmpty && _query.isEmpty && _mood.isEmpty,
                      onPressed: () => _selectGenre(''),
                    ),
                    for (final genre in genres)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: _GenreFilterChip(
                          label: genre,
                          selected: _genre == genre,
                          onPressed: () => _selectGenre(genre),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 20),

          FutureBuilder<List<Work>>(
            key: ObjectKey(_results),
            future: _results,
            initialData: _session.results,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _CatalogLoadFailure(onRetry: () => setState(_reload));
              }
              if (!snapshot.hasData &&
                  snapshot.connectionState == ConnectionState.waiting) {
                return const ReeloLoading();
              }
              final firstPage = snapshot.data ?? const <Work>[];
              final loaded = [...firstPage, ..._moreWorks];
              final works = _mood.isEmpty
                  ? loaded
                  : loaded.where((work) => _matchesMood(work, _mood)).toList();
              final moods = _moodGenres.keys.where(
                (mood) => loaded.any((work) => _matchesMood(work, mood)),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_query.isEmpty &&
                      _genre.isEmpty &&
                      loaded.isNotEmpty) ...[
                    if (moods.isNotEmpty)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final mood in moods)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: _GenreFilterChip(
                                  selected: _mood == mood,
                                  label: mood,
                                  onPressed: () => setState(() {
                                    _mood = _mood == mood ? '' : mood;
                                    _session.mood = _mood;
                                  }),
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (_mood.isEmpty)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            Text(
                              '推荐搜索',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            for (final work in loaded.take(3))
                              TextButton(
                                onPressed: () {
                                  _searchController.text = work.title;
                                  _setSearch(work.title, immediate: true);
                                },
                                child: Text(work.title),
                              ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 12),
                  ],
                  if (_query.isNotEmpty && catalog.searchScopeNotice != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        catalog.searchScopeNotice!,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  if (works.isEmpty)
                    ReeloEmptyState(
                      icon: Icons.search_off_rounded,
                      title: '没有找到相关短剧',
                      description: _query.isEmpty
                          ? '换个关键词或题材，再试一次。'
                          : '当前范围没有找到“$_query”',
                      action: '清空重搜',
                      onAction: () => _selectGenre(''),
                    )
                  else ...[
                    AnimatedSwitcher(
                      duration: discoverMotion
                          ? ReeloMotion.standard
                          : Duration.zero,
                      switchInCurve: ReeloMotion.enter,
                      switchOutCurve: ReeloMotion.exit,
                      layoutBuilder: (child, _) =>
                          child ?? const SizedBox.shrink(),
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, .018),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      ),
                      child: Column(
                        key: ValueKey((_query, _genre, _mood)),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _SectionHeading(
                            title: _query.isNotEmpty
                                ? '搜索结果'
                                : _mood.isNotEmpty
                                ? _mood
                                : _genre.isEmpty
                                ? '全部短剧'
                                : _genre,
                            action: '${works.length} 部',
                          ),
                          const SizedBox(height: 16),
                          _WorkGrid(works: works),
                        ],
                      ),
                    ),
                  ],
                  if (_query.isEmpty
                      ? catalog.supportsPagination && _hasMore
                      : catalog.canSearchMore)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: OutlinedButton(
                          onPressed: _loadingMore
                              ? null
                              : () => _loadMore(firstPage),
                          child: Text(
                            _loadingMore
                                ? '正在加载'
                                : _moreFailed
                                ? '加载失败，重试'
                                : _query.isEmpty
                                ? '加载更多'
                                : '继续搜索',
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

Future<void> _saveLibraryChange(
  BuildContext context,
  Future<void> operation,
) async {
  try {
    await operation;
  } catch (error) {
    if (context.mounted) _showStorageFailure(context, error);
  }
}

class _RecentSearches extends ConsumerWidget {
  const _RecentSearches({required this.onSelect});
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(libraryProvider).searchHistory;
    if (recent.isEmpty) return const SizedBox.shrink();
    final library = ref.read(libraryProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeading(
          title: '最近搜索',
          action: '清空',
          onAction: () => _saveLibraryChange(context, library.forgetSearch()),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final query in recent)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InputChip(
                    label: Text(
                      query,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest
                        .withValues(alpha: .42),
                    side: BorderSide(
                      color: Theme.of(
                        context,
                      ).colorScheme.outlineVariant.withValues(alpha: .62),
                    ),
                    shape: const StadiumBorder(),
                    showCheckmark: false,
                    onPressed: () => onSelect(query),
                    deleteButtonTooltipMessage: '移除$query',
                    onDeleted: () => _saveLibraryChange(
                      context,
                      library.forgetSearch(query),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _GenreFilterChip extends StatelessWidget {
  const _GenreFilterChip({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = colors.primary;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          focusColor: accent.withValues(alpha: .14),
          hoverColor: accent.withValues(alpha: .06),
          onTap: onPressed,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? accent.withValues(
                      alpha: theme.brightness == Brightness.dark ? .16 : .10,
                    )
                  : colors.surface.withValues(alpha: .42),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? accent.withValues(alpha: .58)
                    : colors.outlineVariant.withValues(alpha: .48),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  Icon(Icons.check_rounded, size: 15, color: accent),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: selected
                        ? colors.onSurface
                        : colors.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key, bool history = false, int? tab})
    : tab = tab ?? (history ? 1 : 0);
  final int tab;
  bool get history => tab == 1;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  final _checked = <String>{};
  bool _editing = false;

  void _selectTab(int index) {
    setState(() {
      _selected = index;
      _checked.clear();
      _editing = false;
    });
  }

  Future<void> _remove({bool clearHistory = false}) async {
    final history = _selected == 1;
    final followed = _selected == 2;
    final ids = Set<String>.of(_checked);
    final label = clearHistory
        ? '清空观看历史'
        : followed
        ? '取消追剧'
        : history
        ? '移除选中记录'
        : '取消选中收藏';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$label？'),
        content: Text(
          clearHistory ? '将删除全部观看进度，保留收藏。' : '将移除选中的 ${ids.length} 部短剧。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确认'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    final library = ref.read(libraryProvider.notifier);
    try {
      if (clearHistory) {
        await library.clear(historyOnly: true);
      } else if (followed) {
        await library.removeFollowed(ids);
      } else {
        await library.removeEntries(ids, history: history);
      }
      if (mounted) _selectTab(_selected);
    } catch (error) {
      if (mounted) _showStorageFailure(context, error);
    }
  }

  bool _checkingUpdates = false;

  Future<void> _checkFollowedUpdates() async {
    final followed = ref.read(libraryProvider).followedWorkIds;
    if (_checkingUpdates || followed.isEmpty) return;
    setState(() => _checkingUpdates = true);
    final repository = ref.read(catalogRepositoryProvider);
    final counts = <String, int>{};
    try {
      for (final workId in followed) {
        if (!mounted) return;
        try {
          final work = await repository.refreshWork(workId);
          if (work != null) counts[workId] = work.episodes.length;
        } catch (_) {
          // Keep the last observation for this work and report partial failure.
        }
      }
      if (!mounted) return;
      await ref
          .read(libraryProvider.notifier)
          .recordFollowedEpisodeCounts(counts);
      if (!mounted) return;
      final failed = followed.length - counts.length;
      final message = counts.isEmpty
          ? '追剧检查失败，请稍后重试'
          : '已检查 ${counts.length} 部追剧${failed == 0 ? '' : '，$failed 部检查失败'}';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (mounted) _showStorageFailure(context, error);
    } finally {
      if (mounted) setState(() => _checkingUpdates = false);
    }
  }

  late int _selected = widget.tab;

  @override
  void didUpdateWidget(LibraryPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.tab != oldWidget.tab) {
      _selectTab(widget.tab);
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider);
    final television = ref.watch(televisionProvider);
    final reducedMotion = television || MediaQuery.disableAnimationsOf(context);
    return ReeloPage(
      title: '片库',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.surface.withValues(alpha: .82),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(
                color: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withValues(alpha: .48),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  _LibraryTab(
                    label: '我的收藏',
                    count: library.favoriteWorkIds.length,
                    selected: _selected == 0,
                    onTap: () => _selectTab(0),
                  ),
                  const SizedBox(width: 4),
                  _LibraryTab(
                    label: '观看历史',
                    count: library.progressByWorkId.length,
                    selected: _selected == 1,
                    onTap: () => _selectTab(1),
                  ),
                  const SizedBox(width: 4),
                  _LibraryTab(
                    label: '我的追剧',
                    count: library.followedWorkIds.length,
                    selected: _selected == 2,
                    onTap: () => _selectTab(2),
                  ),
                ],
              ),
            ),
          ),
          if (_hasItems(library))
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                children: [
                  if (_editing)
                    TextButton(
                      onPressed: _checked.isEmpty ? null : () => _remove(),
                      child: Text('移除 (${_checked.length})'),
                    ),
                  if (!_editing && _selected == 1)
                    TextButton(
                      onPressed: () => _remove(clearHistory: true),
                      child: const Text('清空历史'),
                    ),
                  if (!_editing && _selected == 2)
                    TextButton(
                      onPressed: _checkingUpdates
                          ? null
                          : _checkFollowedUpdates,
                      child: Text(_checkingUpdates ? '检查中…' : '检查更新'),
                    ),
                  TextButton(
                    onPressed: () => setState(() {
                      _editing = !_editing;
                      _checked.clear();
                    }),
                    child: Text(_editing ? '完成' : '管理'),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: reducedMotion ? Duration.zero : ReeloMotion.standard,
            switchInCurve: ReeloMotion.enter,
            switchOutCurve: ReeloMotion.exit,
            layoutBuilder: (child, _) => child ?? const SizedBox.shrink(),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, .025),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: _SavedWorks(
              key: ValueKey(_selected),
              checked: _editing ? _checked : null,
              onCheck: (id) => setState(() {
                if (!_checked.add(id)) _checked.remove(id);
              }),
              ids: switch (_selected) {
                0 => library.favoriteWorkIds.toList(),
                1 => library.recentProgress.map((item) => item.workId).toList(),
                _ => library.followedWorkIds.toList(),
              },
              history: _selected == 1,
              followed: _selected == 2,
            ),
          ),
        ],
      ),
    );
  }

  bool _hasItems(LibrarySnapshot library) => switch (_selected) {
    0 => library.favoriteWorkIds.isNotEmpty,
    1 => library.recentProgress.isNotEmpty,
    _ => library.followedWorkIds.isNotEmpty,
  };
}

class _LibraryTab extends StatelessWidget {
  const _LibraryTab({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Expanded(
    child: TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        foregroundColor: selected
            ? Theme.of(context).colorScheme.onSurface
            : Theme.of(context).colorScheme.onSurfaceVariant,
        backgroundColor: selected
            ? Theme.of(context).brightness == Brightness.light
                  ? Theme.of(context).colorScheme.surface
                  : Theme.of(context).colorScheme.surfaceContainerHighest
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(vertical: 13),
        shape: const StadiumBorder(),
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 7,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
          Text(
            '$count',
            style: TextStyle(
              fontSize: 12,
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
  );
}

class _SavedWorks extends ConsumerStatefulWidget {
  const _SavedWorks({
    super.key,
    required this.ids,
    required this.history,
    this.followed = false,
    this.compact = false,
    this.checked,
    this.onCheck,
  });
  final Set<String>? checked;
  final ValueChanged<String>? onCheck;
  final List<String> ids;
  final bool history;
  final bool followed;
  final bool compact;
  @override
  ConsumerState<_SavedWorks> createState() => _SavedWorksState();
}

class _SavedWorksState extends ConsumerState<_SavedWorks> {
  static const _pageSize = 12;
  int _visible = _pageSize;
  final _requests = <String, ({Future<Work?> future, Work? seed})>{};
  CatalogRepository? _source;

  @override
  void didUpdateWidget(_SavedWorks oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.history != oldWidget.history) {
      _visible = _pageSize;
      _requests.clear();
    } else {
      final ids = widget.ids.toSet();
      _requests.removeWhere((id, _) => !ids.contains(id));
    }
  }

  ({Future<Work?> future, Work? seed}) _request(String id) =>
      _requests.putIfAbsent(id, () {
        final source = ref.read(catalogRepositoryProvider);
        return (future: source.findWork(id), seed: source.cachedWork(id));
      });

  @override
  Widget build(BuildContext context) {
    final source = ref.watch(catalogRepositoryProvider);
    if (!identical(_source, source)) {
      _source = source;
      _requests.clear();
    }
    if (widget.ids.isEmpty) {
      return ReeloEmptyState(
        icon: widget.history
            ? Icons.history_rounded
            : widget.followed
            ? Icons.notifications_none_rounded
            : Icons.bookmark_border_rounded,
        title: widget.history
            ? '还没有观看记录'
            : widget.followed
            ? '还没有追剧'
            : '还没有收藏的短剧',
        description: widget.history
            ? '开始观看后，在这里接着看。'
            : widget.followed
            ? '在详情页点击追剧，更新会集中显示在这里。'
            : '把喜欢的故事留在这里。',
        action: '去找剧',
        onAction: () => context.go('/discover'),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = ref.watch(
          libraryProvider.select((library) => library.compactPosters),
        );
        final followedCounts = ref.watch(
          libraryProvider.select((library) => library.followedEpisodeCounts),
        );
        final latestFollowedCounts = ref.watch(
          libraryProvider.select(
            (library) => library.followedLatestEpisodeCounts,
          ),
        );
        final columns = widget.history || widget.followed
            ? 1
            : compact
            ? (constraints.maxWidth / 86).floor().clamp(3, 8)
            : constraints.maxWidth > 800
            ? 5
            : constraints.maxWidth > 560
            ? 4
            : constraints.maxWidth > 330
            ? 3
            : 2;
        final width = widget.compact
            ? (constraints.maxWidth * 0.82).clamp(260.0, 360.0)
            : (constraints.maxWidth - (columns - 1) * 12) / columns;
        final selectionRadius = BorderRadius.circular(
          widget.history
              ? 17
              : widget.followed
              ? 18
              : 16,
        );
        final cards = widget.ids.take(_visible).map((id) {
          final request = _request(id);
          return SizedBox(
            key: ValueKey(id),
            width: width,
            child: Stack(
              children: [
                IgnorePointer(
                  ignoring: widget.checked != null,
                  child: FutureBuilder<Work?>(
                    key: ObjectKey(request.future),
                    initialData: request.seed,
                    future: request.future,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting &&
                          !snapshot.hasData) {
                        return SizedBox(
                          height: widget.history ? 110 : width * 1.5 + 74,
                          child: const _SkeletonBlock(),
                        );
                      }
                      final work = snapshot.data;
                      if (snapshot.hasError || work == null) {
                        return _SavedWorkFailure(
                          history: widget.history,
                          onRetry: () => setState(() {
                            _requests[id] = (
                              future: source.refreshWork(id),
                              seed: null,
                            );
                          }),
                        );
                      }
                      final progress = ref
                          .watch(libraryProvider)
                          .progressByWorkId[id];
                      if (widget.followed) {
                        return _FollowedWorkCard(
                          work: work,
                          lastSeenEpisodeCount: followedCounts[id],
                          latestEpisodeCount: latestFollowedCounts[id],
                          progress: progress,
                        );
                      }
                      if (widget.history && progress != null) {
                        return _HistoryCard(work: work, progress: progress);
                      }
                      return SizedBox(
                        height:
                            width * 1.5 +
                            74 * MediaQuery.textScalerOf(context).scale(1),
                        child: PosterCard(work: work),
                      );
                    },
                  ),
                ),
                if (widget.checked != null)
                  Positioned.fill(
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: selectionRadius,
                      clipBehavior: Clip.antiAlias,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: widget.checked!.contains(id)
                              ? Theme.of(
                                  context,
                                ).colorScheme.primary.withValues(alpha: .14)
                              : Colors.transparent,
                          border: Border.all(
                            color: widget.checked!.contains(id)
                                ? Theme.of(context).colorScheme.primary
                                : Colors.transparent,
                            width: 2,
                          ),
                          borderRadius: selectionRadius,
                        ),
                        child: InkWell(
                          borderRadius: selectionRadius,
                          onTap: () => widget.onCheck?.call(id),
                          child: Align(
                            alignment: Alignment.topRight,
                            child: Checkbox(
                              value: widget.checked!.contains(id),
                              onChanged: (_) => widget.onCheck?.call(id),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        }).toList();
        if (widget.compact) {
          // The home and profile rails contain at most four items. Size the
          // row to its tallest card, including wrapping timestamps at 2x text.
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(spacing: 12, children: cards),
          );
        }
        return Wrap(
          spacing: 12,
          runSpacing: 16,
          children: [
            ...cards,
            if (_visible < widget.ids.length)
              Center(
                child: OutlinedButton(
                  onPressed: () => setState(() => _visible += _pageSize),
                  child: const Text('加载更多'),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SavedWorkFailure extends StatelessWidget {
  const _SavedWorkFailure({required this.history, required this.onRetry});

  final bool history;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final retry = Material(
      color: colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onRetry,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.refresh_rounded, color: colors.onSurfaceVariant),
            const SizedBox(height: 4),
            const Text('重试', style: TextStyle(fontSize: 13)),
          ],
        ),
      ),
    );
    const message = Text('作品暂时无法读取，记录已保留。', style: TextStyle(fontSize: 12));
    if (history) {
      return Row(
        children: [
          SizedBox(width: 70, height: 110, child: retry),
          const SizedBox(width: 14),
          const Expanded(child: message),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(aspectRatio: 2 / 3, child: retry),
        const SizedBox(height: 8),
        message,
      ],
    );
  }
}

class _FollowedWorkCard extends StatelessWidget {
  const _FollowedWorkCard({
    required this.work,
    required this.lastSeenEpisodeCount,
    required this.latestEpisodeCount,
    this.progress,
  });

  final Work work;
  final int? lastSeenEpisodeCount;
  final int? latestEpisodeCount;
  final WatchProgress? progress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final visibleLatest = latestEpisodeCount ?? work.episodes.length;
    final updated =
        lastSeenEpisodeCount != null && visibleLatest > lastSeenEpisodeCount!;
    return Card(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: .72)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        focusColor: colors.primary.withValues(alpha: .14),
        hoverColor: colors.primary.withValues(alpha: .06),
        onTap: () => context.push('/detail/${work.id}', extra: work),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              SizedBox(
                width: 64,
                height: 92,
                child: PosterArtwork(work: work, showMetadata: false),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      work.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '当前公开 $visibleLatest 集',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                    if (progress != null &&
                        progress!.fraction > 0 &&
                        progress!.fraction < 1) ...[
                      const SizedBox(height: 5),
                      Text(
                        '已看到 ${(progress!.fraction * 100).round()}% · ${_formatWatchTime(progress!.position)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        minHeight: 3,
                        value: progress!.fraction,
                        backgroundColor: colors.outlineVariant,
                        valueColor: AlwaysStoppedAnimation(colors.primary),
                        semanticsLabel: '追剧观看进度',
                        semanticsValue:
                            '${(progress!.fraction * 100).round()}%',
                      ),
                    ],
                    if (updated) ...[
                      const SizedBox(height: 6),
                      Text(
                        '有新集',
                        style: TextStyle(
                          color: colors.primary,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

IconData _playbackIcon(WatchProgress? progress, Episode? episode) {
  if (progress == null) return Icons.play_arrow_rounded;
  if (episode == null) return Icons.playlist_play_rounded;
  return progress.isComplete ? Icons.replay_rounded : Icons.play_arrow_rounded;
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({required this.work, required this.progress});
  final Work work;
  final WatchProgress progress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    final saved = work.episodes
        .where((e) => e.id == progress.episodeId)
        .firstOrNull;
    final percentage = (progress.fraction * 100).round();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: .42),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .72)),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(17),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push(
            saved == null
                ? '/detail/${work.id}'
                : '/play/${work.id}/${progress.episodeId}',
            extra: work,
          ),
          focusColor: colors.primary.withValues(alpha: .14),
          hoverColor: colors.primary.withValues(alpha: .06),
          child: Row(
            children: [
              SizedBox(
                width: 70,
                height: 110,
                child: PosterArtwork(work: work, showMetadata: false),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        work.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              saved == null
                                  ? '原集已失效，重新选集'
                                  : progress.isComplete
                                  ? '已看完第 ${saved.number} 集'
                                  : '继续第 ${saved.number} 集',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: saved == null
                                    ? colors.onSurfaceVariant
                                    : accent,
                                fontWeight: saved == null
                                    ? FontWeight.w400
                                    : FontWeight.w700,
                              ),
                            ),
                          ),
                          if (percentage > 0 && percentage < 100)
                            Text(
                              '$percentage%',
                              style: TextStyle(
                                fontSize: 11,
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 9),
                      LinearProgressIndicator(
                        value: progress.fraction,
                        minHeight: 3,
                        backgroundColor: colors.outlineVariant,
                        valueColor: AlwaysStoppedAnimation(accent),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        progress.duration > Duration.zero
                            ? '${_formatWatchTime(progress.position)} / ${_formatWatchTime(progress.duration)}'
                            : _formatWatchTime(progress.position),
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .14),
                  shape: BoxShape.circle,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(_playbackIcon(progress, saved), color: accent),
                ),
              ),
              const SizedBox(width: 10),
            ],
          ),
        ),
      ),
    );
  }
}

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryProvider);
    return ReeloPage(
      title: '我的',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                width: 62,
                height: 62,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Icon(
                  Icons.person_outline_rounded,
                  size: 30,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '欢迎来到 Reelo',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '你的短剧片库',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          _ProfileStats(
            items: [
              (
                count: library.favoriteWorkIds.length,
                label: '我的收藏',
                icon: Icons.bookmark_rounded,
                tab: 'favorites',
              ),
              (
                count: library.progressByWorkId.length,
                label: '观看历史',
                icon: Icons.history_rounded,
                tab: 'history',
              ),
              (
                count: library.followedWorkIds.length,
                label: '追剧',
                icon: Icons.notifications_none_rounded,
                tab: 'followed',
              ),
            ],
          ),
          if (library.recentProgress.isNotEmpty) ...[
            const SizedBox(height: 22),
            _SectionHeading(
              title: '最近观看',
              action: '全部',
              onAction: () => context.go('/library?tab=history'),
            ),
            const SizedBox(height: 10),
            _SavedWorks(
              ids: library.recentProgress
                  .take(3)
                  .map((item) => item.workId)
                  .toList(),
              history: true,
              compact: true,
            ),
          ],
          const SizedBox(height: 20),
          Text(
            '播放偏好',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.surface.withValues(alpha: .82),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withValues(alpha: .48),
              ),
            ),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  SwitchListTile.adaptive(
                    title: const Text('自动连播'),
                    value: library.autoPlay,
                    secondary: const Icon(Icons.skip_next_rounded),
                    onChanged: (value) => _saveLibraryChange(
                      context,
                      ref
                          .read(libraryProvider.notifier)
                          .setPlaybackPreferences(autoPlay: value),
                    ),
                  ),
                  const Divider(height: 1, indent: 52),
                  ListTile(
                    leading: const Icon(Icons.speed_rounded),
                    title: const Text('默认倍速'),
                    trailing: DropdownButton<double>(
                      value: library.playbackSpeed,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (final speed in playbackSpeeds)
                          DropdownMenuItem(
                            value: speed,
                            child: Text('$speed×'),
                          ),
                      ],
                      onChanged: (value) => _saveLibraryChange(
                        context,
                        ref
                            .read(libraryProvider.notifier)
                            .setPlaybackPreferences(playbackSpeed: value),
                      ),
                    ),
                  ),
                  const Divider(height: 1, indent: 52),
                  SwitchListTile.adaptive(
                    title: const Text('紧凑海报'),
                    value: library.compactPosters,
                    secondary: const Icon(Icons.grid_view_rounded),
                    onChanged: (value) => _saveLibraryChange(
                      context,
                      ref
                          .read(libraryProvider.notifier)
                          .setAppearance(compactPosters: value),
                    ),
                  ),
                  const Divider(height: 1, indent: 52),
                  SwitchListTile.adaptive(
                    title: const Text('浅色外观'),
                    value: library.lightTheme,
                    secondary: const Icon(Icons.light_mode_outlined),
                    onChanged: (value) => _saveLibraryChange(
                      context,
                      ref
                          .read(libraryProvider.notifier)
                          .setAppearance(lightTheme: value),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            '数据与关于',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '收藏与观看进度保存在本机',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(
                context,
              ).colorScheme.surface.withValues(alpha: .82),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withValues(alpha: .48),
              ),
            ),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  const LibraryTransferTile(),
                  const LibraryBackupTile(),
                  const Divider(height: 1, indent: 52),
                  ListTile(
                    focusColor: Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: .10),
                    hoverColor: Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: .06),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    leading: const Icon(Icons.cleaning_services_outlined),
                    title: const Text('清除观看数据'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () async {
                      final shouldClear = await showDialog<bool>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('清除观看数据？'),
                          content: const Text('这会删除本机收藏、追剧和观看进度，且无法恢复。'),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, true),
                              child: const Text('清除'),
                            ),
                          ],
                        ),
                      );
                      if (shouldClear != true) return;
                      try {
                        await ref.read(libraryProvider.notifier).clear();
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('观看数据已清除')),
                          );
                        }
                      } catch (error) {
                        if (context.mounted) {
                          _showStorageFailure(context, error);
                        }
                      }
                    },
                  ),
                  const Divider(height: 1, indent: 52),
                  ListTile(
                    focusColor: Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: .10),
                    hoverColor: Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: .06),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    leading: const Icon(Icons.info_outline_rounded),
                    title: const Text('关于 Reelo'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => showAboutDialog(
                      context: context,
                      applicationName: 'Reelo',
                      applicationVersion: '0.1.1',
                      children: const [Text('面向手机、平板与电视的短剧观看体验。')],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileStats extends StatelessWidget {
  const _ProfileStats({required this.items});

  final List<({int count, String label, IconData icon, String tab})> items;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: .82),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .48)),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            for (var index = 0; index < items.length; index++) ...[
              if (index > 0)
                SizedBox(
                  height: 46,
                  width: 1,
                  child: ColoredBox(
                    color: colors.outlineVariant.withValues(alpha: .62),
                  ),
                ),
              Expanded(
                child: _ProfileStat(
                  item: items[index],
                  onTap: () => context.go('/library?tab=${items[index].tab}'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProfileStat extends StatelessWidget {
  const _ProfileStat({required this.item, required this.onTap});

  final ({int count, String label, IconData icon, String tab}) item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '${item.label} ${item.count}',
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        focusColor: colors.primary.withValues(alpha: .14),
        hoverColor: colors.primary.withValues(alpha: .06),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(item.icon, size: 17, color: colors.primary),
              const SizedBox(height: 4),
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${item.count}',
                style: const TextStyle(
                  fontSize: 20,
                  height: 1,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class DetailPage extends ConsumerStatefulWidget {
  const DetailPage({
    super.key,
    required this.workId,
    this.preview,
    this.poster,
  });

  final String workId;
  final Work? preview;
  final PosterPreview? poster;

  @override
  ConsumerState<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends ConsumerState<DetailPage> {
  // Keep the in-flight Hero mounted as the preview gives way to the full page.
  final _coverKey = GlobalKey();
  final _relatedScope = UniqueKey();
  CurvedAnimation? _posterFlight;
  late Future<Work?> _work;
  bool _expanded = false;
  Future<List<Work>>? _related;

  PosterPreview? get _poster =>
      widget.poster?.work.id == widget.workId ? widget.poster : null;

  Future<List<Work>> _recommendations(Work work) async {
    final catalog = ref.read(catalogRepositoryProvider);
    final works = await catalog.featured();
    return works
        .where(
          (other) =>
              other.id != work.id && other.genres.any(work.genres.contains),
        )
        .take(8)
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation;
    if (_posterFlight?.parent == route) return;
    _posterFlight?.dispose();
    // Follow the Hero's travel, including a reversal before it lands. A
    // late catalog response must not restart the reveal or change its curve.
    _posterFlight = route == null
        ? null
        : CurvedAnimation(
            parent: route,
            curve: Curves.fastOutSlowIn,
            reverseCurve: Curves.fastOutSlowIn.flipped,
          );
  }

  @override
  void dispose() {
    _posterFlight?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(DetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workId != widget.workId) {
      _expanded = false;
      _related = null;
      _load();
    }
  }

  void _load({bool refresh = false}) {
    final catalog = ref.read(catalogRepositoryProvider);
    _related = null;
    final request = refresh
        ? catalog.refreshWork(widget.workId)
        : catalog.findWork(widget.workId);
    _work = request;
    unawaited(_markSeen(request));
  }

  Future<void> _markSeen(Future<Work?> request) async {
    final Work? work;
    try {
      work = await request;
    } catch (_) {
      // The FutureBuilder displays the source error.
      return;
    }
    if (work == null || !mounted || !identical(request, _work)) return;
    final library = ref.read(libraryProvider.notifier);
    try {
      await library.ensureReady();
    } catch (_) {
      // The shell already offers a retry for the failed library read.
      return;
    }
    if (!mounted ||
        !identical(request, _work) ||
        !ref.read(libraryProvider).isFollowed(work.id)) {
      return;
    }
    try {
      await library.markFollowedSeen(work.id, work.episodes.length);
    } catch (error) {
      if (mounted && identical(request, _work)) {
        _showStorageFailure(context, error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(catalogRepositoryProvider, (_, _) => setState(() => _load()));
    return FutureBuilder<Work?>(
      future: _work,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ReeloPage(
            bottomPadding: 32,
            child: Column(
              children: [
                const _PageBack(),
                _CatalogLoadFailure(
                  description: '读取短剧信息失败，请返回后重试。',
                  onRetry: () => setState(_load),
                ),
              ],
            ),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          // A Hero destination must exist on the first route frame. Never use
          // the catalog preview for episode availability or playback actions.
          final preview = widget.preview;
          if (preview != null && preview.id == widget.workId) {
            return _layout(
              context,
              preview,
              progress: ref.watch(libraryProvider).progressByWorkId[preview.id],
              actions: const _DetailActionLayout(
                primaryLabel: '暂无可续播剧集',
                primary: SizedBox(
                  key: ValueKey('detail-primary-preview'),
                  height: 48,
                  child: _SkeletonBlock(),
                ),
                favorite: SizedBox(
                  key: ValueKey('detail-favorite-preview'),
                  width: 64,
                  height: 48,
                  child: _SkeletonBlock(),
                ),
                follow: SizedBox.square(dimension: 48, child: _SkeletonBlock()),
              ),
              synopsis: const _DetailInfoSkeleton(),
            );
          }
          return const ReeloPage(
            bottomPadding: 32,
            child: Column(
              children: [_PageBack(), _CatalogSkeleton(showHero: false)],
            ),
          );
        }
        final work = snapshot.data;
        if (work == null) {
          return const ReeloPage(
            bottomPadding: 32,
            child: Column(
              children: [
                _PageBack(),
                ReeloEmptyState(
                  icon: Icons.movie_filter_outlined,
                  title: '短剧不存在',
                  description: '这部作品可能已被来源移除。',
                ),
              ],
            ),
          );
        }
        final library = ref.watch(libraryProvider);
        final saved = library.progressByWorkId[work.id];
        final missing =
            saved != null && !work.episodes.any((e) => e.id == saved.episodeId);
        final actions = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _DetailActions(
              work: work,
              favorite: library.isFavorite(work.id),
              followed: library.isFollowed(work.id),
              progress: saved,
            ),
            if (missing || work.episodes.isEmpty) ...[
              const SizedBox(height: 12),
              Text(missing ? '原剧集已不可用，已保留观看记录。请刷新或重新选集。' : '当前暂无公开剧集。'),
              TextButton.icon(
                onPressed: () => setState(() => _load(refresh: true)),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('刷新选集'),
              ),
            ] else if (saved != null)
              TextButton.icon(
                onPressed: () => context.push(
                  '/play/${work.id}/${work.episodes.first.id}?start=0',
                  extra: work,
                ),
                icon: const Icon(Icons.replay_rounded),
                label: const Text('从第 1 集看'),
              ),
          ],
        );
        final synopsis = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 24),
            const _SectionHeading(title: '剧情简介'),
            const SizedBox(height: 10),
            Text(
              work.description.isEmpty ? '暂无剧情简介' : work.description,
              maxLines: !_expanded && work.description.length > 60 ? 3 : null,
              overflow: !_expanded && work.description.length > 60
                  ? TextOverflow.ellipsis
                  : TextOverflow.visible,
              style: TextStyle(
                fontSize: 14,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                height: 1.75,
              ),
            ),
            if (work.description.length > 60)
              TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(_expanded ? '收起' : '展开简介'),
              ),
          ],
        );
        final selection = _EpisodeSelection(
          work: work,
          selectedId: saved?.episodeId,
        );
        return _layout(
          context,
          work,
          actions: actions,
          progress: saved,
          synopsis: synopsis,
          selection: selection,
        );
      },
    );
  }

  Widget _layout(
    BuildContext context,
    Work work, {
    required Widget actions,
    required Widget synopsis,
    WatchProgress? progress,
    Widget? selection,
  }) {
    final viewport = MediaQuery.sizeOf(context);
    final wide = viewport.width >= 704;
    final poster = _poster;
    final featured = poster?.featuredTint != null;
    // A shelf poster clears the lower rows before the synopsis and actions.
    // The wide feature instead crosses the episode column from the right.
    final headerStart = wide ? .98 : .95;
    final synopsisStart = featured ? (viewport.width < 430 ? .12 : .48) : .88;
    final rowsStart = featured && !wide ? .12 : .68;
    // On a narrow feature flight the poster stays above these lower sections.
    final lowerReverseEnd = featured && viewport.width < 430 ? .45 : null;
    Widget reveal(Widget child, double start, {double? reverseEnd}) {
      final flight = _posterFlight;
      if (poster == null || flight == null) return child;
      return _DetailReveal(
        flight: flight,
        route: flight.parent,
        start: start,
        reverseEnd: reverseEnd,
        child: child,
      );
    }

    final info = LayoutBuilder(
      builder: (context, constraints) {
        final edge = poster?.sourceEdge;
        var titleStart = headerStart;
        var actionStart = headerStart;
        if (edge != null && edge.viewport == viewport && edge.right.isFinite) {
          // RectTween moves the right edge linearly in Hero progress. The
          // title is clear once the remaining travel fits inside the gap.
          final landingRight =
              ReeloPage._sideInset(viewport.width) +
              _DetailCover.imageWidth(constraints.maxWidth);
          final travel = edge.right - landingRight;
          if (featured && viewport.width < 430 && edge.bottom.isFinite) {
            // Use minimum page padding, back target and cover spacing. SafeArea
            // and taller copy only move the actions farther below the poster.
            final landingBottom =
                16 +
                44 +
                16 +
                _DetailCover.imageWidth(constraints.maxWidth) * 1.5;
            final verticalTravel = edge.bottom - landingBottom;
            actionStart = verticalTravel <= 22
                ? .12
                : (1 - 22 / verticalTravel).clamp(.12, 1.0);
          }
          titleStart = travel <= _DetailCover.gap
              ? .12
              : (1 - _DetailCover.gap / travel).clamp(.12, 1.0);
        }
        final cover = _DetailCover(
          key: _coverKey,
          work: work,
          posterTag: poster?.tag,
          progress: progress,
          preview: selection == null,
          preserveMetadataGeometry:
              widget.preview?.id == widget.workId &&
              widget.preview!.isRemote &&
              work.isRemote,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            reveal(cover, titleStart),
            const SizedBox(height: 22),
            reveal(actions, actionStart),
            reveal(synopsis, synopsisStart, reverseEnd: lowerReverseEnd),
          ],
        );
      },
    );
    final episodes = reveal(
      selection ?? const _DetailEpisodesSkeleton(),
      rowsStart,
      reverseEnd: lowerReverseEnd,
    );
    final page = ReeloPage(
      bottomPadding: 32,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const _PageBack(),
              const Spacer(),
              // Reserve the remote share action while the request resolves.
              if (work.isRemote) const SizedBox(height: 48),
              if (selection != null && work.isRemote)
                reveal(
                  IconButton(
                    tooltip: '复制作品链接',
                    icon: const Icon(Icons.ios_share_rounded),
                    onPressed: () async {
                      final link = Uri.https('hongguoduanju.com', '/detail', {
                        'series_id': work.id.substring(3),
                      });
                      try {
                        await Clipboard.setData(
                          ClipboardData(text: link.toString()),
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('作品链接已复制')),
                          );
                        }
                      } on PlatformException {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('暂时无法复制链接')),
                          );
                        }
                      }
                    },
                  ),
                  rowsStart,
                ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth > 760) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: info),
                    const SizedBox(width: 40),
                    Expanded(flex: 4, child: episodes),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [info, const SizedBox(height: 30), episodes],
              );
            },
          ),
          if (selection != null)
            FutureBuilder<List<Work>>(
              future: _related ??= _recommendations(work),
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return reveal(
                    const _AuxiliaryRequestStatus(message: '正在加载同题材好剧…'),
                    rowsStart,
                  );
                }
                if (snapshot.hasError) {
                  return reveal(
                    _AuxiliaryRequestStatus(
                      message: '同题材好剧加载失败',
                      onRetry: () => setState(() => _related = null),
                    ),
                    rowsStart,
                  );
                }
                final related = snapshot.data ?? const <Work>[];
                if (related.isEmpty) return const SizedBox.shrink();
                return reveal(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 28),
                      const _SectionHeading(title: '同题材好剧'),
                      const SizedBox(height: 12),
                      _WorkRow(works: related, posterScope: _relatedScope),
                    ],
                  ),
                  rowsStart,
                );
              },
            ),
        ],
      ),
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: double.infinity,
            height: 480,
            child: CoverLight(
              work: work,
              initialTint: poster?.featuredTint,
              builder: (context, tint) => DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-.62, -.65),
                    radius: .80,
                    colors: [
                      tint.withValues(alpha: dark ? .32 : .16),
                      tint.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        page,
      ],
    );
  }
}

class _DetailReveal extends StatefulWidget {
  const _DetailReveal({
    required this.flight,
    required this.route,
    required this.start,
    required this.child,
    this.reverseEnd,
  });

  final Animation<double> flight;
  final Animation<double> route;
  final double start;
  final double? reverseEnd;
  final Widget child;

  @override
  State<_DetailReveal> createState() => _DetailRevealState();
}

class _DetailRevealState extends State<_DetailReveal> {
  double? _reverseOpacity;
  double? _reverseProgress;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final reveal = Interval(widget.start, 1);
    return AnimatedBuilder(
      animation: widget.flight,
      child: widget.child,
      builder: (context, child) {
        final flight = widget.flight;
        final moving = !flight.isCompleted;
        var opacity = reveal.transform(flight.value);
        final reverseEnd = widget.reverseEnd;
        if (reverseEnd != null &&
            (flight.status == AnimationStatus.reverse ||
                (flight.status == AnimationStatus.dismissed &&
                    _reverseOpacity != null))) {
          final exit = Interval(0, reverseEnd);
          // Preserve the partially revealed frame when entry is interrupted.
          _reverseOpacity ??= opacity;
          _reverseProgress ??= exit.transform(widget.route.value);
          // Safe lower content remains readable through the exact endpoint
          // and dismissed overlay cleanup, independently of frame cadence.
          opacity = _reverseProgress == 0
              ? _reverseOpacity!
              : _reverseOpacity! *
                    (exit.transform(widget.route.value) / _reverseProgress!)
                        .clamp(.2, 1.0);
        } else {
          _reverseOpacity = null;
          _reverseProgress = null;
        }
        return ExcludeFocus(
          excluding: moving,
          child: IgnorePointer(
            ignoring: moving,
            child: Opacity(opacity: reduced ? 1 : opacity, child: child),
          ),
        );
      },
    );
  }
}

// Interpolate opposite corners together to keep the 2:3 artwork undistorted.
Tween<Rect?> _posterRect(Rect? from, Rect? to) =>
    RectTween(begin: from, end: to);

Size _measureText(
  BuildContext context,
  String text,
  TextStyle? style, {
  double maxWidth = double.infinity,
}) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  )..layout(maxWidth: maxWidth);
  final size = painter.size;
  painter.dispose();
  return size;
}

class _DetailCover extends StatelessWidget {
  const _DetailCover({
    super.key,
    required this.work,
    required this.posterTag,
    this.progress,
    this.preview = false,
    this.preserveMetadataGeometry = false,
  });

  final Work work;
  final Object? posterTag;
  final WatchProgress? progress;
  final bool preview;
  final bool preserveMetadataGeometry;

  static const gap = 18.0;
  static double imageWidth(double width) =>
      (width > 420 ? 132.0 : width * .34).clamp(104.0, 150.0);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final colors = Theme.of(context).colorScheme;
      final total = work.totalEpisodeCount;
      final available = work.episodes.length;
      final episodeLabel = switch (total) {
        _ when preview => _featuredEpisodeLabel(work),
        null when work.isRemote => '已公开 $available 集',
        final int count when work.isRemote && available < count =>
          '公开 $available / 共 $count 集',
        _ => _workEpisodeLabel(work),
      };
      final imageWidth = _DetailCover.imageWidth(constraints.maxWidth);
      final copyWidth = constraints.maxWidth - imageWidth - gap;
      final sourceStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
        color: colors.primary,
        letterSpacing: .4,
        fontWeight: FontWeight.w700,
      );
      final countStyle = Theme.of(
        context,
      ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant);
      final separateMetadata =
          preserveMetadataGeometry || (work.isRemote && total == null);
      var countHeight = 0.0;
      if (!separateMetadata) {
        final sourceSize = _measureText(
          context,
          work.sourceName,
          sourceStyle,
          maxWidth: copyWidth,
        );
        // A catalog preview can omit public episodes. Reserve the known range
        // so its shorter count cannot move the title when detail arrives.
        final reserveCount = work.isRemote && total != null
            ? '公开 $total / 共 $total 集'
            : episodeLabel;
        final countSize = _measureText(
          context,
          reserveCount,
          countStyle,
          maxWidth: copyWidth,
        );
        countHeight = sourceSize.width + 10 + countSize.width <= copyWidth
            ? math.max(sourceSize.height, countSize.height)
            : sourceSize.height + 4 + countSize.height;
      }
      const genreSize = 12.0;
      final genreLabel = work.genres.take(3).join(' · ');
      final compactGenres =
          constraints.maxWidth - imageWidth - gap <
          14 * MediaQuery.textScalerOf(context).scale(genreSize);
      final titleStyle = DefaultTextStyle.of(context).style.merge(
        TextStyle(
          fontSize: constraints.maxWidth < 320 ? 24 : 26,
          height: 1.28,
          fontWeight: FontWeight.w700,
        ),
      );
      final genreStyle = DefaultTextStyle.of(context).style.merge(
        TextStyle(
          fontSize: genreSize,
          height: 1.4,
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w400,
        ),
      );
      final genreLines = compactGenres ? 1 : 2;
      // Remote metadata can change after the shared poster has landed. Keep
      // its existing line limits available throughout this detail lifecycle.
      final titleHeight = preserveMetadataGeometry
          ? _measureText(context, '国\n国\n国', titleStyle).height
          : null;
      final genreHeight = preserveMetadataGeometry
          ? _measureText(
              context,
              List.filled(genreLines, '国').join('\n'),
              genreStyle,
            ).height
          : null;
      final savedEpisode = progress == null
          ? null
          : work.episodes
                .where((episode) => episode.id == progress!.episodeId)
                .firstOrNull;
      final progressStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
        fontSize: 13,
        color: colors.primary,
        fontWeight: FontWeight.w700,
      );
      // Without a known total the local record cannot reserve an episode
      // number. Keep its header stable and show the resolved number in play.
      final progressLabel = preview || savedEpisode == null || total == null
          ? '已保存观看记录'
          : '看到第 ${savedEpisode.number} 集 · ${progress!.isComplete
                ? '已看完'
                : progress!.position == Duration.zero
                ? '尚未开始'
                : '已保存进度'}';
      final progressLabelHeight = progress == null
          ? 0.0
          : preserveMetadataGeometry
          ? _measureText(context, '国\n国', progressStyle).height
          : [
                  progressLabel,
                  '已保存观看记录',
                  if (total != null) '看到第 $total 集 · 已保存进度',
                ]
                .map(
                  (label) => _measureText(
                    context,
                    label,
                    progressStyle,
                    maxWidth: copyWidth,
                  ).height,
                )
                .reduce(math.max);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: imageWidth,
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: HeroMode(
                enabled:
                    posterTag != null &&
                    !MediaQuery.disableAnimationsOf(context),
                child: Hero(
                  createRectTween: _posterRect,
                  tag: posterTag ?? PosterPreview(work).tag,
                  child: PosterArtwork(work: work, showMetadata: false),
                ),
              ),
            ),
          ),
          const SizedBox(width: gap),
          Expanded(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: imageWidth * 1.5),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (separateMetadata)
                    // Keep both rows independent of the arriving public count.
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          work.sourceName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sourceStyle,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          episodeLabel,
                          semanticsLabel: episodeLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: countStyle,
                        ),
                      ],
                    )
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(minHeight: countHeight),
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(work.sourceName, style: sourceStyle),
                          Text(episodeLabel, style: countStyle),
                        ],
                      ),
                    ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: titleHeight,
                    child: Text(
                      work.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: titleStyle,
                    ),
                  ),
                  if (work.genres.isNotEmpty || preserveMetadataGeometry) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: genreHeight,
                      child: work.genres.isEmpty
                          ? null
                          : Text(
                              compactGenres
                                  ? work.genres.take(2).join(' · ')
                                  : genreLabel,
                              semanticsLabel: genreLabel,
                              maxLines: genreLines,
                              overflow: TextOverflow.ellipsis,
                              style: genreStyle,
                            ),
                    ),
                  ],
                  if (progress != null) ...[
                    const SizedBox(height: 16),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: progressLabelHeight,
                      ),
                      child: Text(
                        progressLabel,
                        maxLines: preserveMetadataGeometry ? 2 : null,
                        overflow: preserveMetadataGeometry
                            ? TextOverflow.ellipsis
                            : TextOverflow.clip,
                        style: progressStyle,
                      ),
                    ),
                    if (progress!.fraction > 0 && progress!.fraction < 1) ...[
                      const SizedBox(height: 8),
                      Text(
                        '已看到 ${(progress!.fraction * 100).round()}% · ${_formatWatchTime(progress!.position)} / ${_formatWatchTime(progress!.duration)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        width: double.infinity,
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          value: progress!.fraction,
                          backgroundColor: colors.outlineVariant,
                          valueColor: AlwaysStoppedAnimation(colors.primary),
                          semanticsLabel: '详情观看进度',
                          semanticsValue:
                              '${(progress!.fraction * 100).round()}%',
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _DetailActions extends ConsumerWidget {
  const _DetailActions({
    required this.work,
    required this.favorite,
    required this.followed,
    this.progress,
  });

  final Work work;
  final bool favorite;
  final bool followed;
  final WatchProgress? progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final episode = progress == null
        ? work.episodes.firstOrNull
        : work.episodes.where((e) => e.id == progress!.episodeId).firstOrNull;
    final favoriteButton = TextButton(
      onPressed: () async {
        try {
          await ref.read(libraryProvider.notifier).toggleFavorite(work.id);
        } catch (error) {
          if (context.mounted) _showStorageFailure(context, error);
        }
      },
      style: TextButton.styleFrom(
        foregroundColor: favorite ? colors.primary : colors.onSurface,
        minimumSize: const Size(44, 48),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        textStyle: Theme.of(context).textTheme.labelSmall,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : ReeloMotion.fast,
            transitionBuilder: (child, animation) =>
                ScaleTransition(scale: animation, child: child),
            child: Icon(
              favorite ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
              key: ValueKey(favorite),
              size: 19,
            ),
          ),
          const SizedBox(height: 2),
          Text(favorite ? '已收藏' : '收藏'),
        ],
      ),
    );
    final followButton = IconButton.filledTonal(
      tooltip: followed ? '取消追剧' : '追剧',
      onPressed: () async {
        try {
          await ref
              .read(libraryProvider.notifier)
              .toggleFollow(
                work.id,
                availableEpisodeCount: work.episodes.length,
              );
        } catch (error) {
          if (context.mounted) _showStorageFailure(context, error);
        }
      },
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: followed ? colors.primary : null,
        backgroundColor: followed
            ? colors.primary.withValues(alpha: .14)
            : colors.surfaceContainerHighest,
      ),
      icon: Icon(
        followed ? Icons.notifications_active : Icons.notifications_none,
      ),
    );
    final primaryLabel = episode == null
        ? '暂无可续播剧集'
        : progress == null
        ? '开始观看'
        : progress!.isComplete
        ? '重看第 ${episode.number} 集'
        : '续看第 ${episode.number} 集';
    return _DetailActionLayout(
      primaryLabel: primaryLabel,
      favorite: favoriteButton,
      follow: followButton,
      primary: FilledButton.icon(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          visualDensity: VisualDensity.standard,
          textStyle: Theme.of(context).textTheme.labelLarge,
        ),
        onPressed: episode == null
            ? null
            : () => context.push('/play/${work.id}/${episode.id}', extra: work),
        icon: Icon(_playbackIcon(progress, episode), size: 22),
        label: Text(primaryLabel),
      ),
    );
  }
}

class _DetailActionLayout extends StatelessWidget {
  const _DetailActionLayout({
    required this.primaryLabel,
    required this.primary,
    required this.favorite,
    required this.follow,
  });

  final String primaryLabel;
  final Widget primary;
  final Widget favorite;
  final Widget follow;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final textScaler = MediaQuery.textScalerOf(context);
      final theme = Theme.of(context);
      final style = theme.textTheme.labelLarge;
      const reserveLabel = '暂无可续播剧集';
      final label = _measureText(context, primaryLabel, style);
      final reserve = _measureText(context, reserveLabel, style);
      // Reserve the icon, gap and padding before the two auxiliary actions.
      final minimumWidth = math.max(
        340.0,
        math.max(label.width, reserve.width) + 22 + 8 + 36 + 64 + 48 + 16,
      );
      final stacked =
          constraints.maxWidth < minimumWidth || textScaler.scale(1) > 1.2;
      final labelWidth = math.max(
        0.0,
        constraints.maxWidth - (stacked ? 0 : 128) - 66,
      );
      final primaryHeight = math.max(
        48.0,
        math.max(
          _measureText(
            context,
            primaryLabel,
            style,
            maxWidth: labelWidth,
          ).height,
          _measureText(
            context,
            reserveLabel,
            style,
            maxWidth: labelWidth,
          ).height,
        ),
      );
      final favoriteLabel = _measureText(
        context,
        '已收藏',
        theme.textTheme.labelSmall,
        maxWidth: math.max(
          0.0,
          (stacked ? constraints.maxWidth - 56 : 64) - 16,
        ),
      );
      final favoriteHeight = math.max(48.0, favoriteLabel.height + 19 + 2 + 10);
      if (stacked) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: primaryHeight, child: primary),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: SizedBox(height: favoriteHeight, child: favorite),
                ),
                const SizedBox(width: 8),
                follow,
              ],
            ),
          ],
        );
      }
      return Row(
        children: [
          Expanded(
            child: SizedBox(height: primaryHeight, child: primary),
          ),
          const SizedBox(width: 8),
          SizedBox(width: 64, height: favoriteHeight, child: favorite),
          const SizedBox(width: 8),
          SizedBox(width: 48, child: follow),
        ],
      );
    },
  );
}

class _EpisodeSelection extends StatefulWidget {
  const _EpisodeSelection({
    required this.work,
    this.selectedId,
    this.replaceRoute = false,
    this.onSelect,
    this.selectedFocusNode,
  });
  final FocusNode? selectedFocusNode;
  final ValueChanged<Episode>? onSelect;
  final Work work;
  final String? selectedId;
  final bool replaceRoute;
  @override
  State<_EpisodeSelection> createState() => _EpisodeSelectionState();
}

class _EpisodeSelectionState extends State<_EpisodeSelection> {
  bool _reverse = false;
  int? _page;

  void _locateCurrent({bool reverse = false}) {
    setState(() {
      if (reverse) _reverse = !_reverse;
      _page = null;
    });
    // The dialog is above the shell's directional MediaQuery. Restore the
    // player's own focus node after the selected tile has moved or remounted.
    final focus = widget.selectedFocusNode;
    if (focus == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && focus.context != null) focus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(_EpisodeSelection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedId != widget.selectedId ||
        oldWidget.work.id != widget.work.id) {
      _page = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final episodes = _reverse
        ? widget.work.episodes.reversed.toList()
        : widget.work.episodes;
    final current = episodes.indexWhere((e) => e.id == widget.selectedId);
    final pages = (episodes.length / 30).ceil().clamp(1, 10000);
    final page = (_page ?? current ~/ 30).clamp(0, pages - 1);
    final visible = episodes.skip(page * 30).take(30).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          children: [
            Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('选集', style: Theme.of(context).textTheme.headlineSmall),
                Text(
                  widget.work.isRemote
                      ? '公开 ${episodes.length} 集'
                      : '全 ${widget.work.episodeCount} 集',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            if (episodes.length > 1)
              Wrap(
                children: [
                  TextButton.icon(
                    onPressed: () => _locateCurrent(reverse: true),
                    icon: const Icon(Icons.swap_vert_rounded),
                    label: Text(_reverse ? '恢复正序' : '倒序'),
                  ),
                  if (current >= 0 && pages > 1)
                    TextButton(
                      onPressed: _locateCurrent,
                      child: const Text('定位当前集'),
                    ),
                ],
              ),
          ],
        ),
        if (widget.onSelect != null &&
            widget.work.isRemote &&
            widget.work.totalEpisodeCount != null &&
            widget.work.totalEpisodeCount! > episodes.length)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '全剧共 ${widget.work.totalEpisodeCount} 集，以下为当前公开的分集。',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        if (pages > 1) ...[
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var index = 0; index < pages; index++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TextButton(
                      onPressed: () => setState(() => _page = index),
                      style: TextButton.styleFrom(
                        backgroundColor: page == index
                            ? colors.primary.withValues(alpha: 0.16)
                            : Colors.transparent,
                        foregroundColor: page == index
                            ? colors.onSurface
                            : colors.onSurfaceVariant,
                        minimumSize: const Size(44, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        side: BorderSide(
                          color: page == index
                              ? colors.primary.withValues(alpha: .52)
                              : colors.outlineVariant.withValues(alpha: .72),
                        ),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        '${episodes[index * 30].number}–${episodes[(index * 30 + 29).clamp(0, episodes.length - 1)].number}',
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = ((constraints.maxWidth + 8) ~/ 56).clamp(1, 6);
            final itemWidth =
                (constraints.maxWidth - (columns - 1) * 8) / columns;
            return Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final episode in visible)
                  SizedBox(
                    key: ValueKey(episode.id),
                    width: itemWidth,
                    height: 48,
                    child: _EpisodeNumber(
                      work: widget.work,
                      episode: episode,
                      selected: episode.id == widget.selectedId,
                      replaceRoute: widget.replaceRoute,
                      onSelect: widget.onSelect,
                      focusNode: episode.id == widget.selectedId
                          ? widget.selectedFocusNode
                          : null,
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _EpisodeNumber extends StatelessWidget {
  const _EpisodeNumber({
    required this.work,
    required this.episode,
    required this.selected,
    required this.replaceRoute,
    this.onSelect,
    this.focusNode,
  });
  final FocusNode? focusNode;
  final ValueChanged<Episode>? onSelect;
  final Work work;
  final Episode episode;
  final bool selected;
  final bool replaceRoute;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected
            ? colors.primary.withValues(alpha: .12)
            : colors.surfaceContainerHighest.withValues(alpha: .62),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: selected
              ? colors.primary.withValues(alpha: .48)
              : colors.outlineVariant.withValues(alpha: .42),
        ),
      ),
      child: InkWell(
        focusNode: focusNode,
        autofocus: focusNode != null,
        borderRadius: BorderRadius.circular(11),
        onTap:
            selected && focusNode == null && (replaceRoute || onSelect != null)
            ? null
            : () {
                if (onSelect != null) {
                  onSelect!(episode);
                  return;
                }
                final path = '/play/${work.id}/${episode.id}';
                if (replaceRoute) {
                  context.pushReplacement(path);
                } else {
                  context.push(path);
                }
              },
        child: Center(
          child: Text(
            '${episode.number}',
            style: TextStyle(
              fontSize: 15,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
              color: colors.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkGrid extends ConsumerWidget {
  const _WorkGrid({required this.works});

  final List<Work> works;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final compact = ref.watch(
      libraryProvider.select((library) => library.compactPosters),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = compact
            ? (constraints.maxWidth / 86).floor().clamp(3, 8)
            : constraints.maxWidth > 900
            ? 5
            : constraints.maxWidth > 560
            ? 4
            : constraints.maxWidth >= 340
            ? 3
            : 2;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: works.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: count,
            crossAxisSpacing: 12,
            mainAxisSpacing: 18,
            mainAxisExtent:
                (constraints.maxWidth - (count - 1) * 12) / count * 1.5 +
                64 * MediaQuery.textScalerOf(context).scale(1),
          ),
          itemBuilder: (context, index) =>
              PosterCard(key: ValueKey(works[index].id), work: works[index]),
        );
      },
    );
  }
}

class _WorkRow extends StatelessWidget {
  const _WorkRow({required this.works, this.posterScope});

  final List<Work> works;
  final Key? posterScope;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth > 650
          ? 158.0
          : (constraints.maxWidth - 24) / 3;
      return SizedBox(
        height: width * 1.5 + 64 * MediaQuery.textScalerOf(context).scale(1),
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: works.length,
          separatorBuilder: (_, index) => const SizedBox(width: 12),
          itemBuilder: (context, index) => SizedBox(
            width: width,
            child: PosterCard(
              key: ValueKey(works[index].id),
              work: works[index],
              posterScope: posterScope,
            ),
          ),
        ),
      );
    },
  );
}

class PosterCard extends ConsumerWidget {
  const PosterCard({super.key, required this.work, this.posterScope});

  final Work work;
  final Key? posterScope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final poster = PosterPreview(work, scope: posterScope);
    final colors = Theme.of(context).colorScheme;
    final progress = ref.watch(
      libraryProvider.select((library) => library.progressByWorkId[work.id]),
    );
    final favorite = ref.watch(
      libraryProvider.select(
        (library) => library.favoriteWorkIds.contains(work.id),
      ),
    );
    final metadata = work.genres.take(2).join(' · ');
    final savedEpisode = progress == null
        ? null
        : work.episodes
              .where((episode) => episode.id == progress.episodeId)
              .firstOrNull;
    final badge = savedEpisode != null
        ? '第 ${savedEpisode.number} 集'
        : work.badge != work.sourceName
        ? work.badge
        : '';
    final supportingText = savedEpisode == null
        ? (metadata.isEmpty ? _workEpisodeLabel(work) : metadata)
        : progress!.isComplete
        ? '第 ${savedEpisode.number} 集 · 已看完'
        : '第 ${savedEpisode.number} 集 · 继续观看';
    return Semantics(
      button: true,
      label: work.title,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        focusColor: colors.primary.withValues(alpha: .14),
        hoverColor: colors.primary.withValues(alpha: .06),
        onTap: () => poster.open(context, source: context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 2 / 3,
              child: HeroMode(
                enabled: !MediaQuery.disableAnimationsOf(context),
                child: Hero(
                  createRectTween: _posterRect,
                  tag: poster.tag,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        PosterArtwork(work: work, showMetadata: false),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: [.52, 1],
                              colors: [Colors.transparent, Color(0x8A08080D)],
                            ),
                          ),
                        ),
                        if (favorite)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.58),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.18),
                                ),
                              ),
                              child: const Padding(
                                padding: EdgeInsets.all(6),
                                child: Icon(
                                  Icons.bookmark_rounded,
                                  size: 14,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        if (badge.isNotEmpty)
                          Positioned(
                            left: 8,
                            right: favorite ? 40 : 8,
                            top: 8,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: .48),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: .14),
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 4,
                                  ),
                                  child: Text(
                                    badge,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (progress != null && progress.fraction > 0)
                          Positioned(
                            left: 9,
                            right: 9,
                            bottom: 8,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                minHeight: 3,
                                value: progress.fraction,
                                backgroundColor: Colors.white.withValues(
                                  alpha: 0.24,
                                ),
                                valueColor: AlwaysStoppedAnimation(
                                  colors.primary,
                                ),
                              ),
                            ),
                          ),
                        if (progress != null &&
                            progress.fraction > 0 &&
                            progress.fraction < 1)
                          Positioned(
                            right: 9,
                            bottom: 17,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: .58),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 3,
                                ),
                                child: Text(
                                  '${(progress.fraction * 100).round()}%',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              work.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                height: 1.24,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              supportingText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.onSurfaceVariant,
                fontSize: 11,
                height: 1.23,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PosterArtwork extends StatelessWidget {
  const PosterArtwork({
    super.key,
    required this.work,
    this.height = double.infinity,
    this.showMetadata = true,
  });

  final Work work;
  final double height;
  final bool showMetadata;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _WorkImage(
                work: work,
                asset: work.posterAsset,
                showFallbackTitle: true,
              ),
              if (showMetadata) ...[
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.46, 1],
                      colors: [Colors.transparent, Color(0xD008080D)],
                    ),
                  ),
                ),
                Positioned(
                  left: 9,
                  right: 9,
                  bottom: 9,
                  child: Row(
                    children: [
                      const Icon(
                        Icons.play_arrow_rounded,
                        size: 13,
                        color: Colors.white70,
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          _workEpisodeLabel(work),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkImage extends StatelessWidget {
  const _WorkImage({
    required this.work,
    this.asset,
    this.alignment = Alignment.center,
    this.showFallbackTitle = false,
    this.showLoadingIndicator = true,
  });

  final Work work;
  final String? asset;
  final Alignment alignment;
  final bool showFallbackTitle;
  final bool showLoadingIndicator;

  @override
  Widget build(BuildContext context) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [for (final color in work.posterColors) Color(color)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: showFallbackTitle
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  work.title,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .92),
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
              ),
            )
          : null,
    );
    final imageUrl = work.posterUrl;
    if (asset != null) {
      return Image.asset(
        asset!,
        fit: BoxFit.cover,
        alignment: alignment,
        excludeFromSemantics: true,
        errorBuilder: (_, error, stackTrace) => fallback,
      );
    }
    if (imageUrl != null && imageUrl.isNotEmpty) {
      return Image.network(
        imageUrl,
        fit: BoxFit.cover,
        alignment: alignment,
        excludeFromSemantics: true,
        loadingBuilder: !showLoadingIndicator
            ? null
            : (context, child, progress) => progress == null
                  ? child
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        fallback,
                        Center(
                          child: SizedBox(
                            width: 19,
                            height: 19,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              value: progress.expectedTotalBytes == null
                                  ? null
                                  : progress.cumulativeBytesLoaded /
                                        progress.expectedTotalBytes!,
                            ),
                          ),
                        ),
                      ],
                    ),
        errorBuilder: (_, error, stackTrace) => fallback,
      );
    }
    return fallback;
  }
}

String _workEpisodeLabel(Work work) {
  final total = work.episodeCount;
  if (work.isRemote &&
      work.totalEpisodeCount != null &&
      work.episodes.length < total) {
    return '共 $total 集';
  }
  return '全 $total 集';
}

class _PageBack extends StatelessWidget {
  const _PageBack({this.fallback = '/'});

  final String fallback;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest.withValues(alpha: .64),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: .72),
          ),
        ),
        child: TextButton.icon(
          onPressed: () =>
              context.canPop() ? context.pop() : context.go(fallback),
          style: TextButton.styleFrom(
            foregroundColor: colors.onSurface,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          icon: const Icon(Icons.arrow_back_rounded, size: 18),
          label: const Text(
            '返回',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}

class ReeloPage extends StatelessWidget {
  const ReeloPage({
    super.key,
    this.title,
    this.bottomPadding = 124,
    this.physics,
    this.controller,
    required this.child,
  });

  final String? title;
  final double bottomPadding;
  final ScrollPhysics? physics;
  final ScrollController? controller;
  final Widget child;

  static const _maxWidth = 1120.0;
  static double _padding(double width) => width < 600 ? 20 : 32;
  static double _sideInset(double width) =>
      ((width - _maxWidth) / 2).clamp(_padding(width), double.infinity);

  @override
  Widget build(BuildContext context) {
    final padding = _padding(MediaQuery.sizeOf(context).width);
    return SingleChildScrollView(
      physics: physics,
      controller: controller,
      padding: EdgeInsets.fromLTRB(padding, 16, padding, bottomPadding),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null) ...[
                _PageTitle(title!),
                const SizedBox(height: 20),
              ],
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _PageTitle extends StatelessWidget {
  const _PageTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      title,
      style: theme.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -.5,
      ),
    );
  }
}

class ReeloLoading extends StatelessWidget {
  const ReeloLoading({super.key});

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(40),
      child: CircularProgressIndicator(),
    ),
  );
}

class _AuxiliaryRequestStatus extends StatelessWidget {
  const _AuxiliaryRequestStatus({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    Size measure(String text, TextStyle style, double width) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        locale: Localizations.maybeLocaleOf(context),
      )..layout(maxWidth: width);
      final size = painter.size;
      painter.dispose();
      return size;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final label = measure(
          '重试',
          theme.textTheme.labelLarge!,
          double.infinity,
        );
        final buttonWidth = math.max(64.0, label.width + 24);
        final messageWidth = math.max(
          1.0,
          constraints.maxWidth - buttonWidth - 8,
        );
        final textHeight = ['正在加载同题材好剧…', '同题材好剧加载失败']
            .map(
              (text) => measure(
                text,
                theme.textTheme.bodySmall!,
                messageWidth,
              ).height,
            )
            .reduce(math.max);
        final height = math.max(48.0, math.max(textHeight, label.height + 16));
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: SizedBox(
            height: height,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: buttonWidth,
                  child: onRetry == null
                      ? null
                      : TextButton(
                          onPressed: onRetry,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                          ),
                          child: const Text('重试'),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CatalogLoadFailure extends StatelessWidget {
  const _CatalogLoadFailure({
    this.description = '读取内容失败，请检查网络后重试。',
    this.onRetry,
  });

  final String description;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => ReeloEmptyState(
    icon: Icons.error_outline_rounded,
    title: '内容加载失败',
    description: description,
    action: onRetry == null ? null : '重试',
    onAction: onRetry,
  );
}

void _showStorageFailure(
  BuildContext context,
  Object error, {
  String message = '本地数据保存失败，请检查设备存储后重试。',
  bool replaceCurrent = false,
}) {
  if (error is LocalStateConflict) return;
  final messenger = ScaffoldMessenger.of(context);
  if (replaceCurrent) messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

class ReeloEmptyState extends StatelessWidget {
  const ReeloEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.action,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 24),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          Icon(
            icon,
            size: 38,
            color: colors.onSurfaceVariant.withValues(alpha: .72),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 10),
          Text(
            description,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.onSurfaceVariant, height: 1.7),
          ),
          if (action != null && onAction != null) ...[
            const SizedBox(height: 18),
            OutlinedButton(onPressed: onAction, child: Text(action!)),
          ],
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, this.action, this.onAction});

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              letterSpacing: -.35,
            ),
          ),
        ),
        if (action != null) ...[
          const SizedBox(width: 8),
          if (onAction == null)
            Text(
              action!,
              style: TextStyle(
                color: theme.colorScheme.onSurfaceVariant,
                fontSize: 12,
                fontWeight: FontWeight.w400,
              ),
            )
          else
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.only(left: 8),
                minimumSize: const Size(48, 44),
                foregroundColor: theme.colorScheme.onSurfaceVariant,
                textStyle: theme.textTheme.labelMedium?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(action!),
                  const SizedBox(width: 2),
                  const Icon(Icons.chevron_right_rounded, size: 17),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

class _DetailInfoSkeleton extends StatelessWidget {
  const _DetailInfoSkeleton();

  @override
  Widget build(BuildContext context) => Semantics(
    label: '正在加载详情',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 28),
        const SizedBox(width: 88, height: 18, child: _SkeletonBlock()),
        for (final width in [1.0, .92, .62])
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: FractionallySizedBox(
              widthFactor: width,
              child: const SizedBox(height: 11, child: _SkeletonBlock()),
            ),
          ),
      ],
    ),
  );
}

class _DetailEpisodesSkeleton extends StatelessWidget {
  const _DetailEpisodesSkeleton();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 12),
      const SizedBox(width: 64, height: 20, child: _SkeletonBlock()),
      const SizedBox(height: 20),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i < 4; i++)
            const SizedBox.square(dimension: 48, child: _SkeletonBlock()),
        ],
      ),
    ],
  );
}

class _SkeletonBlock extends StatelessWidget {
  const _SkeletonBlock();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Colors.white.withValues(alpha: 0.045)),
    ),
    child: const SizedBox.expand(),
  );
}

class _CatalogSkeleton extends StatelessWidget {
  const _CatalogSkeleton({required this.showHero});

  final bool showHero;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (showHero) ...[
        const SizedBox(height: 18),
        const SizedBox(height: 260, child: _SkeletonBlock()),
      ] else ...[
        const SizedBox(height: 20),
        const SizedBox(height: 220, child: _SkeletonBlock()),
        const SizedBox(height: 24),
        const SizedBox(height: 24, width: 140, child: _SkeletonBlock()),
        const SizedBox(height: 12),
        const SizedBox(height: 76, child: _SkeletonBlock()),
      ],
    ],
  );
}
