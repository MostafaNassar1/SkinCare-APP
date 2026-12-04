import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_logo.dart';
import '../../../core/widgets/tone.dart';
import '../controllers/auth_controllers.dart';
import '../controllers/auth_form.dart';

/// The frame of every account screen (deck v2, screens 3-7): back arrow, logo + name in the top
/// bar, a serif title, the content, and the main button(s) at the bottom. On a small phone or
/// with the keyboard open everything scrolls instead of overflowing.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.title,
    this.subtitle,
    this.top,
    required this.fields,
    required this.bottom,
  });

  final String title;
  final Widget? subtitle;

  /// Above the title (the inbox icon of the code screen).
  final Widget? top;
  final List<Widget> fields;
  final List<Widget> bottom;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        centerTitle: true,
        title: const _LogoTitle(),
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
                    if (top != null) ...[top!, const SizedBox(height: 20)],
                    Text(title, style: text.headlineMedium),
                    if (subtitle != null) ...[
                      const SizedBox(height: 8),
                      DefaultTextStyle.merge(
                        style: text.bodyLarge!.copyWith(color: AppColors.muted),
                        child: subtitle!,
                      ),
                    ],
                    const SizedBox(height: 24),
                    ...fields,
                    const Spacer(),
                    const SizedBox(height: 24),
                    ...bottom,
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

class _LogoTitle extends StatelessWidget {
  const _LogoTitle();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'SkinCare',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const AppLogo(size: 30),
          const SizedBox(width: 8),
          Text(
            'SkinCare',
            style: TextStyle(
              fontFamily: AppText.serif,
              fontSize: 20,
              color: AppColors.tealDark,
            ),
          ),
        ],
      ),
    );
  }
}

/// A problem with the whole form ("Incorrect email or password.", no connection...). Same red as
/// the messages under the fields; read out by screen readers as soon as it appears.
class FormErrorCard extends StatelessWidget {
  const FormErrorCard({super.key, required this.message, this.requestId});

  final String message;
  final String? requestId;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    const tone = Tone.alert;
    final id = requestId;
    final reference = id?.substring(0, id.length.clamp(0, 8));
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: tone.background,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_rounded, color: tone.icon, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message,
                    style: text.bodyMedium!.copyWith(
                      color: tone.foreground,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (reference != null)
                    Text(
                      'Reference: $reference',
                      style: text.bodySmall!.copyWith(color: AppColors.muted),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Good news or a note on a soft card (code sent, "other phones will be logged out").
class NoteCard extends StatelessWidget {
  const NoteCard({
    super.key,
    required this.message,
    this.icon = Icons.check_circle_rounded,
    this.tone = Tone.success,
  });

  final String message;
  final IconData icon;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: tone.background,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: tone.icon, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodyMedium!
                    .copyWith(color: tone.foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A label above its field, as in the deck.
class LabeledField extends StatelessWidget {
  const LabeledField({super.key, required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium!
                .copyWith(fontWeight: FontWeight.w600, color: AppColors.muted),
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }
}

/// A password box with the eye button to show what was typed (never trimmed, never corrected).
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    required this.label,
    this.isNew = false,
    this.errorText,
    this.helperText,
    this.onChanged,
    this.onSubmitted,
    this.enabled = true,
    this.autofocus = false,
  });

  final TextEditingController controller;

  /// Also the field's name for screen readers.
  final String label;

  /// A new password (sign-up, reset): the phone may offer to generate and save one.
  final bool isNew;
  final String? errorText;
  final String? helperText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;
  final bool autofocus;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: ValueKey('field-${widget.label}'),
      controller: widget.controller,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      obscureText: !_visible,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: TextInputType.visiblePassword,
      autofillHints: [
        widget.isNew ? AutofillHints.newPassword : AutofillHints.password,
      ],
      textInputAction: TextInputAction.done,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        errorText: widget.errorText,
        helperText: widget.helperText,
        helperMaxLines: 3,
        errorMaxLines: 3,
        suffixIcon: IconButton(
          tooltip: _visible ? 'Hide password' : 'Show password',
          icon: Icon(
            _visible ? Icons.visibility_off_rounded : Icons.visibility_rounded,
            color: AppColors.muted,
          ),
          onPressed: () => setState(() => _visible = !_visible),
        ),
      ),
    );
  }
}

/// The main button; shows a spinner (and ignores taps) while the request runs.
class BusyButton extends StatelessWidget {
  const BusyButton({
    super.key,
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool busy;

  /// null = off (e.g. the code is not complete yet).
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: busy ? () {} : onPressed,
      child: busy
          ? Semantics(
              label: '$label, please wait',
              child: const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: Colors.white,
                ),
              ),
            )
          : Text(label),
    );
  }
}

/// "Resend code in 0:42", then a "Resend code" button. Redraws itself every second only while
/// it counts down.
class ResendCode extends ConsumerStatefulWidget {
  const ResendCode({
    super.key,
    required this.availableAt,
    required this.sending,
    required this.onResend,
  });

  final DateTime? availableAt;
  final bool sending;
  final VoidCallback onResend;

  @override
  ConsumerState<ResendCode> createState() => _ResendCodeState();
}

class _ResendCodeState extends ConsumerState<ResendCode> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _startIfNeeded();
  }

  @override
  void didUpdateWidget(ResendCode old) {
    super.didUpdateWidget(old);
    if (old.availableAt != widget.availableAt) _startIfNeeded();
  }

  int _secondsLeft() =>
      secondsUntil(widget.availableAt, ref.read(clockProvider)());

  void _startIfNeeded() {
    _ticker?.cancel();
    if (_secondsLeft() == 0) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {});
      if (_secondsLeft() == 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = _secondsLeft();
    if (left > 0) {
      final time = '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          'Resend code in $time',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyLarge!
              .copyWith(color: AppColors.muted, fontWeight: FontWeight.w600),
        ),
      );
    }
    return TextButton(
      onPressed: widget.sending ? null : widget.onResend,
      child: Text(widget.sending ? 'Sending...' : 'Resend code'),
    );
  }
}

/// The message under the code boxes (they have no InputDecoration of their own).
class FieldError extends StatelessWidget {
  const FieldError(this.message, {super.key});

  final String? message;

  @override
  Widget build(BuildContext context) {
    if (message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        liveRegion: true,
        child: Text(
          message!,
          style: Theme.of(context).inputDecorationTheme.errorStyle,
        ),
      ),
    );
  }
}

/// The form message of [state] as a card, with space under it; nothing when there is none.
List<Widget> formMessage(AuthFormState state) => [
  if (state.message != null) ...[
    FormErrorCard(message: state.message!, requestId: state.requestId),
    const SizedBox(height: 20),
  ],
];
