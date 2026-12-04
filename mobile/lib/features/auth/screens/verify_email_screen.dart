import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/code_input.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/tone.dart';
import '../controllers/auth_controllers.dart';
import '../controllers/auth_form.dart';
import 'auth_widgets.dart';
import 'login_screen.dart';

/// Screen 4: the 6 boxes for the emailed code. The full code is sent as soon as it is typed or
/// pasted; "Resend code" waits as long as the server asks.
class VerifyEmailScreen extends ConsumerStatefulWidget {
  const VerifyEmailScreen({super.key, required this.account});

  final PendingAccount account;

  @override
  ConsumerState<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends ConsumerState<VerifyEmailScreen> {
  String _code = '';

  NotifierProvider<VerifyEmailController, CodeState> get _provider =>
      verifyEmailControllerProvider(widget.account);

  Future<void> _verify() async {
    final result = await ref.read(_provider.notifier).verify(_code);
    if (result == VerifyResult.alreadyVerified) _toLogin();
    // signedIn: the router moves on by itself
  }

  Future<void> _resend() async {
    final result = await ref.read(_provider.notifier).resend();
    if (result == VerifyResult.alreadyVerified) _toLogin();
  }

  void _toLogin() {
    if (!mounted) return;
    context.pushReplacement(
      Routes.login,
      extra: LoginPrefill(
        email: widget.account.email,
        notice: 'This email is already verified. Please log in.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(_provider);
    final text = Theme.of(context).textTheme;
    final email = widget.account.email;
    final expires = widget.account.codeExpiresIn;
    final codeError = state.form.fieldErrors[AuthField.code];

    return AuthScaffold(
      top: const Align(
        alignment: Alignment.centerLeft,
        child: IconCircle(
          Icons.mark_email_unread_outlined,
          tone: Tone.teal,
          size: 64,
        ),
      ),
      title: 'Check your inbox',
      subtitle: _WithBoldEmail(
        text: state.notice ?? 'We sent a 6-digit code to $email.',
        email: email,
      ),
      bottom: [
        BusyButton(
          label: 'Verify',
          busy: state.form.busy,
          onPressed: _code.length == 6 ? _verify : null,
        ),
        const SizedBox(height: 8),
        ResendCode(
          availableAt: state.resendAt,
          sending: state.resending,
          onResend: _resend,
        ),
      ],
      fields: [
        ...formMessage(state.form),
        CodeInput(
          enabled: !state.form.busy,
          hasError: codeError != null,
          onChanged: (code) {
            setState(() => _code = code);
            ref.read(_provider.notifier).edited(AuthField.code);
          },
          onCompleted: (_) => _verify(),
        ),
        FieldError(codeError),
        const SizedBox(height: 12),
        Text(
          [
            if (expires != null)
              'The code expires in ${expires.inMinutes} minutes.',
            'Check your spam folder too.',
          ].join(' '),
          style: text.bodyMedium!.copyWith(color: AppColors.muted),
        ),
      ],
    );
  }
}

/// The notice with the email in bold (as in the deck): easy to spot a typo in the address.
class _WithBoldEmail extends StatelessWidget {
  const _WithBoldEmail({required this.text, required this.email});

  final String text;
  final String email;

  @override
  Widget build(BuildContext context) {
    final at = text.indexOf(email);
    if (at < 0) return Text(text);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: text.substring(0, at)),
          TextSpan(
            text: email,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          TextSpan(text: text.substring(at + email.length)),
        ],
      ),
    );
  }
}
