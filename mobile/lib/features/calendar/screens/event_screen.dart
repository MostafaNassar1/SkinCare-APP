import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/date_text.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/icon_circle.dart';
import '../../../core/widgets/time_sheet.dart';
import '../../../core/widgets/tone.dart';
import '../../auth/screens/auth_widgets.dart';
import '../../map/data/places_repository.dart';
import '../controllers/calendar_controllers.dart';
import '../data/calendar_repository.dart';

/// What screen 32 opens with: a new event on [day] (today when null), or [event] to edit.
class EventArgs {
  const EventArgs({this.day, this.event});

  final DateTime? day;
  final CalendarEvent? event;
}

/// Screen 32: a new personal event, or an existing one to change or delete. Title, date, time
/// and notes; the same limits as the server, checked before sending.
class EventScreen extends ConsumerStatefulWidget {
  const EventScreen({super.key, this.args = const EventArgs()});

  final EventArgs args;

  @override
  ConsumerState<EventScreen> createState() => _EventScreenState();
}

class _EventScreenState extends ConsumerState<EventScreen> {
  CalendarEvent? get _before => widget.args.event;

  late final _title = TextEditingController(text: _before?.title ?? '');
  late final _notes = TextEditingController(text: _before?.notes ?? '');
  late DateTime _at = _before?.at ?? _defaultTime();
  late EventPlace? _place = _before?.place;
  late bool _remind = _before?.remind ?? true;

  /// The form's own messages, shown after the first try to save.
  Map<String, String> _errors = const {};
  bool _tried = false;

