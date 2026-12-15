import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/date_text.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_images.dart';
import '../../../core/widgets/message_card.dart';
import '../../../core/widgets/state_views.dart';
import '../controllers/scan_controllers.dart';

/// Screen 42, "Before your first scan": what happens to the face photo, and the agreement,
/// recorded on the server (who, when, which version of the text). Every sentence is the server's
/// (approved by the student, 2026-12-14). Shown inside the scan flow before the first scan, and
/// again when the server refuses a scan for lack of agreement (withdrawn, or a new text).
class ConsentView extends ConsumerWidget {
  const ConsentView({super.key, required this.onAgreed, required this.onClose});

  /// The agreement was recorded.
  final VoidCallback onAgreed;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(scanConsentProvider);
    final consent = state.consent;
    final controller = ref.read(scanConsentProvider.notifier);
    final text = Theme.of(context).textTheme;

    if (consent == null) {
      return Scaffold(
        appBar: AppBar(leading: _CloseButton(onClose)),
        body: state.failure == null
            ? const Center(child: CircularProgressIndicator())
            : ErrorState.forFailure(state.failure!, onRetry: controller.load),
      );
    }

    Future<void> agree() async {
      if (await controller.agree()) onAgreed();
    }

    return Scaffold(
      appBar: AppBar(leading: _CloseButton(onClose)),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              children: [
                // decoration only (never on alert screens)
                ExcludeSemantics(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: const Image(
                      image: AssetImage(AppImages.amberDropper),
                      height: 130,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Semantics(
                  header: true,
                  child: Text(consent.title, style: text.headlineMedium),
                ),
                const SizedBox(height: 8),
                Text(
                  consent.intro,
                  style: text.bodyLarge!.copyWith(color: AppColors.muted),
                ),
                const SizedBox(height: 12),
                for (final point in consent.points) _Point(point),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () => context.push(Routes.privacy),
                    icon: const Icon(Icons.policy_outlined),
                    label: const Text('Read the privacy notice'),
                  ),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (state.message != null) ...[
                    MessageCard(
                      kind: MessageKind.warning,
                      message: state.message!,
                    ),
                    const SizedBox(height: 12),
                  ],
                  Text(consent.agreement, style: text.bodyMedium),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: state.busy ? null : agree,
                    child: state.busy
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(consent.agreeLabel),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2),
          child: ExcludeSemantics(
            child: Icon(
              Icons.check_circle_outline_rounded,
              size: 20,
              color: AppColors.teal,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    ),
  );
}

class _CloseButton extends StatelessWidget {
  const _CloseButton(this.onClose);

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onClose,
    icon: const Icon(Icons.close_rounded),
    tooltip: 'Close',
  );
}

/// The privacy notice of the whole app, read from the server (public endpoint).
class PrivacyNoticeScreen extends ConsumerWidget {
  const PrivacyNoticeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(privacyNoticeProvider);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy notice')),
      body: switch (notice) {
        AsyncData(:final value) => ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          children: [
            Text(
              'Updated on ${value.updatedOn.day} ${monthNames[value.updatedOn.month - 1]} ${value.updatedOn.year}',
              style: text.bodySmall!.copyWith(color: AppColors.muted),
            ),
            for (final section in value.sections) ...[
              const SizedBox(height: 20),
              Semantics(
                header: true,
                child: Text(section.title, style: text.titleMedium),
              ),
              const SizedBox(height: 4),
              for (final point in section.points) _Point(point),
            ],
          ],
        ),
        AsyncError(:final error) => ErrorState.forFailure(
          error,
          onRetry: () => ref.invalidate(privacyNoticeProvider),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

/// From the Profile: the scan agreement as it stands, and "Withdraw my agreement" (no new scans;
/// the scans already taken stay until deleted, the student's choice B). Agreeing is done before a
/// scan (screen 42), where the photo's use is explained.
class ScanAgreementScreen extends ConsumerWidget {
  const ScanAgreementScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(scanConsentProvider);
    final controller = ref.read(scanConsentProvider.notifier);
    final consent = state.consent;
    final text = Theme.of(context).textTheme;

    Future<void> withdraw() async {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Withdraw your agreement?'),
          content: Text(consent!.withdrawNote),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(foregroundColor: AppColors.alert),
              child: const Text('Withdraw'),
            ),
          ],
        ),
      );
      if (sure != true) return;
      if (await controller.withdraw() && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Agreement withdrawn')));
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Scan agreement')),
      body: switch (consent) {
        null when state.failure != null => ErrorState.forFailure(
          state.failure!,
          onRetry: controller.load,
        ),
        null => const Center(child: CircularProgressIndicator()),
        _ => ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          children: [
            MessageCard(
              kind: consent.agreed ? MessageKind.success : MessageKind.info,
              message: consent.agreed
                  ? 'You agreed on ${consent.agreedAt!.day} '
                        '${monthNames[consent.agreedAt!.month - 1]} ${consent.agreedAt!.year}.'
                  : "You haven't agreed. You'll be asked before your next scan.",
            ),
            const SizedBox(height: 16),
            Semantics(
              header: true,
              child: Text('What the agreement says', style: text.titleMedium),
            ),
            const SizedBox(height: 4),
            for (final point in consent.points) _Point(point),
            if (state.message != null) ...[
              const SizedBox(height: 12),
              MessageCard(kind: MessageKind.warning, message: state.message!),
            ],
            if (consent.agreed) ...[
              const SizedBox(height: 20),
              OutlinedButton(
                onPressed: state.busy ? null : withdraw,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.alert,
                ),
                child: const Text('Withdraw my agreement'),
              ),
            ],
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => context.push(Routes.privacy),
              child: const Text('Read the privacy notice'),
            ),
          ],
        ),
      },
    );
  }
}
