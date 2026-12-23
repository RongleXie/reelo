import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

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
          GoRoute(path: '/', builder: (context, state) => const HomePage()),
          GoRoute(
            path: '/discover',
            builder: (context, state) =>
                DiscoverPage(genre: state.uri.queryParameters['genre'] ?? ''),
          ),
          GoRoute(
            path: '/library',
            builder: (context, state) => LibraryPage(
              history: state.uri.queryParameters['tab'] == 'history',
            ),
          ),
          GoRoute(
            path: '/profile',
            builder: (context, state) => const ProfilePage(),
          ),
          GoRoute(
            path: '/detail/:workId',
            pageBuilder: (context, state) => _contentPage(
              state,
              DetailPage(
                workId: state.pathParameters['workId']!,
                preview: state.extra is Work ? state.extra as Work : null,
              ),
            ),
          ),
          GoRoute(
            path: '/play/:workId/:episodeId',
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: PlayerPage(
                fromStart: state.uri.queryParameters['start'] == '0',
                fullscreen: state.uri.queryParameters['fullscreen'] == '1',
                locked: state.uri.queryParameters['locked'] == '1',
                workId: state.pathParameters['workId']!,
                episodeId: state.pathParameters['episodeId']!,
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

CustomTransitionPage<void> _contentPage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 360),
    reverseTransitionDuration: const Duration(milliseconds: 240),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (MediaQuery.disableAnimationsOf(context) ||
          MediaQuery.navigationModeOf(context) == NavigationMode.directional) {
        return child;
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      final position = Tween<Offset>(
        begin: const Offset(0, .035),
        end: Offset.zero,
      ).animate(curved);
      final scale = Tween<double>(begin: .985, end: 1).animate(curved);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: position,
          child: ScaleTransition(scale: scale, child: child),
        ),
      );
    },
  );
}
