import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/hongguo_source_adapter.dart';
import '../domain/models.dart';
import '../features/pages.dart';
import '../shared/app_shell.dart';
import 'providers.dart';
import 'motion.dart';

final televisionProvider = Provider<bool>((ref) {
  const override = String.fromEnvironment('REELO_DEVICE');
  if (override.isNotEmpty) return override == 'tv';
  return ref.watch(deviceTypeProvider).asData?.value == 'tv';
});

const _detailRouteName = 'detail';

/// Only the selected poster should pair with the next route. A related shelf
/// can contain the same works as the home page or an earlier detail page.
class PosterPreview {
  const PosterPreview(
    this.work, {
    this.scope,
    this.featuredTint,
    this.sourceEdge,
  });

  final Work work;
  final Key? scope;
  // Continue the featured poster's light from the first detail frame.
  final Color? featuredTint;
  // Capture the poster after layout and scrolling, without retaining its context.
  final ({Size viewport, double right, double bottom})? sourceEdge;

  Object get tag => scope == null ? 'poster-${work.id}' : (scope, work.id);

  void open(BuildContext context, {BuildContext? source}) {
    final box = source?.findRenderObject();
    final preview = box is RenderBox && box.hasSize
        ? PosterPreview(
            work,
            scope: scope,
            featuredTint: featuredTint,
            sourceEdge: (
              viewport: MediaQuery.sizeOf(context),
              right: box.localToGlobal(box.size.topRight(Offset.zero)).dx,
              bottom: box.localToGlobal(box.size.bottomRight(Offset.zero)).dy,
            ),
          )
        : this;
    context.push('/detail/${work.id}', extra: preview);
  }
}

class _DetailObserver extends NavigatorObserver with ChangeNotifier {
  final _routes = <TransitionRoute<dynamic>>{};

  bool get hasDetail => _routes.isNotEmpty;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _track(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _track(newRoute);
  }

  void _track(Route<dynamic>? route) {
    if (route is! TransitionRoute<dynamic> ||
        route.settings.name != _detailRouteName ||
        !_routes.add(route)) {
      return;
    }
    // The URL hides the dock on entry, but reverts before the overlay exits.
    route.completed.whenComplete(() {
      _routes.remove(route);
      if (_routes.isEmpty && hasListeners) notifyListeners();
    });
  }
}

final routerProvider = Provider<GoRouter>((ref) {
  final details = _DetailObserver();
  final router = GoRouter(
    routes: [
      ShellRoute(
        observers: [details],
        builder: (context, state, child) => ListenableBuilder(
          listenable: details,
          builder: (context, _) => Consumer(
            builder: (context, ref, _) => AppShell(
              location: state.uri.path,
              detailVisible: details.hasDetail,
              television: ref.watch(televisionProvider),
              child: child,
            ),
          ),
        ),
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (context, state) =>
                const NoTransitionPage<void>(child: HomePage()),
          ),
          GoRoute(
            path: '/discover',
            pageBuilder: (context, state) => NoTransitionPage<void>(
              child: DiscoverPage(
                genre: state.uri.queryParameters['genre'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: '/library',
            pageBuilder: (context, state) => NoTransitionPage<void>(
              child: LibraryPage(
                tab: switch (state.uri.queryParameters['tab']) {
                  'history' => 1,
                  'followed' => 2,
                  _ => 0,
                },
              ),
            ),
          ),
          GoRoute(
            path: '/profile',
            pageBuilder: (context, state) =>
                const NoTransitionPage<void>(child: ProfilePage()),
          ),
          GoRoute(
            path: '/detail/:workId',
            pageBuilder: (context, state) {
              final extra = state.extra;
              final poster = extra is PosterPreview ? extra : null;
              final skipMotion =
                  MediaQuery.disableAnimationsOf(context) ||
                  ref.read(televisionProvider);
              return CustomTransitionPage<void>(
                key: state.pageKey,
                name: _detailRouteName,
                transitionDuration: skipMotion
                    ? Duration.zero
                    : ReeloMotion.page,
                reverseTransitionDuration: skipMotion
                    ? Duration.zero
                    : ReeloMotion.standard,
                child: DetailPage(
                  workId: HongguoSourceAdapter.canonicalId(
                    state.pathParameters['workId']!,
                  ),
                  preview: extra is Work ? extra : poster?.work,
                  poster: poster,
                ),
                transitionsBuilder:
                    (context, animation, secondaryAnimation, child) {
                      // An existing route can still be reversing after the
                      // motion preference changes. Its surface stays opaque.
                      return ColoredBox(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        child: skipMotion
                            ? child
                            : SlideTransition(
                                position:
                                    Tween<Offset>(
                                          begin: const Offset(0, .018),
                                          end: Offset.zero,
                                        )
                                        .chain(
                                          CurveTween(curve: ReeloMotion.enter),
                                        )
                                        .animate(animation),
                                child: child,
                              ),
                      );
                    },
              );
            },
          ),
          GoRoute(
            path: '/play/:workId/:episodeId',
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: PlayerPage(
                fromStart: state.uri.queryParameters['start'] == '0',
                fullscreen: state.uri.queryParameters['fullscreen'] == '1',
                adaptive: !state.uri.queryParameters.containsKey('fullscreen'),
                preview: state.extra is Work ? state.extra as Work : null,
                locked: state.uri.queryParameters['locked'] == '1',
                workId: HongguoSourceAdapter.canonicalId(
                  state.pathParameters['workId']!,
                ),
                episodeId: HongguoSourceAdapter.canonicalId(
                  state.pathParameters['episodeId']!,
                ),
              ),
            ),
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  ref.onDispose(details.dispose);
  return router;
});
