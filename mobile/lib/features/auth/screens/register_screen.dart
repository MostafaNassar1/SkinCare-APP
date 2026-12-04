import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../controllers/auth_controllers.dart';
import '../controllers/auth_form.dart';
import 'auth_widgets.dart';

/// Screen 3: name, email, password → an unverified account and an emailed code.
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final account = await ref
        .read(registerControllerProvider.notifier)
        .submit(
          fullName: _name.text,
          email: _email.text,
          password: _password.text,
        );
    if (account == null || !mounted) return;
    TextInput.finishAutofillContext(); // the phone may offer to save the password
    await context.push(Routes.verifyEmail, extra: account);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(registerControllerProvider);
    final controller = ref.read(registerControllerProvider.notifier);
    final errors = state.fieldErrors;

    return AutofillGroup(
      child: AuthScaffold(
        title: 'Create your account',
        subtitle: const Text(
          "We'll email you a 6-digit code to confirm it's you.",
        ),
        fields: [
          ...formMessage(state),
          LabeledField(
            label: 'Full name',
            child: TextField(
              key: const ValueKey('field-Full name'),
              controller: _name,
              enabled: !state.busy,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.name],
              textInputAction: TextInputAction.next,
              onChanged: (_) => controller.edited(AuthField.fullName),
              decoration: InputDecoration(
                errorText: errors[AuthField.fullName],
              ),
            ),
          ),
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
              decoration: InputDecoration(
                errorText: errors[AuthField.email],
                errorMaxLines: 3,
              ),
            ),
          ),
          LabeledField(
            label: 'Password',
            child: PasswordField(
              controller: _password,
              label: 'Password',
              isNew: true,
              enabled: !state.busy,
              errorText: errors[AuthField.password],
              helperText:
                  'At least ${AuthRules.passwordMinLength} characters. '
                  'A long sentence is a strong password.',
              onChanged: (_) => controller.edited(AuthField.password),
              onSubmitted: (_) => _submit(),
            ),
          ),
        ],
        bottom: [
          BusyButton(
            label: 'Create account',
            busy: state.busy,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}
