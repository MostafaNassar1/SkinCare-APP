import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/format/date_text.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_tag.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/tone.dart';
import '../data/calendar_repository.dart';

/// Pieces of the calendar (screen 31, deck v2): our own month grid (Monday first), its legend and
/// the chosen day's routine and events.
///
/// Marks, each a different SHAPE so colour is never the only difference (and every day is read
/// out in words by screen readers):
/// - routine: filled circle = all done, light circle = some done, grey ring = missed;
/// - today: teal ring and a bold number; the chosen day: a rounded square around the day;
/// - a small dot under the number: the day has an event (cancelled appointments do not count).

const _weekdayLetters = ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'];

/// How a day's number is drawn.
class _Mark {
  const _Mark({this.fill, this.ring, this.ringWidth = 0, required this.text});

  final Color? fill;
  final Color? ring;
  final double ringWidth;
  final Color text;
}

_Mark _markFor(DayRoutine routine, {required bool isToday}) {
  switch (routine) {
    case DayRoutine.complete:
      return const _Mark(fill: AppColors.teal, text: Colors.white);
    case DayRoutine.partial:
      return _Mark(
        fill: AppColors.mist,
        ring: isToday ? AppColors.teal : null,
        ringWidth: isToday ? 2 : 0,
        text: AppColors.tealDark,
      );
    case DayRoutine.missed:
      return const _Mark(
        ring: AppColors.muted,
        ringWidth: 1.5,
        text: AppColors.ink,
      );
    case DayRoutine.today:
    case DayRoutine.planned:
    case DayRoutine.rest:
    case DayRoutine.none:
      return isToday
          ? const _Mark(
              ring: AppColors.teal,
              ringWidth: 2,
              text: AppColors.teal,
            )
          : const _Mark(text: AppColors.ink);
  }
}

String _plural(int count, String word) =>
    count == 1 ? '1 $word' : '$count ${word}s';

/// The routine of a day in words (screen readers and the day's card); null = nothing to say.
String? routineText(CalendarDay? day, {required bool isToday}) {
  if (day == null) return null;
  final steps = _plural(day.scheduled, 'step');
  return switch (day.routine) {
    DayRoutine.complete => 'Routine all done: ${day.done} of $steps',
    DayRoutine.partial => 'Routine partly done: ${day.done} of $steps',
    DayRoutine.missed => 'Routine missed: 0 of $steps done',
    DayRoutine.today => 'Routine today: ${day.done} of $steps done',
    DayRoutine.planned => 'Routine: $steps planned',
    DayRoutine.rest => 'Rest day: no routine steps planned',
    DayRoutine.none => null,
  };
}

/// The month: weekday letters and one button per day. Swiping left / right changes the month.
class MonthGrid extends StatelessWidget {
  const MonthGrid({
    super.key,
    required this.month,
    required this.data,
    required this.today,
    required this.selected,
    required this.onSelect,
    required this.onSwipe,
  });

  /// The first day of the month shown.
  final DateTime month;

  /// The server's answer for [month] (null while read: plain numbers, no marks).
  final CalendarMonth? data;
  final DateTime today;
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;

  /// -1 = previous month, 1 = next month.
  final ValueChanged<int> onSwipe;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    final daysInMonth = DateUtils.getDaysInMonth(month.year, month.month);
    final leading = month.weekday - 1; // Monday first
    final rows = ((leading + daysInMonth) / 7).ceil();

