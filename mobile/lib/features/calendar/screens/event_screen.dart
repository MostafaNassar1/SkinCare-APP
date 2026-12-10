import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/date_text.dart';
import '../../../core/providers.dart';
import '../../auth/screens/auth_widgets.dart';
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

  /// The form's own messages, shown after the first try to save.
  Map<String, String> _errors = const {};
  bool _tried = false;

  DateTime _defaultTime() {
    final day = widget.args.day ?? ref.read(clockProvider)();
    return DateTime(day.year, day.month, day.day, 9); // 09:00, as in the deck
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  EventDraft get _draft =>
      EventDraft(title: _title.text, at: _at, notes: _notes.text);

  bool get _changed {
    final before = _before;
    if (before == null) {
      return _title.text.trim().isNotEmpty || _notes.text.trim().isNotEmpty;
    }
    return _title.text.trim() != before.title ||
        _at != before.at ||
        _notes.text.trim() != (before.notes ?? '');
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
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_at),
      helpText: 'Time',
      // the app writes times on the 24-hour clock everywhere
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null) return;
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
