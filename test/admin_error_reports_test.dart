import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/admin/admin_error_reports_page.dart';
import 'package:what2eat_starter/features/error_reports/error_report_pages.dart';

Widget _app(Widget child) => MaterialApp(home: child);

void main() {
  test('admin sample has customers and vendors, newest first', () {
    final reports = sampleAdminErrorReports();
    expect(reports, hasLength(6));
    expect(reports.where((r) => r.fromVendor), hasLength(3));
    expect(reports.every((r) => r.reporterName.isNotEmpty), isTrue);
    for (var i = 1; i < reports.length; i++) {
      expect(reports[i - 1].createdAt.isAfter(reports[i].createdAt), isTrue);
    }
  });

  test('reviewed fills times like update_error_report', () {
    final open = sampleAdminErrorReports().firstWhere(
      (r) => r.status == ErrorReportStatus.open,
    );
    final now = DateTime(2027, 1, 1, 9);

    final resolved = open.reviewed(ErrorReportStatus.resolved, ' Fixed. ', now);
    expect(resolved.resolvedAt, now);
    expect(resolved.reviewedAt, now);
    expect(resolved.adminNote, 'Fixed.');

    final reopened = resolved.reviewed(ErrorReportStatus.open, '', now);
    expect(reopened.resolvedAt, isNull);
    expect(reopened.reviewedAt, isNull);
    expect(reopened.adminNote, isNull);
  });

  testWidgets('opens on open reports and filters by sender and search', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(AdminErrorReportsPage(reports: sampleAdminErrorReports())),
    );

    expect(find.text('Open (2)'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-report-ER-1045')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-report-ER-1042')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-report-ER-1012')), findsNothing);

    await tester.tap(find.text('Vendors'));
    await tester.pumpAndSettle();
    expect(find.text('Open (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-report-ER-1045')), findsNothing);

    await tester.tap(find.text('Everyone'));
    await tester.tap(find.byKey(const ValueKey('admin-reports-filter-all')));
    await tester.enterText(
      find.byKey(const ValueKey('admin-reports-search')),
      'tan wei',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admin-report-ER-1012')), findsOneWidget);
    expect(find.text('All (1)'), findsOneWidget);
  });

  testWidgets('admin resolves a report with a reply and the list updates', (
    tester,
  ) async {
    List<ErrorReport>? changed;
    await tester.pumpWidget(
      _app(
        AdminErrorReportsPage(
          reports: sampleAdminErrorReports(),
          onChanged: (r) => changed = r,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('admin-report-ER-1045')));
    await tester.pumpAndSettle();
    expect(find.text('Ali Bin Ahmad'), findsOneWidget);

    FilledButton save() =>
        tester.widget(find.byKey(const ValueKey('admin-report-save')));
    expect(save().onPressed, isNull);

    await tester.ensureVisible(
      find.byKey(const ValueKey('admin-report-status')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resolved'));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('admin-report-note')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(
      find.byKey(const ValueKey('admin-report-note')),
      'Payment was confirmed. The order now shows Confirmed.',
    );
    await tester.pumpAndSettle();
    expect(save().onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('admin-report-save')));
    await tester.pumpAndSettle();

    expect(find.text('ER-1045 is now resolved.'), findsOneWidget);
    expect(find.text('Open (1)'), findsOneWidget);
    final saved = changed!.firstWhere((r) => r.id == 'ER-1045');
    expect(saved.status, ErrorReportStatus.resolved);
    expect(saved.adminNote, startsWith('Payment was confirmed'));
    expect(saved.resolvedAt, isNotNull);
  });

  testWidgets('admin pages fit a 320 wide screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final page in [
      AdminErrorReportsPage(reports: sampleAdminErrorReports()),
      AdminErrorReportPage(report: sampleAdminErrorReports().first),
    ]) {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(2),
          ),
          child: _app(page),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
