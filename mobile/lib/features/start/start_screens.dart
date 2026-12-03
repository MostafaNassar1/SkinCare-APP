import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/routes.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_logo.dart';

/// Shown while the saved login is read and, once signed in, the skin profile is checked. The real
/// photo of the design comes with the welcome screen in Step 4.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFFF6F1E9),
      body: Center(child: AppLogoWithName(size: 110)),
    );
  }
}

/// Placeholder until Step 4 builds the real welcome, sign-up and login screens.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              const Spacer(),
              const AppLogoWithName(),
              const SizedBox(height: 16),
              Text(
                'Sign up and log in arrive in Step 4.',
                style: text.bodyLarge!.copyWith(color: AppColors.muted),
                textAlign: TextAlign.center,
              ),
              const Spacer(),
              if (kDebugMode) ...[
                OutlinedButton(
                  onPressed: () => context.push(Routes.devConnection),
                  child: const Text('Connection check'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => context.push(Routes.devGallery),
                  child: const Text('Design gallery'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Placeholder until Step 6 builds the skin quiz.
class OnboardingScreen extends StatelessWidget {
  const OnboardingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'The skin quiz arrives in Step 6.',
              style: Theme.of(context).textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
