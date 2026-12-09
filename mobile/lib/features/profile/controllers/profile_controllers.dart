import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/care_signal.dart';
import '../../../core/device/device_location.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/providers.dart';
import '../../auth/controllers/auth_form.dart';
import '../../auth/data/google_account_picker.dart';
import '../data/profile_repository.dart';

/// The Profile tab (screen 14) and the screens it opens: edit profile (15), reminders and
/// forecast (16), delete account (18). "Add / change password" (17) reuses the account screens'
/// forgot → reset code flow; allergies and the quiz reuse the onboarding controllers.

/// The request id is shown only for server failures (5xx), where it helps find the log line.
String? _requestIdOf(ApiException failure) =>
    (failure.status ?? 0) >= 500 ? failure.requestId : null;

// ---------------------------------------------------------------- the Profile tab

class ProfileOverview {
  const ProfileOverview({
    this.profile,
    this.allergyNames = const [],
    this.reminders,
    this.loadError,
    this.busy = false,
    this.message,
    this.requestId,
  });

  /// null while loading (or when loading failed: [loadError]).
  final Profile? profile;
  final List<String> allergyNames;
  final Reminders? reminders;
  final ApiException? loadError;

  /// Saving the pregnancy answer.
  final bool busy;

  /// A failed save (shown as a snack bar).
  final String? message;
  final String? requestId;

  bool get loading => profile == null && loadError == null;

  ProfileOverview copyWith({
    Profile? profile,
    List<String>? allergyNames,
    Reminders? reminders,
    ApiException? loadError,
    bool clearLoadError = false,
    bool? busy,
    String? message,
    String? requestId,
    bool clearMessage = false,
  }) => ProfileOverview(
    profile: profile ?? this.profile,
    allergyNames: allergyNames ?? this.allergyNames,
    reminders: reminders ?? this.reminders,
    loadError: clearLoadError ? null : (loadError ?? this.loadError),
    busy: busy ?? this.busy,
    message: clearMessage ? null : (message ?? this.message),
    requestId: clearMessage ? null : (requestId ?? this.requestId),
  );
}

class ProfileController extends Notifier<ProfileOverview> {
  @override
  ProfileOverview build() {
    Future.microtask(load);
    return const ProfileOverview();
  }

  ProfileRepository get _repository => ref.read(profileRepositoryProvider);

  /// The profile, the allergy names and the reminder times, all three at once ("Try again"
  /// after a failure).
  Future<void> load() async {
    if (state.profile != null) return;
    state = state.copyWith(clearLoadError: true);
    await _fetch(keepOnFailure: false);
  }

  /// Read again after a screen changed something (quiz retaken, allergies saved...). Quiet:
  /// a failure keeps what is on screen.
  Future<void> refresh() => _fetch(keepOnFailure: true);

  Future<void> _fetch({required bool keepOnFailure}) async {
    // all at once; each failure is caught (an unawaited failed future would crash the test zone)
    final profileCall = _repository.profile();
    final allergiesCall = _repository.allergyNames();
    final remindersCall = _repository.reminders();
    try {
      final profile = await profileCall;
      final allergies = await allergiesCall;
      final reminders = await remindersCall;
      if (!ref.mounted) return;
      state = state.copyWith(
        profile: profile,
        allergyNames: allergies,
        reminders: reminders,
        clearLoadError: true,
      );
    } on ApiException catch (failure) {
      allergiesCall.ignore();
      remindersCall.ignore();
      if (ref.mounted && !(keepOnFailure && state.profile != null)) {
        state = state.copyWith(loadError: failure);
      }
    }
  }

  /// Another screen saved the profile: show the server's answer.
  void profileSaved(Profile profile) {
    if (state.profile != null) state = state.copyWith(profile: profile);
  }

  void remindersSaved(Reminders reminders) {
    if (state.reminders != null) state = state.copyWith(reminders: reminders);
  }

  void allergiesSaved(List<String> names) {
    if (state.profile != null) state = state.copyWith(allergyNames: names);
  }

  void messageShown() {
    if (state.message != null) state = state.copyWith(clearMessage: true);
  }

