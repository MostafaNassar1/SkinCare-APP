import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/tone.dart';
import '../../auth/controllers/auth_controllers.dart';
import '../../auth/controllers/auth_form.dart';
import '../../auth/screens/auth_widgets.dart';
import '../controllers/profile_controllers.dart';
import '../data/profile_repository.dart';
import 'profile_widgets.dart';

/// Screen 17: "Add a password" (Google-only accounts) or "Change password". Both prove the inbox
/// with an emailed code, then reuse the reset screen (POST /auth/forgot-password → reset-password).
class PasswordIntroScreen extends ConsumerWidget {
  const PasswordIntroScreen({super.key, required this.profile});

  final Profile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(forgotPasswordControllerProvider);
    final adding = !profile.hasPassword;

    Future<void> send() async {
      final email = await ref
          .read(forgotPasswordControllerProvider.notifier)
          .submit(profile.email);
      if (email != null && context.mounted) {
        await context.push(Routes.profilePasswordNew, extra: email);
      }
    }

    return AuthScaffold(
      title: adding ? 'Add a password' : 'Change your password',
      subtitle: Text(
        adding
            ? 'You sign in with Google. A password lets you log in with your email too.'
            : 'To make sure it is you, we email you a code first.',
      ),
      fields: [
        ...formMessage(state),
        SettingsCard(
          children: [
            SettingsRow(
              icon: Icons.mail_outline_rounded,
              title: '1. We email you a code',
              subtitle: 'To ${profile.email}',
            ),
            const SettingsRow(
              icon: Icons.pin_outlined,
              title: '2. Enter the code',
              subtitle: 'It proves this inbox is yours',
            ),
            SettingsRow(
              icon: Icons.key_rounded,
              title: adding
                  ? '3. Choose your password'
                  : '3. Choose a new password',
              subtitle: adding
                  ? 'Both ways of logging in will work'
                  : 'Your other phones will be logged out',
            ),
          ],
        ),
      ],
      bottom: [
        BusyButton(label: 'Send me a code', busy: state.busy, onPressed: send),
      ],
    );
  }
}

/// Screen 18: what is erased, then the proof (password, or Google for Google-only accounts).
class DeleteAccountScreen extends ConsumerStatefulWidget {
  const DeleteAccountScreen({super.key, required this.profile});

  final Profile profile;

  @override
  ConsumerState<DeleteAccountScreen> createState() =>
      _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends ConsumerState<DeleteAccountScreen> {
  final _password = TextEditingController();

  static const erased = [
    'Your profile, quiz answers and allergies',
    'Your routines, ticks, streaks and badges',
    'Your scans and their photos',
    'Your appointments and calendar events',
  ];

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  DeleteAccountController get _form =>
      ref.read(deleteAccountControllerProvider.notifier);

  Future<void> _delete() async {
    FocusScope.of(context).unfocus();
    // kept before the screen goes (the router opens the welcome screen once signed out)
    final messenger = ScaffoldMessenger.of(context);
    final deleted = widget.profile.hasPassword
        ? await _form.withPassword(_password.text)
        : await _form.withGoogle();
    if (deleted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Your account was deleted.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(deleteAccountControllerProvider);
    final text = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text('Delete account'),
      ),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: ExcludeSemantics(
                        child: IconCircle(
                          Icons.delete_forever_outlined,
                          tone: Tone.alert,
                          size: 72,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Semantics(
                      header: true,
                      child: Text(
                        'This cannot be undone',
                        style: text.headlineSmall!.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Everything is deleted for good:',
                      style: text.bodyLarge!.copyWith(color: AppColors.muted),
                    ),
                    const SizedBox(height: 8),
                    for (final line in erased)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          children: [
                            const ExcludeSemantics(
                              child: Icon(
                                Icons.remove_circle_rounded,
                                color: AppColors.alert,
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(child: Text(line, style: text.bodyLarge)),
                          ],
                        ),
                      ),
                    const SizedBox(height: 20),
                    ...formMessage(state),
                    if (widget.profile.hasPassword)
                      LabeledField(
                        label: 'Confirm with your password',
                        child: PasswordField(
                          controller: _password,
                          label: 'Password',
                          enabled: !state.busy,
                          errorText: state.fieldErrors[AuthField.password],
                          onChanged: (_) => _form.edited(AuthField.password),
                          onSubmitted: (_) => _delete(),
                        ),
                      )
                    else
                      const NoteCard(
                        message: 'To confirm, choose your Google account again on the next step.',
                        icon: Icons.verified_user_outlined,
                        tone: Tone.grey,
                      ),
                    const Spacer(),
                    const SizedBox(height: 24),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.alert,
                      ),
                      onPressed: state.busy ? null : _delete,
                      child: state.busy
                          ? const SizedBox.square(
                              dimension: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Delete my account forever'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: state.busy ? null : () => context.pop(),
                      child: const Text('Keep my account'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
