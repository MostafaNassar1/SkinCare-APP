import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_images.dart';
import '../../../core/widgets/find_clinic_button.dart';
import '../../../core/widgets/message_card.dart';
import '../../../core/widgets/state_views.dart';
import '../appointment_args.dart';
import '../controllers/appointments_controllers.dart';
import '../data/appointments_repository.dart';
import 'appointment_card.dart';

/// Screen 33 (deck v2): Upcoming / Past, booked by phone and recorded here for the reminders;
/// screen 38 when nothing is recorded at all. Opened from the Calendar tab.
class AppointmentsScreen extends ConsumerStatefulWidget {
  const AppointmentsScreen({super.key});

  @override
  ConsumerState<AppointmentsScreen> createState() => _AppointmentsScreenState();
}

class _AppointmentsScreenState extends ConsumerState<AppointmentsScreen> {
  AppointmentList _tab = AppointmentList.upcoming;

  void _add() => unawaited(
    context.push(Routes.appointmentEdit, extra: const AppointmentArgs()),
  );

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appointmentsProvider);
    final controller = ref.read(appointmentsProvider.notifier);
    final failure = state.failure;

    final Widget body;
    if (!state.loaded && failure != null) {
      body = ErrorState(
        title: failure.isConnectionProblem
            ? 'No connection'
            : 'Something went wrong',
        message: failure.message,
        requestId: (failure.status ?? 0) >= 500 ? failure.requestId : null,
        onRetry: controller.refresh,
      );
    } else if (!state.loaded) {
      body = const Center(child: CircularProgressIndicator());
    } else if (state.isEmpty) {
      body = _NothingYet(onAdd: _add);
    } else {
      body = _Lists(
        tab: _tab,
        onTab: (tab) => setState(() => _tab = tab),
        upcoming: state.upcoming!,
        past: state.past!,
        failure: failure,
        onRefresh: controller.refresh,
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('My appointments'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: state.loading && state.loaded
              ? const LinearProgressIndicator(minHeight: 2)
              : const SizedBox(height: 2),
        ),
      ),
      floatingActionButton: state.loaded && !state.isEmpty
          ? FloatingActionButton.extended(
              key: const ValueKey('add-appointment'),
              // the theme's round shape is for the icon-only "+" buttons; a circle clipped
              // this one's word (found in the real run)
              shape: const StadiumBorder(),
              onPressed: _add,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add'),
            )
          : null,
      body: SafeArea(top: false, child: body),
    );
  }
}

class _Lists extends StatelessWidget {
  const _Lists({
    required this.tab,
    required this.onTab,
    required this.upcoming,
    required this.past,
    required this.failure,
    required this.onRefresh,
  });

  final AppointmentList tab;
  final ValueChanged<AppointmentList> onTab;
  final List<Appointment> upcoming;
  final List<Appointment> past;

  /// A failed re-read: the lists stay, a line says it.
  final ApiException? failure;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final shown = tab == AppointmentList.upcoming ? upcoming : past;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            // room under the last card for the "Add" button
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<AppointmentList>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: AppointmentList.upcoming,
                      label: Text(
                        'Upcoming',
                        key: const ValueKey('tab-upcoming'),
                        semanticsLabel: 'Upcoming, ${upcoming.length}',
                      ),
                    ),
                    ButtonSegment(
                      value: AppointmentList.past,
                      label: Text(
                        'Past',
                        key: const ValueKey('tab-past'),
                        semanticsLabel: 'Past, ${past.length}',
                      ),
                    ),
                  ],
                  selected: {tab},
                  onSelectionChanged: (chosen) => onTab(chosen.single),
                ),
              ),
              const SizedBox(height: 16),
              if (failure != null) ...[
                Text(
                  failure!.isConnectionProblem
                      ? 'No connection: this may not be up to date.'
                      : failure!.message,
                  key: const ValueKey('reread-failed'),
                  style: text.bodyMedium!.copyWith(color: AppColors.muted),
                ),
                const SizedBox(height: 12),
              ],
              if (shown.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    tab == AppointmentList.upcoming
                        ? 'No upcoming appointments.'
                        : 'No past appointments yet.',
                    key: const ValueKey('tab-empty'),
                    style: text.bodyLarge!.copyWith(color: AppColors.muted),
                    textAlign: TextAlign.center,
                  ),
                ),
              for (final appointment in shown) ...[
                AppointmentCard(appointment: appointment),
                const SizedBox(height: 12),
              ],
              if (tab == AppointmentList.upcoming)
                const MessageCard(
                  kind: MessageKind.info,
                  message: 'Book by phone with the clinic, then record it here to get reminders.',
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Screen 38: a calm photo and the next step.
class _NothingYet extends StatelessWidget {
  const _NothingYet({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            key: const ValueKey('no-appointments'),
            children: [
              ExcludeSemantics(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.asset(
                    AppImages.oliveBranchBottle,
                    width: 190,
                    height: 190,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Semantics(
                header: true,
                child: Text(
                  'No appointments yet',
                  style: text.headlineMedium,
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                "Booked a visit by phone? Add it here and we'll remind you the day before "
                'and 2 hours before.',
                style: text.bodyLarge!.copyWith(color: AppColors.muted),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              const FindClinicButton(text: 'Find a clinic', teal: true),
              const SizedBox(height: 8),
              TextButton.icon(
                key: const ValueKey('add-first-appointment'),
                onPressed: onAdd,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add an appointment'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One appointment, opened from the calendar (an appointment row of screen 31).
class AppointmentScreen extends ConsumerWidget {
  const AppointmentScreen({super.key, required this.id});

  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final answer = ref.watch(appointmentProvider(id));
    final failure = answer.error is ApiException
        ? answer.error! as ApiException
        : null;
    final Widget body = switch (answer) {
      AsyncValue(:final value?) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          AppointmentCard(
            appointment: value,
            onDeleted: () {
              if (context.mounted) context.pop();
            },
          ),
        ],
      ),
      AsyncError() when failure?.code == 'appointment_not_found' =>
        const EmptyState(
          icon: Icons.event_busy_rounded,
          title: 'Appointment deleted',
          message: 'This appointment is no longer in your appointments.',
        ),
      AsyncError() => ErrorState(
        title: failure?.isConnectionProblem ?? false
            ? 'No connection'
            : 'Something went wrong',
        message: failure?.message ?? 'Please try again.',
        requestId: (failure?.status ?? 0) >= 500 ? failure?.requestId : null,
        onRetry: () => ref.invalidate(appointmentProvider(id)),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('Appointment'),
        actions: [
          TextButton(
            onPressed: () => unawaited(context.push(Routes.appointments)),
            child: const Text('All appointments'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: body,
          ),
        ),
      ),
    );
  }
}
