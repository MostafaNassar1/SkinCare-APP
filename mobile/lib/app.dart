import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/providers.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';

/// The root widget: the theme, and the router that decides the first screen.
class SkinCareApp extends ConsumerStatefulWidget {
  const SkinCareApp({super.key});

  @override
  ConsumerState<SkinCareApp> createState() => _SkinCareAppState();
}

class _SkinCareAppState extends ConsumerState<SkinCareApp> {
  @override
  void initState() {
    super.initState();
    // read the saved login once; the splash screen shows until it is known
    ref.read(sessionProvider).restore();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'SkinCare',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      routerConfig: ref.watch(routerProvider),
    );
  }
}
