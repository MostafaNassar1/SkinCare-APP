// Whole-app journeys (Phase 4 Step 9.1, daily care added in Phase 5 Step 8.1): the real app, screen
// by screen as a user taps it, on a PretendServer that remembers what was saved. Each journey
// crosses several features (accounts, onboarding, profile, push, routine, Today, safety, calendar,
// appointments), which the feature tests check one at a time.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skincare/app.dart';
import 'package:skincare/core/device/device_location.dart';
import 'package:skincare/core/device/device_time_zone.dart';
import 'package:skincare/core/providers.dart';
import 'package:skincare/core/push/push_messaging.dart';
import 'package:skincare/features/appointments/screens/appointments_screen.dart';
import 'package:skincare/features/auth/data/google_account_picker.dart';
import 'package:skincare/features/calendar/screens/calendar_screen.dart';
import 'package:skincare/features/notifications/screens/notifications_screen.dart';
import 'package:skincare/features/onboarding/screens/onboarding_screens.dart';
import 'package:skincare/features/routine/screens/routine_screens.dart';
import 'package:skincare/features/safety/screens/safety_screens.dart';
import 'package:skincare/features/shell/today_tab.dart';
import 'package:skincare/features/start/start_screens.dart';
import 'package:skincare/features/today/screens/today_screen.dart';

import '../support/fake_device.dart';
import '../support/fake_google.dart';
import '../support/safety_answers.dart' show noOtherProductNote;
import 'pretend_server.dart';

Finder field(String label) => find.byKey(ValueKey('field-$label'));
final codeField = find.byKey(const ValueKey('code-field'));

/// Starts the app on [phone] (its saved login and Firebase side stay between starts).
Future<void> startApp(
  WidgetTester tester,
  PretendServer server,
  Phone phone, {
  FakeGooglePicker? google,
}) async {
  phone.appOpen = true;
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(), // a new start: nothing kept in memory
      overrides: [
        tokenStoreProvider.overrideWithValue(phone.store),
        httpAdapterProvider.overrideWithValue(server.backend),
        googleAccountPickerProvider.overrideWithValue(
          google ?? FakeGooglePicker(),
        ),
        pushMessagingProvider.overrideWithValue(phone.push),
        deviceTimeZoneProvider.overrideWithValue(FakeTimeZone('Asia/Beirut')),
        deviceLocationProvider.overrideWithValue(FakeLocation()),
      ],
      child: const SkinCareApp(),
    ),
  );
  await tester.pumpAndSettle();
}

/// The app is closed (Android ended it): only the phone's storage and Firebase remain.
Future<void> closeApp(WidgetTester tester, Phone phone) async {
  phone.appOpen = false;
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
}