  /// "Pregnancy or breastfeeding": retinoids are then never suggested, and a saved routine with
  /// one is paused (backend routine_safety_service). true when saved.
  Future<bool> setPregnant(bool value) async {
    final profile = state.profile;
    if (profile == null || state.busy) return false;
    if (profile.pregnant == value) return true;
    state = state.copyWith(busy: true, clearMessage: true);
    // taken now: the screen may be closed when the answer comes, and the signal matters then too
    final care = ref.read(careChangedSignalProvider.notifier);
    try {
      final saved = await _repository.updateProfile({
        'is_pregnant_or_breastfeeding': value,
      });
      if (ref.mounted) state = state.copyWith(profile: saved, busy: false);
      // a declared pregnancy pauses unsafe products, a corrected one resumes them
      care.changed();
      return true;
    } on ApiException catch (failure) {
      if (ref.mounted) {
        state = state.copyWith(
          busy: false,
          message: failure.message,
          requestId: _requestIdOf(failure),
        );
      }
      return false;
    }
  }
}

/// Lives while the Profile tab (or a screen above it) is open; a new login starts afresh.
final profileControllerProvider =
    NotifierProvider.autoDispose<ProfileController, ProfileOverview>(
      ProfileController.new,
    );

// ---------------------------------------------------------------- edit profile

/// The edit form's fields, named as the backend names them (a server error lands under its box).
abstract final class ProfileField {
  static const fullName = 'full_name';
  static const phone = 'phone_number';
  static const dateOfBirth = 'date_of_birth';
  static const gender = 'gender';
  static const skinNotes = 'skin_notes';
}

/// What the edit form holds when Save is tapped.
class ProfileInput {
  const ProfileInput({
    required this.fullName,
    required this.phone,
    required this.dateOfBirth,
    required this.gender,
    required this.skinNotes,
  });

  final String fullName;
  final String phone;
  final DateTime? dateOfBirth;
  final String? gender;
  final String skinNotes;
}

/// The same rules as the backend (app/schemas/profile.py).
abstract final class ProfileRules {
  static const minAge = 13;
  static const skinNotesMaxLength = 1000;
  static final _phone = RegExp(r'^\+?[0-9][0-9 \-]{5,28}$');

  static const phoneMessage =
      'Please enter a phone number, e.g. +961 70 123 456.';
  static const futureBirth = 'Your date of birth cannot be in the future.';
  static const tooYoung =
      'You must be at least $minAge years old to use SkinCare.';
  static const tooOld = 'Please check your date of birth.';
  static const notesTooLong =
      'Please keep this under $skinNotesMaxLength characters.';

  static String? phone(String value) {
    final phone = value.trim();
    return phone.isEmpty || _phone.hasMatch(phone) ? null : phoneMessage;
  }

  static String? dateOfBirth(DateTime? birth, DateTime today) {
    if (birth == null) return null;
    final day = DateTime(today.year, today.month, today.day);
    if (birth.isAfter(day)) return futureBirth;
    if (birth.year < 1900) return tooOld;
    return ageOn(birth, day) < minAge ? tooYoung : null;
  }

  static int ageOn(DateTime birth, DateTime today) {
    final hadBirthday =
        today.month > birth.month ||
        (today.month == birth.month && today.day >= birth.day);
    return today.year - birth.year - (hadBirthday ? 0 : 1);
  }

  static String? skinNotes(String value) =>
      value.trim().length > skinNotesMaxLength ? notesTooLong : null;
}

class EditProfileController extends Notifier<AuthFormState> {
  @override
  AuthFormState build() => const AuthFormState();

  void edited(String field) {
    if (state.hasErrors) state = state.edited(field);
  }

