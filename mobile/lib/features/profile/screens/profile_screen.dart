import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_logo.dart';
import '../../../core/widgets/tone.dart';
import '../../auth/data/auth_repository.dart';
import '../controllers/profile_controllers.dart';
import '../data/profile_repository.dart';
import 'profile_widgets.dart';

/// Screen 14: the Profile tab. Skin profile, allergies, pregnancy, reminders, password, log out,
/// delete; the logo with the licences and photo credits at the bottom.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(profileControllerProvider);
    final controller = ref.read(profileControllerProvider.notifier);
    ref.listen(profileControllerProvider, (_, now) {
      if (now.message != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(now.message!)));
        controller.messageShown();
      }
    });

    final profile = state.profile;
    return Scaffold(
      body: SafeArea(
        child: state.loading
            ? const Center(child: CircularProgressIndicator())
            : profile == null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: loadFailed(state.loadError!, controller.load),
              )
            : RefreshIndicator(
                onRefresh: controller.refresh,
                child: _ProfileList(state: state, profile: profile),
              ),
      ),
    );
  }
}

class _ProfileList extends ConsumerWidget {
  const _ProfileList({required this.state, required this.profile});

  final ProfileOverview state;
  final Profile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final controller = ref.read(profileControllerProvider.notifier);
    final reminders = state.reminders;

    // the sub-screens change the profile: read it again when they close
    Future<void> open(String route, {Object? extra}) async {
      await context.push(route, extra: extra);
      unawaited(controller.refresh());
    }

    // a short page: built at once (scrolls on small phones; pull down to read it again)
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            profile: profile,
            onEdit: () => open(Routes.profileEdit, extra: profile),
          ),
          const SizedBox(height: 20),
          SettingsCard(
            children: [
              SettingsRow(
                icon: Icons.water_drop_outlined,
                title: 'Skin profile',
                subtitle: profile.skinTypeLabel == null
                    ? 'Take the skin quiz'
                    : '${profile.skinTypeLabel} · retake the quiz',
                onTap: () => open(Routes.profileQuiz),
              ),
              SettingsRow(
                icon: Icons.block_rounded,
                title: 'Allergies',
                subtitle: state.allergyNames.isEmpty
                    ? 'None declared'
                    : state.allergyNames.join(', '),
                onTap: () => open(Routes.profileAllergies),
              ),
              SettingsRow(
                icon: Icons.pregnant_woman_rounded,
                title: 'Pregnancy or breastfeeding',
                subtitle: profile.pregnant ? 'Yes' : 'No',
                onTap: state.busy
                    ? null
                    : () => _choosePregnancy(context, controller, profile),
                trailing: state.busy
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : null,
              ),
              SettingsRow(
                icon: Icons.notifications_none_rounded,
                title: 'Reminders and forecast',
                subtitle: reminders == null
                    ? null
                    : reminders.routine
                    ? 'Morning ${reminders.morning} · Evening ${reminders.evening}'
                    : 'Routine reminders off',
                onTap: () => open(Routes.profileReminders),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsCard(
            children: [
              SettingsRow(
                icon: Icons.verified_user_outlined,
                title: 'Scan agreement',
                subtitle: 'How your face photos are used',
                onTap: () => open(Routes.profileScanAgreement),
              ),
              SettingsRow(
                icon: Icons.policy_outlined,
                title: 'Privacy notice',
                subtitle: 'What the app keeps, and why',
                onTap: () => open(Routes.privacy),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SettingsCard(
            children: [
              SettingsRow(
                icon: Icons.lock_outline_rounded,
                tone: Tone.grey,
                title: profile.hasPassword
                    ? 'Change password'
                    : 'Add a password',
                subtitle: profile.hasPassword
                    ? 'With a code sent to your email'
                    : 'You sign in with Google',
                onTap: () => open(Routes.profilePassword, extra: profile),
              ),
              SettingsRow(
                icon: Icons.logout_rounded,
                tone: Tone.grey,
                title: 'Log out',
                onTap: () => ref.read(authRepositoryProvider).logout(),
                trailing: const SizedBox.shrink(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: TextButton(
              style: TextButton.styleFrom(foregroundColor: AppColors.alert),
              onPressed: () =>
                  context.push(Routes.profileDelete, extra: profile),
              child: const Text('Delete my account'),
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => showLicensePage(
                context: context,
                // above the tab bar, like the other profile screens
                useRootNavigator: true,
                applicationName: 'SkinCare',
                applicationVersion: appVersionLabel,
                applicationIcon: const Padding(
                  padding: EdgeInsets.all(12),
                  child: AppLogo(size: 56),
                ),
                applicationLegalese: 'Photo credits: see "Photos (Unsplash License)" in the list.',
              ),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const ExcludeSemantics(child: AppLogo(size: 28)),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'SkinCare $appVersionLabel · Licences and photo credits',
                        style: text.bodyMedium!.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Yes / No with what it changes; saved at once.
  static Future<void> _choosePregnancy(
    BuildContext context,
    ProfileController controller,
    Profile profile,
  ) async {
    final choice = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      // above the tab bar, which would otherwise cover its bottom
      useRootNavigator: true,
      // as tall as its text needs (large fonts, small phones), scrolling beyond the screen
      isScrollControlled: true,
      builder: (context) => _PregnancySheet(current: profile.pregnant),
    );
    if (choice != null) await controller.setPregnant(choice);
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.profile, required this.onEdit});

  final Profile profile;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        ExcludeSemantics(
          child: CircleAvatar(
            radius: 34,
            backgroundColor: AppColors.teal,
            child: Text(
              profile.initial,
              style: text.titleLarge!.copyWith(
                color: Colors.white,
                fontSize: 30,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(profile.fullName, style: text.titleLarge),
              ),
              Text(
                profile.email,
                style: text.bodyMedium!.copyWith(color: AppColors.muted),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Edit profile',
          icon: const Icon(Icons.edit_outlined),
          onPressed: onEdit,
        ),
      ],
    );
  }
}

class _PregnancySheet extends StatelessWidget {
  const _PregnancySheet({required this.current});

  final bool current;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget option(String label, bool value) => ListTile(
      leading: Icon(
        current == value
            ? Icons.radio_button_checked_rounded
            : Icons.radio_button_unchecked_rounded,
        color: current == value ? AppColors.teal : AppColors.muted,
      ),
      title: Text(label),
      selected: current == value,
      onTap: () => Navigator.of(context).pop(value),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Are you pregnant or breastfeeding?',
                    style: text.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'If yes, products with ingredients to avoid during pregnancy, such '
                    'as retinoids, are never suggested, and routine steps that use one '
                    'are paused.',
                    style: text.bodyMedium!.copyWith(color: AppColors.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            option('Yes', true),
            option('No', false),
          ],
        ),
      ),
    );
  }
}
