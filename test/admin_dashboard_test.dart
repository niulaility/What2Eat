import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/admin/admin_accounts_page.dart';
import 'package:what2eat_starter/features/admin/admin_dashboard_page.dart';
import 'package:what2eat_starter/features/admin/vendor_application_details_page.dart';
import 'package:what2eat_starter/features/admin/vendor_application_repository.dart';
import 'package:what2eat_starter/features/profile/account_page.dart';
import 'package:what2eat_starter/features/profile/edit_profile_page.dart';

import 'support/profile_fixture.dart';
import 'support/vendor_application_fixture.dart';

Future<void> openDashboard(
  WidgetTester tester, {
  double width = 411,
  double scale = 1,
  SampleProfileRepository? repository,
  FakeVendorApplicationRepository? applications,
  FakeAdminAccountsRepository? accounts,
  FakeAdminUniversitiesRepository? universities,
}) async {
  tester.view.physicalSize = Size(width, 891);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: AdminDashboardPage(
        name: 'Admin Test',
        profileRepository: repository,
        applicationRepository:
            applications ?? FakeVendorApplicationRepository(),
        accountsRepository: accounts ?? FakeAdminAccountsRepository(),
        universitiesRepository:
            universities ?? FakeAdminUniversitiesRepository(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Reviews filters all statuses and completed decisions are read-only',
    (tester) async {
      await openDashboard(tester);
      await tester.tap(find.byKey(const ValueKey('admin-tab-Reviews')));
      await tester.pumpAndSettle();
      expect(find.text('Vendor application reviews'), findsOneWidget);
      expect(find.byKey(const ValueKey('review-app-001')), findsOneWidget);
      expect(find.byKey(const ValueKey('review-app-006')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('reviews-filter-approved')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('review-app-001')), findsNothing);
      expect(find.byKey(const ValueKey('review-app-004')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('reviews-filter-rejected')));
      await tester.pumpAndSettle();
      final rejected = find.byKey(const ValueKey('review-app-006'));
      await tester.ensureVisible(rejected);
      await tester.tap(rejected);
      await tester.pumpAndSettle();
      expect(find.text('Status · Rejected'), findsOneWidget);
      expect(find.text('Reason for rejection'), findsOneWidget);
      expect(find.byKey(const ValueKey('approve-application')), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reviews-filter-pending')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('review-app-001')), findsOneWidget);
      expect(find.byKey(const ValueKey('review-app-006')), findsNothing);
    },
  );

  testWidgets('Accounts list students and vendors with search and counts', (
    tester,
  ) async {
    await openDashboard(tester);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Accounts')));
    await tester.pumpAndSettle();
    expect(find.text('Students (2)'), findsOneWidget);
    expect(find.text('Vendors (2)'), findsOneWidget);
    expect(find.byKey(const ValueKey('account-s-sarah')), findsOneWidget);
    expect(find.byKey(const ValueKey('account-v-active')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('accounts-filter-vendor')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('account-s-sarah')), findsNothing);
    expect(find.text('Application pending'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    // Vendors can be found by business name.
    await tester.enterText(
      find.byKey(const ValueKey('account-search')),
      'mama siti',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('account-v-active')), findsOneWidget);
    expect(find.byKey(const ValueKey('account-v-pending')), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('account-search')),
      'no matches',
    );
    await tester.pumpAndSettle();
    expect(find.text('No accounts match your search.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Home')));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back, Admin! 👋'), findsOneWidget);
  });

  testWidgets('Account details show the student and vendor information', (
    tester,
  ) async {
    await openDashboard(tester);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Accounts')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-s-ryan')));
    await tester.pumpAndSettle();
    expect(find.byType(AccountDetailsPage), findsOneWidget);
    expect(find.text('s-ryan@example.test'), findsOneWidget);
    expect(find.text('Not chosen'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('accounts-filter-vendor')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-v-pending')));
    await tester.pumpAndSettle();
    expect(find.text('Laksa House'), findsOneWidget);
    expect(find.text('Pending review'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home shows the two newest accounts from the database', (
    tester,
  ) async {
    await openDashboard(tester);
    final panel = find.byKey(const ValueKey('new-accounts-panel'));
    await tester.ensureVisible(panel);
    expect(
      find.descendant(of: panel, matching: find.text('Hana Vendor')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text('Sarah Lim')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text('Siti Aminah')),
      findsNothing,
    );
  });

  testWidgets('An account can be suspended with a reason and reactivated', (
    tester,
  ) async {
    final accounts = FakeAdminAccountsRepository();
    await openDashboard(tester, accounts: accounts);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Accounts')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-s-sarah')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('suspend-account')));
    await tester.pumpAndSettle();
    // A reason is required.
    await tester.tap(find.byKey(const ValueKey('confirm-account-suspension')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a reason for the user.'), findsOneWidget);
    expect(accounts.suspensions, isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('account-suspension-field')),
      'Repeated abusive messages',
    );
    await tester.tap(find.byKey(const ValueKey('confirm-account-suspension')));
    await tester.pumpAndSettle();
    expect(accounts.suspensions.single, (
      id: 's-sarah',
      suspended: true,
      reason: 'Repeated abusive messages',
    ));
    expect(find.text('Sarah Lim was suspended.'), findsOneWidget);
    // The list refreshed and shows the new status.
    expect(find.byType(AccountDetailsPage), findsNothing);
    expect(accounts.loads, 2);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('account-s-sarah')),
        matching: find.text('Suspended'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('account-s-sarah')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reactivate-account')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('account-suspension-field')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('confirm-account-suspension')));
    await tester.pumpAndSettle();
    expect(accounts.suspensions.last.suspended, isFalse);
    expect(find.text('Sarah Lim was reactivated.'), findsOneWidget);
  });

  testWidgets('A failed suspension stays in the dialog with the reason', (
    tester,
  ) async {
    final accounts = FakeAdminAccountsRepository()
      ..suspensionFailure = const VendorApplicationFailure(
        'This account is no longer in that state.',
      );
    await openDashboard(tester, accounts: accounts);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Accounts')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-s-sarah')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('suspend-account')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('account-suspension-field')),
      'Reason',
    );
    await tester.tap(find.byKey(const ValueKey('confirm-account-suspension')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('account-suspension-error')),
      findsOneWidget,
    );
    expect(find.text('Reason'), findsOneWidget);
  });

  for (final size in [(320.0, 1.6), (411.0, 2.0)]) {
    testWidgets('Suspension dialog fits ${size.$1} at ${size.$2}x text', (
      tester,
    ) async {
      await openDashboard(tester, width: size.$1, scale: size.$2);
      await tester.tap(find.byKey(const ValueKey('admin-tab-Accounts')));
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('account-s-sarah'));
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('suspend-account')));
      await tester.pumpAndSettle();
      final confirm = find.byKey(const ValueKey('confirm-account-suspension'));
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Payments has its own tab; Settings moved to the profile menu', (
    tester,
  ) async {
    await openDashboard(tester);
    expect(find.byKey(const ValueKey('admin-tab-Settings')), findsNothing);
    // The Home panel jumps to the Payments tab.
    final open = find.byKey(const ValueKey('open-payments'));
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Payments and payouts'), findsWidgets);
    expect(find.byKey(const ValueKey('payment-p1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Home')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admin-tab-Payments')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('payment-p1')), findsOneWidget);
    // Profile, Settings (not built yet) and Logout.
    await tester.tap(find.byTooltip('Account options'));
    await tester.pumpAndSettle();
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Logout'), findsOneWidget);
    final settings = tester.widget<PopupMenuItem<String>>(
      find.ancestor(
        of: find.text('Settings'),
        matching: find.byType(PopupMenuItem<String>),
      ),
    );
    expect(settings.enabled, isFalse);
  });

  testWidgets('Account load errors can be retried', (tester) async {
    final accounts = FakeAdminAccountsRepository()
      ..failure = const VendorApplicationFailure('Accounts offline.');
    await openDashboard(tester, accounts: accounts);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Accounts')));
    await tester.pumpAndSettle();
    expect(find.text('Accounts offline.'), findsOneWidget);
    accounts.failure = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('account-s-sarah')), findsOneWidget);
  });

  for (final size in [(320.0, 1.0), (320.0, 1.6), (411.0, 1.4), (900.0, 1.0)]) {
    testWidgets('Admin home fits ${size.$1} width and ${size.$2} text scale', (
      tester,
    ) async {
      // No Supabase initialization: the dashboard must not load or modify users.
      await openDashboard(tester, width: size.$1, scale: size.$2);
      expect(find.text('Pending vendor applications'), findsOneWidget);
      expect(find.text('What2Eat'), findsOneWidget);
      expect(find.byIcon(Icons.ramen_dining_rounded), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-tab-Home')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-tab-Reviews')), findsOneWidget);
      expect(find.byKey(const ValueKey('admin-tab-Accounts')), findsOneWidget);
      expect(find.byType(Scaffold), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('toggle-applications')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Home shows two cards and locally expands without other pages', (
    tester,
  ) async {
    await openDashboard(tester);
    final third = find.byKey(const ValueKey('admin-application-app-003'));
    expect(
      find.byKey(const ValueKey('admin-application-app-001')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('admin-application-app-002')),
      findsOneWidget,
    );
    expect(third, findsNothing);
    expect(find.byKey(const ValueKey('admin-welcome-panel')), findsNothing);
    expect(find.byKey(const ValueKey('new-accounts-panel')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('pending-applications-panel')),
      findsOneWidget,
    );
    expect(
      find.text(sampleApplications.first.universities.first),
      findsNothing,
    );
    expect(find.text('Pending review'), findsNothing);
    final toggle = find.byKey(const ValueKey('toggle-applications'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(third, findsOneWidget);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(third, findsNothing);
    expect(find.byType(Scaffold), findsOneWidget);
  });

  testWidgets(
    'Rejecting requires a reason, saves it and reports a failed email',
    (tester) async {
      final repo = FakeVendorApplicationRepository()..emailSent = false;
      await openDashboard(tester, applications: repo);
      final card = find.byKey(const ValueKey('admin-application-app-001'));
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.byType(VendorApplicationDetailsPage), findsOneWidget);
      expect(find.text('Business details'), findsOneWidget);
      expect(find.text('Fresh Campus Kitchen'), findsWidgets);
      expect(find.text('Approve'), findsOneWidget);
      expect(find.text('Reject'), findsOneWidget);
      final fields = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .map((text) => text.data);
      expect(
        fields,
        containsAll([
          sampleApplications.first.owner,
          sampleApplications.first.email,
          sampleApplications.first.address,
          sampleApplications.first.description,
        ]),
      );
      expect(
        find.byKey(const ValueKey('approve-application')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('reject-application')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-decision')));
      await tester.pumpAndSettle();
      expect(find.text('Enter a reason for the applicant.'), findsOneWidget);
      expect(repo.reviews, isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('rejection-reason')),
        '  Please supply a clearer document.  ',
      );
      await tester.pump();
      expect(find.text('Enter a reason for the applicant.'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('confirm-decision')));
      await tester.pumpAndSettle();
      expect(repo.reviews.single.id, 'app-001');
      expect(repo.reviews.single.approve, isFalse);
      expect(
        repo.reviews.single.reason?.trim(),
        'Please supply a clearer document.',
      );
      expect(repo.notices, ['app-001']);
      // Back on the dashboard: card removed, warning names the email.
      expect(find.byType(VendorApplicationDetailsPage), findsNothing);
      expect(
        find.byKey(const ValueKey('admin-application-app-001')),
        findsNothing,
      );
      expect(find.textContaining('email could not be sent'), findsOneWidget);
      expect(find.textContaining('app-001@example.test'), findsOneWidget);
    },
  );

  testWidgets('Approval is blocked until required documents are verified', (
    tester,
  ) async {
    final repo = FakeVendorApplicationRepository();
    await openDashboard(tester, applications: repo);
    await tester.tap(find.byKey(const ValueKey('admin-application-app-001')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('approve-application')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Verify these required documents first: IC Photo — Front, '
        'IC Photo — Back, Selfie with IC, Typhoid Vaccination Evidence, '
        'Food Preparation Area Photos.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('confirm-decision')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.reviews, isEmpty);
  });

  testWidgets('A fully verified application can be approved', (tester) async {
    final repo = FakeVendorApplicationRepository([
      sampleApplication(
        'ready',
        business: 'Ready Kitchen',
        documents: verifiedRequiredDocuments,
      ),
    ]);
    await openDashboard(tester, applications: repo);
    await tester.tap(find.byKey(const ValueKey('admin-application-ready')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('approve-application')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('unverified-documents-warning')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('confirm-decision')));
    await tester.pumpAndSettle();
    expect(repo.reviews.single.approve, isTrue);
    expect(repo.reviews.single.reason, isNull);
    expect(
      find.text('Ready Kitchen was approved. The applicant was emailed.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('admin-tab-Reviews')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reviews-filter-approved')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('review-ready')), findsOneWidget);
  });

  testWidgets('Each file can be verified, rejected with a note and undone', (
    tester,
  ) async {
    final repo = FakeVendorApplicationRepository();
    await openDashboard(tester, applications: repo);
    await tester.tap(find.byKey(const ValueKey('admin-application-app-001')));
    await tester.pumpAndSettle();
    final kitchen = find.byKey(const ValueKey('document-kitchen'));
    await tester.scrollUntilVisible(
      kitchen,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('application-details-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(kitchen);
    await tester.pumpAndSettle();
    // Verify the first photo.
    await tester.tap(find.byKey(const ValueKey('verify-file-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('undo-file-0')), findsOneWidget);
    // Rejecting needs a note.
    final reject = find.byKey(const ValueKey('reject-file-1'));
    await tester.ensureVisible(reject);
    await tester.tap(reject);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-document-reject')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a note for the applicant.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('document-note')),
      'Photo is blurry',
    );
    await tester.tap(find.byKey(const ValueKey('confirm-document-reject')));
    await tester.pumpAndSettle();
    expect(find.text('Rejected · Photo is blurry'), findsOneWidget);
    expect(repo.documentReviews, [
      (id: 'd2', status: DocumentReviewStatus.verified, note: null),
      (
        id: 'd3',
        status: DocumentReviewStatus.rejected,
        note: 'Photo is blurry',
      ),
    ]);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('2 files · Required · Rejected'), findsOneWidget);
    // The rejection reason starts with the document note.
    await tester.tap(find.byKey(const ValueKey('reject-application')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.byKey(const ValueKey('rejection-reason')))
          .controller
          ?.text,
      'Food Preparation Area Photos: Photo is blurry',
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    // Undo returns the verified photo to "not checked".
    await tester.tap(kitchen);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('undo-file-0')));
    await tester.pumpAndSettle();
    expect(repo.documentReviews.last.status, DocumentReviewStatus.pending);
    expect(find.byKey(const ValueKey('verify-file-0')), findsOneWidget);
  });

  testWidgets('Suspending needs a reason, then the vendor can be reactivated', (
    tester,
  ) async {
    final repo = FakeVendorApplicationRepository();
    await openDashboard(tester, applications: repo);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Reviews')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reviews-filter-approved')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('review-app-004')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('approve-application')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('suspend-vendor')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-suspension')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a reason for the vendor.'), findsOneWidget);
    expect(repo.suspensions, isEmpty);
    await tester.enterText(
      find.byKey(const ValueKey('suspension-reason-field')),
      'Food safety complaint under review',
    );
    await tester.tap(find.byKey(const ValueKey('confirm-suspension')));
    await tester.pumpAndSettle();
    expect(repo.suspensions.single, (
      id: 'app-004',
      suspended: true,
      reason: 'Food safety complaint under review',
    ));
    expect(find.text('Campus Bento was suspended.'), findsOneWidget);
    // The vendor now appears under Suspended, not Approved.
    await tester.tap(find.byKey(const ValueKey('reviews-filter-suspended')));
    await tester.pumpAndSettle();
    expect(find.text('Suspended (1)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('review-app-004')));
    await tester.pumpAndSettle();
    expect(find.text('Food safety complaint under review'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reactivate-vendor')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('suspension-reason-field')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('confirm-suspension')));
    await tester.pumpAndSettle();
    expect(repo.suspensions.last.suspended, isFalse);
    expect(find.text('Campus Bento was reactivated.'), findsOneWidget);
  });

  testWidgets('A failed suspension stays in the dialog', (tester) async {
    final repo = FakeVendorApplicationRepository()
      ..suspensionFailure = const VendorApplicationFailure(
        'This vendor is no longer in that state.',
      );
    await openDashboard(tester, applications: repo);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Reviews')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reviews-filter-approved')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('review-app-004')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('suspend-vendor')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('suspension-reason-field')),
      'Reason',
    );
    await tester.tap(find.byKey(const ValueKey('confirm-suspension')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('suspension-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('confirm-suspension')), findsOneWidget);
  });

  testWidgets('Resubmitted applications are labelled and show history', (
    tester,
  ) async {
    final repo = FakeVendorApplicationRepository([
      sampleApplication(
        'again',
        business: 'Second Try Kitchen',
        history: [
          VendorStatusEvent(event: 'submitted', at: DateTime(2026, 11, 1)),
          VendorStatusEvent(
            event: 'rejected',
            at: DateTime(2026, 11, 2),
            note: 'IC photo blurry',
          ),
          VendorStatusEvent(event: 'resubmitted', at: DateTime(2026, 11, 3)),
        ],
      ),
    ]);
    await openDashboard(tester, applications: repo);
    expect(find.byKey(const ValueKey('resubmitted-again')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Reviews')));
    await tester.pumpAndSettle();
    expect(find.text('Pending · Resubmitted'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('review-again')));
    await tester.pumpAndSettle();
    final history = find.byKey(const ValueKey('status-history'));
    await tester.scrollUntilVisible(
      history,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('application-details-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Resubmitted for review'), findsOneWidget);
    expect(find.text('IC photo blurry'), findsOneWidget);
    expect(find.text('Application submitted'), findsOneWidget);
  });

  testWidgets('Leaving the page while a document save runs is safe', (
    tester,
  ) async {
    final gate = Completer<void>();
    final repo = FakeVendorApplicationRepository()..documentGate = gate.future;
    await openDashboard(tester, applications: repo);
    await tester.tap(find.byKey(const ValueKey('admin-application-app-001')));
    await tester.pumpAndSettle();
    final front = find.byKey(const ValueKey('document-ic_front'));
    await tester.scrollUntilVisible(
      front,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('application-details-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(front);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('verify-file-0')));
    await tester.pump();
    // Close the dialog and leave the page before the save finishes.
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(repo.documentReviews.single.status, DocumentReviewStatus.verified);
  });

  testWidgets('Document errors show in the dialog; reviewed ones are locked', (
    tester,
  ) async {
    final repo = FakeVendorApplicationRepository([
      sampleApplication('open', documents: verifiedRequiredDocuments),
      sampleApplication(
        'done',
        status: ApplicationReviewStatus.approved,
        day: 10,
        documents: verifiedRequiredDocuments,
      ),
    ])..documentFailure = const VendorApplicationFailure('Server said no.');
    await openDashboard(tester, applications: repo);
    await tester.tap(find.byKey(const ValueKey('admin-application-open')));
    await tester.pumpAndSettle();
    final selfie = find.byKey(const ValueKey('document-selfie'));
    final scroll = find
        .descendant(
          of: find.byKey(const ValueKey('application-details-scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(selfie, 300, scrollable: scroll);
    expect(find.text('1 file · Required · Verified'), findsWidgets);
    await tester.tap(selfie);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('undo-file-0')));
    await tester.pumpAndSettle();
    expect(find.text('Server said no.'), findsOneWidget);
    expect(find.byKey(const ValueKey('undo-file-0')), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    // An approved application's documents can be viewed but not changed.
    await tester.tap(find.byKey(const ValueKey('admin-tab-Reviews')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('review-done')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('review-done')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(selfie, 300, scrollable: scroll);
    await tester.tap(selfie);
    await tester.pumpAndSettle();
    expect(find.text('Verified'), findsOneWidget);
    expect(find.byKey(const ValueKey('undo-file-0')), findsNothing);
    expect(find.byKey(const ValueKey('verify-file-0')), findsNothing);
  });

  for (final size in [(320.0, 1.6), (411.0, 2.0)]) {
    testWidgets('Decision dialogs fit ${size.$1} at ${size.$2}x text', (
      tester,
    ) async {
      final repo =
          FakeVendorApplicationRepository([
              sampleApplication('ready', documents: verifiedRequiredDocuments),
            ])
            ..reviewFailure = const VendorApplicationFailure(
              'The server did not respond in time, so the decision may or may '
              'not have been saved. Go back and refresh to check its status.',
            );
      await openDashboard(
        tester,
        width: size.$1,
        scale: size.$2,
        applications: repo,
      );
      final card = find.byKey(const ValueKey('admin-application-ready'));
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();
      for (final button in ['approve-application', 'reject-application']) {
        await tester.tap(find.byKey(ValueKey(button)));
        await tester.pumpAndSettle();
        if (button == 'reject-application') {
          await tester.enterText(
            find.byKey(const ValueKey('rejection-reason')),
            'Documents unreadable',
          );
        }
        final confirm = find.byKey(const ValueKey('confirm-decision'));
        await tester.ensureVisible(confirm);
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('decision-error')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('A failed decision stays on the page and shows why', (
    tester,
  ) async {
    final repo =
        FakeVendorApplicationRepository([
            sampleApplication('ready', documents: verifiedRequiredDocuments),
          ])
          ..reviewFailure = const VendorApplicationFailure(
            'This application was already reviewed. Refresh to see its status.',
          );
    await openDashboard(tester, applications: repo);
    await tester.tap(find.byKey(const ValueKey('admin-application-ready')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('approve-application')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-decision')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('decision-error')), findsOneWidget);
    expect(find.textContaining('already reviewed'), findsOneWidget);
    expect(repo.notices, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(VendorApplicationDetailsPage), findsOneWidget);
  });

  for (final size in [(320.0, 1.0), (411.0, 1.4)]) {
    testWidgets('Application details and document viewer fit ${size.$1}', (
      tester,
    ) async {
      await openDashboard(tester, width: size.$1, scale: size.$2);
      final card = find.byKey(const ValueKey('admin-application-app-001'));
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pumpAndSettle();
      final document = find.byKey(const ValueKey('document-ic_front'));
      await tester.scrollUntilVisible(
        document,
        300,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('application-details-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(document);
      await tester.pumpAndSettle();
      expect(find.text('Could not load this file.'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('approve-application')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Documents show counts, missing files and request signed URLs', (
    tester,
  ) async {
    final applications = FakeVendorApplicationRepository();
    await openDashboard(tester, applications: applications);
    await tester.tap(find.byKey(const ValueKey('admin-application-app-001')));
    await tester.pumpAndSettle();
    final scroll = find
        .descendant(
          of: find.byKey(const ValueKey('application-details-scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    final kitchen = find.byKey(const ValueKey('document-kitchen'));
    await tester.scrollUntilVisible(kitchen, 300, scrollable: scroll);
    expect(find.text('2 files · Required · Not checked'), findsOneWidget);
    expect(find.text('1 file · Required · Not checked'), findsOneWidget);
    expect(find.text('Not provided · Required'), findsNWidgets(3));
    expect(find.text('Not provided · Optional'), findsNWidgets(2));
    await tester.tap(kitchen);
    await tester.pumpAndSettle();
    expect(applications.requestedPaths, ['u/k0.jpg', 'u/k1.jpg']);
    expect(find.text('Could not load this file.'), findsNWidgets(2));
    await tester.tap(find.text('Retry').first);
    await tester.pumpAndSettle();
    expect(applications.requestedPaths, hasLength(3));
  });

  test('Application dates use 12-hour time and never split', () {
    String plain(DateTime d) => formatApplicationDate(d).replaceAll(' ', ' ');
    expect(plain(DateTime(2026, 11, 29, 0, 55)), '29 Nov 2026 · 12:55 AM');
    expect(plain(DateTime(2026, 1, 3, 12, 5)), '3 Jan 2026 · 12:05 PM');
    expect(plain(DateTime(2026, 12, 31, 23, 59)), '31 Dec 2026 · 11:59 PM');
    expect(formatApplicationDate(DateTime(2026)), contains('12:00 AM'));
  });

  testWidgets('Load failure shows retry and recovers', (tester) async {
    final applications = FakeVendorApplicationRepository()
      ..failure = const VendorApplicationFailure('Network down.');
    await openDashboard(tester, applications: applications);
    expect(find.text('Network down.'), findsOneWidget);
    applications.failure = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admin-application-app-001')), findsOne);
    expect(applications.loads, 2);
  });

  testWidgets('No pending applications shows an empty state', (tester) async {
    await openDashboard(
      tester,
      applications: FakeVendorApplicationRepository([
        sampleApplication('a1', status: ApplicationReviewStatus.approved),
      ]),
    );
    expect(find.byKey(const ValueKey('no-pending-applications')), findsOne);
    expect(find.byKey(const ValueKey('toggle-applications')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('admin-tab-Reviews')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reviews-filter-pending')));
    await tester.pumpAndSettle();
    expect(find.text('No pending applications.'), findsOneWidget);
  });

  testWidgets(
    'Existing profile editing and save remain accessible at top right',
    (tester) async {
      final repository = SampleProfileRepository(role: 'admin');
      await openDashboard(tester, repository: repository);
      expect(
        tester.getCenter(find.byTooltip('Account options')).dx,
        greaterThan(350),
      );
      await tester.tap(find.byTooltip('Account options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      expect(find.byType(AccountPage), findsOneWidget);
      await tester.ensureVisible(find.text('Edit profile'));
      await tester.tap(find.text('Edit profile'));
      await tester.pumpAndSettle();
      expect(find.byType(EditProfilePage), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('profile-name')),
        'Updated Admin',
      );
      final save = find.byKey(const ValueKey('save-profile'));
      await tester.scrollUntilVisible(
        save,
        250,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('profile-form')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.saves, 1);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Welcome back, Updated! 👋'), findsOneWidget);
    },
  );
}