  /// Sends ONLY what changed (an emptied optional field = cleared) and returns the saved
  /// profile; null when something must be fixed first. Nothing changed = no request.
  Future<Profile?> save(Profile original, ProfileInput input) async {
    if (state.busy) return null;
    final checked = AuthFormState.invalid({
      ProfileField.fullName: AuthRules.name(input.fullName),
      ProfileField.phone: ProfileRules.phone(input.phone),
      ProfileField.dateOfBirth: ProfileRules.dateOfBirth(
        input.dateOfBirth,
        ref.read(clockProvider)(),
      ),
      ProfileField.skinNotes: ProfileRules.skinNotes(input.skinNotes),
    });
    if (checked.hasErrors) {
      state = checked;
      return null;
    }

    final changes = changedFields(original, input);
    if (changes.isEmpty) return original;

    state = state.asBusy();
    try {
      final saved = await ref
          .read(profileRepositoryProvider)
          .updateProfile(changes);
      if (!ref.mounted) return saved;
      state = const AuthFormState();
      ref.read(profileControllerProvider.notifier).profileSaved(saved);
      return saved;
    } on ApiException catch (failure) {
      if (ref.mounted) state = _errorFor(failure);
      return null;
    }
  }

  /// {backend field: new value} for every field that differs; "" → null (cleared).
  static Map<String, Object?> changedFields(
    Profile original,
    ProfileInput input,
  ) {
    String? optional(String value) =>
        value.trim().isEmpty ? null : value.trim();
    final birth = input.dateOfBirth;
    final oldBirth = original.dateOfBirth;
    return {
      if (input.fullName.trim() != original.fullName)
        ProfileField.fullName: input.fullName.trim(),
      if (optional(input.phone) != original.phoneNumber)
        ProfileField.phone: optional(input.phone),
      if ((birth == null ? null : isoDate(birth)) !=
          (oldBirth == null ? null : isoDate(oldBirth)))
        ProfileField.dateOfBirth: birth == null ? null : isoDate(birth),
      if (input.gender != original.gender) ProfileField.gender: input.gender,
      if (optional(input.skinNotes) != original.skinNotes)
        ProfileField.skinNotes: optional(input.skinNotes),
    };
  }

  static AuthFormState _errorFor(ApiException failure) {
    if (failure.code != 'validation_error') {
      return AuthFormState(
        message: failure.message,
        requestId: _requestIdOf(failure),
      );
    }
    const wording = {
      ProfileField.fullName: AuthRules.nameMessage,
      ProfileField.phone: ProfileRules.phoneMessage,
      ProfileField.dateOfBirth: ProfileRules.tooOld,
      ProfileField.skinNotes: ProfileRules.notesTooLong,
    };
    final fields = <String, String>{};
    final details = failure.details;
    if (details is List) {
      for (final item in details) {
        if (item is! Map<String, dynamic>) continue;
        final field = item['field'];
        if (field is String && wording.containsKey(field)) {
          fields[field] = wording[field]!;
        }
      }
    }
    return fields.isEmpty
        ? const AuthFormState(
            message: 'Some fields are invalid. Please check them.',
          )
        : AuthFormState(fieldErrors: fields);
  }
}

final editProfileControllerProvider =
    NotifierProvider.autoDispose<EditProfileController, AuthFormState>(
      EditProfileController.new,
    );

// ---------------------------------------------------------------- reminders and forecast

class RemindersState {
  const RemindersState({
    this.reminders,
    this.location,
    this.loadError,
    this.message,
    this.requestId,
    this.locating = false,
    this.locationProblem,
    this.locationMessage,
  });

  /// null while loading (or when loading failed: [loadError]).
  final Reminders? reminders;
  final SavedLocation? location;
  final ApiException? loadError;

  /// A setting could not be saved (it went back to what it was).
  final String? message;
  final String? requestId;

  /// Asking the phone for its position / saving it.
  final bool locating;

  /// Why the last "Update" gave no position (the screen offers the right settings page).
  final LocationProblem? locationProblem;
  final String? locationMessage;

  bool get loading => reminders == null && loadError == null;

  RemindersState copyWith({
    Reminders? reminders,
    SavedLocation? location,
    ApiException? loadError,
    bool clearLoadError = false,
    String? message,
    String? requestId,
    bool clearMessage = false,
    bool? locating,
    LocationProblem? locationProblem,
    String? locationMessage,
    bool clearLocationMessage = false,
  }) => RemindersState(
    reminders: reminders ?? this.reminders,
    location: location ?? this.location,
    loadError: clearLoadError ? null : (loadError ?? this.loadError),
    message: clearMessage ? null : (message ?? this.message),
    requestId: clearMessage ? null : (requestId ?? this.requestId),
    locating: locating ?? this.locating,
    locationProblem: clearLocationMessage
        ? null
        : (locationProblem ?? this.locationProblem),
    locationMessage: clearLocationMessage
        ? null
        : (locationMessage ?? this.locationMessage),
  );
}

