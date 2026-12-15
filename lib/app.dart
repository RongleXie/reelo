import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/router.dart';
import 'core/providers.dart';
import 'core/theme.dart';

class ReeloApp extends ConsumerWidget {
  const ReeloApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp.router(
      title: 'Reelo',
      debugShowCheckedModeBanner: false,
      theme: ref.watch(libraryProvider.select((library) => library.lightTheme))
          ? reeloLightTheme
          : reeloTheme,
      routerConfig: ref.watch(routerProvider),
    );
  }
}
