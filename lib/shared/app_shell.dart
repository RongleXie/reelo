import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../core/providers.dart';
import '../core/theme.dart';
import '../core/motion.dart';
import 'cover_light.dart';

export 'cover_light.dart';

const _destinations = [
  (path: '/', label: '首页', icon: Icons.home_outlined),
  (path: '/discover', label: '发现', icon: Icons.explore_outlined),
  (path: '/library', label: '片库', icon: Icons.bookmarks_outlined),
  (path: '/profile', label: '我的', icon: Icons.person_outline_rounded),
];

class AppShell extends ConsumerStatefulWidget {
  const AppShell({
    super.key,
    required this.location,
    required this.detailVisible,
    required this.television,
    required this.child,
  });

  final String location;
  final bool detailVisible;
  final bool television;
  final Widget child;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  final _navigationNodes = {
    for (final item in _destinations)
      item.path: FocusNode(debugLabel: item.label),
  };
  Color _coverLight = reeloAccent;
  bool _libraryNoticeDismissed = false;
  bool _conflictNoticeDismissed = false;

  @override
  void initState() {
    super.initState();
    _focusDestination();
  }

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Popping a detail or player route restores its originating content control.
    if (!oldWidget.television ||
        (oldWidget.location != widget.location &&
            _navigationNodes.containsKey(oldWidget.location))) {
      _focusDestination();
    }
  }

  void _focusDestination() {
    if (!widget.television) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.television) {
        _navigationNodes[widget.location]?.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    for (final node in _navigationNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(libraryProvider);
    ref.listen(libraryProvider, (previous, next) {
      if (ref.read(libraryProvider.notifier).hasStorageConflict) {
        _conflictNoticeDismissed = false;
      }
    });
    final libraryHydration = ref.watch(libraryHydrationProvider);
    final libraryNotice = _buildLibraryNotice(libraryHydration);
    final location = widget.location;
    final television = widget.television;
    final child = NotificationListener<CoverLightChanged>(
      onNotification: (event) {
        if (_coverLight != event.color) {
          setState(() => _coverLight = event.color);
        }
        return true;
      },
      child: widget.child,
    );
    final isRoot = _destinations.any((item) => item.path == location);
    final showDock = isRoot && (television || !widget.detailVisible);
    final transitionedChild = isRoot
        ? AnimatedSwitcher(
            duration: television || MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : ReeloMotion.page,
            switchInCurve: ReeloMotion.enter,
            switchOutCurve: ReeloMotion.exit,
            layoutBuilder: (currentChild, _) =>
                currentChild ?? const SizedBox.shrink(),
            transitionBuilder: (child, animation) => SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.018),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
            child: KeyedSubtree(key: ValueKey(location), child: child),
          )
        : child;
    // Keep the navigator's semantics boundary stable during poster Hero flights
    // as it moves in and out of the root switcher. Its modal barriers must
    // stay isolated from the shell notice painted before the content.
    final content = Semantics(container: true, child: transitionedChild);
    final surface = Theme.of(context).scaffoldBackgroundColor;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final tint = location == '/' ? _coverLight : colors.primary;
    final navigation = Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowLeft): PreviousFocusIntent(),
        SingleActivator(LogicalKeyboardKey.arrowRight): NextFocusIntent(),
      },
      child: FocusTraversalGroup(
        policy: ReadingOrderTraversalPolicy(),
        child: Row(
          children: [
            for (final destination in _destinations)
              Expanded(
                child: _NavigationButton(
                  label: destination.label,
                  icon: destination.icon,
                  selected: location == destination.path,
                  television: television,
                  focusNode: television
                      ? _navigationNodes[destination.path]
                      : null,
                  onPressed: () => context.go(destination.path),
                ),
              ),
          ],
        ),
      ),
    );

    final scaffold = Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            if (libraryNotice != null) libraryNotice,
            Expanded(
              child: television
                  ? Column(
                      children: [
                        if (showDock)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(32, 24, 32, 12),
                            child: Wrap(
                              spacing: 40,
                              runSpacing: 16,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                const ReeloWordmark(),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 520,
                                  ),
                                  child: navigation,
                                ),
                              ],
                            ),
                          ),
                        Expanded(
                          child: Focus(
                            canRequestFocus: false,
                            onFocusChange: (focused) {
                              // An incoming tab's route can claim focus after
                              // its transition. Keep actual content focus intact.
                              if (focused &&
                                  showDock &&
                                  FocusManager.instance.primaryFocus
                                      is FocusScopeNode) {
                                _focusDestination();
                              }
                            },
                            child: content,
                          ),
                        ),
                      ],
                    )
                  : Stack(
                      children: [
                        Positioned.fill(child: content),
                        if (showDock)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: 100,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      surface.withValues(alpha: 0),
                                      surface.withValues(
                                        alpha: dark ? .76 : .84,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (showDock)
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 390,
                                ),
                                child: AnimatedContainer(
                                  duration:
                                      MediaQuery.disableAnimationsOf(context)
                                      ? Duration.zero
                                      : ReeloMotion.page,
                                  curve: ReeloMotion.enter,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(32),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: dark ? .24 : .09,
                                        ),
                                        blurRadius: 24,
                                        offset: const Offset(0, 8),
                                      ),
                                      BoxShadow(
                                        color: tint.withValues(
                                          alpha: dark ? .12 : .07,
                                        ),
                                        blurRadius: 30,
                                        spreadRadius: -8,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(32),
                                    child: BackdropFilter(
                                      filter: ImageFilter.blur(
                                        sigmaX: 16,
                                        sigmaY: 16,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                            colors: [
                                              Color.lerp(
                                                dark
                                                    ? const Color(0xFF292D36)
                                                    : Colors.white,
                                                tint,
                                                .035,
                                              )!.withValues(
                                                alpha: dark ? .90 : .86,
                                              ),
                                              (dark
                                                      ? const Color(0xFF16191F)
                                                      : const Color(0xFFF8F8FA))
                                                  .withValues(
                                                    alpha: dark ? .94 : .92,
                                                  ),
                                            ],
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            32,
                                          ),
                                          border: Border.all(
                                            color:
                                                (dark
                                                        ? Colors.white
                                                        : colors.outline)
                                                    .withValues(
                                                      alpha: dark ? .13 : .16,
                                                    ),
                                          ),
                                        ),
                                        child: navigation,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
    if (!television) {
      final theme = Theme.of(context);
      // The dock lives in the body stack, outside Scaffold's inset calculation.
      return Theme(
        data: showDock
            ? theme.copyWith(
                snackBarTheme: theme.snackBarTheme.copyWith(
                  behavior: SnackBarBehavior.floating,
                  insetPadding: const EdgeInsets.fromLTRB(20, 4, 20, 96),
                ),
              )
            : theme,
        child: scaffold,
      );
    }
    final router = GoRouter.of(context);
    return MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(navigationMode: NavigationMode.directional),
      child: PopScope(
        canPop: location == '/',
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || location == '/') return;
          final segments = Uri.parse(location).pathSegments;
          if (segments.length == 3 && segments.first == 'play') {
            router.go('/detail/${Uri.encodeComponent(segments[1])}');
          } else {
            router.go('/');
          }
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape):
                router.routerDelegate.popRoute,
            const SingleActivator(LogicalKeyboardKey.goBack):
                router.routerDelegate.popRoute,
            const SingleActivator(LogicalKeyboardKey.browserBack):
                router.routerDelegate.popRoute,
          },
          child: scaffold,
        ),
      ),
    );
  }

  Widget? _buildLibraryNotice(AsyncValue<bool> hydration) {
    if (ref.read(libraryProvider.notifier).hasStorageConflict) {
      if (_conflictNoticeDismissed) return null;
      return _LibraryNotice(
        message: '其他标签页已更新片库。请重新读取后重做操作；完整恢复需要重新确认。',
        action: '重新读取',
        onAction: _retryLibraryHydration,
        onDismiss: _dismissLibraryNotice,
      );
    }
    _conflictNoticeDismissed = false;
    if (_libraryNoticeDismissed) return null;
    if (hydration.hasError) {
      return _LibraryNotice(
        message: '本地观看数据暂时无法读取。重试成功前，收藏和进度无法保存。',
        action: '重试',
        onAction: _retryLibraryHydration,
        onDismiss: _dismissLibraryNotice,
      );
    }
    if (hydration.asData?.value == true) {
      return _LibraryNotice(
        message: '本地观看数据损坏，已使用空记录继续。收藏和观看进度需要重新建立。',
        action: '知道了',
        onDismiss: _dismissLibraryNotice,
      );
    }
    return null;
  }

  void _dismissLibraryNotice() {
    setState(() {
      if (ref.read(libraryProvider.notifier).hasStorageConflict) {
        _conflictNoticeDismissed = true;
      } else {
        _libraryNoticeDismissed = true;
      }
    });
  }

  Future<void> _retryLibraryHydration() async {
    setState(() {
      _libraryNoticeDismissed = false;
      _conflictNoticeDismissed = false;
    });
    try {
      await ref.read(libraryProvider.notifier).retryHydration();
    } catch (_) {
      // The refreshed provider keeps the retry banner visible on failure.
    }
    if (mounted) ref.invalidate(libraryHydrationProvider);
  }
}

