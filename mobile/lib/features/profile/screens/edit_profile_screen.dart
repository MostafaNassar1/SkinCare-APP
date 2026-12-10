import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/date_text.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_tag.dart';
import '../../../core/widgets/tone.dart';
import '../../auth/screens/auth_widgets.dart';
import '../controllers/profile_controllers.dart';
import '../data/profile_repository.dart';
import 'profile_widgets.dart';

/// Screen 15: edit profile. Only the changed fields are sent; the time zone follows the phone
/// (shown, not editable).
class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key, required this.profile});

  final Profile profile;

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  late final _name = TextEditingController(text: widget.profile.fullName);
  late final _phone = TextEditingController(
    text: widget.profile.phoneNumber ?? '',
  );
  late final _notes = TextEditingController(
    text: widget.profile.skinNotes ?? '',
  );
  late DateTime? _birth = widget.profile.dateOfBirth;
  late String? _gender = widget.profile.gender;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    super.dispose();
  }

  ProfileInput get _input => ProfileInput(
    fullName: _name.text,
    phone: _phone.text,
    dateOfBirth: _birth,
    gender: _gender,
    skinNotes: _notes.text,
  );

  bool get _changed =>
      EditProfileController.changedFields(widget.profile, _input).isNotEmpty;

  EditProfileController get _form =>
      ref.read(editProfileControllerProvider.notifier);

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final saved = await _form.save(widget.profile, _input);
    if (saved == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    context.pop();
    if (!identical(saved, widget.profile)) {
      messenger.showSnackBar(const SnackBar(content: Text('Profile saved')));
    }
  }

  Future<void> _pickBirth() async {
    final today = ref.read(clockProvider)();
    final latest = DateTime(
      today.year - ProfileRules.minAge,
      today.month,
      today.day,
    );
    final picked = await showDatePicker(
      context: context,
      initialDate: _birth ?? DateTime(latest.year - 7),
      firstDate: DateTime(1900),
      lastDate: latest,
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      helpText: 'Date of birth',
    );
    if (picked != null) {
      setState(() => _birth = picked);
      _form.edited(ProfileField.dateOfBirth);
    }
  }

  /// Leaving with unsaved changes asks first.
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
    final state = ref.watch(editProfileControllerProvider);
    final errors = state.fieldErrors;
    final text = Theme.of(context).textTheme;

    InputDecoration box({String? error, String? hint, Widget? suffix}) =>
        InputDecoration(errorText: error, hintText: hint, suffixIcon: suffix);

    return PopScope(
      canPop: !_changed || state.busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _discard() && context.mounted) context.pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Edit profile'),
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
                label: 'Full name',
                child: TextField(
                  key: const ValueKey('field-full_name'),
                  controller: _name,
                  enabled: !state.busy,
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.name],
                  onChanged: (_) {
                    setState(() {});
                    _form.edited(ProfileField.fullName);
                  },
                  decoration: box(error: errors[ProfileField.fullName]),
                ),
              ),
              LabeledField(
                label: 'Phone (optional)',
                child: TextField(
                  key: const ValueKey('field-phone_number'),
                  controller: _phone,
                  enabled: !state.busy,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  onChanged: (_) {
                    setState(() {});
                    _form.edited(ProfileField.phone);
                  },
                  decoration: box(
                    error: errors[ProfileField.phone],
                    hint: 'e.g. +961 70 123 456',
                  ),
                ),
              ),
              LabeledField(
                label: 'Date of birth (optional)',
                child: InkWell(
                  key: const ValueKey('field-date_of_birth'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: state.busy ? null : _pickBirth,
                  child: InputDecorator(
                    isEmpty: _birth == null,
                    decoration: box(
                      error: errors[ProfileField.dateOfBirth],
                      hint: 'Choose a date',
                      suffix: _birth == null
                          ? const Icon(Icons.calendar_today_rounded)
                          : IconButton(
                              tooltip: 'Clear date of birth',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: state.busy
                                  ? null
                                  : () {
                                      setState(() => _birth = null);
                                      _form.edited(ProfileField.dateOfBirth);
                                    },
                            ),
                    ),
                    child: Text(
                      _birth == null ? '' : dayText(_birth!),
                      style: text.bodyLarge,
                    ),
                  ),
                ),
              ),
              LabeledField(
                label: 'Gender (optional)',
                child: DropdownButtonFormField<String?>(
                  key: const ValueKey('field-gender'),
                  initialValue: _gender,
                  isExpanded: true,
                  // the same text style as the other boxes (a dropdown uses a bolder one)
                  style: text.bodyLarge,
                  decoration: box(hint: 'Not set'),
                  items: [
                    DropdownMenuItem(
                      child: Text(
                        'Not set',
                        style: text.bodyLarge!.copyWith(color: AppColors.muted),
                      ),
                    ),
                    for (final MapEntry(:key, :value) in {
                      ...genderLabels,
                      // a code this version does not know stays selectable
                      if (_gender != null && !genderLabels.containsKey(_gender))
                        _gender!: genderLabel(_gender!),
                    }.entries)
                      DropdownMenuItem(value: key, child: Text(value)),
                  ],
                  onChanged: state.busy
                      ? null
                      : (value) => setState(() => _gender = value),
                ),
              ),
              LabeledField(
                label: 'Time zone',
                child: InputDecorator(
                  decoration: const InputDecoration(
                    helperText: 'Follows your phone. Reminders and the forecast use it.',
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.profile.timezone,
                          style: text.bodyLarge,
                        ),
                      ),
                      const AppTag('Automatic', tone: Tone.teal),
                    ],
                  ),
                ),
              ),
              LabeledField(
                label: 'Notes about my skin (optional)',
                child: TextField(
                  key: const ValueKey('field-skin_notes'),
                  controller: _notes,
                  enabled: !state.busy,
                  minLines: 3,
                  maxLines: 6,
                  maxLength: ProfileRules.skinNotesMaxLength,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (_) {
                    setState(() {});
                    _form.edited(ProfileField.skinNotes);
                  },
                  decoration: box(
                    error: errors[ProfileField.skinNotes],
                    hint: 'e.g. gets red after hot showers',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
