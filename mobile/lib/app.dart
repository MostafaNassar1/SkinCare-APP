import 'package:flutter/material.dart';

/// The root widget. Phase 4 Step 1: a placeholder; the theme (Step 2), the router and the
/// login state (Step 3) come next.
class SkinCareApp extends StatelessWidget {
  const SkinCareApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SkinCare',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF2F6F6A)),
      home: const Scaffold(body: Center(child: Text('SkinCare'))),
    );
  }
}
