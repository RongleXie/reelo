import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/hongguo_source_adapter.dart';
import '../domain/models.dart';
import '../features/pages.dart';
import '../shared/app_shell.dart';
import 'providers.dart';

final televisionProvider = Provider<bool>((ref) {
  const override = String.fromEnvironment('REELO_DEVICE');
  if (override.isNotEmpty) return override == 'tv';
  return ref.watch(deviceTypeProvider).asData?.value == 'tv';
});

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    routes: [
      ShellRoute(
        builder: (context, state, child) => Consumer(
          builder: (context, ref, _) => AppShell(
            location: state.uri.path,
            television: ref.watch(televisionProvider),
            child: child,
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
                history: state.uri.queryParameters['tab'] == 'history',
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
            builder: (context, state) => DetailPage(
              workId: HongguoSourceAdapter.canonicalId(
                state.pathParameters['workId']!,
              ),
              preview: state.extra is Work ? state.extra as Work : null,
            ),
          ),
          GoRoute(
            path: '/play/:workId/:episodeId',
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: const ValueKey('reelo-player-route'),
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
  return router;
});