  DateTime _defaultTime() {
    final day = widget.args.day ?? ref.read(clockProvider)();
    return DateTime(day.year, day.month, day.day, 9); // 9:00 AM, as in the deck
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  EventDraft get _draft => EventDraft(
    title: _title.text,
    at: _at,
    notes: _notes.text,
    place: _place,
    remind: _remind,
  );

  bool get _changed {
    final before = _before;
    if (before == null) {
      return _title.text.trim().isNotEmpty ||
          _notes.text.trim().isNotEmpty ||
          _place != null;
    }
    return _title.text.trim() != before.title ||
        _at != before.at ||
        _notes.text.trim() != (before.notes ?? '') ||
        _place?.id != before.place?.id ||
        _remind != before.remind;
  }

  Future<void> _pickPlace() async {
    final found = await showEventPlaceSearch(context);
    if (found == null || !mounted) return;
    setState(
      () => _place = EventPlace(
        id: found.id,
        name: found.name,
        category: found.category,
      ),
    );
  }

  EventEditorController get _editor => ref.read(eventEditorProvider.notifier);

  void _check() {
    if (_tried) {
      setState(() => _errors = eventErrors(_draft, ref.read(clockProvider)()));
    } else {
      setState(() {});
    }
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    _tried = true;
    final errors = eventErrors(_draft, ref.read(clockProvider)());
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;
    final result = await _editor.save(_before, _draft);
    if (!mounted) return;
    _finish(result, _before == null ? 'Event added' : 'Event saved');
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this event?'),
        content: const Text('It is removed from your calendar.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final result = await _editor.delete(_before!);
    if (!mounted) return;
    _finish(result, 'Event deleted');
  }

  void _finish(EventResult result, String done) {
    final messenger = ScaffoldMessenger.of(context);
    switch (result) {
      case EventResult.done:
        context.pop();
        messenger.showSnackBar(SnackBar(content: Text(done)));
      case EventResult.gone:
        context.pop();
        messenger.showSnackBar(
          const SnackBar(content: Text('This event was already deleted.')),
        );
      case EventResult.failed:
        break; // the screen shows why
    }
  }

  Future<void> _pickDate() async {
    final now = ref.read(clockProvider)();
    final first = EventRules.firstDay(now);
    final last = EventRules.lastDay(now);
    final initial = dateOnly(_at).isBefore(first)
        ? first
        : dateOnly(_at).isAfter(last)
        ? last
        : dateOnly(_at);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      helpText: 'Date',
    );
    if (picked == null) return;
    _at = DateTime(picked.year, picked.month, picked.day, _at.hour, _at.minute);
    _check();
  }

  Future<void> _pickTime() async {
    // our own tap-only sheet with AM / PM (the student's choice), not Android's round clock
    final picked = await showTimeSheet(
      context,
      initial: TimeOfDay.fromDateTime(_at),
    );
    if (picked == null || !mounted) return;
    _at = DateTime(_at.year, _at.month, _at.day, picked.hour, picked.minute);
    _check();
  }

  Future<bool> _discard() async {
    final leave = await showDialog<bool>(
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
    );
    return leave ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(eventEditorProvider);
    final text = Theme.of(context).textTheme;
    final editing = _before != null;
    // side by side as in the deck; one under the other when the text is large
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;

    final date = LabeledField(
      label: 'Date',
      child: InkWell(
        key: const ValueKey('field-date'),
        borderRadius: BorderRadius.circular(14),
        onTap: state.busy ? null : _pickDate,
        child: InputDecorator(
          decoration: InputDecoration(
            errorText: _errors['date'] ?? state.dateError,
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
        onTap: state.busy ? null : _pickTime,
        child: InputDecorator(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.schedule_rounded),
          ),
          child: Text(clockText(_at), style: text.bodyLarge),
        ),
      ),
    );

    return PopScope(
      canPop: !_changed || state.busy,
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
          title: Text(editing ? 'Edit event' : 'New event'),
          actions: [
            if (state.busy)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child: SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              )
            else
              TextButton(onPressed: _save, child: const Text('Save')),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                children: [
                  if (state.message != null) ...[
                    FormErrorCard(
                      message: state.message!,
                      requestId: state.requestId,
                    ),
                    const SizedBox(height: 16),
                  ],
                  LabeledField(
                    label: 'Title',
                    child: TextField(
                      key: const ValueKey('field-title'),
                      controller: _title,
                      enabled: !state.busy,
                      autofocus: !editing,
                      textCapitalization: TextCapitalization.sentences,
                      inputFormatters: [
                        LengthLimitingTextInputFormatter(EventRules.titleMax),
                      ],
                      onChanged: (_) => _check(),
                      decoration: InputDecoration(
                        errorText: _errors['title'],
                        hintText: 'e.g. Start the new sunscreen',
                      ),
                    ),
                  ),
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
                    label: 'Place (optional)',
                    child: _PlaceField(
                      place: _place,
                      error: state.placeError,
                      onChoose: state.busy ? null : _pickPlace,
                      onClear: state.busy
                          ? null
                          : () => setState(() => _place = null),
                    ),
                  ),
                  _RemindSwitch(
                    value: _remind,
                    at: _at,
                    now: ref.read(clockProvider)(),
                    onChanged: state.busy
                        ? null
                        : (on) => setState(() => _remind = on),
                  ),
                  const SizedBox(height: 8),
                  LabeledField(
                    label: 'Notes (optional)',
                    child: TextField(
                      key: const ValueKey('field-notes'),
                      controller: _notes,
                      enabled: !state.busy,
                      minLines: 3,
                      maxLines: 6,
                      maxLength: EventRules.notesMax,
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (_) => _check(),
                      decoration: InputDecoration(
                        errorText: _errors['notes'],
                        hintText: 'Anything to remember',
                      ),
                    ),
                  ),
                  if (editing) ...[
                    const SizedBox(height: 8),
                    Center(
                      child: TextButton.icon(
                        key: const ValueKey('delete-event'),
                        onPressed: state.busy ? null : _delete,
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('Delete event'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// The map's colours for a place (map_widgets is a screen of another feature, so not imported):
// pharmacies teal, clinics / doctors / hospitals red with a cross; the icon differs too.
IconData _placeIcon(String category) => category == 'pharmacy'
    ? Icons.local_pharmacy_rounded
    : Icons.local_hospital_rounded;

Tone _placeTone(String category) =>
    category == 'pharmacy' ? Tone.teal : Tone.alert;

/// The optional place of a personal event (any kind of the map: a pharmacy too), with
/// "Choose" / "Change" and "Remove".
class _PlaceField extends StatelessWidget {
  const _PlaceField({
    required this.place,
    required this.error,
    required this.onChoose,
    required this.onClear,
  });

  final EventPlace? place;
  final String? error;
  final VoidCallback? onChoose;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final place = this.place;
    final error = this.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('event-place'),
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          decoration: BoxDecoration(
            color: Tone.teal.background,
            borderRadius: BorderRadius.circular(16),
            border: error == null
                ? null
                : Border.all(color: Theme.of(context).colorScheme.error),
          ),
          child: Row(
            children: [
              IconCircle(
                place == null
                    ? Icons.place_outlined
                    : _placeIcon(place.category),
                tone: place == null ? Tone.teal : _placeTone(place.category),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      place?.name ?? 'No place',
                      style: text.bodyLarge!.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      place == null
                          ? 'A pharmacy, clinic or hospital on the map'
                          : categoryLabel(place.category),
                      style: text.bodySmall!.copyWith(color: AppColors.ink),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  TextButton(
                    key: const ValueKey('choose-event-place'),
                    onPressed: onChoose,
                    child: Text(place == null ? 'Choose' : 'Change'),
                  ),
                  if (place != null)
                    TextButton(
                      key: const ValueKey('remove-event-place'),
                      onPressed: onClear,
                      child: const Text('Remove'),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
            child: Text(
              error,
              key: const ValueKey('event-place-error'),
              style: text.bodySmall!.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          ),
      ],
    );
  }
}

/// "Remind me 2 hours before" (the server sends it, as for appointments), with a truthful line
/// when the event is too close for a reminder.
class _RemindSwitch extends StatelessWidget {
  const _RemindSwitch({
    required this.value,
    required this.at,
    required this.now,
    required this.onChanged,
  });

  final bool value;
  final DateTime at;
  final DateTime now;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final tooClose = at.difference(now) <= const Duration(hours: 2);
    return SwitchListTile(
      key: const ValueKey('event-remind'),
      contentPadding: EdgeInsets.zero,
      value: value,
      onChanged: onChanged,
      title: const Text('Remind me 2 hours before'),
      subtitle: value && tooClose
          ? const Text(
              'This is less than 2 hours away, so no reminder will be sent.',
              key: ValueKey('event-remind-line'),
            )
          : null,
    );
  }
}

/// "Choose" / "Change" on screen 32: the map's search, every kind of place.
Future<FoundPlace?> showEventPlaceSearch(BuildContext context) =>
    showModalBottomSheet<FoundPlace>(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (context) => const _EventPlaceSearch(),
    );

class _EventPlaceSearch extends ConsumerWidget {
  const _EventPlaceSearch();

  static const _all = {PlaceFilter.clinics, PlaceFilter.pharmacies};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(eventPlaceSearchProvider);
    final search = ref.read(eventPlaceSearchProvider.notifier);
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
                    child: Text('Where is it?', style: text.titleLarge),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('event-place-search'),
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: (value) => search.typed(value, filters: _all),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search_rounded),
                      hintText: 'Pharmacy, clinic or hospital',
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
                    const _Hint('Type at least 2 letters of its name.')
                  else if (failure != null)
                    _Hint(
                      failure.isConnectionProblem && !failure.isServerOffline
                          ? 'No connection. Check your internet and try again.'
                          : failure.message,
                    )
                  else if (!state.loading && state.results.isEmpty)
                    _Hint(
                      'No place found for "${state.query}". '
                      'Places come from OpenStreetMap.',
                    ),
                  for (final place in state.results)
                    ListTile(
                      key: ValueKey('event-place-${place.id}'),
                      leading: IconCircle(
                        _placeIcon(place.category),
                        tone: _placeTone(place.category),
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
      key: const ValueKey('event-place-hint'),
      style: Theme.of(context).textTheme.bodyMedium!
          .copyWith(color: AppColors.muted),
    ),
  );
}
