import 'package:skincare/features/auth/data/google_account_picker.dart';

/// Stands in for Google's account sheet: [next] decides what the "user" does.
class FakeGooglePicker implements GoogleAccountPicker {
  /// A token string = an account was chosen; null = the sheet was closed; a
  /// GooglePickerException = Google sign-in cannot work.
  Object? next = 'google-id-token';
  int picks = 0;
  int signOuts = 0;

  @override
  Future<String?> pickIdToken() async {
    picks += 1;
    final answer = next;
    if (answer is GooglePickerException) throw answer;
    return answer as String?;
  }

  @override
  Future<void> signOut() async => signOuts += 1;
}