class RemindersController extends Notifier<RemindersState> {
  @override
  RemindersState build() {
    Future.microtask(load);
    return const RemindersState();
  }

  ProfileRepository get _repository => ref.read(profileRepositoryProvider);

  Future<void> load() async {
    if (state.reminders != null) return;
    state = state.copyWith(clearLoadError: true);
    final remindersCall = _repository.reminders();
    final locationCall = _repository.location();
    try {
      final reminders = await remindersCall;
      final location = await locationCall;
      if (ref.mounted) {
        state = state.copyWith(reminders: reminders, location: location);
      }
    } on ApiException catch (failure) {
      locationCall.ignore();
      if (ref.mounted) state = state.copyWith(loadError: failure);
    }
  }

  void messageShown() {
    if (state.message != null) state = state.copyWith(clearMessage: true);
  }

  Future<bool> setRoutine(bool on) => _change(
    {'enabled': on},
    (r) => r.copyWith(routine: on),
    (now, before) => now.copyWith(routine: before.routine),
  );

  Future<bool> setDailyForecast(bool on) => _change(
    {'daily_forecast': on},
    (r) => r.copyWith(dailyForecast: on),
    (now, before) => now.copyWith(dailyForecast: before.dailyForecast),
  );

  Future<bool> setAppointments(bool on) => _change(
    {'appointment_reminders': on},
    (r) => r.copyWith(appointments: on),
    (now, before) => now.copyWith(appointments: before.appointments),
  );

  static const morningMessage = 'Please choose a morning time before 12:00.';
  static const eveningMessage = 'Please choose an evening time from 12:00.';

  /// The morning reminder (before 12:00, as the server requires).
  Future<bool> setMorning(ClockTime time) {
    if (time.hour >= 12) return _refuse(morningMessage);
    return _change(
      {'morning_time': time.text},
      (r) => r.copyWith(morning: time),
      (now, before) => now.copyWith(morning: before.morning),
    );
  }

  /// The evening reminder (from 12:00).
  Future<bool> setEvening(ClockTime time) {
    if (time.hour < 12) return _refuse(eveningMessage);
    return _change(
      {'evening_time': time.text},
      (r) => r.copyWith(evening: time),
      (now, before) => now.copyWith(evening: before.evening),
    );
  }

  Future<bool> _refuse(String message) async {
    state = state.copyWith(message: message);
    return false;
  }

  /// Shown at once (a switch answers the finger), sent, and put back if the server refuses.
  ///
  /// A success keeps what is on screen instead of copying the server's answer: with two quick
  /// changes the answers may arrive in either order, and the older one would bring back a switch
  /// the user has moved since. Each request changes only its own setting, so the screen is right.
  Future<bool> _change(
    Map<String, Object?> body,
    Reminders Function(Reminders) apply,
    Reminders Function(Reminders now, Reminders before) undo,
  ) async {
    final before = state.reminders;
    if (before == null) return false;
    state = state.copyWith(reminders: apply(before), clearMessage: true);
    try {
      await _repository.updateReminders(body);
      if (ref.mounted) {
        ref
            .read(profileControllerProvider.notifier)
            .remindersSaved(state.reminders!);
      }
      return true;
    } on ApiException catch (failure) {
      if (ref.mounted) {
        // only THIS setting goes back: another one changed meanwhile stays
        state = state.copyWith(
          reminders: undo(state.reminders!, before),
          message: failure.message,
          requestId: _requestIdOf(failure),
        );
        ref
            .read(profileControllerProvider.notifier)
            .remindersSaved(state.reminders!);
      }
      return false;
    }
  }

  static const locationMessages = {
    LocationProblem.serviceOff: 'Location is turned off on this phone. Turn it on to get your local forecast.',
    LocationProblem.denied:
        'SkinCare needs your approximate location for the local weather. '
        'You can allow it when you try again.',
    LocationProblem.deniedForever: 'Location is not allowed for SkinCare. You can allow it in the phone settings.',
    LocationProblem.failed: "We couldn't find your location. Please try again.",
  };

