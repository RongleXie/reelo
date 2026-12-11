import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/theme.dart';

const _destinations = [
  (path: '/', label: '首页', icon: Icons.home_rounded),
  (path: '/discover', label: '发现', icon: Icons.explore_rounded),
  (path: '/library', label: '片库', icon: Icons.bookmark_rounded),
  (path: '/profile', label: '我的', icon: Icons.person_rounded),
];

class AppShell extends StatelessWidget {
  const AppShell({
    super.key,
    required this.location,
    required this.television,
    required this.child,
  });

  final String location;
  final bool television;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final navigation = FocusTraversalGroup(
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
                autofocus: television && destination.path == '/',
                onPressed: () => context.go(destination.path),
              ),
            ),
        ],
      ),
    );

    return Scaffold(
      body: SafeArea(
        child: television
            ? Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 24, 32, 12),
                    child: Wrap(
                      spacing: 40,
                      runSpacing: 16,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const ReeloWordmark(),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 520),
                          child: navigation,
                        ),
                      ],
                    ),
                  ),
                  Expanded(child: child),
                ],
              )
            : Stack(
                children: [
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 110),
                      child: child,
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(30),
                            boxShadow: [
                              BoxShadow(
                                color: reeloAccent.withValues(alpha: 0.16),
                                blurRadius: 52,
                                spreadRadius: 4,
                                offset: const Offset(0, 12),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(30),
                            child: BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: reeloSurface.withValues(alpha: 0.9),
                                  borderRadius: BorderRadius.circular(30),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.1),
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
    );
  }
}

class ReeloWordmark extends StatelessWidget {
  const ReeloWordmark({super.key});

  @override
  Widget build(BuildContext context) {
    return const Text(
      'Reelo',
      style: TextStyle(
        fontSize: 32,
        fontWeight: FontWeight.w900,
        letterSpacing: -1.5,
        color: reeloAccent,
      ),
    );
  }
}

class _NavigationButton extends StatelessWidget {
  const _NavigationButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.television,
    required this.autofocus,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool television;
  final bool autofocus;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: TextButton(
        autofocus: autofocus,
        onPressed: onPressed,
        style: ButtonStyle(
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 4, vertical: 12),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          ),
          foregroundColor: WidgetStatePropertyAll(
            selected ? Colors.white : const Color(0xFFA8A9B8),
          ),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) return reeloAccent;
            return selected ? reeloAccent.withValues(alpha: 0.18) : null;
          }),
          side: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.focused)
                ? const BorderSide(color: Colors.white, width: 2)
                : BorderSide.none;
          }),
        ),
        child: television
            ? Text(label, style: const TextStyle(fontSize: 20))
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: selected ? reeloAccent : null, size: 24),
                  const SizedBox(height: 4),
                  Text(label, style: const TextStyle(fontSize: 12)),
                ],
              ),
      ),
    );
  }
}
