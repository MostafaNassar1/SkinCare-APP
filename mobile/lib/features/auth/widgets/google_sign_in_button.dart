import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/google_mark.dart';
import '../controllers/auth_controllers.dart';
import '../controllers/auth_form.dart';

/// "Continue with Google" (welcome and login screens). Signing in needs no navigation here: the
/// router follows the session. A problem is shown in a snack bar, so both screens behave alike.
class GoogleSignInButton extends ConsumerWidget {
  const GoogleSignInButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(googleSignInControllerProvider);
    ref.listen<AuthFormState>(googleSignInControllerProvider, (_, next) {
      final message = next.message;
      if (message == null) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
      ref.read(googleSignInControllerProvider.notifier).dismiss();
    });

    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.ink,
        side: const BorderSide(color: AppColors.line, width: 1.5),
      ),
      onPressed: state.busy
          ? null
          : () => ref.read(googleSignInControllerProvider.notifier).signIn(),
      icon: state.busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          : const GoogleMark(),
      label: Text(
        state.busy ? 'Signing in with Google...' : 'Continue with Google',
      ),
    );
  }
}
