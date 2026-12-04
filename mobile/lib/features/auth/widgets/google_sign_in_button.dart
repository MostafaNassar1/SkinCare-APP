import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/google_mark.dart';
import '../controllers/auth_controllers.dart';
import '../controllers/auth_form.dart';

/// "Continue with Google" (welcome and login screens). Signing in needs no navigation here: the
/// router follows the session. A problem is shown in a snack bar, so both screens behave alike.
class GoogleSignInButton extends ConsumerWidget {
  const GoogleSignInButton({super.key});

  static const googleOutline = Color(0xFF747775);
  static const googleText = Color(0xFF1F1F1F);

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
      // Google's "Light" button (branding guidelines): white, 1 px #747775 outline, #1F1F1F text
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: googleText,
        side: const BorderSide(color: googleOutline),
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
