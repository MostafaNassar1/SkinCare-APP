import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/google_mark.dart';
import '../../../core/widgets/tone.dart';
import '../controllers/auth_controllers.dart';
import '../controllers/auth_form.dart';
import 'auth_widgets.dart';

/// What another screen may hand to the login screen (e.g. "already verified, log in").
class LoginPrefill {
  const LoginPrefill({this.email, this.notice});

  final String? email;
  final String? notice;
}

/// Screen 5. A wrong login gets ONE message that never says which part was wrong; an
/// unverified account goes to the code screen with a fresh code.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key, this.prefill});

  final LoginPrefill? prefill;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  late final _email = TextEditingController(text: widget.prefill?.email);
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final result = await ref
        .read(loginControllerProvider.notifier)
        .submit(email: _email.text, password: _password.text);
    if (!mounted) return;
    switch (result) {
      case LoggedIn():
        TextInput.finishAutofillContext();
      // the router moves on by itself (the session changed)
      case NeedsCode(:final account):
        await context.push(Routes.verifyEmail, extra: account);
      case LoginFailed():
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(loginControllerProvider);
    final controller = ref.read(loginControllerProvider.notifier);
    final errors = state.fieldErrors;
    final notice = widget.prefill?.notice;

    return AutofillGroup(
      child: AuthScaffold(
        title: 'Welcome back',
        fields: [
          if (notice != null && !state.hasErrors) ...[
            NoteCard(
              message: notice,
              icon: Icons.info_rounded,
              tone: Tone.teal,
            ),
            const SizedBox(height: 20),
          ],
          ...formMessage(state),
          LabeledField(
            label: 'Email',
            child: TextField(
              key: const ValueKey('field-Email'),
              controller: _email,
              enabled: !state.busy,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              autofillHints: const [AutofillHints.email],
              textInputAction: TextInputAction.next,
              onChanged: (_) => controller.edited(AuthField.email),
              decoration: InputDecoration(errorText: errors[AuthField.email]),
            ),
          ),
          LabeledField(
            label: 'Password',
            child: PasswordField(
              controller: _password,
              label: 'Password',
              enabled: !state.busy,
              autofocus: widget.prefill?.email != null,
              errorText: errors[AuthField.password],
              onChanged: (_) => controller.edited(AuthField.password),
              onSubmitted: (_) => _submit(),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: state.busy
                  ? null
                  : () => context.push(
                      Routes.forgotPassword,
                      extra: _email.text.trim(),
                    ),
              child: const Text('Forgot password?'),
            ),
          ),
          const SizedBox(height: 12),
          BusyButton(label: 'Log in', busy: state.busy, onPressed: _submit),
          const SizedBox(height: 20),
          const _OrDivider(),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.ink,
              side: const BorderSide(color: AppColors.line, width: 1.5),
            ),
            onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Google sign-in arrives in Step 5.'),
              ),
            ),
            icon: const GoogleMark(),
            label: const Text('Continue with Google'),
          ),
        ],
        bottom: const [],
      ),
    );
  }
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(child: Divider(color: AppColors.line)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'or',
            style: Theme.of(context).textTheme.bodyMedium!
                .copyWith(color: AppColors.muted),
          ),
        ),
        const Expanded(child: Divider(color: AppColors.line)),
      ],
    );
  }
}
