part of 'pages.dart';

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({
    super.key,
    required this.workId,
    required this.episodeId,
    this.fromStart = false,
    this.fullscreen = false,
    this.adaptive = true,
    this.preview,
    this.locked = false,
  });

  final String workId;
  final String episodeId;
  final bool fromStart;
  final bool fullscreen;
  final bool adaptive;
  final Work? preview;
  final bool locked;

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  PlayerSession? _session;
  PlaybackRequest? _attempt;
  CancellationToken? _variantLookup;
  Future<void>? _closing;
  PlaybackRequest? _releasing;
  Timer? _releaseDeadline;
  PreparableCatalog? _preloader;
  StreamSubscription<PlaybackEvent>? _subscription;
  Work? _work;
  Episode? _episode;
  MediaAsset? _asset;
  PlaybackEvent? _event;
  PlaybackEvent? _checkpoint;
  Future<void> Function(PlaybackEvent)? _persist;
  String? _error;
  Timer? _watchdog;
  Timer? _frameHint;
  Timer? _frameDeadline;
  bool _showFrameHint = false;
  bool _frameReported = false;
  Timer? _jumpTimer;
  String? _jumpFeedback;
  Timer? _pauseDeadline;
  Timer? _hideControls;
  late bool _foreground;
  // Leaving the foreground revokes even a play request still waiting on a seek.
  Object? _playRequest;
  bool _awaitingPlayback = false;
  Duration? _resumePosition;
  bool _completed = false;
  bool _panelOpen = false;
  bool _locked = false;
  bool _boosting = false;
  Future<void>? _startingBoost;
  Future<void>? _restoringSpeed;
  Future<void>? _speedChange;
  bool _controlsVisible = true;
  final _backFocus = FocusNode(debugLabel: '返回');
  final _favoriteFocus = FocusNode(debugLabel: '收藏');
  final _variantsFocus = FocusNode(debugLabel: '线路');
  final _lockFocus = FocusNode(debugLabel: '锁定');
  final _rewindFocus = FocusNode(debugLabel: '回退');
  final _previousFocus = FocusNode(debugLabel: '上一集');
  final _nextFocus = FocusNode(debugLabel: '下一集');
  final _unlockFocus = FocusNode(debugLabel: '解除锁定');
  final _playbackFocus = FocusNode(debugLabel: '播放控制');
  final _settingsFocus = FocusNode(debugLabel: '播放设置');
  final _episodesFocus = FocusNode(debugLabel: '选集');
  final _seekFocus = FocusNode(debugLabel: '进度');
  final _autoPlayFocus = FocusNode(debugLabel: '自动连播');
  final _speedFocus = FocusNode(debugLabel: '播放倍速');
  final _episodeFocus = FocusNode(debugLabel: '当前集');
  late bool _fullscreen;
  late bool _fromStart;
  late String _targetEpisodeId;
  int _generation = 0;
  int _saveRevision = 0;
  double? _seekPosition;
  bool _dragging = false;
  late final AnimationController _swipe = AnimationController.unbounded(
    vsync: this,
  );
  double? _swipeStartY;
  double _videoHeight = 1;
  bool _portrait = false;
  bool _inline = false;
  bool get _immersive => _fullscreen || _locked || (_portrait && !_inline);
  Timer? _seekDeadline;
  Duration? _queuedSeek;
  Duration _lastSavedPosition = Duration.zero;
  bool _saveFailed = false;

  @override
  void initState() {
    super.initState();
    _fullscreen = widget.fullscreen;
    _locked = widget.locked;
    _fromStart = widget.fromStart;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    if (_fullscreen) _setSystemBars(true);
    _open(episodeId: widget.episodeId);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    final portrait =
        widget.adaptive &&
        size.width < 600 &&
        size.height > size.width &&
        MediaQuery.navigationModeOf(context) != NavigationMode.directional;
    if (_portrait != portrait) {
      _portrait = portrait;
      _controlsVisible = true;
      _swipeStartY = null;
      _swipe.value = 0;
      _scheduleHide();
    }
  }

  @override
  void didUpdateWidget(PlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workId != widget.workId ||
        oldWidget.episodeId != widget.episodeId ||
        oldWidget.fromStart != widget.fromStart) {
      if (oldWidget.workId == widget.workId &&
          widget.episodeId == _targetEpisodeId &&
          oldWidget.fromStart == widget.fromStart) {
        return;
      }
      _fromStart = widget.fromStart;
      _preloader?.cancelPreparation();
      _open(episodeId: widget.episodeId);
    }
  }

  bool _current(int attempt) => mounted && attempt == _generation;

  Future<void> _closeSession({bool handoff = false}) {
    final previous = _attempt;
    if (handoff && previous != null && !previous.isCancelled) {
      previous.record('superseded');
    }
    _attempt?.cancel();
    _variantLookup?.cancel();
    _variantLookup = null;
    final subscription = _subscription;
    final session = _session;
    _subscription = null;
    _session = null;
    _awaitingPlayback = false;
    _startingBoost = null;
    _restoringSpeed = null;
    _speedChange = null;
    _boosting = false;
    _watchdog?.cancel();
    _stopFrameWatch();
    _jumpTimer?.cancel();
    _jumpFeedback = null;
    _pauseDeadline?.cancel();
    _pauseDeadline = null;
    _seekDeadline?.cancel();
    _seekDeadline = null;
    _queuedSeek = null;
    _dragging = false;
    _hideControls?.cancel();
    subscription?.cancel().ignore();
    // Every superseding intent joins the original release, including its
    // deadline. A timeout never grants permission to open another player.
    if (session == null) return _closing ?? Future<void>.value();
    if (PlaybackRequest.tracing) _releasing = previous;
    if (handoff) {
      _releaseDeadline = Timer(const Duration(seconds: 5), () {
        _attempt?.record('release.timeout', releasing: previous);
        _fail(_generation, '切集超时，请稍后重试');
      });
    }
    previous?.record('release.start');
    return _closing = Future.sync(session.dispose).whenComplete(() {
      _releaseDeadline?.cancel();
      _closing = null;
      _releasing = null;
      previous?.record('release.settled');
      if (mounted && _error != null) setState(() {});
    });
  }

  void _startWatchdog(int attempt) {
    _watchdog?.cancel();
    if (!_foreground) return;
    _watchdog = Timer(const Duration(seconds: 30), () {
      _fail(attempt, '加载超时，请检查网络后重试');
    });
  }

  void _fail(int attempt, String message) {
    if (!_current(attempt)) return;
    _attempt?.record('failed');
    _flushProgress();
    _generation++;
    _preloader?.cancelPreparation();
    _closeSession().ignore();
    if (_fullscreen) _setSystemBars(false);
    setState(() {
      _fullscreen = false;
      _locked = false;
      _error = message;
    });
  }

  String _failureMessage(Object error) {
    if (error is TimeoutException) return '加载超时，请检查网络后重试';
    if (error is StateError) {
      if (error.message.contains('过期')) return '播放地址已过期，请重试';
      if (error.message.contains('公开') || error.message.contains('不可用')) {
        return '来源暂未提供此集，请重新选集';
      }
    }
    if (error is PlatformException && error.code == 'player_stopping') {
      return '切集超时，请稍后重试';
    }
    if (error is PlatformException ||
        error is UnsupportedError ||
        error is MissingPluginException) {
      return '设备暂时无法播放此视频';
    }
    return '视频加载失败，请检查网络后重试';
  }

  void _retry() {
    if (_error == null || _closing != null || !_foreground) return;
    _open(
      input: PlaybackRequest.startInput('retry'),
      episodeId: _targetEpisodeId,
      autoPlay: _playRequest != null,
      resumePosition: _resumePosition,
      retryOf: _attempt?.traceId,
    );
  }

  Future<void> _open({
    required String episodeId,
    PlaybackInput? input,
    MediaAsset? assetOverride,
    Duration? resumePosition,
    bool autoPlay = true,
    int? retryOf,
  }) async {
    input ??= PlaybackRequest.startInput('route');
    // Flush under the outgoing generation so a late write cannot report an
    // error against the next episode, even when switching back to the same ID.
    _flushProgress();
    final attempt = ++_generation;
    final closed = _closeSession(handoff: true);
    _targetEpisodeId = episodeId;
    _resumePosition = resumePosition;
    final cancellation = PlaybackRequest(
      attempt,
      input: input,
      retryOf: retryOf,
      episodeNumber: _targetEpisode?.number,
    );
    _attempt = cancellation;
    cancellation.record(
      retryOf == null ? 'intent.accepted' : 'retry.accepted',
      input: input?.source,
      releasing: _releasing,
    );
    _swipeStartY = null;
    _swipe.value = 0;
    _controlsVisible = true;
    final request = _foreground && autoPlay ? Object() : null;
    _playRequest = request;
    final keepWork = _work?.id == widget.workId;
    if (PlaybackRequest.tracing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_current(attempt)) {
          cancellation.record(
            _event == null ? 'target.loading' : 'target.bound',
          );
        }
      });
    }
    setState(() {
      _error = null;
      if (!keepWork) _work = null;
      _episode = null;
      _persist = null;
      _asset = null;
      _event = null;
      _frameReported = false;
      _seekPosition = null;
      _lastSavedPosition = Duration.zero;
      _saveFailed = false;
      _completed = false;
    });
    try {
      await closed;
    } catch (_) {
      _fail(attempt, '切集失败，请重试');
      return;
    }
    if (!_current(attempt)) return;
    try {
      cancellation.record('lookup.start');
      _startWatchdog(attempt);
      final catalog = ref.read(catalogRepositoryProvider);
      if (catalog is PreparableCatalog) {
        _preloader = catalog as PreparableCatalog;
      }
      final work = await waitForOperation(
        catalog.findWork(widget.workId),
        cancellation,
      );
      if (!_current(attempt)) return;
      final episode = work?.episodes
          .where((e) => e.id == episodeId)
          .firstOrNull;
      if (work == null || episode == null || episode.workId != work.id) {
        _fail(attempt, '此集已不可用，请重新选集');
        return;
      }
      cancellation.episodeNumber = episode.number;
      setState(() => _work = work);
      final asset =
          assetOverride ??
          await catalog.findAsset(episode.assetId, cancellation: cancellation);
      if (!_current(attempt)) return;
      if (asset == null ||
          asset.workId != work.id ||
          asset.episodeId != episode.id ||
          (!asset.isRemote && !asset.redistributable)) {
        _fail(attempt, '来源暂未提供此集，请重新选集');
        return;
      }
      cancellation.record('lookup.done');
      final storage = ref.read(libraryProvider.notifier);
      _persist = (event) => storage.saveProgress(
        workId: work.id,
        episodeId: episode.id,
        position: event.position,
        duration: event.duration,
      );
      var library = const LibrarySnapshot();
      try {
        library = await storage.savedSnapshot();
      } on LibraryWritePending {
        _fail(attempt, '片库仍在保存，请稍后重试');
        return;
      } catch (_) {
        // The app shell exposes the storage retry action.
      }
      if (!_current(attempt)) return;
      final session = await ref
          .read(playerBackendProvider)
          .open(asset, cancellation: cancellation);
      if (!_current(attempt)) {
        await session.dispose();
        return;
      }
      _work = work;
      _episode = episode;
      _asset = asset;
      _session = session;
      _subscription = session.events.listen(
        (event) => _onEvent(attempt, event),
        onError: (Object error) => _fail(attempt, _failureMessage(error)),
      );
      _event = session.currentEvent;
      if (_event!.status == PlayerStatus.error) {
        _fail(attempt, '视频播放失败，请重试');
        return;
      }
      _watchFirstFrame(attempt, _event!);
      final saved = library.progressByWorkId[work.id];
      Duration? targetPosition = resumePosition;
      if (targetPosition == null &&
          !_fromStart &&
          saved != null &&
          saved.episodeId == episode.id &&
          !saved.isComplete) {
        targetPosition = saved.position;
        cancellation.record('resume.saved');
      }
      if (targetPosition != null && targetPosition != session.position) {
        await session.seek(targetPosition);
        if (!_current(attempt)) return;
      }
      if (library.playbackSpeed != 1) {
        await session.setSpeed(library.playbackSpeed);
        if (!_current(attempt)) return;
      }
      if (request != null && request == _playRequest) {
        await _play(session, request);
        if (!_current(attempt) || request != _playRequest) return;
      } else if (_playRequest == null &&
          _event?.status != PlayerStatus.preparing) {
        _watchdog?.cancel();
      }
      _scheduleHide();
      setState(() {});
    } catch (error) {
      if (cancellation.isCancelled) return;
      _fail(attempt, _failureMessage(error));
    }
  }

  void _stopFrameWatch() {
    _frameHint?.cancel();
    _frameDeadline?.cancel();
    _frameDeadline = null;
    _showFrameHint = false;
  }

  void _watchFirstFrame(int attempt, PlaybackEvent event) {
    final session = _session;
    if (session is! OhosPlayerSession) return;
    if (session.hasFrame) {
      _stopFrameWatch();
      if (!_frameReported && PlaybackRequest.tracing) {
        _frameReported = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_current(attempt)) _attempt?.record('cover.removed');
        });
      }
      return;
    }
    if (!_foreground ||
        _playRequest == null ||
        event.status != PlayerStatus.playing) {
      _stopFrameWatch();
      return;
    }
    if (!const bool.fromEnvironment(
          'REELO_FIRST_FRAME_GUARD',
          defaultValue: true,
        ) ||
        _frameDeadline != null) {
      return;
    }
    _frameHint = Timer(const Duration(seconds: 3), () {
      if (_current(attempt) && !session.hasFrame) {
        setState(() => _showFrameHint = true);
      }
    });
    _frameDeadline = Timer(const Duration(seconds: 10), () {
      if (!_current(attempt) || session.hasFrame) return;
      _attempt?.record('frame.timeout');
      _fail(attempt, '画面加载超时，请重试');
    });
  }

  void _prepareNextEpisode() {
    final work = _work;
    final episode = _episode;
    final preloader = _preloader;
    if (work == null || episode == null || preloader == null) return;
    final index = work.episodes.indexOf(episode) + 1;
    if (index < work.episodes.length) {
      preloader.prepareAsset(work.episodes[index].assetId).ignore();
    }
  }

  void _onEvent(int attempt, PlaybackEvent event) {
    if (!_current(attempt)) return;
    if (event.status == PlayerStatus.error) {
      _fail(attempt, '视频播放失败，请重试');
      return;
    }
    final previous = _event;
    final playing = event.status == PlayerStatus.playing;
    final finished = event.status == PlayerStatus.completed;
    // Native time updates may still report playing while pause is in flight.
    if (playing && _playRequest == null) return;
    // A replay seek can still report the previous run's completed state.
    if (_awaitingPlayback && _completed && finished) return;
    _watchFirstFrame(attempt, event);
    if (event.status == PlayerStatus.paused || finished) {
      _pauseDeadline?.cancel();
      _pauseDeadline = null;
    }
    if (playing || (finished && event.position > Duration.zero)) {
      _awaitingPlayback = false;
    }
    if (playing &&
        (previous?.position != event.position ||
            previous?.status != event.status)) {
      _startWatchdog(attempt);
    } else if (!_awaitingPlayback &&
        (finished ||
            event.status == PlayerStatus.paused ||
            (_playRequest == null && event.status == PlayerStatus.ready))) {
      _watchdog?.cancel();
    }
    setState(() {
      _event = event;
      if (!playing && !_locked) _controlsVisible = true;
    });
    if (playing && previous?.status != event.status) {
      _attempt?.record('playing');
      _scheduleHide();
      _prepareNextEpisode();
    }
    // Audio time before a real video frame is not watch progress.
    final session = _session;
    if (session is OhosPlayerSession && !session.hasFrame) {
      if (finished && _playRequest != null) _fail(attempt, '画面加载超时，请重试');
      return;
    }
    // Only an explicit restart may replace saved progress on a zero-time play event.
    if (playing && _fromStart && event.position == Duration.zero) {
      _saveRestart(event);
    } else if ((playing || finished || event.status == PlayerStatus.paused) &&
        event.position > Duration.zero) {
      _fromStart = false;
      _resumePosition = finished ? Duration.zero : event.position;
      _checkpoint = event;
      if (!playing ||
          _saveFailed ||
          (event.position - _lastSavedPosition).abs() >=
              const Duration(seconds: 5)) {
        _flushProgress();
      }
    }
    if (playing) _completed = false;
    if (finished && !_completed) {
      _completed = true;
      if (_playRequest != null &&
          !_panelOpen &&
          ref.read(libraryProvider).autoPlay) {
        _switchEpisode(1, automatic: true);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (_foreground == foreground) return;
    setState(() => _foreground = foreground);
    if (!_foreground) {
      final shouldPause =
          _awaitingPlayback || _event?.status == PlayerStatus.playing;
      _playRequest = null;
      _awaitingPlayback = false;
      _hideControls?.cancel();
      if (!_locked) _controlsVisible = true;
      _preloader?.cancelPreparation();
      _watchdog?.cancel();
      _stopFrameWatch();
      _flushProgress();
      _setBoost(false);
      final session = _session;
      if (session != null && shouldPause) {
        unawaited(_pause(session));
      }
    } else if (_error == null &&
        _closing == null &&
        (_session == null || _event?.status == PlayerStatus.preparing)) {
      _startWatchdog(_generation);
    }
  }

  Future<void> _pause(PlayerSession session) async {
    await _setBoost(false);
    if (!mounted || session != _session) return;
    if (_pauseDeadline != null) return;
    final attempt = _generation;
    _playRequest = null;
    _watchdog?.cancel();
    _stopFrameWatch();
    _hideControls?.cancel();
    _flushProgress();
    // The platform may acknowledge the command before the player stops.
    final deadline = Timer(const Duration(seconds: 5), () {
      _fail(attempt, '暂停失败，请重试');
    });
    setState(() => _pauseDeadline = deadline);
    try {
      await session.pause();
    } catch (_) {
      if (_pauseDeadline == deadline) _fail(attempt, '暂停失败，请重试');
    }
  }

  @override
  void dispose() {
    if (PlaybackRequest.tracing) {
      final session = _session;
      var phase = 'exit';
      if (session == null && _error == null) {
        phase = 'exit.loading';
      } else if (session is OhosPlayerSession && !session.hasFrame) {
        phase = 'exit.beforeFrame';
      }
      _attempt?.record(phase, releasing: _releasing);
    }
    _swipe.dispose();
    _backFocus.dispose();
    _favoriteFocus.dispose();
    _variantsFocus.dispose();
    _lockFocus.dispose();
    _rewindFocus.dispose();
    _previousFocus.dispose();
    _nextFocus.dispose();
    _unlockFocus.dispose();
    _playbackFocus.dispose();
    _settingsFocus.dispose();
    _episodesFocus.dispose();
    _seekFocus.dispose();
    _autoPlayFocus.dispose();
    _speedFocus.dispose();
    _episodeFocus.dispose();
    _generation++;
    _preloader?.cancelPreparation();
    _releaseDeadline?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    if (_fullscreen) _setSystemBars(false);
    _flushProgress();
    _closeSession().ignore();
    super.dispose();
  }

  void _saveRestart(PlaybackEvent event) {
    _fromStart = false;
    _resumePosition = Duration.zero;
    _checkpoint = event;
    _flushProgress();
  }

  void _flushProgress() {
    final event = _checkpoint;
    if (event == null) return;
    _checkpoint = null;
    _saveFailed = true;
    unawaited(_saveProgress(event));
  }

  Future<void> _saveProgress(PlaybackEvent event) async {
    final attempt = _generation;
    final revision = ++_saveRevision;
    final persist = _persist;
    try {
      await persist?.call(event);
      if (_current(attempt) && revision == _saveRevision) {
        _saveFailed = false;
        _lastSavedPosition = event.position;
      }
    } catch (error) {
      if (_current(attempt) && revision == _saveRevision) {
        _saveFailed = true;
        _checkpoint ??= event;
        if (mounted) _showStorageFailure(context, error);
      }
    }
  }

  Work? get _currentWork {
    final work = _work ?? widget.preview;
    return work?.id == widget.workId ? work : null;
  }

  Episode? get _targetEpisode => _currentWork?.episodes
      .where((item) => item.id == _targetEpisodeId)
      .firstOrNull;

  Widget _loadingView(Work work) {
    final target = _targetEpisode;
    final message = target == null ? null : '正在进入第 ${target.number} 集';
    if (!_immersive) {
      return ReeloPage(
        bottomPadding: 28,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PageBack(fallback: '/detail/${widget.workId}'),
            const ReeloLoading(),
            if (message != null) Center(child: Text(message)),
            if (work.episodes.length > 1) ...[
              const SizedBox(height: 20),
              _EpisodeSelection(
                work: work,
                selectedId: _targetEpisodeId,
                replaceRoute: true,
                onSelect: _selectEpisode,
              ),
            ],
          ],
        ),
      );
    }
    return PopScope(
      canPop: !_locked && !_fullscreen && context.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _back},
        child: Stack(
          fit: StackFit.expand,
          children: [
            _video(work, null),
            if (message != null)
              IgnorePointer(
                child: Align(
                  alignment: const Alignment(0, .68),
                  child: Semantics(
                    liveRegion: true,
                    child: _PlaybackBadge(message),
                  ),
                ),
              ),
            Align(
              alignment: Alignment.topLeft,
              child: IconButton(
                autofocus: ref.watch(televisionProvider),
                tooltip: _locked ? '解除锁定' : '返回',
                onPressed: _back,
                icon: Icon(
                  _locked ? Icons.lock_rounded : Icons.arrow_back_rounded,
                  color: Colors.white,
                ),
              ),
            ),
            if (!_locked &&
                work.episodes.length > 1 &&
                MediaQuery.sizeOf(context).width >= 600)
              Align(
                alignment: Alignment.topRight,
                child: IconButton(
                  tooltip: '选集',
                  onPressed: _showEpisodes,
                  icon: const Icon(
                    Icons.video_library_outlined,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final work = _work;
    final episode = _episode;
    final event = _event;
    if (_error != null || work == null || episode == null || event == null) {
      final preview = _currentWork;
      if (_error == null && preview != null) return _loadingView(preview);
      final target = _targetEpisode;
      return ReeloPage(
        bottomPadding: 28,
        child: Column(
          children: [
            _PageBack(fallback: '/detail/${widget.workId}'),
            if (_error != null) ...[
              ReeloEmptyState(
                icon: Icons.error_outline_rounded,
                title: _error!,
                description: target == null
                    ? '返回详情后可以重新选择剧集。'
                    : '${preview!.title} · 第 ${target.number} 集',
              ),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                children: [
                  FilledButton.icon(
                    onPressed: _closing == null && _foreground ? _retry : null,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('重试'),
                  ),
                  if (work != null && work.episodes.length > 1)
                    OutlinedButton(
                      onPressed: _closing == null && _foreground
                          ? _showEpisodes
                          : null,
                      child: const Text('重新选集'),
                    ),
                ],
              ),
            ] else
              const ReeloLoading(),
          ],
        ),
      );
    }
    final library = ref.watch(libraryProvider);
    final favorite = library.isFavorite(work.id);
    final playing = event.status == PlayerStatus.playing;
    final finished = event.status == PlayerStatus.completed;
    final first = work.episodes.first.id == episode.id;
    final last = work.episodes.last.id == episode.id;
    final episodeLabel = '第 ${episode.number} 集';
    final title = episode.title.trim();
    final heading =
        title.isEmpty ||
            title.replaceAll(RegExp(r'\s+'), '') == '第${episode.number}集'
        ? episodeLabel
        : '$episodeLabel · $title';
    final hasDuration = event.duration > Duration.zero;
    final position = hasDuration
        ? (_seekPosition ?? event.position.inMilliseconds)
              .clamp(0, event.duration.inMilliseconds)
              .toDouble()
        : 0.0;
    final header = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          focusNode: _backFocus,
          tooltip: _fullscreen ? '退出全屏' : '返回详情',
          onPressed: _back,
          icon: Icon(
            _fullscreen
                ? Icons.fullscreen_exit_rounded
                : Icons.arrow_back_rounded,
          ),
        ),
        Flexible(
          child: Text(
            _fullscreen ? '${work.title} · $episodeLabel' : work.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          focusNode: _favoriteFocus,
          tooltip: favorite ? '取消收藏' : '收藏',
          onPressed: () => _toggleFavorite(work.id),
          icon: Icon(
            favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: favorite ? colors.primary : null,
          ),
        ),
        IconButton(
          focusNode: _settingsFocus,
          tooltip: '播放设置',
          onPressed: _showPreferences,
          icon: const Icon(Icons.tune_rounded),
        ),
        if (_asset?.hasVariants == true)
          IconButton(
            focusNode: _variantsFocus,
            tooltip: '线路与画质',
            onPressed: _showMediaVariants,
            icon: const Icon(Icons.high_quality_outlined),
          ),
        if (_immersive)
          IconButton(
            focusNode: _lockFocus,
            tooltip: '锁定屏幕',
            onPressed: () {
              unawaited(_setBoost(false));
              setState(() => _locked = true);
            },
            icon: const Icon(Icons.lock_open_rounded),
          ),
      ],
    );
    final secondaryColor = _immersive
        ? Colors.white70
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final timeStyle = TextStyle(
      fontSize: 12,
      color: secondaryColor,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final controls = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_immersive && !_fullscreen) ...[
          Text(
            heading,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
        ] else if (!_fullscreen) ...[
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(heading, style: Theme.of(context).textTheme.titleLarge),
              Text(
                work.isRemote ? work.sourceName : '演示片段',
                style: TextStyle(fontSize: 12, color: secondaryColor),
              ),
            ],
          ),
          const SizedBox(height: 6),
        ],
        if (finished && !_awaitingPlayback)
          Text(
            last
                ? (work.episodeCount > work.episodes.length
                      ? '已看完当前公开剧集'
                      : '全剧已看完')
                : '本集已播完',
            style: TextStyle(color: colors.primary),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton(
              focusNode: _rewindFocus,
              tooltip: '回退 15 秒',
              onPressed: hasDuration ? () => _jump(-15) : null,
              icon: const Icon(Icons.replay_rounded),
            ),
            IconButton(
              focusNode: _previousFocus,
              tooltip: '上一集',
              onPressed: first ? null : () => _switchEpisode(-1),
              icon: const Icon(Icons.skip_previous_rounded),
            ),
            IconButton(
              focusNode: _playbackFocus,
              autofocus: ref.watch(televisionProvider),
              tooltip: playing ? '暂停' : '播放',
              onPressed: _awaitingPlayback || _pauseDeadline != null
                  ? null
                  : _togglePlayback,
              color: _immersive ? Colors.white : colors.primary,
              icon: Icon(
                playing
                    ? Icons.pause_circle_filled_rounded
                    : Icons.play_circle_fill_rounded,
                size: _immersive ? 36 : 50,
              ),
            ),
            IconButton(
              focusNode: _nextFocus,
              tooltip: '下一集',
              onPressed: last ? null : () => _switchEpisode(1),
              icon: const Icon(Icons.skip_next_rounded),
            ),
            IconButton(
              focusNode: _episodesFocus,
              tooltip: _immersive ? '选集' : '全屏播放',
              onPressed: _immersive
                  ? _showEpisodes
                  : () => _setFullscreen(true),
              icon: Icon(
                _immersive
                    ? Icons.video_library_outlined
                    : Icons.fullscreen_rounded,
              ),
            ),
          ],
        ),
        Row(
          children: [
            Text(
              _formatDuration(
                hasDuration
                    ? Duration(milliseconds: position.round())
                    : event.position,
              ),
              style: timeStyle,
            ),
            Expanded(
              child: Slider(
                focusNode: _seekFocus,
                value: position,
                max: hasDuration ? event.duration.inMilliseconds.toDouble() : 1,
                onChangeStart: (_) {
                  _dragging = true;
                  _hideControls?.cancel();
                },
                onChanged: hasDuration
                    ? (value) => setState(() => _seekPosition = value)
                    : null,
                onChangeEnd: _seekTo,
              ),
            ),
            Text(
              hasDuration ? _formatDuration(event.duration) : '--:--',
              style: timeStyle,
            ),
          ],
        ),
        if (library.playbackSpeed != 1)
          Center(child: Text('${library.playbackSpeed}×', style: timeStyle)),
      ],
    );
    final video = _video(work, event);
    if (_immersive) return _immersiveView(video, header, controls);
    final page = ReeloPage(
      bottomPadding: 28,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth > 720;
              final compact =
                  constraints.maxWidth < 360 ||
                  MediaQuery.textScalerOf(context).scale(1) > 1.35;
              final viewport = MediaQuery.sizeOf(context).height;
              final height = wide
                  ? (viewport * .72).clamp(180.0, 620.0)
                  : (viewport - 430).clamp(180.0, 520.0);
              final frame = Center(
                child: SizedBox(
                  width: height * 9 / 16,
                  height: height,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: .08),
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: video,
                    ),
                  ),
                ),
              );
              final decoratedPanel = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest
                          .withValues(alpha: .28),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: colors.outlineVariant.withValues(alpha: .48),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                      child: controls,
                    ),
                  ),
                  const SizedBox(height: 18),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.surface.withValues(alpha: .48),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: colors.outlineVariant.withValues(alpha: .48),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                      child: _EpisodeSelection(
                        work: work,
                        selectedId: episode.id,
                        replaceRoute: true,
                        onSelect: _selectEpisode,
                      ),
                    ),
                  ),
                ],
              );
              final panel = compact
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        IconButtonTheme(
                          data: IconButtonThemeData(
                            style: IconButton.styleFrom(
                              minimumSize: const Size(44, 44),
                              padding: EdgeInsets.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                          child: controls,
                        ),
                        const SizedBox(height: 10),
                        _EpisodeSelection(
                          work: work,
                          selectedId: episode.id,
                          replaceRoute: true,
                          onSelect: _selectEpisode,
                        ),
                      ],
                    )
                  : decoratedPanel;
              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: frame),
                    const SizedBox(width: 30),
                    Expanded(flex: 4, child: panel),
                  ],
                );
              }
              return Column(
                children: [
                  frame,
                  SizedBox(height: compact ? 8 : 17),
                  panel,
                ],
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
        RepaintBoundary(
          child: CoverLight(
            work: work,
            builder: (context, tint) => DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: MediaQuery.sizeOf(context).width > 784
                      ? const Alignment(-0.4, -0.2)
                      : const Alignment(0, -0.28),
                  radius: 0.88,
                  colors: [
                    tint.withValues(alpha: dark ? 0.38 : 0.18),
                    tint.withValues(alpha: 0),
                  ],
                ),
              ),
            ),
          ),
        ),
        page,
      ],
    );
  }

  Widget _video(Work work, PlaybackEvent? event) {
    final loading = event == null;
    final session = _session;
    final colors = Theme.of(context).colorScheme;
    return GestureDetector(
      key: const ValueKey('player-video'),
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: gestures.DragStartBehavior.down,
      onTap: loading || _locked
          ? null
          : () {
              if (_immersive) {
                setState(() => _controlsVisible = !_controlsVisible);
                _scheduleHide();
              } else {
                _togglePlayback();
              }
            },
      onDoubleTapDown: loading || _locked
          ? null
          : (details) => _doubleTapX = details.localPosition.dx,
      onDoubleTap: loading || _locked
          ? null
          : () {
              final fraction = _doubleTapX / _videoWidth;
              if (fraction > 0.33 && fraction < 0.67) {
                _togglePlayback();
              } else {
                _jump(fraction < 0.5 ? -15 : 15, feedback: true);
              }
            },
      onLongPressStart: loading || _locked ? null : (_) => _setBoost(true),
      onLongPressEnd: loading || _locked ? null : (_) => _setBoost(false),
      onLongPressCancel: loading || _locked ? null : () => _setBoost(false),
      onVerticalDragStart: _locked
          ? null
          : (details) {
              _hideControls?.cancel();
              _swipeStartY = details.globalPosition.dy;
              _swipe.value = 0;
            },
      onVerticalDragUpdate: _locked
          ? null
          : (details) {
              final start = _swipeStartY;
              if (start == null || _boosting || _panelOpen || !_foreground) {
                return;
              }
              // Compare thresholds in logical pixels, independent of the
              // return animation and the number of pointer updates.
              _swipe.value = (details.globalPosition.dy - start).clamp(
                -_videoHeight,
                _videoHeight,
              );
            },
      onVerticalDragCancel: _locked
          ? null
          : () => _settleSwipe(0, cancel: true),
      onVerticalDragEnd: _locked
          ? null
          : (details) => _settleSwipe(details.primaryVelocity ?? 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          _videoWidth = constraints.maxWidth;
          _videoHeight = constraints.maxHeight.clamp(1.0, double.infinity);
          return ColoredBox(
            color: Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedBuilder(
                  animation: _swipe,
                  child: Center(
                    child: AspectRatio(
                      key: const ValueKey('episode-frame'),
                      aspectRatio: 9 / 16,
                      child: session is OhosPlayerSession
                          ? Stack(
                              fit: StackFit.expand,
                              children: [
                                Texture(
                                  key: ValueKey(session.playerId),
                                  textureId: session.textureId,
                                ),
                                if (!session.hasFrame) _episodeCover(work),
                              ],
                            )
                          : _episodeCover(work),
                    ),
                  ),
                  builder: (context, frame) {
                    final offset = _swipe.value / _videoHeight;
                    final adjacent = _adjacentEpisode(offset);
                    final travel = adjacent == null ? offset * .12 : offset;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        FractionalTranslation(
                          translation: Offset(0, travel),
                          child: frame,
                        ),
                        if (adjacent != null)
                          FractionalTranslation(
                            translation: Offset(0, offset - offset.sign),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                _episodeCover(work),
                                const ColoredBox(color: Colors.black45),
                                Align(
                                  alignment: Alignment(
                                    0,
                                    offset < 0 ? -.72 : .72,
                                  ),
                                  child: _PlaybackBadge(
                                    '第 ${adjacent.number} 集',
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    );
                  },
                ),
                if (session is FakePlayerSession)
                  Positioned(
                    top: _immersive ? 62 : 10,
                    left: 10,
                    child: const _PlaybackBadge('模拟播放预览'),
                  ),
                if (_boosting)
                  const Center(child: _PlaybackBadge('2× 加速中'))
                else if (_showFrameHint)
                  const Center(child: _PlaybackBadge('正在加载画面'))
                else if (_jumpFeedback != null)
                  Center(child: _PlaybackBadge(_jumpFeedback!))
                else if (_foreground &&
                    (loading ||
                        _awaitingPlayback ||
                        event.status == PlayerStatus.preparing))
                  Center(
                    child: SizedBox.square(
                      dimension: 32,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: colors.primary,
                        backgroundColor: Colors.black38,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _episodeCover(Work work) => Center(
    child: AspectRatio(
      aspectRatio: 9 / 16,
      child: _WorkImage(
        work: work,
        asset: work.posterAsset ?? work.featureAsset,
      ),
    ),
  );

  Episode? _adjacentEpisode(double offset) {
    final episodes = _currentWork?.episodes;
    if (offset == 0 || episodes == null) return null;
    final current = episodes.indexWhere((item) => item.id == _targetEpisodeId);
    if (current < 0) return null;
    final index = current - offset.sign.toInt();
    return index >= 0 && index < episodes.length ? episodes[index] : null;
  }

  Future<void> _settleSwipe(double velocity, {bool cancel = false}) async {
    if (_swipeStartY == null) return;
    final input = PlaybackRequest.startInput('swipe');
    _swipeStartY = null;
    final offset = _swipe.value;
    final fling = velocity.abs() >= 550 && offset.abs() >= 32;
    final commit =
        !cancel &&
        !_locked &&
        !_boosting &&
        !_panelOpen &&
        _foreground &&
        (fling
            ? velocity.sign == offset.sign
            : offset.abs() >= .22 * _videoHeight);
    final next = commit ? _adjacentEpisode(offset) : null;
    if (next != null) {
      // Commit on lift. A second swipe may arrive before a slide can finish.
      _selectEpisode(next, input: input);
      return;
    }
    _attempt?.record(commit ? 'swipe.boundary' : 'swipe.cancelled');
    if (MediaQuery.disableAnimationsOf(context)) {
      _swipe.value = 0;
    } else if (offset != 0) {
      try {
        await _swipe
            .animateTo(
              0,
              duration: ReeloMotion.standard,
              curve: ReeloMotion.enter,
            )
            .orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (mounted) _scheduleHide();
  }

  double _doubleTapX = 0;
  double _videoWidth = 1;

  List<FocusNode> _remoteHeaderRow() => [
    _backFocus,
    _favoriteFocus,
    _settingsFocus,
    if (_asset?.hasVariants == true) _variantsFocus,
    _lockFocus,
  ];

  List<FocusNode> _remotePlaybackRow() => [
    if (_event!.duration > Duration.zero) _rewindFocus,
    if (_episode != _work!.episodes.first) _previousFocus,
    _playbackFocus,
    if (_episode != _work!.episodes.last) _nextFocus,
    _episodesFocus,
  ];

  void _moveFocus(TraversalDirection direction) {
    final header = _remoteHeaderRow();
    final playback = _remotePlaybackRow();
    final inHeader = header.any((node) => node.hasFocus);
    if (direction == TraversalDirection.up) {
      if (_seekFocus.hasFocus) {
        _playbackFocus.requestFocus();
      } else if (!inHeader) {
        _settingsFocus.requestFocus();
      }
      return;
    }
    if (direction == TraversalDirection.down) {
      if (inHeader) {
        _playbackFocus.requestFocus();
      } else if (_event!.duration > Duration.zero) {
        _seekFocus.requestFocus();
      }
      return;
    }
    final row = inHeader ? header : playback;
    var index = row.indexWhere((node) => node.hasFocus);
    if (index < 0) {
      index = row.indexOf(_playbackFocus);
      if (index < 0) index = 0;
    }
    final next = index + (direction == TraversalDirection.left ? -1 : 1);
    if (next >= 0 && next < row.length) {
      row[next].requestFocus();
    }
  }

  bool _activateFocusedControl() {
    final focused = FocusManager.instance.primaryFocus;
    if (focused == _backFocus) {
      _back();
      return true;
    }
    if (focused == _favoriteFocus) {
      unawaited(_toggleFavorite(_work!.id));
      return true;
    }
    if (focused == _settingsFocus) {
      unawaited(_showPreferences());
      return true;
    }
    if (focused == _variantsFocus && _asset?.hasVariants == true) {
      unawaited(_showMediaVariants());
      return true;
    }
    if (focused == _lockFocus) {
      unawaited(_setBoost(false));
      setState(() => _locked = true);
      return true;
    }
    if (focused == _rewindFocus) {
      _jump(-15);
      return true;
    }
    if (focused == _previousFocus) {
      _switchEpisode(-1);
      return true;
    }
    if (focused == _playbackFocus) {
      unawaited(_togglePlayback());
      return true;
    }
    if (focused == _nextFocus) {
      _switchEpisode(1);
      return true;
    }
    if (focused == _episodesFocus) {
      unawaited(_showEpisodes());
      return true;
    }
    return false;
  }

  Widget _immersiveView(Widget video, Widget header, Widget controls) {
    final television = ref.watch(televisionProvider);
    final reducedMotion = television || MediaQuery.disableAnimationsOf(context);
    final controlDuration = reducedMotion
        ? Duration.zero
        : ReeloMotion.standard;
    if (_locked && ref.read(televisionProvider)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _locked) _unlockFocus.requestFocus();
      });
    }
    return PopScope(
      canPop: !_locked && !_fullscreen && context.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _back,
          if (!_locked)
            const SingleActivator(LogicalKeyboardKey.space): _togglePlayback,
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event is KeyUpEvent) return KeyEventResult.ignored;
            if (_locked) {
              return const [
                    LogicalKeyboardKey.arrowUp,
                    LogicalKeyboardKey.arrowDown,
                    LogicalKeyboardKey.arrowLeft,
                    LogicalKeyboardKey.arrowRight,
                  ].contains(event.logicalKey)
                  ? KeyEventResult.handled
                  : KeyEventResult.ignored;
            }
            const remoteKeys = [
              LogicalKeyboardKey.arrowUp,
              LogicalKeyboardKey.arrowDown,
              LogicalKeyboardKey.arrowLeft,
              LogicalKeyboardKey.arrowRight,
              LogicalKeyboardKey.select,
              LogicalKeyboardKey.enter,
            ];
            if (!remoteKeys.contains(event.logicalKey)) {
              return KeyEventResult.ignored;
            }
            final hidden = !_controlsVisible;
            if (!hidden) {
              if (event.logicalKey == LogicalKeyboardKey.select ||
                  event.logicalKey == LogicalKeyboardKey.enter) {
                return _activateFocusedControl()
                    ? KeyEventResult.handled
                    : KeyEventResult.ignored;
              }
              final direction = switch (event.logicalKey) {
                LogicalKeyboardKey.arrowUp => TraversalDirection.up,
                LogicalKeyboardKey.arrowDown => TraversalDirection.down,
                LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
                LogicalKeyboardKey.arrowRight => TraversalDirection.right,
                _ => null,
              };
              if (direction != null) {
                if (_seekFocus.hasFocus &&
                    (direction == TraversalDirection.left ||
                        direction == TraversalDirection.right)) {
                  return KeyEventResult.ignored;
                }
                _moveFocus(direction);
                _scheduleHide();
                return KeyEventResult.handled;
              }
            }
            if (hidden) {
              setState(() => _controlsVisible = true);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _controlsVisible && !_locked) {
                  _playbackFocus.requestFocus();
                }
              });
            }
            _scheduleHide();
            return hidden ? KeyEventResult.handled : KeyEventResult.ignored;
          },
          child: FocusTraversalGroup(
            policy: WidgetOrderTraversalPolicy(),
            child: Theme(
              data: reeloTheme,
              child: Material(
                color: Colors.black,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    video,
                    if (_locked)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: IconButton.filledTonal(
                          focusNode: _unlockFocus,
                          tooltip: '解除锁定',
                          onPressed: _unlock,
                          icon: const Icon(Icons.lock_rounded),
                        ),
                      )
                    else ...[
                      _FadePresence(
                        visible: _controlsVisible,
                        duration: controlDuration,
                        begin: const Offset(0, -0.08),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.black87, Colors.transparent],
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(8, 4, 8, 28),
                              child: header,
                            ),
                          ),
                        ),
                      ),
                      _FadePresence(
                        visible: _controlsVisible,
                        duration: controlDuration,
                        begin: const Offset(0, 0.08),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: FractionallySizedBox(
                            widthFactor: 1,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxHeight:
                                    MediaQuery.sizeOf(context).height * .65,
                              ),
                              child: DecoratedBox(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Colors.black54,
                                      Colors.black87,
                                    ],
                                    stops: [0, .38, 1],
                                  ),
                                ),
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    28,
                                    16,
                                    12,
                                  ),
                                  child: controls,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _scheduleHide() {
    _hideControls?.cancel();
    if (!_immersive ||
        _dragging ||
        _seekDeadline != null ||
        _panelOpen ||
        !_controlsVisible ||
        _event?.status != PlayerStatus.playing) {
      return;
    }
    _hideControls = Timer(const Duration(seconds: 4), () {
      if (mounted && _event?.status == PlayerStatus.playing) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _setSystemBars(bool fullscreen) {
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      ),
    );
  }

  void _setFullscreen(bool fullscreen) {
    unawaited(_setBoost(false));
    _setSystemBars(fullscreen);
    setState(() {
      _fullscreen = fullscreen;
      _inline = !fullscreen;
      _controlsVisible = true;
    });
    _scheduleHide();
  }

  void _unlock() {
    setState(() {
      _locked = false;
      _controlsVisible = true;
    });
    _scheduleHide();
  }

  void _back() {
    if (_locked) {
      _unlock();
    } else if (_fullscreen) {
      _setFullscreen(false);
    } else if (context.canPop()) {
      context.pop();
    } else {
      context.go('/detail/${widget.workId}');
    }
  }

  Future<void> _toggleFavorite(String id) async {
    try {
      await ref.read(libraryProvider.notifier).toggleFavorite(id);
    } catch (error) {
      if (mounted) _showStorageFailure(context, error);
    }
  }

  Future<void> _setPreference({double? speed, bool? autoPlay}) async {
    final session = _session;
    if (session == null) return;
    if (speed == null) {
      return _applyPreference(session, autoPlay: autoPlay);
    }
    // Keep native changes, persistence and rollback in the same order.
    final pending = _speedChange ?? _restoringSpeed ?? Future<void>.value();
    final change = pending.then((_) async {
      if (!mounted || session != _session) return;
      await _applyPreference(session, speed: speed);
    });
    _speedChange = change;
    try {
      await change;
    } finally {
      if (_speedChange == change) _speedChange = null;
    }
  }

  Future<void> _applyPreference(
    PlayerSession session, {
    double? speed,
    bool? autoPlay,
  }) async {
    final previous = ref.read(libraryProvider).playbackSpeed;
    try {
      if (speed != null) await session.setSpeed(speed);
      if (!mounted || session != _session) return;
      await ref
          .read(libraryProvider.notifier)
          .setPlaybackPreferences(playbackSpeed: speed, autoPlay: autoPlay);
    } catch (error) {
      if (!mounted || session != _session) return;
      _showStorageFailure(
        context,
        error,
        message: '播放设置未能保存',
        replaceCurrent: true,
      );
      if (speed != null) {
        try {
          await session.setSpeed(previous);
        } catch (_) {
          if (session == _session) _fail(_generation, '倍速恢复失败，请重试');
        }
      }
    }
  }

  void _notify(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _showPreferences() async {
    await _panel<void>(
      initialFocus: _speedFocus,
      (context) => Consumer(
        builder: (context, ref, _) {
          final library = ref.watch(libraryProvider);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('播放倍速', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final rate in playbackSpeeds)
                    ChoiceChip(
                      autofocus: rate == library.playbackSpeed,
                      focusNode: rate == library.playbackSpeed
                          ? _speedFocus
                          : null,
                      label: Text(
                        '${rate == rate.round() ? rate.toInt() : rate}×',
                      ),
                      selected: library.playbackSpeed == rate,
                      showCheckmark: false,
                      onSelected: (_) => _setPreference(speed: rate),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                focusNode: _autoPlayFocus,
                contentPadding: EdgeInsets.zero,
                title: const Text('自动连播'),
                value: library.autoPlay,
                onChanged: (value) => _setPreference(autoPlay: value),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showMediaVariants() async {
    final asset = _asset;
    if (asset == null || !asset.hasVariants) return;
    final attempt = _generation;
    final active = asset.variants
        .where((variant) => variant.path == asset.path)
        .firstOrNull;
    PlaybackInput? input;
    final selected = await _panel<MediaVariant>(
      (context) => RadioGroup<MediaVariant>(
        groupValue: active,
        onChanged: (value) {
          if (value == null) return;
          input = PlaybackRequest.startInput('variant');
          Navigator.of(context).pop(value);
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('播放线路与画质', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            for (final variant in asset.variants)
              RadioListTile<MediaVariant>(
                value: variant,
                title: Text(variant.label),
                subtitle: variant.quality == null
                    ? null
                    : Text('${variant.quality}P'),
              ),
          ],
        ),
      ),
    );
    if (_current(attempt) && selected != null) {
      await _selectVariant(selected, input);
    }
  }

  Future<void> _selectVariant(
    MediaVariant requested,
    PlaybackInput? input,
  ) async {
    final source = _asset;
    final session = _session;
    final episode = _episode;
    if (source == null || session == null || episode == null) return;
    if (!source.variants.any((variant) => variant.id == requested.id)) return;
    _variantLookup?.cancel();
    final lookup = _variantLookup = CancellationToken();
    var currentAsset = source;
    var selected = requested;
    final expiry = requested.validUntil;
    if (expiry != null &&
        !expiry.isAfter(DateTime.now().add(const Duration(seconds: 5)))) {
      try {
        final refreshed = await ref
            .read(catalogRepositoryProvider)
            .findAsset(episode.assetId, cancellation: lookup);
        if (lookup.isCancelled || session != _session) return;
        if (refreshed == null) throw StateError('媒体地址已失效');
        final freshVariant = refreshed.variants
            .where((variant) => variant.id == requested.id)
            .firstOrNull;
        if (freshVariant == null) throw StateError('线路已失效');
        selected = freshVariant;
        currentAsset = refreshed;
      } catch (_) {
        if (!lookup.isCancelled && session == _session) {
          _notify('线路已失效，请重试或重新选择剧集');
        }
        return;
      }
    }
    // Until the first picture, the native clock can be audio-only. Reuse the
    // original start request (including an explicit restart) on the new line.
    final awaitingFrame = session is OhosPlayerSession && !session.hasFrame;
    if (awaitingFrame) _attempt?.record('variant.beforeFrame');
    final persist = _persist;
    if (!awaitingFrame && persist != null) {
      try {
        await persist(session.currentEvent);
      } catch (error) {
        if (mounted && !lookup.isCancelled && session == _session) {
          _showStorageFailure(context, error);
        }
        return;
      }
    }
    if (!mounted || lookup.isCancelled || session != _session) return;
    _checkpoint = null;
    if (!awaitingFrame) _fromStart = false;
    await _open(
      input: input,
      episodeId: episode.id,
      assetOverride: currentAsset.withVariant(selected),
      resumePosition: awaitingFrame ? _resumePosition : session.position,
      autoPlay: _shouldPlayNext,
    );
  }

  Future<void> _showEpisodes() async {
    final work = _currentWork;
    if (work == null || _panelOpen) return;
    final attempt = _generation;
    final selectedId = _targetEpisodeId;
    PlaybackInput? input;
    final selected = await _panel<Episode>(
      initialFocus: _episodeFocus,
      (context) => _EpisodeSelection(
        work: work,
        selectedId: selectedId,
        selectedFocusNode: _episodeFocus,
        onSelect: (episode) {
          input = PlaybackRequest.startInput('selection');
          Navigator.of(context).pop(episode);
        },
      ),
    );
    if (_current(attempt) && selected != null) {
      _selectEpisode(selected, input: input);
    }
  }

  Future<T?> _panel<T>(WidgetBuilder builder, {FocusNode? initialFocus}) async {
    if (_panelOpen) return null;
    unawaited(_setBoost(false));
    _panelOpen = true;
    final attempt = _generation;
    final wasComplete = _completed;
    _hideControls?.cancel();
    try {
      final television = ref.read(televisionProvider);
      final reducedMotion =
          television || MediaQuery.disableAnimationsOf(context);
      final selection = await showGeneralDialog<T>(
        context: context,
        barrierDismissible: true,
        barrierLabel: '关闭',
        barrierColor: Colors.black.withValues(alpha: .58),
        transitionDuration: reducedMotion ? Duration.zero : ReeloMotion.page,
        transitionBuilder: (context, animation, secondaryAnimation, child) =>
            child,
        pageBuilder: (context, animation, secondaryAnimation) {
          if (television) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) initialFocus?.requestFocus();
            });
          }
          final size = MediaQuery.sizeOf(context);
          final side = size.width > size.height;
          final radius = side
              ? const BorderRadius.only(
                  topLeft: Radius.circular(24),
                  bottomLeft: Radius.circular(24),
                )
              : const BorderRadius.vertical(top: Radius.circular(24));
          final panel = Material(
            color: Theme.of(context).colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(
                color: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withValues(alpha: .48),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Container(
              width: side ? 360 : 540,
              height: side ? double.infinity : null,
              constraints: BoxConstraints(
                maxHeight: size.height * (side ? 1 : 0.74),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!side)
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant
                                .withValues(alpha: .32),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: IconButton(
                        tooltip: '关闭',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ),
                    builder(context),
                  ],
                ),
              ),
            ),
          );
          return SafeArea(
            child: Align(
              alignment: side ? Alignment.centerRight : Alignment.bottomCenter,
              child: reducedMotion
                  ? panel
                  : SlideTransition(
                      position:
                          Tween<Offset>(
                                begin: side
                                    ? const Offset(1, 0)
                                    : const Offset(0, 1),
                                end: Offset.zero,
                              )
                              .chain(CurveTween(curve: ReeloMotion.enter))
                              .animate(animation),
                      child: panel,
                    ),
            ),
          );
        },
      );
      if (_current(attempt) &&
          selection == null &&
          !wasComplete &&
          _completed &&
          _playRequest != null &&
          ref.read(libraryProvider).autoPlay) {
        _switchEpisode(1, automatic: true);
      }
      return selection;
    } finally {
      _panelOpen = false;
      if (mounted) {
        _scheduleHide();
        if (ref.read(televisionProvider) && !_locked) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_locked) _playbackFocus.requestFocus();
          });
        }
      }
    }
  }

  Future<void> _setBoost(bool value) {
    final session = _session;
    if (session == null) return Future.value();
    if (_restoringSpeed != null) return _restoringSpeed!;
    if (value) {
      if (_locked ||
          _speedChange != null ||
          _panelOpen ||
          !_foreground ||
          _event?.status != PlayerStatus.playing) {
        return Future.value();
      }
      return _startingBoost ??= _startBoost(session);
    }
    final starting = _startingBoost;
    if (starting == null) return Future.value();
    return _restoringSpeed = _restoreSpeed(session, starting);
  }

  Future<void> _startBoost(PlayerSession session) async {
    try {
      await session.setSpeed(2);
      if (mounted && session == _session) setState(() => _boosting = true);
    } catch (_) {
      if (mounted && session == _session) {
        _startingBoost = null;
        _notify('倍速切换失败');
      }
    }
  }

  Future<void> _restoreSpeed(
    PlayerSession session,
    Future<void> starting,
  ) async {
    try {
      // A release may arrive before the native boost request completes.
      await starting;
      if (!mounted || session != _session || !_boosting) return;
      await session.setSpeed(ref.read(libraryProvider).playbackSpeed);
      if (mounted && session == _session) setState(() => _boosting = false);
    } catch (_) {
      if (mounted && session == _session) _fail(_generation, '倍速恢复失败，请重试');
    } finally {
      if (session == _session) {
        _startingBoost = null;
        _restoringSpeed = null;
      }
    }
  }

  Future<void> _play(
    PlayerSession session,
    Object request, {
    bool replay = false,
  }) async {
    setState(() => _awaitingPlayback = true);
    _startWatchdog(_generation);
    try {
      if (replay) await session.seek(Duration.zero);
      if (session == _session && request == _playRequest) await session.play();
    } catch (_) {
      if (session == _session && request == _playRequest) rethrow;
    }
  }

  Future<void> _togglePlayback() async {
    final session = _session;
    if (session == null ||
        !_foreground ||
        _awaitingPlayback ||
        _pauseDeadline != null) {
      return;
    }
    if (_event?.status == PlayerStatus.playing) return _pause(session);
    final request = Object();
    _playRequest = request;
    try {
      await _play(
        session,
        request,
        replay: _event?.status == PlayerStatus.completed,
      );
    } catch (_) {
      if (session == _session && request == _playRequest) {
        _fail(_generation, '播放控制失败，请重试');
      }
    }
  }

  void _jump(int seconds, {bool feedback = false}) {
    final event = _event!;
    if (event.duration <= Duration.zero) return;
    final base = _seekPosition ?? event.position.inMilliseconds;
    final target = (base + seconds * 1000).clamp(
      0,
      event.duration.inMilliseconds,
    );
    if (feedback) {
      final time = _formatDuration(Duration(milliseconds: target.round()));
      _jumpFeedback = '${seconds > 0 ? '+' : ''}$seconds  ·  $time';
      _jumpTimer?.cancel();
      _jumpTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted) setState(() => _jumpFeedback = null);
      });
    }
    _seekTo(target.toDouble());
  }

  Future<void> _seekTo(double value) async {
    final session = _session;
    if (session == null) return;
    _dragging = false;
    _hideControls?.cancel();
    setState(() => _seekPosition = value);
    _queuedSeek = Duration(milliseconds: value.round());
    if (_seekDeadline != null) return;

    // Only the newest pending target matters while the native seek is in flight.
    final attempt = _generation;
    while (_queuedSeek != null) {
      final target = _queuedSeek!;
      _queuedSeek = null;
      _seekDeadline = Timer(const Duration(seconds: 5), () {
        _fail(attempt, '进度调整超时，请重试');
      });
      try {
        await session.seek(target);
        if (!_current(attempt)) return;
        if (target == Duration.zero && session.position == Duration.zero) {
          _saveRestart(session.currentEvent);
        }
      } catch (_) {
        if (!_current(attempt)) return;
        if (_queuedSeek == null && !_dragging) _notify('进度调整失败，请重试');
      }
      _seekDeadline?.cancel();
      _seekDeadline = null;
    }
    if (_dragging) return;
    setState(() => _seekPosition = null);
    _scheduleHide();
  }

  bool get _shouldPlayNext {
    if (!_foreground || _playRequest == null) return false;
    if (_completed) return ref.read(libraryProvider).autoPlay;
    return _awaitingPlayback || _event?.status != PlayerStatus.paused;
  }

  void _switchEpisode(int offset, {bool automatic = false}) {
    final input = PlaybackRequest.startInput(automatic ? 'autoplay' : 'step');
    final next = _adjacentEpisode(-offset.toDouble());
    if (next != null) _selectEpisode(next, input: input);
  }

  void _selectEpisode(Episode episode, {PlaybackInput? input}) {
    input ??= PlaybackRequest.startInput('selection');
    if (!_foreground ||
        episode.workId != widget.workId ||
        episode.id == _targetEpisodeId) {
      _attempt?.record('selection.rejected', input: input?.source);
      return;
    }
    _preloader?.cancelPreparation(keep: episode.assetId);
    _fromStart = false;
    _open(
      input: input,
      episodeId: episode.id,
      resumePosition: Duration.zero,
      autoPlay: _shouldPlayNext,
    );
  }

  String _formatDuration(Duration value) {
    final minutes = value.inMinutes.toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}

