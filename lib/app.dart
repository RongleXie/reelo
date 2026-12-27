import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/browser_motion.dart'
    if (dart.library.js_interop) 'core/browser_motion_web.dart';
import 'core/router.dart';
import 'core/providers.dart';
import 'core/theme.dart';
import 'core/motion.dart';

class ReeloApp extends ConsumerWidget {
  const ReeloApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final television = ref.watch(televisionProvider);
    return MaterialApp.router(
      title: 'Reelo',
      debugShowCheckedModeBanner: false,
      theme: ref.watch(libraryProvider.select((library) => library.lightTheme))
          ? reeloLightTheme
          : reeloTheme,
      routerConfig: ref.watch(routerProvider),
      builder: (context, child) => withBrowserMotionPreference(
        _StartupReveal(
          television: television,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class _StartupReveal extends StatefulWidget {
  const _StartupReveal({required this.child, required this.television});

  final Widget child;
  final bool television;

  @override
  State<_StartupReveal> createState() => _StartupRevealState();
}

class _StartupRevealState extends State<_StartupReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _fade;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: ReeloMotion.emphasized,
    )..forward();
    final curve = CurvedAnimation(
      parent: _controller,
      curve: ReeloMotion.enter,
    );
    _fade = Tween<double>(begin: 1, end: 0).animate(curve);
    _scale = Tween<double>(begin: 1, end: 1.015).animate(curve);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion =
        widget.television || MediaQuery.disableAnimationsOf(context);
    final theme = Theme.of(context);
    final surface = theme.scaffoldBackgroundColor;
    final ink = theme.colorScheme.onSurface;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!reducedMotion)
          IgnorePointer(
            child: FadeTransition(
              opacity: _fade,
              child: ColoredBox(
                color: surface,
                child: Center(
                  child: ScaleTransition(
                    scale: _scale,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Reelo',
                          style: TextStyle(
                            color: ink,
                            fontSize: 30,
                            height: 1.05,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1.5,
                          ),
                        ),
                        Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsets.only(left: 3, bottom: 4),
                          decoration: const BoxDecoration(
                            color: reeloAccent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
