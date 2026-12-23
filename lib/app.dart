import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
      builder: (context, child) => _StartupReveal(
        television: television,
        child: child ?? const SizedBox.shrink(),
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
      curve: Curves.easeOutCubic,
    );
    _fade = Tween<double>(begin: 1, end: 0).animate(curve);
    _scale = Tween<double>(begin: 1, end: 1.04).animate(curve);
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
    if (reducedMotion) return widget.child;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        IgnorePointer(
          child: FadeTransition(
            opacity: _fade,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.18),
                  radius: 1.08,
                  colors: [Color(0xFF2A1825), reeloBackground],
                ),
              ),
              child: Center(
                child: ScaleTransition(
                  scale: _scale,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: reeloAccent.withValues(alpha: .14),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: reeloAccent.withValues(alpha: .48),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: reeloAccent.withValues(alpha: .18),
                              blurRadius: 28,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                        child: const Padding(
                          padding: EdgeInsets.all(18),
                          child: Icon(
                            Icons.movie_filter_rounded,
                            color: reeloAccent,
                            size: 34,
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'Reelo',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: 42,
                        height: 3,
                        decoration: BoxDecoration(
                          color: reeloAccent,
                          borderRadius: BorderRadius.circular(999),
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