    return GestureDetector(
      onHorizontalDragEnd: (details) {
        final speed = details.primaryVelocity ?? 0;
        if (speed.abs() < 250) return;
        onSwipe(speed < 0 ? 1 : -1);
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cell = constraints.maxWidth / 7;
          // the circle grows with the text size, but never wider than its column
          final circle = math.min(cell - 8, scaler.scale(36)).clamp(28.0, 64.0);
          // room above AND below the circle, so it sits in the middle of the chosen-day square
          final cellHeight = circle + 24;
          return Column(
            children: [
              ExcludeSemantics(
                child: Row(
                  children: [
                    for (final letter in _weekdayLetters)
                      SizedBox(
                        width: cell,
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              letter,
                              style: text.bodySmall!.copyWith(
                                color: AppColors.muted,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              for (var row = 0; row < rows; row++)
                Row(
                  children: [
                    for (var column = 0; column < 7; column++)
                      SizedBox(
                        width: cell,
                        height: cellHeight,
                        child: _cellAt(
                          row * 7 + column - leading + 1,
                          daysInMonth,
                          circle,
                        ),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _cellAt(int number, int daysInMonth, double circle) {
    if (number < 1 || number > daysInMonth) return const SizedBox.shrink();
    final day = DateTime(month.year, month.month, number);
    final events = data?.eventsOn(day).where((e) => !e.isCancelled).length ?? 0;
    return _DayCell(
      day: day,
      routine: data?.day(day),
      isToday: sameDay(day, today),
      isSelected: sameDay(day, selected),
      events: events,
      circle: circle,
      onTap: () => onSelect(day),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.routine,
    required this.isToday,
    required this.isSelected,
    required this.events,
    required this.circle,
    required this.onTap,
  });

  final DateTime day;
  final CalendarDay? routine;
  final bool isToday;
  final bool isSelected;
  final int events;
  final double circle;
  final VoidCallback onTap;

  String get _label => [
    longDateText(day),
    if (isToday) 'today',
    ?routineText(routine, isToday: isToday),
    if (events > 0) _plural(events, 'event'),
  ].join(', ');

  @override
  Widget build(BuildContext context) {
    final mark = _markFor(
      routine?.routine ?? DayRoutine.none,
      isToday: isToday,
    );
    final number = Theme.of(context).textTheme.bodyMedium!.copyWith(
      color: mark.text,
      fontWeight: isToday || mark.fill == AppColors.teal
          ? FontWeight.w700
          : FontWeight.w500,
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    return Semantics(
      button: true,
      selected: isSelected,
      label: _label,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: Material(
          type: MaterialType.transparency,
          shape: isSelected
              ? shape.copyWith(
                  side: const BorderSide(color: AppColors.teal, width: 2),
                )
              : shape,
          child: InkWell(
            key: ValueKey('day-${day.day}'),
            customBorder: shape,
            onTap: onTap,
            // the circle is exactly in the middle; the event dot sits in the space below it
            child: Stack(
              fit: StackFit.expand,
              alignment: Alignment.center,
              children: [
                Center(
                  child: Container(
                    width: circle,
                    height: circle,
                    decoration: BoxDecoration(
                      color: mark.fill,
                      shape: BoxShape.circle,
                      border: mark.ring == null
                          ? null
                          : Border.all(
                              color: mark.ring!,
                              width: mark.ringWidth,
                            ),
                    ),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('${day.day}', style: number),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 2,
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: events > 0 ? AppColors.peach : null,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the marks mean (the same shapes as the grid).
class CalendarLegend extends StatelessWidget {
  const CalendarLegend({super.key});

  @override
  Widget build(BuildContext context) {
    Widget item(String label, _Mark mark) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: mark.fill,
            shape: BoxShape.circle,
            border: mark.ring == null
                ? null
                : Border.all(color: mark.ring!, width: mark.ringWidth),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall!
              .copyWith(color: AppColors.muted),
        ),
      ],
    );
    return ExcludeSemantics(
      // the days already say all this in words
      child: Wrap(
        spacing: 16,
        runSpacing: 6,
        children: [
          item('All done', _markFor(DayRoutine.complete, isToday: false)),
          item('Some done', _markFor(DayRoutine.partial, isToday: false)),
          item('Missed', _markFor(DayRoutine.missed, isToday: false)),
          item('Today', _markFor(DayRoutine.today, isToday: true)),
        ],
      ),
    );
  }
}

/// The chosen day: its routine in words and its events (a personal event opens screen 32).
class DayDetails extends StatelessWidget {
  const DayDetails({
    super.key,
    required this.day,
    required this.routine,
    required this.events,
    required this.isToday,
    required this.onOpen,
  });

  final DateTime day;
  final CalendarDay? routine;
  final List<CalendarEvent> events;
  final bool isToday;
  final ValueChanged<CalendarEvent> onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final routineLine = routineText(routine, isToday: isToday);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            isToday ? 'Today, ${longDateText(day)}' : longDateText(day),
            style: text.titleMedium,
          ),
        ),
        if (routineLine != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              const ExcludeSemantics(
                child: Icon(Icons.spa_rounded, size: 18, color: AppColors.teal),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  routineLine,
                  style: text.bodyMedium!.copyWith(color: AppColors.muted),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 12),
        if (events.isEmpty)
          Text(
            'No events on this day.',
            style: text.bodyMedium!.copyWith(color: AppColors.muted),
          )
        else
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, event) in events.indexed) ...[
                  if (index > 0) const Divider(height: 1),
                  EventRow(event: event, onOpen: onOpen),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// One event: time, kind and place; personal events open for editing, appointments open in the
/// appointment tracker (where they are recorded).
class EventRow extends StatelessWidget {
  const EventRow({super.key, required this.event, required this.onOpen});

  final CalendarEvent event;
  final ValueChanged<CalendarEvent> onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final details = [
      clockText(event.at),
      if (event.isAppointment) ...[
        // "Appointment at <place>" already names it (no doctor recorded)
        if (event.placeName != null && !event.title.contains(event.placeName!))
          event.placeName!,
        'Appointment',
      ],
      if (event.isPersonal) 'Personal',
    ].join(' · ');
    final status = switch (event.status) {
      'cancelled' => const AppTag('Cancelled'),
      'completed' => const AppTag('Completed', tone: Tone.success),
      _ => null,
    };
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          IconCircle(
            event.isAppointment
                ? Icons.medical_services_rounded
                : Icons.event_note_rounded,
            tone: event.isAppointment ? Tone.peach : Tone.grey,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  event.title,
                  style: text.bodyLarge!.copyWith(
                    fontWeight: FontWeight.w600,
                    decoration: event.isCancelled
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  details,
                  style: text.bodySmall!.copyWith(color: AppColors.muted),
                ),
                if (status != null) ...[const SizedBox(height: 6), status],
              ],
            ),
          ),
          if (event.isPersonal || event.isAppointment)
            const ExcludeSemantics(
              child: Icon(Icons.chevron_right_rounded, color: AppColors.muted),
            ),
        ],
      ),
    );
    if (!event.isPersonal && !event.isAppointment) return row;
    return Semantics(
      button: true,
      hint: event.isPersonal ? 'Edit' : 'Open',
      child: InkWell(
        key: ValueKey('event-${event.id}'),
        onTap: () => onOpen(event),
        child: row,
      ),
    );
  }
}
