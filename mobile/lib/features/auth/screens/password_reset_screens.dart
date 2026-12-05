import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/code_input.dart';
import '../../../core/widgets/tone.dart';
import '../controllers/auth_controllers.dart';
import '../controllers/auth_form.dart';
import 'auth_widgets.dart';

/// Screen 6: the email to reset. The answer is ALWAYS the same, so the app never reveals which
/// emails have an account; then "Enter the code".
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key, this.email});

  /// What was typed on the login screen, if anything.
  final String? email;

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  late final _email = TextEditingController(text: widget.email);

  /// The email a code was sent to; changing the box asks again.
  String? _sentTo;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    FocusScope.of(context).unfocus();
    final email = await ref
        .read(forgotPasswordControllerProvider.notifier)
        .submit(_email.text);
    if (email != null && mounted) setState(() => _sentTo = email);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(forgotPasswordControllerProvider);
    final sent = _sentTo != null && _sentTo == _email.text.trim();

    return AuthScaffold(
      title: 'Reset your password',
      subtitle: const Text(
        "Enter your email. If it has an account, we'll send a code.",
      ),
      bottom: [
        BusyButton(
          label: sent ? 'Enter the code' : 'Send code',
          busy: state.busy,
          onPressed: sent
              ? () => context.push(Routes.resetPassword, extra: _sentTo)
              : _send,
        ),
      ],
      fields: [
        ...formMessage(state),
        LabeledField(
          label: 'Email',
          child: TextField(
            key: const ValueKey('field-Email'),
            controller: _email,
            enabled: !state.busy,
            autofocus: (widget.email ?? '').isEmpty,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            autofillHints: const [AutofillHints.email],
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              setState(() {}); // the button follows the box
              ref
                  .read(forgotPasswordControllerProvider.notifier)
                  .edited(AuthField.email);
            },
            onSubmitted: (_) => sent ? null : _send(),
            decoration: InputDecoration(
              errorText: state.fieldErrors[AuthField.email],
            ),
          ),
        ),
        if (sent)
          const NoteCard(
            message:
                'If an account exists for this email, we sent a code to reset '
                'the password.',
          ),
      ],
    );
  }
}

/// Screen 7: the code + a new password → saved, every other phone logged out, this one logged in.
class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({
    super.key,
    required this.email,
    this.onSaved,
    this.saveLabel = 'Save and log in',
  });

  final String email;

  /// From the profile (already signed in): what happens once the password is saved. Without it
  /// the router moves on by itself (the login flow).
  final void Function(BuildContext context)? onSaved;
  final String saveLabel;

  @override
  ConsumerState<ResetPasswordScreen> createState() =>
      _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen> {
  final _password = TextEditingController();
  String _code = '';

  NotifierProvider<ResetPasswordController, CodeState> get _provider =>
      resetPasswordControllerProvider(widget.email);

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final saved = await ref
        .read(_provider.notifier)
        .reset(code: _code, newPassword: _password.text);
    if (!saved) return;
    TextInput.finishAutofillContext();
    // signing in: the router moves on by itself; from the profile: the caller decides
    if (mounted) widget.onSaved?.call(context);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(_provider);
    final controller = ref.read(_provider.notifier);
    final errors = state.form.fieldErrors;

    return AutofillGroup(
      child: AuthScaffold(
        title: 'Choose a new password',
        // from the profile the user is signed in: no "if an account exists" wording
        subtitle: widget.onSaved != null
            ? Text('We sent a 6-digit code to ${widget.email}.')
            : state.notice == null
            ? null
            : Text(state.notice!),
        bottom: [
          BusyButton(
            label: widget.saveLabel,
            busy: state.form.busy,
            onPressed: _save,
          ),
          const SizedBox(height: 8),
          ResendCode(
            availableAt: state.resendAt,
            sending: state.resending,
            onResend: controller.resend,
          ),
        ],
        fields: [
          ...formMessage(state.form),
          LabeledField(
            label: 'Code from the email',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CodeInput(
                  enabled: !state.form.busy,
                  hasError: errors[AuthField.code] != null,
                  onChanged: (code) {
                    _code = code;
                    controller.edited(AuthField.code);
                  },
                ),
                FieldError(errors[AuthField.code]),
              ],
            ),
          ),
          LabeledField(
            label: 'New password',
            child: PasswordField(
              controller: _password,
              label: 'New password',
              isNew: true,
              enabled: !state.form.busy,
              errorText: errors[AuthField.newPassword],
              helperText: 'At least ${AuthRules.passwordMinLength} characters.',
              onChanged: (_) => controller.edited(AuthField.newPassword),
              onSubmitted: (_) => _save(),
            ),
          ),
          const NoteCard(
            message: 'For your safety, your other phones will be logged out.',
            icon: Icons.devices_rounded,
            tone: Tone.teal,
          ),
          const SizedBox(height: 4),
          Text(
            'Check your spam folder if the email is not there.',
            style: Theme.of(context).textTheme.bodyMedium!
                .copyWith(color: AppColors.muted),
          ),
        ],
      ),
    );
  }
}
