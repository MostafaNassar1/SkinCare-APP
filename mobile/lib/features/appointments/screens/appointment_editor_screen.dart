import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/date_text.dart';
import '../../../core/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/time_sheet.dart';
import '../../../core/widgets/tone.dart';
import '../../auth/screens/auth_widgets.dart';
import '../../map/data/places_repository.dart';
import '../appointment_args.dart';
import '../controllers/appointments_controllers.dart';
import '../data/appointments_repository.dart';

/// Screen 34 (deck v2): record an appointment booked by phone, or change one. The place (a clinic,
/// doctor or hospital; chosen only while adding: the server cannot move an appointment to another
/// place), date, time on the AM / PM sheet, doctor and notes (optional), and when the reminders
/// will come.
class AppointmentEditorScreen extends ConsumerStatefulWidget {
  const AppointmentEditorScreen({
    super.key,
    this.args = const AppointmentArgs(),
  });

  final AppointmentArgs args;

  @override
  ConsumerState<AppointmentEditorScreen> createState() =>
      _AppointmentEditorScreenState();
}

class _AppointmentEditorScreenState
    extends ConsumerState<AppointmentEditorScreen> {
  Appointment? get _before => widget.args.appointment;

  late AppointmentPlace? _place = _before?.place ?? widget.args.place;
  late DateTime _at = _before?.at ?? _defaultTime();
  late final _doctor = TextEditingController(text: _before?.doctorName ?? '');
  late final _notes = TextEditingController(text: _before?.notes ?? '');

  Map<String, String> _errors = const {};
  bool _tried = false;

  /// Tomorrow at 9:00 AM: an appointment is booked ahead, and the time must be in the future.
  DateTime _defaultTime() {
    final tomorrow = dateOnly(ref.read(clockProvider)())
        .add(const Duration(days: 1));
    return DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 9);
  }

  DateTime _now() => ref.read(clockProvider)();

  @override
  void dispose() {
    _doctor.dispose();
    _notes.dispose();
    super.dispose();
  }

  AppointmentForm get _form => AppointmentForm(
    placeId: _place?.id,
    at: _at,
    doctorName: _doctor.text,
    notes: _notes.text,
  );

  bool get _changed {
    final before = _before;
    if (before == null) {
      return _doctor.text.trim().isNotEmpty ||
          _notes.text.trim().isNotEmpty ||
          (_place != null && widget.args.place == null);
    }
    return _at != before.at ||
        _doctor.text.trim() != (before.doctorName ?? '') ||
        _notes.text.trim() != (before.notes ?? '');
  }

  AppointmentEditorController get _editor =>
      ref.read(appointmentEditorProvider.notifier);

  void _check() {
    if (_tried) {
      setState(() => _errors = appointmentErrors(_form, _now()));
    } else {
      setState(() {});
    }
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    _tried = true;
    final errors = appointmentErrors(_form, _now());
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;
    final draft = AppointmentDraft(
      placeId: _place?.id,
      at: _at,
      doctorName: _doctor.text,
      notes: _notes.text,
    );
    final result = await _editor.save(_before, draft);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    switch (result) {
      case SaveResult.done:
        context.pop();
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              _before == null ? 'Appointment added' : 'Appointment saved',
            ),
            // recorded from a clinic on the map: the list is one tap away. Not kept on screen
            // until tapped (Flutter's default with an action): it followed the user to other
            // tabs in the Phase 5 Step 8.2 real run; the list is also on the Calendar tab.
            persist: false,
            duration: const Duration(seconds: 6),
            action: widget.args.place == null
                ? null
                : SnackBarAction(
                    label: 'View',
                    onPressed: () =>
                        unawaited(router.push(Routes.appointments)),
                  ),
          ),
        );
      case SaveResult.gone:
        context.pop();
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'This appointment was already deleted, marked done or cancelled.',
            ),
          ),
        );
      case SaveResult.failed:
        break; // the screen shows why
    }
  }

  Future<void> _choosePlace() async {
    final chosen = await showClinicSearch(context);
    if (chosen == null || !mounted) return;
    _editor.clearPlaceError();
    _place = AppointmentPlace(
      id: chosen.id,
      name: chosen.name,
      category: chosen.category,
      latitude: chosen.latitude,
      longitude: chosen.longitude,
    );
    _check();
  }

  Future<void> _pickDate() async {
    final now = _now();
    final first = dateOnly(now);
    final last = AppointmentRules.lastDay(now);
    final day = dateOnly(_at);
    final initial = day.isBefore(first)
        ? first
        : day.isAfter(last)
        ? last
        : day;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      helpText: 'Date',
    );
    if (picked == null) return;
    _editor.clearDateError();
    _at = DateTime(picked.year, picked.month, picked.day, _at.hour, _at.minute);
    _check();
  }

  Future<void> _pickTime() async {
    final picked = await showTimeSheet(
      context,
      initial: TimeOfDay.fromDateTime(_at),
    );
    if (picked == null || !mounted) return;
    _editor.clearDateError();
    _at = DateTime(_at.year, _at.month, _at.day, picked.hour, picked.minute);
    _check();
  }

  Future<bool> _discard() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Discard your changes?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep editing'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Discard'),
            ),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appointmentEditorProvider);
    final remindersOn = ref.watch(appointmentRemindersProvider).value;
    final text = Theme.of(context).textTheme;
    final editing = _before != null;
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;

    final date = LabeledField(
      label: 'Date',
      child: InkWell(
        key: const ValueKey('field-date'),
        borderRadius: BorderRadius.circular(14),
        onTap: state.saving ? null : _pickDate,
        child: InputDecorator(
          decoration: InputDecoration(
            errorText: _errors['date'] ?? state.dateError,
            errorMaxLines: 3,
            prefixIcon: const Icon(Icons.calendar_today_rounded),
          ),
          child: Text(weekdayDateText(_at), style: text.bodyLarge),
        ),
      ),
    );
    final time = LabeledField(
      label: 'Time',
      child: InkWell(
        key: const ValueKey('field-time'),
        borderRadius: BorderRadius.circular(14),
        onTap: state.saving ? null : _pickTime,
        child: InputDecorator(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.schedule_rounded),
          ),
          child: Text(clockText(_at), style: text.bodyLarge),
        ),
      ),
    );

    return PopScope(
      canPop: !_changed || state.saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _discard() && context.mounted) context.pop();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          title: Text(editing ? 'Change appointment' : 'Add appointment'),
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                      children: [
                        if (state.message != null) ...[
                          FormErrorCard(
                            message: state.message!,
                            requestId: state.requestId,
                          ),
                          const SizedBox(height: 16),
                        ],
                        _PlaceCard(
                          place: _place,
                          editing: editing,
                          error: _errors['place'] ?? state.placeError,
                          onChange: editing || state.saving
                              ? null
                              : _choosePlace,
                        ),
                        const SizedBox(height: 16),
                        if (stacked) ...[
                          date,
                          time,
                        ] else
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 3, child: date),
                              const SizedBox(width: 12),
                              Expanded(flex: 2, child: time),
                            ],
                          ),
                        LabeledField(
                          label: 'Doctor (optional)',
                          child: TextField(
                            key: const ValueKey('field-doctor'),
                            controller: _doctor,
                            enabled: !state.saving,
                            textCapitalization: TextCapitalization.words,
                            inputFormatters: [
                              LengthLimitingTextInputFormatter(
                                AppointmentRules.doctorMax,
                              ),
                            ],
                            onChanged: (_) => _check(),
                            decoration: InputDecoration(
                              errorText: _errors['doctor'],
                              hintText: 'e.g. Dr. Khoury',
                            ),
                          ),
                        ),
                        LabeledField(
                          label: 'Notes (optional)',
                          child: TextField(
                            key: const ValueKey('field-notes'),
                            controller: _notes,
                            enabled: !state.saving,
                            minLines: 3,
                            maxLines: 6,
                            maxLength: AppointmentRules.notesMax,
                            textCapitalization: TextCapitalization.sentences,
                            onChanged: (_) => _check(),
                            decoration: InputDecoration(
                              errorText: _errors['notes'],
                              hintText: 'e.g. Bring my scan history',
                            ),
                          ),
                        ),
                        _ReminderLine(
                          at: _at,
                          now: _now(),
                          remindersOn: remindersOn,
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        key: const ValueKey('save-appointment'),
                        onPressed: state.saving ? null : _save,
                        child: state.saving
                            ? const SizedBox.square(
                                dimension: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Colors.white,
                                ),
                              )
                            : const Text('Save appointment'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The place at the top of screen 34, with "Change" while adding ("Choose" when none yet).
class _PlaceCard extends StatelessWidget {
  const _PlaceCard({
    required this.place,
    required this.editing,
    required this.error,
    required this.onChange,
  });

  final AppointmentPlace? place;
  final bool editing;
  final String? error;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final place = this.place;
    // optional: the user's own doctor is often not on the map
    final subtitle = place != null
        ? [categoryLabel(place.category), ?place.address].join(' · ')
        : editing
        ? 'No place from the map'
        : 'Optional: the clinic, doctor or hospital on the map';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('appointment-place'),
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          decoration: BoxDecoration(
            color: Tone.teal.background,
            borderRadius: BorderRadius.circular(16),
            border: error == null
                ? null
                : Border.all(color: Theme.of(context).colorScheme.error),
          ),
          child: Row(
            children: [
              const IconCircle(Icons.local_hospital_rounded, tone: Tone.alert),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      place?.name ??
                          (editing ? 'No place chosen' : 'Choose the place'),
                      style: text.bodyLarge!.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: text.bodySmall!.copyWith(color: AppColors.ink),
                    ),
                  ],
                ),
              ),
              if (onChange != null)
                TextButton(
                  key: const ValueKey('change-place'),
                  onPressed: onChange,
                  child: Text(place == null ? 'Choose' : 'Change'),
                ),
            ],
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
            child: Text(
              error!,
              key: const ValueKey('place-error'),
              style: text.bodySmall!.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
      ],
    );
  }
}

