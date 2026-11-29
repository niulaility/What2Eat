import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/authentication/auth_page.dart';
import 'package:what2eat_starter/features/authentication/forgot_password_page.dart';
import 'package:what2eat_starter/features/authentication/registration_success_page.dart';
import 'package:what2eat_starter/features/authentication/vendor_application_pending_page.dart';
import 'package:what2eat_starter/features/messaging/messaging_pages.dart';
import 'package:what2eat_starter/features/profile/account_page.dart';
import 'package:what2eat_starter/features/profile/edit_profile_page.dart';
import 'package:what2eat_starter/features/profile/user_profile.dart';
import 'package:what2eat_starter/features/student/customer_dashboard_page.dart';
import 'package:what2eat_starter/features/student/data/customer_discovery_repository.dart';
import 'package:what2eat_starter/main.dart';

import 'support/messaging_fixture.dart';
import 'support/profile_fixture.dart';

/// Every main screen, built at the smallest common phone width with large
/// text. Text or layout that spills out of its box fails the test
/// (typography.md: layouts must adapt to all text sizes without clipping).
final screens = <String, Widget Function()>{
  'Sign in': () => const AuthPage(),
  'Student registration': () => AuthPage(
    registrationRole: 'student',
    loadUniversities: () async => const [
      UniversityChoice('u1', 'Universiti Teknologi Malaysia', 'utm'),
      UniversityChoice('u2', 'Universiti Kebangsaan Malaysia', 'ukm'),
    ],
  ),
  'Forgot password': () => ForgotPasswordPage(sendReset: (_) async {}),
  'Registration success': () => const RegistrationSuccessPage(
    emailConfirmationRequired: true,
    email: 'a.very.long.student.email.address@student.utm.my',
  ),
  'Vendor application received': () =>
      const VendorApplicationPendingPage(receiptEmailSent: false),
  'Customer home': () => CustomerDashboardPage(
    name: 'Muhammad Aiman Bin Abdullah',
    repository: CustomerDiscoveryRepository(),
    messagingRepository: FakeMessagingRepository(),
  ),
  'Messages list': () => MessagesPage(repository: FakeMessagingRepository()),
  'Conversation': () => ConversationPage(
    conversation: FakeMessagingRepository().thread,
    repository: FakeMessagingRepository(),
  ),
  'Account': () =>
      AccountPage(repository: SampleProfileRepository(role: 'student')),
  'Edit profile': () {
    final repository = SampleProfileRepository(role: 'student');
    return EditProfilePage(
      profile: repository.current,
      repository: repository,
      pickImage: () async => null,
    );
  },
};

void main() {
  for (final size in [(320.0, 2.0), (360.0, 1.5), (411.0, 1.0)]) {
    for (final entry in screens.entries) {
      testWidgets('${entry.key} fits ${size.$1} wide at ${size.$2}x text', (
        tester,
      ) async {
        tester.view.physicalSize = Size(size.$1, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(size.$2)),
              child: child!,
            ),
            home: entry.value(),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // Scroll every scrollable to the end so content below the fold is
        // laid out and checked too.
        for (final scrollable in find.byType(Scrollable).evaluate().toList()) {
          // Scrolling one list can remove another from the screen.
          if (!scrollable.mounted) continue;
          final state =
              (scrollable as StatefulElement).state as ScrollableState;
          final position = state.position;
          if (position.hasContentDimensions && position.maxScrollExtent > 0) {
            position.jumpTo(position.maxScrollExtent);
            await tester.pumpAndSettle();
          }
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Tapping outside a text field closes the keyboard', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: dismissKeyboardOnTapOutside,
        home: const Scaffold(
          body: Column(
            children: [
              TextField(key: ValueKey('field')),
              SizedBox(height: 400, child: Center(child: Text('Empty area'))),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('field')));
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.context?.widget, isNotNull);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('Empty area'));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('Closing a dialog does not reopen the keyboard', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [KeyboardClosingObserver()],
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                const TextField(key: ValueKey('search')),
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      content: const TextField(
                        key: ValueKey('dialog-field'),
                        autofocus: true,
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext),
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('search')));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    // A field in the dialog that asks for focus still gets it.
    final dialogField = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('dialog-field')),
        matching: find.byType(EditableText),
      ),
    );
    expect(dialogField.focusNode.hasFocus, isTrue);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(
      FocusManager.instance.primaryFocus?.context?.widget,
      isNot(isA<EditableText>()),
    );
  });

  testWidgets('Dragging a list closes the keyboard', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: keyboardDismissingScrollBehavior,
        home: Scaffold(
          body: ListView(
            children: [
              const TextField(key: ValueKey('field')),
              for (var i = 0; i < 40; i++) ListTile(title: Text('Row $i')),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('field')));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.drag(find.text('Row 5'), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
  });
}