class _LibraryNotice extends StatelessWidget {
  const _LibraryNotice({
    required this.message,
    required this.action,
    required this.onDismiss,
    this.onAction,
  });

  final String message;
  final String action;
  final VoidCallback onDismiss;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth < 430 ||
                MediaQuery.textScalerOf(context).scale(1) > 1.25;
            final messageRow = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  color: colors.primary,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    child: Text(
                      message,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(height: 1.4),
                    ),
                  ),
                ),
              ],
            );
            final actions = Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: onAction ?? onDismiss,
                  child: Text(action),
                ),
                Tooltip(
                  message: '关闭提示',
                  excludeFromSemantics: true,
                  child: IconButton(
                    onPressed: onDismiss,
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 18,
                      semanticLabel: '关闭提示',
                    ),
                  ),
                ),
              ],
            );
            return compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [messageRow, actions],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: messageRow),
                      actions,
                    ],
                  );
          },
        ),
      ),
    );
  }
}

class ReeloWordmark extends StatelessWidget {
  const ReeloWordmark({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          'Reelo',
          style: TextStyle(
            fontSize: 27,
            height: 1.1,
            fontWeight: FontWeight.w700,
            letterSpacing: -.8,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
        Container(
          width: 5,
          height: 5,
          margin: const EdgeInsets.only(left: 3, bottom: 4),
          decoration: const BoxDecoration(
            color: reeloAccent,
            shape: BoxShape.circle,
          ),
        ),
      ],
    );
  }
}