/// When the server will remind (24 hours and 2 hours before; a reminder whose moment has passed
/// is skipped), or that the reminders are off. Nothing while unknown (offline).
class _ReminderLine extends StatelessWidget {
  const _ReminderLine({
    required this.at,
    required this.now,
    required this.remindersOn,
  });

  final DateTime at;
  final DateTime now;
  final bool? remindersOn;

  @override
  Widget build(BuildContext context) {
    final on = remindersOn;
    if (on == null) return const SizedBox.shrink();
    final left = at.difference(now);
    final message = !on
        ? 'Appointment reminders are off. You can turn them on in Profile, Reminders.'
        : left > const Duration(hours: 24)
        ? "We'll remind you 24 hours and 2 hours before."
        : left > const Duration(hours: 2)
        ? "We'll remind you 2 hours before."
        : 'This is less than 2 hours away, so no reminder will be sent.';
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Icon(
              on
                  ? Icons.notifications_none_rounded
                  : Icons.notifications_off_outlined,
              size: 20,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              key: const ValueKey('reminder-line'),
              style: text.bodyMedium!.copyWith(color: AppColors.muted),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Change" / "Choose" on screen 34: the map's search, clinics, doctors and hospitals only.
Future<FoundPlace?> showClinicSearch(BuildContext context) =>
    showModalBottomSheet<FoundPlace>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (context) => const _ClinicSearch(),
    );

class _ClinicSearch extends ConsumerWidget {
  const _ClinicSearch();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(clinicSearchProvider);
    final search = ref.read(clinicSearchProvider.notifier);
    final text = Theme.of(context).textTheme;
    final failure = state.failure;
    return Padding(
      // above the keyboard
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.75,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text('Where did you book?', style: text.titleLarge),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('clinic-search'),
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: (value) =>
                        search.typed(value, filters: {PlaceFilter.clinics}),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search_rounded),
                      hintText: 'Clinic, doctor or hospital',
                    ),
                  ),
                ],
              ),
            ),
            if (state.loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                children: [
                  if (!state.longEnough)
                    _Hint('Type at least 2 letters of its name.')
                  else if (failure != null)
                    _Hint(
                      failure.isConnectionProblem && !failure.isServerOffline
                          ? 'No connection. Check your internet and try again.'
                          : failure.message,
                    )
                  else if (!state.loading && state.results.isEmpty)
                    _Hint(
                      'No clinic, doctor or hospital found for "${state.query}". '
                      'Places come from OpenStreetMap.',
                    ),
                  for (final place in state.results)
                    ListTile(
                      key: ValueKey('clinic-${place.id}'),
                      leading: const IconCircle(
                        Icons.local_hospital_rounded,
                        tone: Tone.alert,
                      ),
                      title: Text(place.name),
                      subtitle: Text(categoryLabel(place.category)),
                      onTap: () => Navigator.of(context).pop(place),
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

class _Hint extends StatelessWidget {
  const _Hint(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: Text(
      message,
      key: const ValueKey('clinic-search-hint'),
      style: Theme.of(context).textTheme.bodyMedium!
          .copyWith(color: AppColors.muted),
    ),
  );
}
