import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// The SkinCare logo (the student's choice, 2026-12-03): three white leaves in a teal rounded
/// square, the same as the app icon.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 40, this.shadow = false});

  final double size;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'SkinCare',
      image: true,
      excludeSemantics: true,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: AppColors.teal,
          borderRadius: BorderRadius.circular(size * 0.3),
          boxShadow: shadow
              ? const [
                  BoxShadow(
                    color: Color(0x592F6F6A),
                    blurRadius: 24,
                    offset: Offset(0, 10),
                  ),
                ]
              : null,
        ),
        alignment: Alignment.center,
        // the exact leaves of the app icon, so the logo is identical everywhere
        child: Image.asset(
          'assets/logo/leaves.png',
          width: size * 0.56,
          height: size * 0.56,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }
}

/// The logo with the app's name under it (splash, welcome).
class AppLogoWithName extends StatelessWidget {
  const AppLogoWithName({super.key, this.size = 96});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppLogo(size: size, shadow: true),
        SizedBox(height: size * 0.14),
        Text('SkinCare', style: Theme.of(context).textTheme.headlineMedium),
      ],
    );
  }
}
