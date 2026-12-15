import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/device/link_opener.dart';
import '../../../core/format/date_text.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_tag.dart';
import '../../../core/widgets/tone.dart';
import '../../map/data/place_text.dart';
import '../../map/data/places_repository.dart' show categoryLabel;
import '../appointment_args.dart';
import '../controllers/appointments_controllers.dart';

/// One appointment (deck v2, screen 33): date badge, place, "Thursday · 4:00 PM · Dr. Khoury", the
/// next reminder, notes, "Call to reschedule" and a "More" menu (Change, Cancel appointment,
/// Delete). A scheduled one whose time passed asks "Did you go?" (Mark as done / I didn't go).
class AppointmentCard extends ConsumerWidget {
  const AppointmentCard({super.key, required this.appointment, this.onDeleted});

  final Appointment appointment;

  /// E.g. close the page that showed only this appointment.
  final VoidCallback? onDeleted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final a = appointment;
    final now = ref.watch(clockProvider)();
    final busy = ref.watch(appointmentActionsProvider) == a.id;
    final remindersOn = ref.watch(appointmentRemindersProvider).value;
    final waiting = a.waitingForAnswer(now);
    final reminder = waiting
        ? null
        : nextReminderText(a, now, remindersOn: remindersOn);
    final place = a.place;
    final phone = phoneNumbersIn(place?.phoneNumber).firstOrNull;

    final details = [
      weekdayNames[a.at.weekday - 1],
      clockText(a.at),
      // without a place the doctor is already the title
      if (place != null) ?a.doctorName,
    ].join(' · ');
    final status = a.isCancelled
        ? const AppTag('Cancelled')
        : a.isCompleted
        ? const AppTag('Done', icon: Icons.check_rounded, tone: Tone.success)
        : !a.isScheduled
        ? AppTag(a.status) // a status the app does not know: shown as is
        : null;

    final actions = AppointmentActions(context, ref, onDeleted: onDeleted);
    final hasCall = a.isScheduled && !waiting && phone != null;
    final menu = _MoreMenu(
      appointment: a,
      waiting: waiting,
      busy: busy,
      actions: actions,
    );