Future<void> tapText(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> signUp(
  WidgetTester tester,
  PretendServer server, {
  required String name,
  required String email,
  String password = 'a long password',
}) async {
  await tapText(tester, 'Sign up with email');
  await tester.enterText(field('Full name'), name);
  await tester.enterText(field('Email'), email);
  await tester.enterText(field('Password'), password);
  await tapText(tester, 'Create account');
  expect(find.text('Check your inbox'), findsOneWidget);
  await tester.enterText(codeField, server.codeFor(email)); // read in the email
  await tester.pumpAndSettle();
}

Future<void> logIn(
  WidgetTester tester, {
  required String email,
  String password = 'a long password',
}) async {
  await tapText(tester, 'Log in');
  await tester.enterText(field('Email'), email);
  await tester.enterText(field('Password'), password);
  await tapText(tester, 'Log in');
}

/// Quiz (oily answers) → result → allergies ([allergies] ticked) → forecast screen → Today.
Future<void> onboard(
  WidgetTester tester, {
  List<String> allergies = const [],
}) async {
  expect(find.byType(SkinQuizScreen), findsOneWidget);
  await tapText(tester, 'Shiny all over');
  await tapText(tester, 'Next');
  await tapText(tester, 'Sometimes burns');
  await tapText(tester, 'See my result');
  expect(find.text('Oily'), findsOneWidget);
  await tapText(tester, 'Continue');
  expect(find.byType(AllergiesScreen), findsOneWidget);
  for (final name in allergies) {
    await tapText(tester, name);
  }
  await tapText(tester, 'Save');
  expect(find.text('Your daily skin forecast'), findsOneWidget);
  await tapText(tester, 'Continue');
  expectToday();
}

void expectToday() {
  expect(find.byType(TodayTab), findsOneWidget);
  expect(find.byType(SkinQuizScreen), findsNothing);
}

void expectWelcome() => expect(find.text('Sign up with email'), findsOneWidget);

/// An account that already finished onboarding (made on another phone).
void existingAccount(PretendServer server, String email) {
  server.accounts[email] = Account(
    id: 900 + server.accounts.length,
    email: email,
    name: 'Rami',
    password: 'a long password',
    verified: true,
  )..quizVersion = server.quizVersion;
}

/// Today → recommendations → every step with its Top pick ([picks] = product to tap per step
/// number, 1-based) → review → saved → back on Today.
Future<void> buildRoutine(
  WidgetTester tester, {
  int steps = 4,
  Map<int, String> picks = const {},
}) async {
  expect(find.text('Get your routine'), findsOneWidget);
  await tapText(tester, 'See my recommendations');
  expect(find.byType(SkinTodayScreen), findsOneWidget);
  await tapText(tester, 'Build my routine');
  for (var i = 1; i <= steps; i++) {
    final pick = picks[i];
    if (pick != null) await tapText(tester, pick);
    await tapText(tester, 'Choose · $i of $steps');
  }
  expect(find.byType(ReviewRoutineScreen), findsOneWidget);
  await tapText(tester, 'Save my routine');
  expect(find.byType(RoutineReadyScreen), findsOneWidget);
  await tapText(tester, 'Start today');
  expect(find.byType(TodayScreen), findsOneWidget);
}

Finder stepRow(int id) => find.byKey(ValueKey('step-$id'));

/// Scrolls Today to the step and ticks it (the tick shows once the server answered).
Future<void> tick(WidgetTester tester, int id) async {
  await tester.scrollUntilVisible(
    stepRow(id),
    300,
    scrollable: find
        .descendant(
          of: find.byType(TodayScreen),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  await tester.tap(stepRow(id));
  await tester.pumpAndSettle();
}

Future<void> resumeApp(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    '1. new email user: sign-up, code, quiz, allergies, notifications, still in after a restart',
    (tester) async {
      final server = PretendServer();
      final phone = Phone('phone-1')..push.allowed = false;
      phone.push.askAnswer = true;
      await startApp(tester, server, phone);
      expectWelcome();

      await signUp(
        tester,
        server,
        name: 'Lea Haddad',
        email: 'lea@example.com',
      );
      await onboard(tester, allergies: ['Fragrance']);

      final lea = server.account('lea@example.com');
      expect(lea.verified, isTrue);
      expect(lea.quizVersion, 3);
      expect(lea.allergyIds, {2});
      expect(lea.timezone, 'Asia/Beirut', reason: "the phone's zone was sent");
      expect(
        server.devices,
        isEmpty,
        reason: 'never registered before allowed',
      );

      // Today: the card, Android's question, then the phone is registered
      expect(find.text('Turn on notifications'), findsOneWidget);
      await tapText(tester, 'Turn on');
      expect(phone.push.asks, 1);
      expect(server.devices[phone.push.address], lea);
      expect(find.text('Turn on notifications'), findsNothing);

      // a reminder arrives while the app is open: the bell counts it
      expect(server.notify('lea@example.com', [phone]), 1);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Notifications, 1 unread'), findsOneWidget);

      // closed and started again: straight to Today, same account, nothing asked again
      await closeApp(tester, phone);
      await startApp(tester, server, phone);
      expectToday();
      expect(find.byTooltip('Notifications, 1 unread'), findsOneWidget);
      expect(phone.push.asks, 1);
    },
  );

  testWidgets(
    '2. Google: a new account goes through onboarding; next time straight in, no password',
    (tester) async {
      final server = PretendServer();
      final phone = Phone('phone-1');
      final google = FakeGooglePicker()..next = 'google|nour@gmail.com|Nour';
      await startApp(tester, server, phone, google: google);

      await tapText(tester, 'Continue with Google');
      await onboard(tester);
      final nour = server.account('nour@gmail.com');
      expect(nour.provider, 'google');
      expect(server.devices[phone.push.address], nour);

      // the profile offers to ADD a password (Google-only account)
      await tapText(tester, 'Profile');
      expect(find.text('Nour'), findsWidgets);
      expect(find.text('Add a password'), findsOneWidget);

      await tapText(tester, 'Log out');
      expectWelcome();
      expect(google.signOuts, 1, reason: 'the sheet asks again next time');

      await tapText(tester, 'Continue with Google');
      expectToday(); // same account, quiz already done
      expect(server.accounts, hasLength(1));
    },
  );

  testWidgets(
    '3. the quiz changed on the server: a returning user retakes it, the saved allergies stay',
    (tester) async {
      final server = PretendServer();
      existingAccount(server, 'rami@example.com');
      server.account('rami@example.com').allergyIds = {5};
      server.quizVersion = 4;
      final phone = Phone('phone-1');
      await startApp(tester, server, phone);

      await logIn(tester, email: 'rami@example.com');
      expect(find.byType(SkinQuizScreen), findsOneWidget);
      await tapText(tester, 'Shiny all over');
      await tapText(tester, 'Next');
      await tapText(tester, 'Sometimes burns');
      await tapText(tester, 'See my result');
      await tapText(tester, 'Continue');
      // the list saved before is ticked already; saving keeps it
      await tapText(tester, 'Save');
      await tapText(tester, 'Continue');

      expectToday();
      expect(server.account('rami@example.com').quizVersion, 4);
      expect(server.account('rami@example.com').allergyIds, {5});
    },
  );

  testWidgets(
    '4. a password reset on another phone logs this one out, and its pushes stop',
    (tester) async {
      final server = PretendServer();
      existingAccount(server, 'rami@example.com');
      final phoneA = Phone('phone-A');
      final phoneB = Phone('phone-B');

      await startApp(tester, server, phoneA);
      await logIn(tester, email: 'rami@example.com');
      expectToday();
      await closeApp(tester, phoneA);
      expect(server.devices.keys, [phoneA.push.address]);

      // on phone B: "Forgot password?" → code → new password
      await startApp(tester, server, phoneB);
      await tapText(tester, 'Log in');
      await tester.enterText(field('Email'), 'rami@example.com');
      await tapText(tester, 'Forgot password?');
      await tapText(tester, 'Send code');
      await tapText(tester, 'Enter the code');
      await tester.enterText(codeField, server.codeFor('rami@example.com'));
      await tester.enterText(field('New password'), 'a brand new password');
      await tapText(tester, 'Save and log in');
      expectToday();
      await closeApp(tester, phoneB);

      // phone A, 15 minutes later: its login no longer works → welcome, address deleted
      server.expireAccessTokens();
      await startApp(tester, server, phoneA);
      expectWelcome();
      expect(phoneA.push.forgets, greaterThanOrEqualTo(1));
      expect(phoneA.store.token, isNull, reason: 'the old login is gone');

      // the next reminder reaches phone B only; phone A's row is removed by the server
      expect(server.notify('rami@example.com', [phoneA, phoneB]), 1);
      expect(server.devices.keys, [phoneB.push.address]);
      expect(phoneA.delivered, isEmpty);

      // and the old password no longer works, the new one does
      await logIn(tester, email: 'rami@example.com');
      expect(find.text('Incorrect email or password.'), findsOneWidget);
    },
  );

  testWidgets(
    '5. no internet at start: the saved login still opens the app; back online, the bell catches up',
    (tester) async {
      final server = PretendServer();
      existingAccount(server, 'rami@example.com');
      final phone = Phone('phone-1');
      await startApp(tester, server, phone);
      await logIn(tester, email: 'rami@example.com');
      await closeApp(tester, phone);

      server.online = false;
      await startApp(tester, server, phone);
      expectToday();
      expect(phone.store.token, isNotNull, reason: 'offline never logs out');

      // a reminder reached the tray while offline; the user comes back to the app online
      server.online = true;
      phone.appOpen = false;
      server.notify('rami@example.com', [phone]);
      phone.appOpen = true;
      await resumeApp(tester);
      expect(find.byTooltip('Notifications, 1 unread'), findsOneWidget);
    },
  );

  testWidgets(
    '6. two accounts on one phone: pushes follow whoever is signed in',
    (tester) async {
      final server = PretendServer();
      existingAccount(server, 'rami@example.com');
      existingAccount(server, 'sara@example.com');
      final phone = Phone('phone-1');
      await startApp(tester, server, phone);

      await logIn(tester, email: 'rami@example.com');
      expect(server.devices[phone.push.address]?.email, 'rami@example.com');
      await tapText(tester, 'Profile');
      await tapText(tester, 'Log out');
      expectWelcome();

      // Rami's reminder after the logout: not shown, his phone row removed
      expect(server.notify('rami@example.com', [phone]), 0);
      expect(server.devices, isEmpty);

      // Sara logs in: Firebase makes a new address, she gets her own reminders only
      await logIn(tester, email: 'sara@example.com');
      expect(server.devices[phone.push.address]?.email, 'sara@example.com');
      expect(server.notify('rami@example.com', [phone]), 0);
      expect(server.notify('sara@example.com', [phone]), 1);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Notifications, 1 unread'), findsOneWidget);
    },
  );

  testWidgets(
    '7. a tapped reminder: it starts the closed app on Today, read, no number on the bell',
    (tester) async {
      final server = PretendServer();
      existingAccount(server, 'rami@example.com');
      final phone = Phone('phone-1');
      await startApp(tester, server, phone);
      await logIn(tester, email: 'rami@example.com');
      await closeApp(tester, phone);

      server.notify('rami@example.com', [phone]);
      phone.push.launchTap = phone.delivered.last; // tapped in the tray
      await startApp(tester, server, phone);

      // a routine reminder opens Today, where the steps are ticked (Phase 5 Step 7)
      expect(find.byType(NotificationsScreen), findsNothing);
      expectToday();
      // the tabs themselves, not a second copy pushed over them (Back would show the first)
      expect(find.byType(TodayTab, skipOffstage: false), findsOneWidget);
      expect(
        server.account('rami@example.com').inbox.single['is_read'],
        isTrue,
      );
      expect(find.byType(SplashScreen), findsNothing);
      expect(
        find.byTooltip('Notifications'),
        findsOneWidget,
        reason: 'no number',
      );
    },
  );

  testWidgets(
    '8. a first routine: the recommendations, every step, saved, all ticked; kept after a restart',
    (tester) async {
      final server = PretendServer();
      final phone = Phone('phone-1');
      await startApp(tester, server, phone);
      await signUp(
        tester,
        server,
        name: 'Lina Saad',
        email: 'lina@example.com',
      );
      await onboard(tester);

      // the calendar seen before there is a routine: no routine marks yet
      await tapText(tester, 'Calendar');
      expect(find.bySemanticsLabel(RegExp('^Routine')), findsNothing);
      await tapText(tester, 'Today');

      await buildRoutine(tester, picks: {1: 'Gentle Gel'});
      final care = server.account('lina@example.com').care;
      expect(
        [for (final s in care.routine!) '${s.timeOfDay} ${s.productName}'],
        [
          'morning Cetaphil Gentle Gel',
          'morning La Roche-Posay UV Fluid SPF 50',
          'evening CeraVe Foaming Cleanser',
          'evening La Roche-Posay Retinol B3 Serum',
        ],
        reason: 'what was chosen, nothing else',
      );
      expect(care.routine!.last.days, retinolDays(), reason: 'its own nights');
      expect(find.text('Get your routine'), findsNothing);
      expect(find.text('0 of 4 steps done'), findsOneWidget);

      for (final step in care.routine!) {
        await tick(tester, step.id);
      }
      expect(care.doneToday, hasLength(4), reason: 'every tick reached it');
      await tester.scrollUntilVisible(
        find.text('All 4 steps done'),
        -300,
        scrollable: find
            .descendant(
              of: find.byType(TodayScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(
        find.bySemanticsLabel(RegExp('^Streak: 1 day in a row')),
        findsOneWidget,
      );

      // the calendar, opened before, follows the saved routine and the ticks
      await tapText(tester, 'Calendar');
      expect(
        find.bySemanticsLabel(RegExp('Routine all done: 4 of 4 steps')),
        findsWidgets,
      );
      await tapText(tester, 'Today');

      // started again: the ticks and the streak come from the server
      await closeApp(tester, phone);
      await startApp(tester, server, phone);
      expectToday();
      expect(find.text('All 4 steps done'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('^Streak: 1 day in a row')),
        findsOneWidget,
      );

      // the calendar marks today complete, in words too
      await tapText(tester, 'Calendar');
      expect(find.byType(CalendarScreen), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Routine all done: 4 of 4 steps')),
        findsWidgets,
      );
    },
  );

  testWidgets(
    '9. a pregnancy declared after saving: the retinol night is paused, then removed and saved',
    (tester) async {
      final server = PretendServer();
      final phone = Phone('phone-1');
      await startApp(tester, server, phone);
      await signUp(
        tester,
        server,
        name: 'Maya Khoury',
        email: 'maya@example.com',
      );
      await onboard(tester);
      await buildRoutine(tester);
      final maya = server.account('maya@example.com');
      final retinol = maya.care.routine!.last;

      await tapText(tester, 'Profile');
      await tapText(tester, 'Pregnancy or breastfeeding');
      await tapText(tester, 'Yes');
      expect(maya.pregnant, isTrue);

      // Today: the red card first; the step cannot be ticked
      await tapText(tester, 'Today');
      expect(find.text('Paused for your safety'), findsOneWidget);
      expect(
        find.text('0 of 3 steps done'),
        findsOneWidget,
        reason: 'the paused night no longer counts',
      );
      await tapText(tester, 'See what to do');
      expect(find.byType(SafetyPausedScreen), findsOneWidget);
      expect(find.text(noOtherProductNote), findsOneWidget);
      expect(find.text(UnsafeStepCard.chooseLabel), findsNothing);

      await tapText(tester, UnsafeStepCard.removeLabel);
      await tester.tap(find.text(UnsafeStepCard.removeLabel).last); // confirm
      await tester.pumpAndSettle();
      expect(find.byType(ReviewRoutineScreen), findsOneWidget);
      expect(maya.care.routine!.last.id, retinol.id, reason: 'the user saves');
      await tapText(tester, 'Save my routine');
      await tapText(tester, 'Start today');

      expect([
        for (final s in maya.care.routine!) s.productName,
      ], isNot(contains(retinol.productName)));
      expect(maya.care.routine, hasLength(3));
      expect(find.text('Paused for your safety'), findsNothing);
      expect(find.text('0 of 3 steps done'), findsOneWidget);
    },
  );

  testWidgets(
    '10. an appointment: recorded from the calendar, its reminder tapped, then cancelled',
    (tester) async {
      final server = PretendServer();
      final phone = Phone('phone-1');
      await startApp(tester, server, phone);
      await signUp(
        tester,
        server,
        name: 'Omar Nader',
        email: 'omar@example.com',
      );
      await onboard(tester);

      await tapText(tester, 'Calendar');
      final calendarList = find
          .descendant(
            of: find.byType(CalendarScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('my-appointments')),
        200,
        scrollable: calendarList,
      );
      // a little further: just visible at the bottom edge = under the tab bar
      await tester.drag(calendarList, const Offset(0, -200));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('my-appointments')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add-first-appointment')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('change-place')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('clinic-search')),
        'rosary',
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('clinic-40')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('field-doctor')),
        'Dr. Haddad',
      );
      final save = find.byKey(const ValueKey('save-appointment'));
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      final omar = server.account('omar@example.com');
      final saved = omar.care.appointments.single;
      expect(saved['doctor'], 'Dr. Haddad');
      expect((saved['at']! as DateTime).isAfter(DateTime.now()), isTrue);
      final id = saved['id']! as int;
      expect(find.byKey(ValueKey('appointment-$id')), findsOneWidget);

      // its reminder, tapped while the app is open: that appointment
      server.notify(
        'omar@example.com',
        [phone],
        type: 'appointment_update',
        title: '📅 Appointment tomorrow',
        message: 'With Dr. Haddad at Rosary Sisters Hospital.',
        appointmentId: id,
      );
      phone.push.tap(phone.delivered.last);
      await tester.pumpAndSettle();
      expect(find.byType(AppointmentScreen), findsOneWidget);
      expect(find.textContaining('Dr. Haddad'), findsWidgets);
      expect(omar.inbox.single['is_read'], isTrue);

      // cancelled from there: asked first, then kept as cancelled (not deleted)
      await tester.tap(find.byKey(ValueKey('more-$id')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel appointment').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel appointment').last);
      await tester.pumpAndSettle();
      expect(saved['status'], 'cancelled');
      expect(omar.care.appointments, hasLength(1));
    },
  );
}
