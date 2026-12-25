import 'package:flutter/material.dart';

import '../format/date_text.dart';
import '../theme/app_colors.dart';

/// Opens the time sheet of screen 32 and returns the chosen time, or null when it was closed.
///
/// The student's choice (Option 3 of "Phase 5 Step 4 - Time Picker Designs (AM PM).pdf",
/// 2026-12-10) instead of Android's round clock: everything is a tap. AM or PM first, then the
/// hour from a grid of 12, then the minutes every 5 minutes. An impossible time cannot be made.
///
/// [title] replaces "Choose a time". [pm] locks the half of the day (true = PM only, false = AM
/// only, null = both): the reminders, whose morning time must be before noon and the evening one
/// after it (the server's rule).
Future<TimeOfDay?> showTimeSheet(
  BuildContext context, {
  required TimeOfDay initial,
  String? title,
  bool? pm,
}) => showModalBottomSheet<TimeOfDay>(
  context: context,
  showDragHandle: true,
  useRootNavigator: true,
  // as tall as it needs (large text, small phones); its middle scrolls beyond the screen
  isScrollControlled: true,
  builder: (context) => TimeSheet(initial: initial, title: title, pm: pm),
);

class TimeSheet extends StatefulWidget {
  const TimeSheet({super.key, required this.initial, this.title, this.pm});

  final TimeOfDay initial;
  final String? title;

  /// The only half of the day allowed (null = both).
  final bool? pm;

  @override
  State<TimeSheet> createState() => _TimeSheetState();
}

class _TimeSheetState extends State<TimeSheet> {
  late bool _pm = widget.pm ?? widget.initial.hour >= 12;

  /// 1-12 as written on the grid (12 = noon with PM, midnight with AM).
  late int _hour = widget.initial.hour % 12 == 0
      ? 12
      : widget.initial.hour % 12;

  /// Kept as it was when it is not on the grid (an event saved at 9:32 stays at :32 until the
  /// user taps a minute).
  late int _minute = widget.initial.minute;

  static const _hours = [12, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11];
  static const _minutes = [0, 5, 10, 15, 20, 25, 30, 35, 40, 45, 50, 55];

  int get _hour24 => _hour % 12 + (_pm ? 12 : 0);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final chosen = hourMinuteText(_hour24, _minute);

    Widget label(String words) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 8),
      child: Text(
        words,
        style: text.titleSmall!.copyWith(color: AppColors.muted),
      ),
    );

    return SafeArea(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            widget.title ?? 'Choose a time',
                            style: text.headlineMedium!.copyWith(fontSize: 22),
                          ),
                        ),
                        Semantics(
                          liveRegion: true,
                          label: 'Chosen time $chosen',
                          excludeSemantics: true,
                          child: Container(
                            key: const ValueKey('time-chosen'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.mist,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              chosen,
                              style: text.titleMedium!.copyWith(
                                color: AppColors.tealDark,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _Choice(
                            key: const ValueKey('time-am'),
                            label: 'AM',
                            subtitle: 'before noon',
                            semanticLabel: 'AM, before noon',
                            selected: !_pm,
                            onTap: widget.pm == true
                                ? null
                                : () => setState(() => _pm = false),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _Choice(
                            key: const ValueKey('time-pm'),
                            label: 'PM',
                            subtitle: 'after noon',
                            semanticLabel: 'PM, after noon',
                            selected: _pm,
                            onTap: widget.pm == false
                                ? null
                                : () => setState(() => _pm = true),
                          ),
                        ),
                      ],
                    ),
                    label('Hour'),
                    _Grid(
                      columns: 4,
                      children: [
                        for (final hour in _hours)
                          _Choice(
                            key: ValueKey('hour-$hour'),
                            label: '$hour',
                            semanticLabel: '$hour o\'clock',
                            selected: hour == _hour,
                            onTap: () => setState(() => _hour = hour),
                          ),
                      ],
                    ),
                    label('Minutes'),
                    _Grid(
                      columns: large ? 4 : 6,
                      children: [
                        for (final minute in _minutes)
                          _Choice(
                            key: ValueKey('minute-$minute'),
                            label: ':${minute.toString().padLeft(2, '0')}',
                            semanticLabel: '$minute minutes',
                            selected: minute == _minute,
                            round: true,
                            onTap: () => setState(() => _minute = minute),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // always visible, whatever the text size
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey('time-cancel'),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('time-done'),
                      onPressed: () =>
                          Navigator.of(context)
                              .pop(TimeOfDay(hour: _hour24, minute: _minute)),
                      child: const Text('Done'),
                    ),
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

/// Rows of [columns] equal cells (the last row keeps the same cell width).
class _Grid extends StatelessWidget {
  const _Grid({required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var start = 0; start < children.length; start += columns)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                for (var i = start; i < start + columns; i++) ...[
                  if (i > start) const SizedBox(width: 8),
                  Expanded(
                    child: i < children.length
                        ? children[i]
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// One button of the sheet: teal when chosen, white with a thin border otherwise. A screen
/// reader hears [semanticLabel] (e.g. "4 o'clock") and whether it is chosen.
class _Choice extends StatelessWidget {
  const _Choice({
    super.key,
    required this.label,
    required this.semanticLabel,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.round = false,
  });

  final String label;
  final String? subtitle;
  final String semanticLabel;
  final bool selected;

  /// null = cannot be chosen here (e.g. AM for an evening reminder): greyed.
  final VoidCallback? onTap;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(round ? 24 : 14),
      side: selected
          ? BorderSide.none
          : const BorderSide(color: AppColors.line),
    );
    final disabled = onTap == null && !selected;
    final colour = selected
        ? Colors.white
        : disabled
        ? AppColors.muted
        : AppColors.ink;
    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null || selected,
      label: semanticLabel,
      child: Material(
        color: selected
            ? AppColors.teal
            : disabled
            ? AppColors.background
            : AppColors.surface,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: onTap,
          child: ExcludeSemantics(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        style: text.titleMedium!.copyWith(
                          color: colour,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        textAlign: TextAlign.center,
                        style: text.bodyMedium!.copyWith(
                          color: selected ? AppColors.mist : AppColors.muted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
