part of 'pages.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  late Future<_HomeCatalog> _catalog;
  _HomeCatalog? _initialCatalog;
  int _selected = 0;
  int _refreshRequest = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _selected = 0;
    _refreshRequest++;
    final source = ref.read(catalogRepositoryProvider);
    final cached = source.cachedFeatured;
    final initial = cached == null ? null : _HomeCatalog(cached, source);
    _initialCatalog = initial;
    _catalog = initial == null ? _fetch(source) : Future.value(initial);
  }

  Future<_HomeCatalog> _fetch(
    CatalogRepository source, {
    bool refresh = false,
  }) async {
    final works = await (refresh
        ? source.refreshFeatured()
        : source.featured());
    return _HomeCatalog(works, source);
  }

  Future<void> _refresh() async {
    final request = ++_refreshRequest;
    final source = ref.read(catalogRepositoryProvider);
    try {
      final fresh = await _fetch(source, refresh: true);
      if (!mounted || request != _refreshRequest) return;
      setState(() {
        _selected = 0;
        _catalog = Future.value(fresh);
      });
    } catch (_) {
      if (mounted && request == _refreshRequest) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('刷新失败，已保留上次加载的内容')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(catalogRepositoryProvider, (_, _) => setState(_load));
    final library = ref.watch(libraryProvider);
    final tv = ref.watch(televisionProvider);
    return FutureBuilder<_HomeCatalog>(
      key: ObjectKey(ref.watch(catalogRepositoryProvider)),
      future: _catalog,
      initialData: _initialCatalog,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ReeloPage(
            child: _CatalogLoadFailure(onRetry: () => setState(_load)),
          );
        }
        final data = snapshot.data;
        if (data == null ||
            !identical(data.source, ref.read(catalogRepositoryProvider))) {
          return const ReeloPage(child: ReeloLoading());
        }
        if (data.works.isEmpty) {
          return ReeloPage(
            child: ReeloEmptyState(
              icon: Icons.movie_filter_outlined,
              title: '好戏正在准备',
              description: '当前来源暂时没有内容。',
              action: '重新加载',
              onAction: () => setState(_load),
            ),
          );
        }
        return FutureBuilder<List<String>>(
          key: ObjectKey(data),
          // Subscribe as the request starts, including synchronous failures.
          future: data.genres ??= data.works.length < 4
              ? Future.value(const <String>[])
              : Future.sync(data.source.genres),
          builder: (context, genreSnapshot) {
            final options = data.works.take(4).toList();
            final current = options[_selected];
            final recent = library.recentProgress
                .take(4)
                .map((p) => p.workId)
                .where((id) => id != current.id)
                .toList();
            final genres = genreSnapshot.connectionState == ConnectionState.done
                ? genreSnapshot.data ?? const <String>[]
                : const <String>[];
            final shelves = data.shelves({current.id, ...recent}, genres);
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ReeloPage(
                physics: const AlwaysScrollableScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!tv)
                      Row(
                        children: [
                          const Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: ReeloWordmark(),
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => context.go('/discover'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(44, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              foregroundColor: Theme.of(
                                context,
                              ).colorScheme.onSurface,
                              side: BorderSide(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant
                                    .withValues(alpha: .82),
                              ),
                              shape: const StadiumBorder(),
                            ),
                            icon: const Icon(Icons.search_rounded, size: 18),
                            label: const Text('找剧'),
                          ),
                        ],
                      ),
                    _HomeGenres(
                      snapshot: genreSnapshot,
                      enabled: data.works.length >= 4,
                      television: tv,
                      onRetry: () => setState(() => data.genres = null),
                    ),
                    _FeaturedStage(
                      key: ObjectKey(data),
                      works: options,
                      selected: _selected,
                      progress: library.progressByWorkId[current.id],
                      reserveProgress: options.any((item) {
                        final fraction =
                            library.progressByWorkId[item.id]?.fraction ?? 0;
                        return fraction > 0 && fraction < 1;
                      }),
                      onSelect: (index) => setState(() => _selected = index),
                    ),
                    if (recent.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      _SectionHeading(
                        title: '接着看',
                        action: '观看记录',
                        onAction: () => context.go('/library?tab=history'),
                      ),
                      const SizedBox(height: 10),
                      _SavedWorks(ids: recent, history: true, compact: true),
                    ],
                    for (final shelf in shelves.entries) ...[
                      const SizedBox(height: 26),
                      _SectionHeading(
                        title: shelf.key.isEmpty
                            ? (shelves.length == 1 ? '为你挑选' : '更多短剧')
                            : '${shelf.key}精选',
                        action: '全部',
                        onAction: () => context.go(
                          shelf.key.isEmpty
                              ? '/discover'
                              : Uri(
                                  path: '/discover',
                                  queryParameters: {'genre': shelf.key},
                                ).toString(),
                        ),
                      ),
                      if (shelf.key.isNotEmpty)
                        Text(
                          data.reason(shelf.key, shelf.value, recent),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      const SizedBox(height: 12),
                      if (shelf.key.isEmpty && shelf.value.length > 3)
                        _WorkGrid(works: shelf.value)
                      else
                        _WorkRow(works: shelf.value),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _HomeCatalog {
  _HomeCatalog(List<Work> items, this.source) {
    final seen = <String>{};
    works = items.where((work) => seen.add(work.id)).toList();
  }
  late final List<Work> works;
  final CatalogRepository source;
  Future<List<String>>? genres;

  String reason(String genre, List<Work> picks, List<String> recent) {
    for (final id in recent) {
      for (final work in works) {
        if (work.id == id && work.genres.contains(genre)) {
          return '看过《${work.title}》，试试这几部同题材短剧';
        }
      }
    }
    return switch (genre) {
      '悬疑' => '跟着线索找真相，猜猜谁在说谎',
      '爱情' => '想看两个人如何走到一起，从这里选',
      '甜宠' => '想看轻松的恋爱故事，就从这几部开始',
      '古装' => '换个时代，看古人的情义与抉择',
      '都市' => '看城市里的生活难题，也看各自的解法',
      _ => '本期有 ${picks.length} 部$genre短剧，按红果推荐顺序排列',
    };
  }

  Map<String, List<Work>> shelves(Set<String> excluded, List<String> genres) {
    final remaining = works
        .where((work) => !excluded.contains(work.id))
        .toList();
    final result = <String, List<Work>>{};
    // Choose the best represented genre, then re-count after removing its picks.
    while (remaining.length >= 3 && result.length < 2) {
      final groups = <String, List<Work>>{};
      for (final work in remaining) {
        for (final tag in work.genres.toSet()) {
          if (tag.isEmpty || !genres.contains(tag) || result.containsKey(tag)) {
            continue;
          }
          (groups[tag] ??= []).add(work);
        }
      }
      if (groups.isEmpty) break;
      final group = groups.entries.reduce(
        (best, item) => item.value.length > best.value.length ? item : best,
      );
      if (group.value.length < 3) break;
      final picks = group.value.take(6).toList();
      result[group.key] = picks;
      remaining.removeWhere(picks.contains);
    }
    if (remaining.isNotEmpty) result[''] = remaining;
    return result;
  }
}

class _HomeGenres extends StatelessWidget {
  const _HomeGenres({
    required this.snapshot,
    required this.enabled,
    required this.television,
    required this.onRetry,
  });

  final AsyncSnapshot<List<String>> snapshot;
  final bool enabled;
  final bool television;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final waiting = snapshot.connectionState != ConnectionState.done;
    final genres = snapshot.data ?? const <String>[];
    if (!enabled || (!waiting && !snapshot.hasError && genres.isEmpty)) {
      return const SizedBox(height: 12);
    }
    if (television && !waiting && !snapshot.hasError) {
      return const SizedBox(height: 12);
    }
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    double textHeight(String text, TextStyle style, double width) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        locale: Localizations.maybeLocaleOf(context),
      )..layout(maxWidth: width);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final labelStyle = theme.textTheme.labelLarge!;
        final retryLabel = TextPainter(
          text: TextSpan(text: '重试', style: labelStyle),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          locale: Localizations.maybeLocaleOf(context),
        )..layout();
        final retryWidth = math.max(64.0, retryLabel.width + 24);
        retryLabel.dispose();
        final messageWidth = math.max(
          1.0,
          constraints.maxWidth - retryWidth - 8,
        );
        final errorHeight = textHeight(
          '题材加载失败',
          theme.textTheme.bodySmall!,
          messageWidth,
        );
        final waitingHeight = textHeight(
          '正在加载题材…',
          theme.textTheme.bodySmall!,
          constraints.maxWidth,
        );
        // The rail has 8px button padding, a 7px gap and a 2px underline.
        final railHeight =
            textHeight(
              '精选',
              labelStyle.copyWith(fontSize: 13, fontWeight: FontWeight.w800),
              constraints.maxWidth,
            ) +
            17;
        final retryHeight = textHeight('重试', labelStyle, retryWidth - 24) + 16;
        final height = [
          48.0,
          errorHeight,
          waitingHeight,
          railHeight,
          retryHeight,
        ].reduce(math.max);
        return Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 14),
          child: SizedBox(
            height: height,
            child: Align(
              alignment: Alignment.centerLeft,
              child: waiting || snapshot.hasError
                  ? Row(
                      children: [
                        Expanded(
                          child: Text(
                            waiting ? '正在加载题材…' : '题材加载失败',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (snapshot.hasError && !waiting) ...[
                          const SizedBox(width: 8),
                          SizedBox(
                            width: retryWidth,
                            child: TextButton(
                              onPressed: onRetry,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(44, 44),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                              ),
                              child: const Text('重试'),
                            ),
                          ),
                        ],
                      ],
                    )
                  : _HomeGenreRail(genres: genres),
            ),
          ),
        );
      },
    );
  }
}

class _HomeGenreRail extends StatelessWidget {
  const _HomeGenreRail({required this.genres});

  final List<String> genres;

  @override
  Widget build(BuildContext context) {
    final ordered = <String>[];
    for (final genre in const ['治愈', '甜宠', '古装', '悬疑', '生活']) {
      if (genres.contains(genre)) ordered.add(genre);
    }
    for (final genre in genres) {
      if (!ordered.contains(genre) && ordered.length < 5) ordered.add(genre);
    }
    final items = ['', ...ordered];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          for (var index = 0; index < items.length; index++)
            Padding(
              padding: EdgeInsets.only(
                right: index == items.length - 1 ? 0 : 22,
              ),
              child: _HomeGenreLink(
                label: items[index].isEmpty ? '精选' : items[index],
                selected: index == 0,
                onPressed: () {
                  final genre = items[index];
                  context.go(
                    genre.isEmpty
                        ? '/discover'
                        : Uri(
                            path: '/discover',
                            queryParameters: {'genre': genre},
                          ).toString(),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _HomeGenreLink extends StatelessWidget {
  const _HomeGenreLink({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
          foregroundColor: selected
              ? colors.onSurface
              : colors.onSurfaceVariant,
          shape: const RoundedRectangleBorder(),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
            const SizedBox(height: 7),
            AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : ReeloMotion.fast,
              width: selected ? 22 : 0,
              height: 2,
              decoration: BoxDecoration(
                color: selected ? colors.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// A catalog preview can contain fewer episodes than the public detail page.
// Only resolve the selected work when its preview omits the saved episode.
final _featuredDetailProvider = FutureProvider.autoDispose
    .family<Work?, String>(
      (ref, id) => ref.watch(catalogRepositoryProvider).findWork(id),
      retry: (count, error) => null,
    );

class _FeaturedStage extends ConsumerStatefulWidget {
  const _FeaturedStage({
    super.key,
    required this.works,
    required this.selected,
    required this.onSelect,
    required this.progress,
    required this.reserveProgress,
  });

  final List<Work> works;
  final int selected;
  final ValueChanged<int> onSelect;
  final WatchProgress? progress;
  final bool reserveProgress;

  @override
  ConsumerState<_FeaturedStage> createState() => _FeaturedStageState();
}

class _FeaturedStageState extends ConsumerState<_FeaturedStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _position;
  final _activePoster = GlobalKey();
  bool _cancelled = false;
  double _drag = 0;
  double _dragOrigin = 0;
  bool _opening = false;
  int _request = 0;

  Work get work => widget.works[widget.selected];

  bool _shortPhone(double width) =>
      width < 360 && MediaQuery.sizeOf(context).height <= 740;

  double _posterWidth(double width) {
    if (!_shortPhone(width)) return width.clamp(0.0, 380.0) * .55;
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.35;
    // Normal text shares the stage with a carousel occupying 46% of its width.
    return width * (large ? .40 : .368);
  }

  @override
  void initState() {
    super.initState();
    _position = AnimationController.unbounded(
      vsync: this,
      value: widget.selected.toDouble(),
    );
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  // Dragging moves the artwork only. A release, side tap or indicator tap
  // commits once, so an interrupted animation can never change the selection.
  void _select(int index, bool motion) {
    final count = widget.works.length;
    final current = _position.value;
    final delta = (index - current + count / 2) % count - count / 2;
    if (motion && count >= 3 && delta.abs() <= 1.25 && delta != 0) {
      _position.animateTo(
        current + delta,
        duration: ReeloMotion.page,
        curve: ReeloMotion.enter,
      );
    } else {
      _position.value = index.toDouble();
    }
    if (_drag != 0) setState(() => _drag = 0);
    if (index != widget.selected) widget.onSelect(index);
  }

  Widget _dragMotion({
    required Widget child,
    required double width,
    required bool motion,
  }) {
    if (!motion) return child;
    final fraction = width <= 0
        ? 0.0
        : (_drag / width).clamp(-.14, .14).toDouble();
    final settling = _drag.abs() < .001;
    return TweenAnimationBuilder<double>(
      key: const ValueKey('featured-drag-motion'),
      tween: Tween<double>(end: fraction),
      duration: settling ? ReeloMotion.standard : Duration.zero,
      curve: ReeloMotion.enter,
      builder: (context, value, child) => Transform.translate(
        offset: Offset(value * width, 0),
        child: Transform.scale(scale: 1 - value.abs() * .035, child: child),
      ),
      child: child,
    );
  }

  @override
  void didUpdateWidget(_FeaturedStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.works[oldWidget.selected] != work) {
      _request++;
      _opening = false;
    }
  }

  void _openDetail(Color? featuredTint) {
    if (_opening) {
      _request++;
      setState(() => _opening = false);
    }
    if (featuredTint != null) {
      // During a slide the selected poster can still move before the Hero
      // starts, and its return target will be the settled position.
      final source = _position.isAnimating || _drag != 0
          ? null
          : _activePoster.currentContext;
      PosterPreview(
        work,
        featuredTint: featuredTint,
      ).open(context, source: source);
    } else {
      // The wide photographic layout has no shared poster to fly.
      context.push('/detail/${work.id}', extra: work);
    }
  }

  Future<void> _play(Color? featuredTint) async {
    if (_opening) return;
    final request = ++_request;
    setState(() => _opening = true);
    try {
      final source = ref.read(catalogRepositoryProvider);
      final detail = await source.findWork(work.id);
      if (!mounted || request != _request) return;
      final library = await ref.read(libraryProvider.notifier).savedSnapshot();
      if (!mounted ||
          request != _request ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      final saved = library.progressByWorkId[work.id];
      final episodes = detail?.episodes ?? const <Episode>[];
      final episode = saved == null
          ? episodes.firstOrNull
          : episodes.where((e) => e.id == saved.episodeId).firstOrNull;
      if (episode == null) {
        _openDetail(featuredTint);
        return;
      }
      context.push('/play/${work.id}/${episode.id}', extra: detail);
    } catch (error) {
      if (!mounted ||
          request != _request ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is LibraryWritePending ? '片库仍在保存，请稍后重试' : '暂时无法开始播放，请打开详情重试',
          ),
        ),
      );
    } finally {
      if (mounted && request == _request) setState(() => _opening = false);
    }
  }

  ({String label, IconData icon}) _playAction() {
    final saved = widget.progress;
    if (saved == null) return (label: '立即播放', icon: Icons.play_arrow_rounded);
    Episode? resolve(Work item) => item.episodes
        .where((episode) => episode.id == saved.episodeId)
        .firstOrNull;
    var episode = resolve(work);
    if (episode == null && work.isRemote) {
      final detail = ref.watch(_featuredDetailProvider(work.id)).asData?.value;
      if (detail == null || detail.id != work.id) {
        return saved.isComplete
            ? (label: '重新观看', icon: Icons.replay_rounded)
            : (label: '继续观看', icon: Icons.play_arrow_rounded);
      }
      episode = resolve(detail);
    }
    final label = episode == null
        ? '重新选集'
        : saved.isComplete
        ? '重看第 ${episode.number} 集'
        : '续看第 ${episode.number} 集';
    return (label: label, icon: _playbackIcon(saved, episode));
  }

  @override
  Widget build(BuildContext context) {
    final television = ref.watch(televisionProvider);
    final motion = !television && !MediaQuery.disableAnimationsOf(context);
    final current = work;
    final playAction = _playAction();
    final choices = widget.works.length;
    void select(int index) => _select(index, motion);
    return Listener(
      // A platform cancellation can also end an already accepted horizontal drag.
      onPointerCancel: (_) => _cancelled = true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: gestures.DragStartBehavior.down,
        onHorizontalDragStart: choices < 2
            ? null
            : (_) {
                _cancelled = false;
                _drag = 0;
                _position.stop();
                _dragOrigin = _position.value;
              },
        onHorizontalDragUpdate: choices < 2
            ? null
            : (details) {
                final width = context.size!.width;
                if (motion && (width >= 640 || choices == 2)) {
                  setState(() => _drag += details.delta.dx);
                  return;
                }
                _drag += details.delta.dx;
                if (!motion) return;
                final travel = _drag / _posterWidth(width);
                _position.value = _dragOrigin - travel.clamp(-1.0, 1.0);
              },
        onHorizontalDragCancel: () {
          if (_drag != 0) select(widget.selected);
        },
        onHorizontalDragEnd: choices < 2
            ? null
            : (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (_cancelled || (_drag.abs() < 36 && velocity.abs() < 250)) {
                  select(widget.selected);
                  return;
                }
                final direction = velocity.abs() >= 250 ? velocity : _drag;
                select((widget.selected + (direction < 0 ? 1 : -1)) % choices);
              },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 640;
            final large = MediaQuery.textScalerOf(context).scale(1) > 1.35;
            final shortPhone = !wide && _shortPhone(constraints.maxWidth);
            final theme = Theme.of(context);
            final textScaler = MediaQuery.textScalerOf(context);
            final textDirection = Directionality.of(context);
            final locale = Localizations.maybeLocaleOf(context);
            final detailTextStyle = theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w400,
            );
            final inlinePhoneActions =
                !wide && !shortPhone && !large && constraints.maxWidth >= 320;
            var detailActionWidth = 0.0;
            if (inlinePhoneActions) {
              final painter = TextPainter(
                text: TextSpan(text: '查看详情', style: detailTextStyle),
                textDirection: textDirection,
                textScaler: textScaler,
                locale: locale,
              )..layout();
              detailActionWidth = math.max(
                44.0,
                painter.width.ceilToDouble() + 16,
              );
              painter.dispose();
            }
            // Color animation frames reuse this layout measurement.
            var playLabelHeight = 0.0;
            if (!wide) {
              // FilledButton.icon reduces its gap from 8 to 4 as text scales.
              final iconGap =
                  8 - 4 * (textScaler.scale(14) / 14 - 1).clamp(0.0, 1.0);
              final labelWidth = math.max(
                1.0,
                constraints.maxWidth -
                    32 -
                    (inlinePhoneActions ? detailActionWidth + 16 : 0) -
                    (large ? 40 : 48) -
                    21 -
                    iconGap,
              );
              for (final label in {
                playAction.label,
                '立即播放',
                '重新观看',
                '继续观看',
                '重新选集',
                for (final item in widget.works)
                  for (final episode in item.episodes) ...[
                    '续看第 ${episode.number} 集',
                    '重看第 ${episode.number} 集',
                  ],
              }) {
                final painter = TextPainter(
                  text: TextSpan(
                    text: label,
                    style: theme.textTheme.labelLarge,
                  ),
                  textDirection: textDirection,
                  textScaler: textScaler,
                  locale: locale,
                )..layout(maxWidth: labelWidth);
                playLabelHeight = math.max(playLabelHeight, painter.height);
                painter.dispose();
              }
            }
            return CoverLight(
              work: current,
              syncDock: true,
              builder: (context, tint) {
                final surface = theme.scaffoldBackgroundColor;
                final backdrop = wide
                    ? current.wideAsset ?? current.featureAsset
                    : null;
                final posterTint = backdrop == null ? tint : null;
                void openDetail() => _openDetail(posterTint);
                final info = AnimatedSwitcher(
                  duration: motion ? ReeloMotion.standard : Duration.zero,
                  switchInCurve: ReeloMotion.enter,
                  switchOutCurve: ReeloMotion.exit,
                  layoutBuilder: (child, _) => child ?? const SizedBox.shrink(),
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
                  child: KeyedSubtree(
                    key: ValueKey('${current.id}-featured-copy'),
                    child: _FeaturedCopy(
                      work: current,
                      tint: tint,
                      wide: wide,
                      large: large,
                      progress: widget.progress,
                      titleCandidates: widget.works,
                      reserveProgress: !wide && widget.reserveProgress,
                    ),
                  ),
                );
                final actionButtons = [
                  FilledButton.icon(
                    onPressed: _opening ? null : () => _play(posterTint),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      padding: EdgeInsets.symmetric(
                        horizontal: wide || large ? 20 : 24,
                      ),
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                      shape: const StadiumBorder(),
                    ),
                    icon: _opening
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(playAction.icon, size: 21),
                    label: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: playLabelHeight),
                      child: Align(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Text(
                          playAction.label,
                          maxLines: wide ? 1 : null,
                          overflow: wide ? TextOverflow.ellipsis : null,
                        ),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: openDetail,
                    style: TextButton.styleFrom(
                      foregroundColor: wide
                          ? Colors.white.withValues(alpha: .84)
                          : theme.colorScheme.onSurfaceVariant,
                      textStyle: detailTextStyle,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(44, 44),
                    ),
                    child: const Text('查看详情'),
                  ),
                ];
                final actions = wide
                    ? Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: actionButtons,
                      )
                    : large || constraints.maxWidth < 320
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: actionButtons,
                      )
                    : Row(
                        children: [
                          Expanded(child: actionButtons.first),
                          const SizedBox(width: 16),
                          SizedBox(
                            width: detailActionWidth,
                            child: actionButtons.last,
                          ),
                        ],
                      );
                final tabs = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < choices; i++)
                      Tooltip(
                        message: widget.works[i].title,
                        child: Semantics(
                          selected: i == widget.selected,
                          button: true,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(44, 44),
                              padding: EdgeInsets.zero,
                              shape: const CircleBorder(),
                              foregroundColor: wide
                                  ? Colors.white
                                  : theme.colorScheme.onSurface,
                            ),
                            onPressed: () => select(i),
                            child: AnimatedContainer(
                              duration: motion
                                  ? ReeloMotion.fast
                                  : Duration.zero,
                              height: 4,
                              width: i == widget.selected ? 22 : 6,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(3),
                                color:
                                    (wide
                                            ? Colors.white
                                            : theme.colorScheme.onSurface)
                                        .withValues(
                                          alpha: i == widget.selected
                                              ? .92
                                              : .28,
                                        ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
                final radius = BorderRadius.circular(wide ? 24 : 20);
                final panel = Color.lerp(const Color(0xFF111117), tint, .10)!;
                final padding = wide ? 32.0 : 16.0;
                if (!wide) {
                  final ambient = current.featureAsset ?? current.posterAsset;
                  final posters = _dragMotion(
                    width: constraints.maxWidth,
                    motion: motion && choices == 2,
                    child: _FeaturedPosters(
                      activePoster: _activePoster,
                      works: widget.works,
                      selected: widget.selected,
                      position: _position,
                      onSelect: select,
                      onOpen: openDetail,
                      motion: motion,
                      width: _posterWidth(constraints.maxWidth),
                    ),
                  );
                  final content = Stack(
                    children: [
                      Positioned.fill(
                        child: ColoredBox(
                          color: Color.lerp(surface, tint, .10)!,
                        ),
                      ),
                      if (ambient != null ||
                          (current.posterUrl?.isNotEmpty ?? false))
                        Positioned.fill(
                          child: AnimatedSwitcher(
                            duration: motion
                                ? ReeloMotion.standard
                                : Duration.zero,
                            layoutBuilder: (child, _) =>
                                child ?? const SizedBox.shrink(),
                            child: Opacity(
                              key: ValueKey('${current.id}-mobile-ambient'),
                              opacity: theme.brightness == Brightness.dark
                                  ? .36
                                  : .22,
                              child: ImageFiltered(
                                imageFilter: ui.ImageFilter.blur(
                                  sigmaX: 22,
                                  sigmaY: 22,
                                  tileMode: ui.TileMode.clamp,
                                ),
                                child: _WorkImage(
                                  work: current,
                                  asset: ambient,
                                  showLoadingIndicator: false,
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0, .32, .70, 1],
                              colors: [
                                surface.withValues(alpha: .08),
                                surface.withValues(alpha: .18),
                                surface.withValues(alpha: .88),
                                surface,
                              ],
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.only(
                          top: shortPhone ? 8 : 12,
                          bottom: choices > 1 ? 2 : 20,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (shortPhone && !large)
                              Row(
                                children: [
                                  SizedBox(
                                    width: constraints.maxWidth * .46,
                                    child: posters,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(child: info),
                                  const SizedBox(width: 8),
                                ],
                              )
                            else ...[
                              posters,
                              SizedBox(height: shortPhone ? 12 : 20),
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: padding,
                                ),
                                child: info,
                              ),
                            ],
                            SizedBox(height: shortPhone ? 12 : 18),
                            if (shortPhone && !large) ...[
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: padding,
                                ),
                                child: SizedBox(
                                  width: double.infinity,
                                  child: actionButtons.first,
                                ),
                              ),
                              Row(
                                children: [
                                  Expanded(child: actionButtons.last),
                                  if (choices > 1) tabs,
                                ],
                              ),
                            ] else ...[
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: padding,
                                ),
                                child: actions,
                              ),
                              if (choices > 1) Center(child: tabs),
                            ],
                          ],
                        ),
                      ),
                    ],
                  );
                  return ClipRRect(borderRadius: radius, child: content);
                }
                final posterWidth = (constraints.maxWidth * .27).clamp(
                  96.0,
                  224.0,
                );
                return _dragMotion(
                  width: constraints.maxWidth,
                  motion: motion,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: .06),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: .22),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: radius,
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          Positioned.fill(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ColoredBox(color: panel),
                                if (backdrop == null &&
                                    current.posterUrl != null)
                                  Positioned.fill(
                                    left: constraints.maxWidth * .3,
                                    child: Opacity(
                                      opacity: .38,
                                      child: ImageFiltered(
                                        imageFilter: ui.ImageFilter.blur(
                                          sigmaX: 20,
                                          sigmaY: 20,
                                          tileMode: ui.TileMode.clamp,
                                        ),
                                        child: _WorkImage(
                                          work: current,
                                          showLoadingIndicator: false,
                                        ),
                                      ),
                                    ),
                                  ),
                                if (backdrop == null)
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: RadialGradient(
                                        center: const Alignment(.86, -.55),
                                        radius: 1.28,
                                        colors: [
                                          Color.lerp(
                                            panel,
                                            tint,
                                            .50,
                                          )!.withValues(alpha: .72),
                                          panel.withValues(alpha: .94),
                                        ],
                                      ),
                                    ),
                                  )
                                else
                                  AnimatedSwitcher(
                                    duration: motion
                                        ? ReeloMotion.standard
                                        : Duration.zero,
                                    layoutBuilder: (child, _) =>
                                        child ?? const SizedBox.shrink(),
                                    child: KeyedSubtree(
                                      key: ValueKey(current.id),
                                      child: _WorkImage(
                                        work: current,
                                        asset: backdrop,
                                        alignment: const Alignment(.5, -.6),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (backdrop != null)
                            Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      panel,
                                      panel.withValues(alpha: .92),
                                      panel.withValues(alpha: .14),
                                      Colors.transparent,
                                    ],
                                    stops: const [0, .32, .74, 1],
                                  ),
                                ),
                              ),
                            ),
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              padding,
                              padding,
                              padding,
                              choices == 1 ? padding : 4,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          info,
                                          const SizedBox(height: 24),
                                          actions,
                                        ],
                                      ),
                                    ),
                                    if (backdrop == null) ...[
                                      const SizedBox(width: 32),
                                      SizedBox(
                                        width: posterWidth,
                                        child: AspectRatio(
                                          aspectRatio: 2 / 3,
                                          child: GestureDetector(
                                            onTap: openDetail,
                                            child: AnimatedSwitcher(
                                              duration: motion
                                                  ? ReeloMotion.standard
                                                  : Duration.zero,
                                              layoutBuilder: (child, _) =>
                                                  child ??
                                                  const SizedBox.shrink(),
                                              child: HeroMode(
                                                key: _activePoster,
                                                enabled: motion,
                                                child: Hero(
                                                  createRectTween: _posterRect,
                                                  tag: PosterPreview(
                                                    current,
                                                  ).tag,
                                                  child: PosterArtwork(
                                                    key: ValueKey(current.id),
                                                    work: current,
                                                    showMetadata: false,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ] else
                                      SizedBox(
                                        width: constraints.maxWidth * .41,
                                      ),
                                  ],
                                ),
                                if (choices > 1)
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: tabs,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _FeaturedPosters extends StatelessWidget {
  const _FeaturedPosters({
    required this.activePoster,
    required this.works,
    required this.selected,
    required this.position,
    required this.onSelect,
    required this.onOpen,
    required this.motion,
    required this.width,
  });

  final Key activePoster;
  final List<Work> works;
  final int selected;
  final Animation<double> position;
  final ValueChanged<int> onSelect;
  final VoidCallback onOpen;
  final bool motion;
  final double width;

  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox(
      width: 380,
      height: width * 1.5,
      child: ClipRect(
        child: Stack(
          alignment: Alignment.center,
          children: [
            for (var i = 0; i < works.length; i++)
              if (i == selected || works.length >= 3) _poster(i, width),
          ],
        ),
      ),
    ),
  );

  Widget _poster(int index, double width) {
    final work = works[index];
    final active = index == selected;
    return AnimatedBuilder(
      key: ValueKey(work.id),
      animation: position,
      child: SizedBox(
        width: width,
        height: width * 1.5,
        child: Semantics(
          button: true,
          label: active ? '查看《${work.title}》详情' : '切换到《${work.title}》',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: active ? onOpen : () => onSelect(index),
            child: active
                ? HeroMode(
                    key: activePoster,
                    enabled: motion,
                    child: Hero(
                      createRectTween: _posterRect,
                      tag: PosterPreview(work).tag,
                      child: PosterArtwork(
                        key: ValueKey('${work.id}-mobile'),
                        work: work,
                        showMetadata: false,
                      ),
                    ),
                  )
                : ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: _WorkImage(
                      work: work,
                      asset: work.posterAsset,
                      showLoadingIndicator: false,
                    ),
                  ),
          ),
        ),
      ),
      builder: (context, child) {
        // Wrap outside the clipped viewport. Each work has a single element.
        final center = motion && works.length >= 3
            ? position.value
            : selected.toDouble();
        final half = works.length / 2;
        final offset = (index - center + half) % works.length - half;
        if (offset.abs() >= 1.5) return const SizedBox.shrink();
        final distance = offset.abs().clamp(0.0, 1.0);
        return Transform.translate(
          offset: Offset(offset * width, 0),
          child: Transform.scale(
            scale: 1 - .16 * distance,
            child: Opacity(opacity: 1 - .38 * distance, child: child),
          ),
        );
      },
    );
  }
}

class _FeaturedCopy extends StatelessWidget {
  const _FeaturedCopy({
    required this.work,
    required this.tint,
    required this.wide,
    required this.large,
    required this.progress,
    required this.titleCandidates,
    required this.reserveProgress,
  });
  final Work work;
  final Color tint;
  final bool wide;
  final bool large;
  final WatchProgress? progress;
  final List<Work> titleCandidates;
  final bool reserveProgress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    final ink = wide ? Colors.white : colors.onSurface;
    final summary = work.isRemote ? work.description : work.tagline;
    final metadata = [...work.genres.take(2), _featuredEpisodeLabel(work)];
    final progressFraction = progress?.fraction ?? 0;
    final hasProgress = progressFraction > 0 && progressFraction < 1;
    final progressLineHeight = MediaQuery.textScalerOf(context).scale(11) * 1.4;
    final titleStyle = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        color: ink,
        fontSize: wide
            ? 42
            : large
            ? 24
            : 26,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: -.35,
      ),
    );
    final title = Text(
      work.title,
      textAlign: wide ? TextAlign.start : TextAlign.center,
      maxLines: large ? 3 : 2,
      overflow: TextOverflow.ellipsis,
      style: titleStyle,
    );
    return Column(
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Wrap(
          alignment: wide ? WrapAlignment.start : WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(
              '本期主推',
              style: TextStyle(
                color: wide
                    ? Color.lerp(tint, Colors.white, .72)
                    : colors.onSurfaceVariant,
                fontSize: wide ? 13 : 12,
                fontWeight: FontWeight.w400,
                letterSpacing: 1,
              ),
            ),
            if (work.badge.isNotEmpty && work.badge != work.sourceName)
              Text(
                work.badge,
                style: TextStyle(
                  color: ink.withValues(alpha: .65),
                  fontSize: wide ? 12 : 10,
                  fontWeight: FontWeight.w400,
                ),
              ),
          ],
        ),
        SizedBox(height: wide ? 14 : 10),
        if (wide)
          title
        else
          LayoutBuilder(
            builder: (context, constraints) {
              // Reserve only the tallest title in this carousel. A short-title
              // catalog keeps its natural height while mixed titles stay still.
              var height = 0.0;
              for (final candidate in titleCandidates) {
                final painter = TextPainter(
                  text: TextSpan(text: candidate.title, style: titleStyle),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  locale: Localizations.maybeLocaleOf(context),
                  maxLines: large ? 3 : 2,
                  ellipsis: '…',
                )..layout(maxWidth: constraints.maxWidth);
                height = math.max(height, painter.height);
                painter.dispose();
              }
              return ConstrainedBox(
                key: const ValueKey('featured-title-slot'),
                constraints: BoxConstraints(minHeight: height),
                child: Align(
                  heightFactor: 1,
                  alignment: Alignment.center,
                  child: title,
                ),
              );
            },
          ),
        SizedBox(height: large ? 7 : 10),
        Text.rich(
          TextSpan(
            children: [
              for (var index = 0; index < metadata.length; index++) ...[
                if (index > 0)
                  TextSpan(
                    text: '  ·  ',
                    style: TextStyle(
                      color: ink.withValues(alpha: .38),
                      fontSize: wide ? 14 : 12,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                TextSpan(
                  text: metadata[index],
                  style: TextStyle(
                    color: wide
                        ? Colors.white.withValues(alpha: .76)
                        : colors.onSurfaceVariant,
                    fontSize: wide ? 13 : 12,
                    height: 1.35,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ],
          ),
          style: TextStyle(
            fontSize: wide ? 13 : 12,
            height: 1.35,
            fontWeight: FontWeight.w400,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (hasProgress || reserveProgress) ...[
          const SizedBox(height: 9),
          if (!hasProgress)
            SizedBox(height: progressLineHeight + 7)
          else
            Builder(
              builder: (context) {
                final label = Text(
                  '已看到 ${(progressFraction * 100).round()}%',
                  style: TextStyle(
                    color: wide
                        ? Color.lerp(tint, Colors.white, .78)
                        : colors.onSurfaceVariant,
                    fontSize: wide ? 12 : 11,
                    fontWeight: FontWeight.w400,
                    height: 1.4,
                  ),
                );
                final bar = Semantics(
                  container: true,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      minHeight: 3,
                      value: progressFraction,
                      backgroundColor: ink.withValues(alpha: .14),
                      valueColor: AlwaysStoppedAnimation(
                        Color.lerp(tint, accent, .72),
                      ),
                      semanticsLabel: '观看进度',
                      semanticsValue: '${(progressFraction * 100).round()}%',
                    ),
                  ),
                );
                if (wide) {
                  return Row(
                    children: [
                      label,
                      const SizedBox(width: 8),
                      Expanded(child: bar),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(height: progressLineHeight, child: label),
                    const SizedBox(height: 4),
                    SizedBox(width: double.infinity, child: bar),
                  ],
                );
              },
            ),
        ],
        if (wide && !large && summary.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            summary,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFFE6E5EB),
              fontSize: 15,
              height: 1.5,
            ),
          ),
        ],
      ],
    );
  }
}

String _featuredEpisodeLabel(Work work) {
  // Catalog samples may list fewer videos than the detail response.
  if (work.isRemote && work.totalEpisodeCount == null) return '查看选集';
  return _workEpisodeLabel(work);
}
