import 'package:flutter/material.dart';

/// Google's official "G" (assets/brand/README.md): used only inside the "Continue with Google"
/// button, unchanged and at its own proportions, as Google's branding guidelines require.
class GoogleMark extends StatelessWidget {
  const GoogleMark({super.key, this.size = 20});

  static const asset = 'assets/brand/google_g.png';

  final double size;

  @override
  Widget build(BuildContext context) {
    // decoration: the button's own text says "Continue with Google"
    return ExcludeSemantics(
      child: Image.asset(
        asset,
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}
