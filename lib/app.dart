import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router.dart';
import 'core/theme.dart';

class ReeloApp extends ConsumerWidget {
  const ReeloApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Reelo',
      debugShowCheckedModeBanner: false,
      theme: reeloTheme,
      routerConfig: ref.watch(routerProvider),
    );
  }
}
