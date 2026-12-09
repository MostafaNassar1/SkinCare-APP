import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/care_signal.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/router/app_router.dart';
import '../data/onboarding_repository.dart';

/// The first-time setup: skin quiz (one question per screen) → "Your skin profile" → allergies →
/// into the app. The answers are saved by the quiz; [OnboardingFinisher] opens the app at the end.

/// The request id is shown only for server failures (5xx), where it helps find the log line.
String? _requestIdOf(ApiException failure) =>
    (failure.status ?? 0) >= 500 ? failure.requestId : null;

// ---------------------------------------------------------------- skin quiz

class QuizState {
  const QuizState({
    this.quiz,
    this.loadError,
    this.index = 0,
    this.answers = const {},
    this.busy = false,
    this.message,
    this.requestId,
    this.result,
  });

  /// null while loading (or when loading failed: [loadError]).
  final SkinQuiz? quiz;
  final ApiException? loadError;

  /// The question on screen (0-based).
  final int index;

  /// {question id: option id}.
  final Map<String, String> answers;

  /// Sending the answers.
  final bool busy;

  /// Shown above the button (a failed send, or questions updated meanwhile).
  final String? message;
  final String? requestId;

  /// Set once the answers are saved: show "Your skin profile".
  final SkinResult? result;

  bool get loading => quiz == null && loadError == null;
  int get count => quiz?.questions.length ?? 0;
  QuizQuestion? get question =>
      quiz == null || index >= count ? null : quiz!.questions[index];
  String? get chosen => question == null ? null : answers[question!.id];
  bool get isLast => index == count - 1;

  /// Every question answered: the answers can be sent.
  bool get complete =>
      quiz != null &&
      quiz!.questions.every(
        (q) => answers[q.id] != null && q.hasOption(answers[q.id]!),
      );

  QuizState copyWith({
    SkinQuiz? quiz,
    ApiException? loadError,
    bool clearLoadError = false,
    int? index,
    Map<String, String>? answers,
    bool? busy,
    String? message,
    String? requestId,
    bool clearMessage = false,
    SkinResult? result,
  }) => QuizState(
    quiz: quiz ?? this.quiz,
    loadError: clearLoadError ? null : (loadError ?? this.loadError),
    index: index ?? this.index,
    answers: answers ?? this.answers,
    busy: busy ?? this.busy,
    message: clearMessage ? null : (message ?? this.message),
    requestId: clearMessage ? null : (requestId ?? this.requestId),
    result: result ?? this.result,
  );
}

class SkinQuizController extends Notifier<QuizState> {
  @override
  QuizState build() {
    Future.microtask(load);
    return const QuizState();
  }

  OnboardingRepository get _repository =>
      ref.read(onboardingRepositoryProvider);

  /// Loads the questions (again after a failure: "Try again").
  Future<void> load() async {
    if (state.quiz != null) return;
    state = state.copyWith(clearLoadError: true);
    try {
      final quiz = await _repository.quiz();
      if (ref.mounted) state = state.copyWith(quiz: quiz);
    } on ApiException catch (failure) {
      if (ref.mounted) state = state.copyWith(loadError: failure);
    }
  }

  /// The answer to the question on screen (it can be changed until the answers are sent).
  void choose(String optionId) {
    final question = state.question;
    if (question == null || state.busy || !question.hasOption(optionId)) return;
    state = state.copyWith(
      answers: {...state.answers, question.id: optionId},
      clearMessage: true,
    );
  }

  /// To the next question; false when the question on screen has no answer or is the last.
  bool next() {
    if (state.chosen == null || state.isLast || state.busy) return false;
    state = state.copyWith(index: state.index + 1);
    return true;
  }

  /// To the previous question (answers kept); false on the first one.
  bool back() {
    if (state.index == 0 || state.busy) return false;
    state = state.copyWith(index: state.index - 1, clearMessage: true);
    return true;
  }

  /// Sends every answer; true when saved ([QuizState.result] is then set).
  Future<bool> submit() async {
    if (state.busy || !state.complete) return false;
    state = state.copyWith(busy: true, clearMessage: true);
    // taken now: the screen may be closed when the answer comes, and the signal matters then too
    final care = ref.read(careChangedSignalProvider.notifier);
    try {
      final result = await _repository.submitQuiz(state.answers);
      // new answers can bring a referral or pause unsafe products (or end them)
      care.changed();
      if (!ref.mounted) return false;
      state = state.copyWith(busy: false, result: result);
      return true;
    } on ApiException catch (failure) {
      if (!ref.mounted) return false;
      if (failure.code == 'validation_error') {
        // the questions changed on the server while the quiz was open (or an answer is no
        // longer offered): load them again, keep what still fits, ask only what is missing
        await _questionsChanged();
      } else {
        state = state.copyWith(
          busy: false,
          message: failure.message,
          requestId: _requestIdOf(failure),
        );
      }
      return false;
    }
  }

  static const questionsUpdated =
      'Some questions were updated. Please answer them to see your result.';

