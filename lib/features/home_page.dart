part of 'pages.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  late Future<_HomeCatalog> _catalog;
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _selected = 0;
    _catalog = _fetch();
  }

  Future<_HomeCatalog> _fetch({bool refresh = false}) async {
    final source = ref.read(catalogRepositoryProvider);
    final works = await (refresh
        ? source.refreshFeatured()
        : source.featured());
    final seen = <String>{};
    final unique = works.where((w) => seen.add(w.id)).toList();
    // Only link to genres the current source can actually filter on.
    final genres = unique.length < 4
        ? const <String>[]
        : await source.genres().catchError((_) => const <String>[]);
    return _HomeCatalog(unique, genres);
  }

  Future<void> _refresh() async {
    try {
      final fresh = await _fetch(refresh: true);
      if (!mounted) return;
      setState(() {
        _selected = 0;
        _catalog = Future.value(fresh);
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('刷新失败，已保留上次加载的内容')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider);
    final tv = ref.watch(televisionProvider);
    return FutureBuilder<_HomeCatalog>(
      future: _catalog,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return ReeloPage(
            child: _CatalogLoadFailure(onRetry: () => setState(_load)),
          );
        }
        final data = snapshot.data;
        if (data == null) return const ReeloPage(child: ReeloLoading());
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
        final options = data.works.take(4).toList();
        final current = options[_selected];
        final recent = library.recentProgress
            .take(4)
            .map((p) => p.workId)
            .where((id) => id != current.id)
            .toList();
        final shelves = data.shelves({current.id, ...recent});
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
                      TextButton.icon(
                        onPressed: () => context.go('/discover'),
                        icon: const Icon(Icons.search_rounded, size: 18),
                        label: const Text('找剧'),
                      ),
                    ],
                  ),
                const SizedBox(height: 12),
                _FeaturedStage(
                  works: options,
                  selected: _selected,
                  progress: library.progressByWorkId[current.id],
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
                  const SizedBox(height: 22),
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
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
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
  }
}

class _HomeCatalog {
  const _HomeCatalog(this.works, this.genres);
  final List<Work> works;
  final List<String> genres;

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