  /// "Update": asks Android (approximate location only), then saves it (rounded to about 1 km by
  /// the server). true when saved.
  Future<bool> updateLocation() async {
    if (state.locating) return false;
    state = state.copyWith(locating: true, clearLocationMessage: true);
    final ({double latitude, double longitude}) position;
    try {
      position = await ref.read(deviceLocationProvider).current();
    } on LocationUnavailable catch (failure) {
      if (ref.mounted) {
        state = state.copyWith(
          locating: false,
          locationProblem: failure.problem,
          locationMessage: locationMessages[failure.problem],
        );
      }
      return false;
    }
    try {
      final saved = await _repository.saveLocation(
        position.latitude,
        position.longitude,
      );
      if (ref.mounted) state = state.copyWith(locating: false, location: saved);
      return true;
    } on ApiException catch (failure) {
      if (ref.mounted) {
        state = state.copyWith(
          locating: false,
          locationMessage: failure.message,
        );
      }
      return false;
    }
  }

  /// The settings page that fixes the last problem (location switch or the app's permission).
  Future<void> openLocationSettings() async {
    final problem = state.locationProblem;
    if (problem != null) {
      await ref.read(deviceLocationProvider).openSettings(problem);
    }
  }
}

final remindersControllerProvider =
    NotifierProvider.autoDispose<RemindersController, RemindersState>(
      RemindersController.new,
    );

// ---------------------------------------------------------------- delete account

class DeleteAccountController extends Notifier<AuthFormState> {
  @override
  AuthFormState build() => const AuthFormState();

  static const passwordMissing = 'Please enter your password.';
  static const wrongPassword = 'Incorrect password.';
  static const wrongGoogleAccount =
      'Please choose the Google account you use for SkinCare.';

  void edited(String field) {
    if (state.hasErrors) state = state.edited(field);
  }

  /// Accounts with a password confirm with it. true = deleted and signed out on this phone.
  Future<bool> withPassword(String password) async {
    if (state.busy) return false;
    if (password.isEmpty) {
      state = const AuthFormState(
        fieldErrors: {AuthField.password: passwordMissing},
      );
      return false;
    }
    return _delete(password: password);
  }

  /// Google-only accounts confirm by choosing their Google account again. Closing the sheet is
  /// not an error.
  Future<bool> withGoogle() async {
    if (state.busy) return false;
    state = state.asBusy();
    final String? idToken;
    try {
      idToken = await ref.read(googleAccountPickerProvider).pickIdToken();
    } on GooglePickerException catch (failure) {
      if (ref.mounted) state = AuthFormState(message: failure.message);
      return false;
    }
    if (idToken == null) {
      if (ref.mounted) state = const AuthFormState();
      return false;
    }
    return _delete(googleIdToken: idToken);
  }

  Future<bool> _delete({String? password, String? googleIdToken}) async {
    state = state.asBusy();
    try {
      await ref
          .read(profileRepositoryProvider)
          .deleteAccount(password: password, googleIdToken: googleIdToken);
    } on ApiException catch (failure) {
      if (!ref.mounted) return false;
      if (failure.code == 'reauthentication_failed') {
        state = password != null
            ? const AuthFormState(
                fieldErrors: {AuthField.password: wrongPassword},
              )
            : const AuthFormState(message: wrongGoogleAccount);
      } else {
        state = AuthFormState(
          message: failure.message,
          requestId: _requestIdOf(failure),
        );
      }
      return false;
    }
    // the account and its login tokens are gone on the server: only the phone forgets now
    // (no /auth/logout: there is nothing left to cancel). The router opens the welcome screen.
    final session = ref.read(sessionProvider);
    final google = ref.read(googleAccountPickerProvider);
    await session.signOutLocally();
    await google.signOut();
    return true;
  }
}

final deleteAccountControllerProvider =
    NotifierProvider.autoDispose<DeleteAccountController, AuthFormState>(
      DeleteAccountController.new,
    );