  Future<void> _questionsChanged() async {
    try {
      final quiz = await _repository.quiz();
      if (!ref.mounted) return;
      final kept = <String, String>{
        for (final q in quiz.questions)
          if (state.answers[q.id] != null && q.hasOption(state.answers[q.id]!))
            q.id: state.answers[q.id]!,
      };
      final firstMissing = quiz.questions.indexWhere(
        (q) => !kept.containsKey(q.id),
      );
      state = QuizState(
        quiz: quiz,
        answers: kept,
        index: firstMissing == -1 ? quiz.questions.length - 1 : firstMissing,
        message: questionsUpdated,
      );
    } on ApiException catch (failure) {
      if (ref.mounted) {
        state = state.copyWith(
          busy: false,
          message: failure.message,
          requestId: _requestIdOf(failure),
        );
      }
    }
  }
}

/// Kept while onboarding is open (its screens share the answers and the result).
final skinQuizControllerProvider =
    NotifierProvider.autoDispose<SkinQuizController, QuizState>(
      SkinQuizController.new,
    );

// ---------------------------------------------------------------- allergies

/// The server's limit for the free-text allergies.
const allergyNotesMaxLength = 1000;

class AllergiesState {
  const AllergiesState({
    this.ingredients,
    this.loadError,
    this.selected = const {},
    this.notes = '',
    this.busy = false,
    this.message,
    this.requestId,
  });

  /// null while loading (or when loading failed: [loadError]).
  final List<Ingredient>? ingredients;
  final ApiException? loadError;
  final Set<int> selected;
  final String notes;
  final bool busy;
  final String? message;
  final String? requestId;

  bool get loading => ingredients == null && loadError == null;

  /// Common causes of product allergies (Fragrance...), shown first, by name.
  List<Ingredient> get allergens => _sorted(true);

  /// Skincare actives (Retinol...), by name.
  List<Ingredient> get actives => _sorted(false);

  List<Ingredient> _sorted(bool allergen) =>
      [...?ingredients?.where((i) => i.isAllergen == allergen)]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  AllergiesState copyWith({
    List<Ingredient>? ingredients,
    ApiException? loadError,
    bool clearLoadError = false,
    Set<int>? selected,
    String? notes,
    bool? busy,
    String? message,
    String? requestId,
    bool clearMessage = false,
  }) => AllergiesState(
    ingredients: ingredients ?? this.ingredients,
    loadError: clearLoadError ? null : (loadError ?? this.loadError),
    selected: selected ?? this.selected,
    notes: notes ?? this.notes,
    busy: busy ?? this.busy,
    message: clearMessage ? null : (message ?? this.message),
    requestId: clearMessage ? null : (requestId ?? this.requestId),
  );
}

class AllergiesController extends Notifier<AllergiesState> {
  @override
  AllergiesState build() {
    Future.microtask(load);
    return const AllergiesState();
  }

  OnboardingRepository get _repository =>
      ref.read(onboardingRepositoryProvider);

  /// The ingredient list + what the user already declared (a retaken quiz shows them ticked).
  Future<void> load() async {
    if (state.ingredients != null) return;
    state = state.copyWith(clearLoadError: true);
    // both at once; each failure is caught (an unawaited failed future would crash the test zone)
    final ingredientsCall = _repository.ingredients();
    final savedCall = _repository.allergies();
    try {
      final ingredients = await ingredientsCall;
      final saved = await savedCall;
      if (!ref.mounted) return;
      state = state.copyWith(
        ingredients: ingredients,
        selected: saved.ingredientIds,
        notes: saved.notes ?? '',
      );
    } on ApiException catch (failure) {
      savedCall.ignore();
      if (ref.mounted) state = state.copyWith(loadError: failure);
    }
  }

  void toggle(int ingredientId) {
    if (state.busy) return;
    final selected = {...state.selected};
    if (!selected.remove(ingredientId)) selected.add(ingredientId);
    state = state.copyWith(selected: selected, clearMessage: true);
  }

  void setNotes(String notes) {
    if (state.busy) return;
    state = state.copyWith(notes: notes, clearMessage: true);
  }

  static const notesTooLong =
      'Please keep this under $allergyNotesMaxLength characters.';

  /// Saves the whole list at once; true when saved (nothing ticked is a valid answer).
  Future<bool> save() async {
    if (state.busy || state.ingredients == null) return false;
    final notes = state.notes.trim();
    if (notes.length > allergyNotesMaxLength) {
      state = state.copyWith(message: notesTooLong);
      return false;
    }
    state = state.copyWith(busy: true, clearMessage: true);
    final care = ref.read(careChangedSignalProvider.notifier); // as in submit()
    try {
      await _repository.saveAllergies(
        state.selected,
        notes.isEmpty ? null : notes,
      );
      // a new allergy pauses the products that contain it, a removed one resumes them
      care.changed();
      if (ref.mounted) state = state.copyWith(busy: false);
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

final allergiesControllerProvider =
    NotifierProvider.autoDispose<AllergiesController, AllergiesState>(
      AllergiesController.new,
    );

// ---------------------------------------------------------------- the end

/// The last onboarding screen: opens the app (the router leaves the onboarding screens).
class OnboardingFinisher {
  OnboardingFinisher(this._ref);

  final Ref _ref;

  void finish() => _ref.read(profileGateProvider).quizCompleted();
}

final onboardingFinisherProvider = Provider<OnboardingFinisher>(
  OnboardingFinisher.new,
);
