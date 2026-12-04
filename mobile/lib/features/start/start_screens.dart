import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/router/routes.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_images.dart';
import '../../core/widgets/app_logo.dart';

/// Screen 1 (deck v2): shown while the saved login is read and, once signed in, the skin profile
/// is checked. Real leaf shadows, lightened so the logo and text stay clear.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(AppImages.leafShadowBeige, fit: BoxFit.cover),
          const ColoredBox(color: Color(0x8CF6F1E9)),
          SafeArea(
            child: Column(
              children: [
                const Spacer(),
                const AppLogoWithName(size: 110),
                const SizedBox(height: 16),
                Text(
                  'Visible concerns, real products, every day',
                  style: text.bodyLarge!.copyWith(
                    fontFamily: 'Lora',
                    fontStyle: FontStyle.italic,
                  ),
                  textAlign: TextAlign.center,
                ),
                const Spacer(),
                Text(
                  'Not a medical app',
                  style: text.bodySmall!.copyWith(color: AppColors.muted),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Screen 2 (deck v2): the first screen of a new user.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: Colors.white,
      body: LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: IntrinsicHeight(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: box.maxHeight * 0.42,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // decoration: screen readers skip it
                        const ExcludeSemantics(
                          child: Image(
                            image: AssetImage(AppImages.dropperMarble),
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          left: 24,
                          top: MediaQuery.paddingOf(context).top + 16,
                          child: const AppLogo(size: 64, shadow: true),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text.rich(
                            TextSpan(
                              text: 'Your daily\n',
                              children: [
                                TextSpan(
                                  text: 'skin ritual',
                                  style: TextStyle(
                                    fontStyle: FontStyle.italic,
                                    color: AppColors.teal,
                                  ),
                                ),
                              ],
                            ),
                            style: text.headlineLarge,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Check your visible skin concerns and follow a routine of real products, every day.',
                            style: text.bodyLarge!.copyWith(
                              color: AppColors.muted,
                            ),
                          ),
                          const Spacer(),
                          const SizedBox(height: 20),
                          FilledButton(
                            onPressed: () => context.push(Routes.register),
                            child: const Text('Sign up with email'),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.ink,
                              side: const BorderSide(
                                color: AppColors.line,
                                width: 1.5,
                              ),
                            ),
                            onPressed: () => ScaffoldMessenger.of(context)
                                .showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Google sign-in arrives in Step 5.',
                                    ),
                                  ),
                                ),
                            icon: const _GoogleMark(),
                            label: const Text('Continue with Google'),
                          ),
                          const SizedBox(height: 8),
                          // wraps on small phones and with large text instead of overflowing
                          Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Already have an account?',
                                style: text.bodyLarge,
                              ),
                              TextButton(
                                onPressed: () => context.push(Routes.login),
                                child: const Text('Log in'),
                              ),
                            ],
                          ),
                          Text(
                            'Not a medical app: it points out visible skin concerns only.',
                            style: text.bodySmall!.copyWith(
                              color: AppColors.muted,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          if (kDebugMode)
                            Wrap(
                              alignment: WrapAlignment.center,
                              children: [
                                TextButton(
                                  onPressed: () =>
                                      context.push(Routes.devConnection),
                                  child: const Text('Connection check'),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      context.push(Routes.devGallery),
                                  child: const Text('Design gallery'),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A plain "G" until Step 5 adds Google sign-in (with Google's own button rules).
class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFF3D6FD9), width: 2),
      ),
      child: const Text(
        'G',
        style: TextStyle(
          color: Color(0xFF3D6FD9),
          fontWeight: FontWeight.w800,
          fontSize: 12,
        ),
      ),
    );
  }
}

/// Until Part 4.3 builds the account screens.
class AuthPlaceholderScreen extends StatelessWidget {
  const AuthPlaceholderScreen({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: Text(
          '$title arrives in Part 4.3.',
          style: Theme.of(context).textTheme.titleLarge,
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