class _NavigationButton extends StatelessWidget {
  const _NavigationButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.television,
    required this.focusNode,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool television;
  final FocusNode? focusNode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return Semantics(
      selected: selected,
      child: TextButton(
        focusNode: focusNode,
        onPressed: onPressed,
        style: ButtonStyle(
          // The selection itself provides touch feedback. Ink ripples can
          // otherwise outlive several quick jumps across the dock.
          splashFactory: television ? null : NoSplash.splashFactory,
          overlayColor: television
              ? null
              : const WidgetStatePropertyAll(Colors.transparent),
          minimumSize: const WidgetStatePropertyAll(Size(44, 50)),
          padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 4, vertical: television ? 9 : 3),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
          ),
          foregroundColor: WidgetStatePropertyAll(
            selected
                ? colors.onSurface
                : dark
                ? const Color(0xFFBDC1CC)
                : const Color(0xFF525662),
          ),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return colors.primary.withValues(alpha: .33);
            }
            if (!television && states.contains(WidgetState.hovered)) {
              return colors.onSurface.withValues(alpha: .06);
            }
            return television && selected
                ? colors.onSurface.withValues(alpha: 0.065)
                : null;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.focused)
                ? BorderSide(color: colors.onSurface, width: 2)
                : BorderSide.none;
          }),
        ),
        child: television
            ? Text(label, style: const TextStyle(fontSize: 20))
            : Container(
                key: ValueKey('floating-dock-$label'),
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: selected
                    ? BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(
                              colors.onSurface,
                              colors.primary,
                              .3,
                            )!.withValues(alpha: dark ? .13 : .09),
                            colors.primary.withValues(alpha: dark ? .08 : .055),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: colors.onSurface.withValues(
                            alpha: dark ? .11 : .07,
                          ),
                        ),
                      )
                    : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedScale(
                      scale: selected ? 1.04 : 1,
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : ReeloMotion.standard,
                      curve: ReeloMotion.enter,
                      child: Icon(
                        icon,
                        color: selected ? colors.onSurface : null,
                        size: 20,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.2,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