    return Card(
      key: ValueKey('appointment-${a.id}'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: MergeSemantics(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _DateBadge(day: a.at, faded: !a.isScheduled),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                a.title,
                                style: text.titleMedium!.copyWith(
                                  fontWeight: FontWeight.w700,
                                  decoration: a.isCancelled
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                details,
                                style: text.bodyMedium!.copyWith(
                                  color: AppColors.muted,
                                ),
                              ),
                              if (place != null && !place.isActive)
                                Text(
                                  '${categoryLabel(place.category)} no longer on the map',
                                  style: text.bodySmall!.copyWith(
                                    color: AppColors.muted,
                                  ),
                                ),
                              if (reminder != null || status != null) ...[
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  children: [
                                    ?status,
                                    if (reminder != null)
                                      AppTag(
                                        reminder,
                                        icon: Icons.alarm_rounded,
                                        tone: Tone.teal,
                                      ),
                                  ],
                                ),
                              ],
                              if (a.notes != null) ...[
                                const SizedBox(height: 8),
                                Text(a.notes!, style: text.bodyMedium),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // no "Call to reschedule" row: the menu goes up beside the place
                if (!hasCall) ...[const SizedBox(width: 4), menu],
              ],
            ),
            if (waiting) ...[
              const SizedBox(height: 14),
              Text(
                'Did you go?',
                style: text.bodyLarge!.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              _SideBySide(
                first: FilledButton.icon(
                  key: ValueKey('done-${a.id}'),
                  onPressed: busy ? null : () => actions.complete(a),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Mark as done'),
                ),
                second: OutlinedButton(
                  key: ValueKey('not-gone-${a.id}'),
                  onPressed: busy ? null : () => actions.notGone(a),
                  child: const Text("I didn't go"),
                ),
              ),
            ],
            if (hasCall) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: ValueKey('call-${a.id}'),
                      onPressed: () => actions.call(phone),
                      icon: const Icon(Icons.call_rounded),
                      label: const Text('Call to reschedule'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  menu,
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Two buttons side by side, one under the other when the text is large.
class _SideBySide extends StatelessWidget {
  const _SideBySide({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [first, const SizedBox(height: 8), second],
      );
    }
    return Row(
      children: [
        Expanded(child: first),
        const SizedBox(width: 12),
        Expanded(child: second),
      ],
    );
  }
}

/// "DEC / 3" as in the deck.
class _DateBadge extends StatelessWidget {
  const _DateBadge({required this.day, required this.faded});

  final DateTime day;
  final bool faded;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final tone = faded ? Tone.grey : Tone.teal;
    return Semantics(
      label: longDateText(day),
      child: ExcludeSemantics(
        child: Container(
          constraints: const BoxConstraints(minWidth: 52),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: tone.background,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                monthNames[day.month - 1].substring(0, 3).toUpperCase(),
                style: text.labelSmall!.copyWith(
                  color: tone.foreground,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '${day.day}',
                style: text.titleLarge!.copyWith(
                  color: tone.foreground,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _Choice { change, cancel, delete }

class _MoreMenu extends StatelessWidget {
  const _MoreMenu({
    required this.appointment,
    required this.waiting,
    required this.busy,
    required this.actions,
  });

  final Appointment appointment;
  final bool waiting;
  final bool busy;
  final AppointmentActions actions;

  @override
  Widget build(BuildContext context) {
    final a = appointment;
    return PopupMenuButton<_Choice>(
      key: ValueKey('more-${a.id}'),
      tooltip: 'More for ${a.title}',
      enabled: !busy,
      icon: busy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            )
          : const Icon(Icons.more_horiz_rounded),
      style: IconButton.styleFrom(
        side: const BorderSide(color: AppColors.line),
      ),
      onSelected: (choice) => switch (choice) {
        _Choice.change => actions.change(a),
        _Choice.cancel => actions.cancel(a),
        _Choice.delete => actions.delete(a),
      },
      itemBuilder: (context) => [
        if (a.isScheduled)
          const PopupMenuItem(value: _Choice.change, child: Text('Change')),
        if (a.isScheduled && !waiting)
          const PopupMenuItem(
            value: _Choice.cancel,
            child: Text('Cancel appointment'),
          ),
        const PopupMenuItem(value: _Choice.delete, child: Text('Delete')),
      ],
    );
  }
}

/// What the card's buttons do: confirm when it cannot be undone, send, and say how it went.
class AppointmentActions {
  AppointmentActions(this.context, this.ref, {this.onDeleted});

  final BuildContext context;
  final WidgetRef ref;
  final VoidCallback? onDeleted;

  AppointmentActionsController get _actions =>
      ref.read(appointmentActionsProvider.notifier);

  void change(Appointment a) => unawaited(
    context.push(
      Routes.appointmentEdit,
      extra: AppointmentArgs(appointment: a),
    ),
  );

  Future<void> call(String number) async {
    final messenger = ScaffoldMessenger.of(context);
    final opened = await ref.read(linkOpenerProvider).open(callUri(number));
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(content: Text('No app on this phone can make calls.')),
      );
    }
  }

  Future<void> complete(Appointment a) =>
      _run(_actions.complete(a), 'Marked as done');

  Future<void> notGone(Appointment a) =>
      _run(_actions.cancel(a), 'Marked as not attended');

  Future<void> cancel(Appointment a) async {
    final sure = await _confirm(
      title: 'Cancel this appointment?',
      message:
          'Its reminders stop. Remember to tell ${a.place?.name ?? 'the clinic'} too: '
          'cancelling here does not call them.',
      yes: 'Cancel appointment',
      no: 'Keep it',
    );
    if (sure) await _run(_actions.cancel(a), 'Appointment cancelled');
  }

  Future<void> delete(Appointment a) async {
    final sure = await _confirm(
      title: 'Delete this appointment?',
      message: 'It is removed from your appointments and your calendar.',
      yes: 'Delete',
      no: 'Keep it',
    );
    if (!sure) return;
    final deleted = await _run(_actions.delete(a), 'Appointment deleted');
    if (deleted) onDeleted?.call();
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String yes,
    required String no,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(no),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(yes),
            ),
          ],
        ),
      ) ??
      false;

  /// True when it went well.
  Future<bool> _run(Future<ActionOutcome> sent, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    final outcome = await sent;
    final message = outcome.ok ? done : outcome.message;
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
    return outcome.ok;
  }
}
