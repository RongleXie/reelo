import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

final _reducedMotion = web.window.matchMedia(
  '(prefers-reduced-motion: reduce)',
);
final _changes = const web.EventStreamProvider<web.Event>(
  'change',
).forTarget(_reducedMotion);

Widget withBrowserMotionPreference(Widget child) => StreamBuilder<web.Event>(
  stream: _changes,
  builder: (context, _) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        disableAnimations: media.disableAnimations || _reducedMotion.matches,
      ),
      child: child,
    );
  },
);