  Map<String, List<Work>> shelves(Set<String> excluded) {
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

class _FeaturedStage extends ConsumerStatefulWidget {
  const _FeaturedStage({
    required this.works,
    required this.selected,
    required this.onSelect,
    required this.progress,
  });

  final List<Work> works;
  final int selected;
  final ValueChanged<int> onSelect;
  final WatchProgress? progress;

  @override
  ConsumerState<_FeaturedStage> createState() => _FeaturedStageState();
}

class _FeaturedStageState extends ConsumerState<_FeaturedStage> {
  double _drag = 0;
  bool _opening = false;
  int _request = 0;

  Work get work => widget.works[widget.selected];

  Widget _dragMotion({
    required Widget child,
    required double width,
    required bool motion,
  }) {
    final fraction = width <= 0
        ? 0.0
        : (_drag / width).clamp(-.14, .14).toDouble();
    final settling = _drag.abs() < .001;
    return AnimatedContainer(
      key: const ValueKey('featured-drag-motion'),
      duration: settling && motion ? ReeloMotion.standard : Duration.zero,
      curve: ReeloMotion.exit,
      transformAlignment: Alignment.center,
      transform: Matrix4.identity()
        ..translateByDouble(fraction * width, 0, 0, 1)
        ..scaleByDouble(
          1 - fraction.abs() * .035,
          1 - fraction.abs() * .035,
          1,
          1,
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

  void _openDetail() {
    if (_opening) {
      _request++;
      setState(() => _opening = false);
    }
    context.push('/detail/${work.id}', extra: work);
  }

  Future<void> _play() async {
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
        _openDetail();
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

  @override
  Widget build(BuildContext context) {
    final television = ref.watch(televisionProvider);
    final motion = !television && !MediaQuery.disableAnimationsOf(context);
    final current = work;
    final saved = widget.progress;
    final episode = current.episodes
        .where((e) => e.id == saved?.episodeId)
        .firstOrNull;
    final label = saved == null
        ? '立即播放'
        : episode == null
        ? '继续观看'
        : '续看第 ${episode.number} 集';
    final choices = widget.works.length;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: choices < 2 ? null : (_) => _drag = 0,
      onHorizontalDragUpdate: choices < 2
          ? null
          : (details) => setState(() => _drag += details.delta.dx),
      onHorizontalDragEnd: choices < 2
          ? null
          : (details) {
              final velocity = details.primaryVelocity ?? 0;
              if (_drag.abs() < 36 && velocity.abs() < 250) {
                setState(() => _drag = 0);
                return;
              }
              final direction = velocity.abs() >= 250 ? velocity : _drag;
              setState(() => _drag = 0);
              widget.onSelect(
                (widget.selected + (direction < 0 ? 1 : -1)) % choices,
              );
            },
      child: CoverLight(
        work: current,
        syncDock: true,
        builder: (context, tint) => LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 640;
            final large = MediaQuery.textScalerOf(context).scale(1) > 1.35;
            final backdrop = wide
                ? current.wideAsset ?? current.featureAsset
                : null;
            final ambient = !wide
                ? current.featureAsset ?? current.posterAsset
                : null;
            final info = _FeaturedCopy(
              work: current,
              tint: tint,
              wide: wide,
              large: large,
              progress: widget.progress,
            );
            final actions = Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _opening ? null : _play,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    padding: EdgeInsets.symmetric(horizontal: wide ? 20 : 14),
                    backgroundColor: reeloAccent,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  icon: _opening
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow_rounded, size: 21),
                  label: Text(label),
                ),
                TextButton(
                  onPressed: _openDetail,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('查看详情'),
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
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => widget.onSelect(i),
                        child: AnimatedContainer(
                          duration: motion ? ReeloMotion.fast : Duration.zero,
                          height: 4,
                          width: i == widget.selected ? 25 : 10,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: i == widget.selected
                                ? Colors.white
                                : Colors.white38,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
            final radius = BorderRadius.circular(wide ? 24 : 20);
            final panel = Color.lerp(const Color(0xFF111117), tint, .17)!;
            final padding = wide ? 32.0 : 16.0;
            final compact = !wide && (large || constraints.maxWidth < 310);
            final posterWidth = (constraints.maxWidth * (wide ? .27 : .38))
                .clamp(96.0, wide ? 224.0 : 150.0);
            final infoColumn = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                info,
                if (wide) ...[const SizedBox(height: 24), actions],
              ],
            );
            if (!wide) {
              final heroHeight = (constraints.maxWidth * 1.16)
                  .clamp(410.0, 492.0)
                  .toDouble();
              final foregroundWidth = (constraints.maxWidth * .50)
                  .clamp(170.0, 220.0)
                  .toDouble();
              return _dragMotion(
                width: constraints.maxWidth,
                motion: motion,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    boxShadow: [
                      BoxShadow(
                        color: tint.withValues(alpha: .16),
                        blurRadius: 28,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: radius,
                    child: SizedBox(
                      height: heroHeight,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (ambient != null)
                            AnimatedSwitcher(
                              duration: motion
                                  ? ReeloMotion.standard
                                  : Duration.zero,
                              layoutBuilder: (child, _) =>
                                  child ?? const SizedBox.shrink(),
                              child: Opacity(
                                key: ValueKey('${current.id}-mobile-ambient'),
                                opacity: .58,
                                child: ImageFiltered(
                                  imageFilter: ui.ImageFilter.blur(
                                    sigmaX: 26,
                                    sigmaY: 26,
                                    tileMode: ui.TileMode.clamp,
                                  ),
                                  child: _WorkImage(
                                    work: current,
                                    asset: ambient,
                                    alignment: Alignment.center,
                                  ),
                                ),
                              ),
                            )
                          else
                            ColoredBox(color: panel),
                          const Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  stops: [0, .38, .68, 1],
                                  colors: [
                                    Color(0x16090B0F),
                                    Color(0x22090B0F),
                                    Color(0xC7090B0F),
                                    Color(0xF7090B0F),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Align(
                            alignment: Alignment.topCenter,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 14),
                              child: SizedBox(
                                width: foregroundWidth,
                                height: heroHeight * .58,
                                child: GestureDetector(
                                  onTap: _openDetail,
                                  child: HeroMode(
                                    enabled: motion,
                                    child: Hero(
                                      tag: 'poster-${current.id}',
                                      child: PosterArtwork(
                                        key: ValueKey('${current.id}-mobile'),
                                        work: current,
                                        showMetadata: false,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: padding,
                            right: padding,
                            bottom: 10,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                info,
                                const SizedBox(height: 10),
                                actions,
                                if (choices > 1) ...[
                                  const SizedBox(height: 2),
                                  Align(
                                    alignment: Alignment.center,
                                    child: tabs,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }
            return _dragMotion(
              width: constraints.maxWidth,
              motion: motion,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  boxShadow: [
                    BoxShadow(
                      color: tint.withValues(alpha: .17),
                      blurRadius: 36,
                      offset: const Offset(0, 9),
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
                            if (ambient != null)
                              AnimatedSwitcher(
                                duration: motion
                                    ? ReeloMotion.standard
                                    : Duration.zero,
                                layoutBuilder: (child, _) =>
                                    child ?? const SizedBox.shrink(),
                                child: Opacity(
                                  key: ValueKey('${current.id}-ambient'),
                                  opacity: .34,
                                  child: ImageFiltered(
                                    imageFilter: ui.ImageFilter.blur(
                                      sigmaX: 24,
                                      sigmaY: 24,
                                      tileMode: ui.TileMode.clamp,
                                    ),
                                    child: _WorkImage(
                                      work: current,
                                      asset: ambient,
                                      alignment: Alignment.center,
                                    ),
                                  ),
                                ),
                              ),
                            ColoredBox(
                              color: panel.withValues(
                                alpha: ambient == null ? 1 : .72,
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
                                Expanded(child: infoColumn),
                                if (backdrop == null) ...[
                                  SizedBox(width: wide ? 32 : 12),
                                  SizedBox(
                                    width: posterWidth,
                                    child: AspectRatio(
                                      aspectRatio: 2 / 3,
                                      child: GestureDetector(
                                        onTap: _openDetail,
                                        child: AnimatedSwitcher(
                                          duration: motion
                                              ? ReeloMotion.standard
                                              : Duration.zero,
                                          layoutBuilder: (child, _) =>
                                              child ?? const SizedBox.shrink(),
                                          child: HeroMode(
                                            enabled: motion,
                                            child: Hero(
                                              tag: 'poster-${current.id}',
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
                                  SizedBox(width: constraints.maxWidth * .41),
                              ],
                            ),
                            if (!wide) ...[
                              SizedBox(height: compact ? 10 : 14),
                              actions,
                            ],
                            if (choices > 1)
                              Align(
                                alignment: wide
                                    ? Alignment.centerLeft
                                    : Alignment.center,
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
        ),
      ),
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
  });
  final Work work;
  final Color tint;
  final bool wide;
  final bool large;
  final WatchProgress? progress;

  @override
  Widget build(BuildContext context) {
    final summary = work.isRemote ? work.description : work.tagline;
    final metadata = [...work.genres.take(2), _featuredEpisodeLabel(work)];
    final progressFraction = progress?.fraction ?? 0;
    final hasProgress = progressFraction > 0 && progressFraction < 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '本期主推',
          style: TextStyle(
            color: Color.lerp(tint, Colors.white, .55),
            fontSize: wide ? 14 : 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1,
          ),
        ),
        SizedBox(height: wide ? 14 : 9),
        Text(
          work.title,
          maxLines: large ? 3 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            fontSize: wide ? 42 : 24,
            height: 1.19,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final item in metadata)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: .14),
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: wide ? 10 : 8,
                    vertical: wide ? 6 : 5,
                  ),
                  child: Text(
                    item,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: .86),
                      fontSize: wide ? 13 : 11,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (hasProgress) ...[
          const SizedBox(height: 9),
          Builder(
            builder: (context) {
              final label = Text(
                '已看到 ${(progressFraction * 100).round()}%',
                style: TextStyle(
                  color: Color.lerp(tint, Colors.white, .78),
                  fontSize: wide ? 12 : 11,
                  fontWeight: FontWeight.w700,
                ),
              );
              final bar = ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  minHeight: 3,
                  value: progressFraction,
                  backgroundColor: Colors.white.withValues(alpha: .18),
                  valueColor: AlwaysStoppedAnimation(
                    Color.lerp(tint, reeloAccent, .72),
                  ),
                  semanticsLabel: '观看进度',
                  semanticsValue: '${(progressFraction * 100).round()}%',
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label,
                  const SizedBox(height: 4),
                  SizedBox(width: double.infinity, child: bar),
                ],
              );
            },
          ),
        ],
        if (!large && summary.isNotEmpty) ...[
          SizedBox(height: wide ? 14 : 10),
          Text(
            summary,
            maxLines: wide ? 2 : 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: const Color(0xFFE6E5EB),
              fontSize: wide ? 15 : 13,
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