class _PlaybackBadge extends StatelessWidget {
  const _PlaybackBadge(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xBA000000),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      child: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 11),
      ),
    ),
  );
}

class _FadePresence extends StatefulWidget {
  const _FadePresence({
    required this.visible,
    required this.duration,
    required this.begin,
    required this.child,
  });

  final bool visible;
  final Duration duration;
  final Offset begin;
  final Widget child;

  @override
  State<_FadePresence> createState() => _FadePresenceState();
}

class _FadePresenceState extends State<_FadePresence>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: widget.visible ? 1 : 0,
  )..addStatusListener(_onStatus);
  late final _animation = CurvedAnimation(
    parent: _controller,
    curve: ReeloMotion.enter,
    reverseCurve: ReeloMotion.exit,
  );
  Widget? _child;

  @override
  void initState() {
    super.initState();
    _child = widget.visible ? widget.child : null;
  }

  @override
  void didUpdateWidget(_FadePresence oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = widget.duration;
    if (widget.visible) {
      _child = widget.child;
      if (!oldWidget.visible) _controller.forward();
    } else {
      if (oldWidget.visible) _controller.reverse();
      if (_controller.isDismissed) _child = null;
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !widget.visible && mounted) {
      setState(() => _child = null);
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    _controller
      ..removeStatusListener(_onStatus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = _child;
    if (child == null) return const SizedBox.shrink();
    return ExcludeFocus(
      excluding: !widget.visible,
      child: ExcludeSemantics(
        excluding: !widget.visible,
        child: IgnorePointer(
          ignoring: !widget.visible,
          child: FadeTransition(
            opacity: _animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: widget.begin,
                end: Offset.zero,
              ).animate(_animation),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
