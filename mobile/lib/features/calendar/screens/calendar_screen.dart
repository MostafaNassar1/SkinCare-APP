import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/date_text.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/widgets/tone.dart';
import '../controllers/calendar_controllers.dart';
import '../data/calendar_repository.dart';
import 'calendar_widgets.dart';
import 'event_screen.dart';

/// Screen 31: the month (routine marks, event dots), the chosen day's routine and events, "+" for
/// a new personal event, and "Add to my phone's calendar" (.ics through the share sheet).
class CalendarScreen extends ConsumerStatefulWidget {
  const CalendarScreen({super.key});

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen> {
  late final AppLifecycleListener _lifecycle;

  /// Whether the tab is in front: the tabs keep their screens, and a hidden tab has its tickers
  /// off. Coming back to the tab reads the month again (ticks on Today change today's mark).
  bool? _visible;

  /// The controller's read count when the tab was hidden.
  int _readsWhenHidden = 0;

  CalendarController get _calendar => ref.read(calendarProvider.notifier);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => unawaited(_calendar.refresh()),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (_visible == true && !visible) _readsWhenHidden = _calendar.reads;
    if (_visible == false && visible) {
      // after this frame: a provider never changes while the screens are being built
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // read again only if nothing was read meanwhile (a save on screen 32 already did)
        if (mounted && _calendar.reads == _readsWhenHidden) {
          unawaited(_calendar.refresh());
        }
      });
    }
    _visible = visible;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _openEvent(EventArgs args) =>
      unawaited(context.push(Routes.calendarEvent, extra: args));

  /// A personal event opens screen 32; an appointment opens in the appointment tracker.
  void _open(CalendarEvent event) {
    if (event.isAppointment) {
      unawaited(
        context.push(
          Uri(
            path: Routes.appointmentView,
            queryParameters: {'id': '${event.id}'},
          ).toString(),
        ),
      );
    } else if (event.isPersonal) {
      _openEvent(EventArgs(event: event));
    }
  }

  Future<void> _export() async {
    final messenger = ScaffoldMessenger.of(context);
    final problem = await _calendar.export();
    if (problem != null) {
      messenger.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(calendarProvider);
    final month = state.month;
    final today = state.today;
    final onTodayPage =
        state.shown.year == today.year &&
        state.shown.month == today.month &&
        sameDay(state.selected, today);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 4,
        title: Row(
          children: [
            IconButton(
              tooltip: 'Previous month',
              icon: const Icon(Icons.chevron_left_rounded),
              onPressed: state.canGoBack ? _calendar.previousMonth : null,
            ),
            // takes all the room left, so the arrows never move when the month name is
            // longer or shorter (a second tap lands on the same arrow)
            Expanded(
              child: Semantics(
                header: true,
                liveRegion: true,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(monthTitle(state.shown)),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Next month',
              icon: const Icon(Icons.chevron_right_rounded),
              onPressed: state.canGoForward ? _calendar.nextMonth : null,
            ),
          ],
        ),
        actions: [
          // always there (greyed out on today), so nothing in the bar moves
          IconButton(
            tooltip: 'Go to today',
            icon: const Icon(Icons.today_rounded),
            onPressed: onTodayPage ? null : _calendar.goToToday,
          ),
          IconButton(
            tooltip: "Add to my phone's calendar",
            icon: state.exporting
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : const Icon(Icons.ios_share_rounded),
            onPressed: state.exporting ? null : _export,
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: state.loading
              ? const LinearProgressIndicator(minHeight: 2)
              : const SizedBox(height: 2),
        ),
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'New event',
        onPressed: () => _openEvent(EventArgs(day: state.selected)),
        child: const Icon(Icons.add_rounded),
      ),
      body: RefreshIndicator(
        onRefresh: _calendar.refresh,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            // landscape and tablets: a readable width, the rest scrolls
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              // room under the last row for the "+" button
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                MonthGrid(
                  month: state.shown,
                  data: month,
                  today: today,
                  selected: state.selected,
                  onSelect: _calendar.select,
                  onSwipe: (direction) => direction < 0
                      ? _calendar.previousMonth()
                      : _calendar.nextMonth(),
                ),
                const SizedBox(height: 8),
                const CalendarLegend(),
                const SizedBox(height: 20),
                if (month == null && state.failure != null)
                  ErrorState(
                    title: state.failure!.isConnectionProblem
                        ? 'No connection'
                        : 'Something went wrong',
                    message: state.failure!.message,
                    requestId: (state.failure!.status ?? 0) >= 500
                        ? state.failure!.requestId
                        : null,
                    onRetry: _calendar.refresh,
                  )
                else
                  DayDetails(
                    day: state.selected,
                    routine: month?.day(state.selected),
                    events: month?.eventsOn(state.selected) ?? const [],
                    isToday: sameDay(state.selected, today),
                    onOpen: _open,
                  ),
                const SizedBox(height: 20),
                const _AppointmentsCard(),
                const SizedBox(height: 12),
                _ExportCard(busy: state.exporting, onTap: _export),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "My appointments" (screen 33): the appointment tracker, the student's choice of entrance
/// (2026-12-12).
class _AppointmentsCard extends StatelessWidget {
  const _AppointmentsCard();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('my-appointments'),
          onTap: () => unawaited(context.push(Routes.appointments)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const IconCircle(
                  Icons.medical_services_rounded,
                  tone: Tone.peach,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'My appointments',
                        style: text.bodyLarge!.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Record a visit you booked by phone and get reminders.',
                        style: text.bodySmall!.copyWith(color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                const ExcludeSemantics(
                  child: Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.muted,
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

/// "Add to my phone's calendar" (deck v2, screen 32; here, so that an event being typed is
/// never left out of the file).
class _ExportCard extends StatelessWidget {
  const _ExportCard({required this.busy, required this.onTap});

  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    const tone = Tone.teal;
    return Semantics(
      button: true,
      child: Material(
        color: tone.background,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('export-calendar'),
          onTap: busy ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.ios_share_rounded, color: tone.icon),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Add to my phone's calendar",
                        style: text.bodyLarge!.copyWith(
                          color: tone.foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Exports your appointments and personal events as a calendar file '
                        '(Google Calendar, Samsung Calendar...).',
                        style: text.bodySmall!.copyWith(color: AppColors.ink),
                      ),
                    ],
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
