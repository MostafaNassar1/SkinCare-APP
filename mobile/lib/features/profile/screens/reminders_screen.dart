import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/time_sheet.dart';

import '../../../core/device/device_location.dart';
import '../../../core/push/push_permission.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/tone.dart';
import '../../auth/screens/auth_widgets.dart';
import '../../notifications/widgets/notification_widgets.dart';
import '../controllers/profile_controllers.dart';
import '../data/profile_repository.dart';
import 'profile_widgets.dart';

/// Screen 16: routine reminder times, the 11:00 forecast (with the saved location), appointment
/// reminders. Every switch is saved at once. Turning one on asks Android for notifications the
/// first time (the student's decision: asked when first needed); a card says when they are off.
class RemindersScreen extends ConsumerWidget {
  const RemindersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(remindersControllerProvider);
    final controller = ref.read(remindersControllerProvider.notifier);
    ref.listen(remindersControllerProvider, (_, now) {
      if (now.message != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(now.message!)));
        controller.messageShown();
      }
    });

    final reminders = state.reminders;
    final pushOff = ref.watch(pushPermissionProvider).off;

    /// a reminder switched on is only useful if the phone may show it
    void turned(bool on, Future<bool> Function(bool) save) {
      save(on);
      if (on) ref.read(pushPermissionProvider.notifier).ask();
    }

    final anyOn =
        reminders != null &&
        (reminders.routine ||
            reminders.dailyForecast ||
            reminders.appointments);
    return Scaffold(
      appBar: AppBar(title: const Text('Reminders and forecast')),
      body: SafeArea(
        top: false,
        child: state.loading
            ? const Center(child: CircularProgressIndicator())
            : reminders == null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: loadFailed(state.loadError!, controller.load),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                children: [
                  if (pushOff && anyOn) ...[
                    const NotificationsOffCard(),
                    const SizedBox(height: 16),
                  ],
                  SettingsCard(
                    children: [
                      SettingsRow(
                        icon: Icons.alarm_rounded,
                        title: 'Routine reminders',
                        subtitle: 'Only the steps you have not done yet',
                        onTap: () =>
                            turned(!reminders.routine, controller.setRoutine),
                        trailing: Switch(
                          value: reminders.routine,
                          onChanged: (on) => turned(on, controller.setRoutine),
                        ),
                      ),
                      _TimeRow(
                        label: 'Morning',
                        time: reminders.morning,
                        enabled: reminders.routine,
                        onPicked: controller.setMorning,
                      ),
                      _TimeRow(
                        label: 'Evening',
                        time: reminders.evening,
                        enabled: reminders.routine,
                        onPicked: controller.setEvening,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SettingsCard(
                    children: [
                      SettingsRow(
                        icon: Icons.wb_cloudy_outlined,
                        title: 'Daily skin forecast',
                        subtitle:
                            'Every day at 11:00 AM, with your local weather',
                        onTap: () => turned(
                          !reminders.dailyForecast,
                          controller.setDailyForecast,
                        ),
                        trailing: Switch(
                          value: reminders.dailyForecast,
                          onChanged: (on) =>
                              turned(on, controller.setDailyForecast),
                        ),
                      ),
                      _LocationRow(state: state, controller: controller),
                    ],
                  ),
                  if (state.locationMessage != null) ...[
                    const SizedBox(height: 12),
                    _LocationProblemCard(state: state, controller: controller),
                  ],
                  const SizedBox(height: 16),
                  SettingsCard(
                    children: [
                      SettingsRow(
                        icon: Icons.event_available_rounded,
                        tone: Tone.grey,
                        title: 'Appointment reminders',
                        subtitle: '24 hours and 2 hours before',
                        onTap: () => turned(
                          !reminders.appointments,
                          controller.setAppointments,
                        ),
                        trailing: Switch(
                          value: reminders.appointments,
                          onChanged: (on) =>
                              turned(on, controller.setAppointments),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

class _TimeRow extends StatelessWidget {
  const _TimeRow({
    required this.label,
    required this.time,
    required this.enabled,
    required this.onPicked,
  });

  final String label;
  final ClockTime time;
  final bool enabled;
  final Future<bool> Function(ClockTime) onPicked;

  /// The approved AM / PM sheet, as in the calendar (the student's choice on the real phone,
  /// 2026-12-25: Android's round clock was the old design). Morning = AM only, evening = PM only:
  /// the server's rule (morning before 12:00, evening from 12:00), so a refused time cannot be
  /// picked.
  Future<void> _pick(BuildContext context) async {
    final picked = await showTimeSheet(
      context,
      initial: TimeOfDay(hour: time.hour, minute: time.minute),
      title: '$label reminder',
      pm: label == 'Evening',
    );
    if (picked != null) await onPicked(ClockTime(picked.hour, picked.minute));
  }

  @override
  Widget build(BuildContext context) {
    // large text: the time under its name ("9:00 PM" beside it ran off a small phone at 200 %)
    if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
      return SettingsRow(
        title: label,
        subtitle: time.label,
        onTap: enabled ? () => _pick(context) : null,
      );
    }
    return SettingsRow(
      title: label,
      // the whole row opens the picker, not only the time button
      onTap: enabled ? () => _pick(context) : null,
      trailing: OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(88, 44),
          shape: const StadiumBorder(),
        ),
        onPressed: enabled ? () => _pick(context) : null,
        child: Text(
          time.label,
          semanticsLabel: '$label reminder at ${time.label}',
        ),
      ),
    );
  }
}

class _LocationRow extends StatelessWidget {
  const _LocationRow({required this.state, required this.controller});

  final RemindersState state;
  final RemindersController controller;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final saved = state.location?.saved ?? false;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 8, 6),
      child: Row(
        children: [
          const ExcludeSemantics(
            child: Icon(Icons.location_on_outlined, color: AppColors.muted),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              saved
                  ? 'Location saved (about 1 km)'
                  : 'No location yet: the forecast needs your area',
              style: text.bodyMedium!.copyWith(color: AppColors.muted),
            ),
          ),
          if (state.locating)
            const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            )
          else
            TextButton(
              onPressed: controller.updateLocation,
              child: Text(saved ? 'Update' : 'Add'),
            ),
        ],
      ),
    );
  }
}

/// Why no position came, and the settings page that fixes it.
class _LocationProblemCard extends StatelessWidget {
  const _LocationProblemCard({required this.state, required this.controller});

  final RemindersState state;
  final RemindersController controller;

  @override
  Widget build(BuildContext context) {
    final problem = state.locationProblem;
    final settings =
        problem == LocationProblem.serviceOff ||
        problem == LocationProblem.deniedForever;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NoteCard(
          message: state.locationMessage!,
          icon: Icons.location_off_outlined,
          tone: Tone.warn,
        ),
        if (settings)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: controller.openLocationSettings,
              child: const Text('Open settings'),
            ),
          ),
      ],
    );
  }
}
