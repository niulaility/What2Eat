import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:what2eat_starter/features/error_reports/error_report_pages.dart';

Widget _app(Widget child) => MaterialApp(home: child);

void main() {
  testWidgets('lists sample reports and filters by status', (tester) async {
    await tester.pumpWidget(
      _app(ErrorReportsPage(reports: sampleErrorReports(vendor: false))),
    );

    expect(find.text('All (3)'), findsOneWidget);
    expect(find.byKey(const ValueKey('report-ER-1045')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('reports-filter-resolved')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('report-ER-1012')), findsOneWidget);
    expect(find.byKey(const ValueKey('report-ER-1045')), findsNothing);
  });

  testWidgets('vendor and customer get their own sample reports', (
    tester,
  ) async {
    expect(
      sampleErrorReports(vendor: true).map((r) => r.id),
      isNot(contains('ER-1045')),
    );
    for (final vendor in [false, true]) {
      final reports = sampleErrorReports(vendor: vendor);
      expect(reports.map((r) => r.status).toSet(), ErrorReportStatus.values);
      for (final r in reports) {
        expect(r.description.length, inInclusiveRange(10, 2000));
      }
    }
  });

  testWidgets('send stays disabled until 10 characters, then adds an open '
      'report', (tester) async {
    await tester.pumpWidget(_app(ErrorReportsPage(reports: const [])));
    expect(find.textContaining('No reports yet'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('new-error-report')));
    await tester.pumpAndSettle();
    final form = tester.widget<ReportProblemPage>(
      find.byType(ReportProblemPage),
    );
    expect(form.id, 'ER-1046');

    FilledButton send() =>
        tester.widget(find.byKey(const ValueKey('send-error-report')));
    expect(send().onPressed, isNull);

    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      '  short   ',
    );
    await tester.pump();
    expect(send().onPressed, isNull);
    expect(find.textContaining('more)'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('report-description')),
      'Checkout froze after I tapped Pay.',
    );
    await tester.pump();
    expect(send().onPressed, isNotNull);

    await tester.tap(find.byKey(const ValueKey('send-error-report')));
    await tester.pumpAndSettle();
    expect(find.text('All (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('report-ER-1046')), findsOneWidget);
    expect(find.text('Sent'), findsOneWidget);
  });

  testWidgets('screenshot can be added and removed; over 5 MB is refused', (
    tester,
  ) async {
    var next = XFile.fromData(Uint8List.fromList(_png), name: 'a.png');
    await tester.pumpWidget(
      _app(ReportProblemPage(id: 'ER-1', picker: () async => next)),
    );

    await tester.tap(find.byKey(const ValueKey('add-screenshot')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('remove-screenshot')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('remove-screenshot')));
    await tester.pump();
    expect(find.byKey(const ValueKey('add-screenshot')), findsOneWidget);

    next = XFile.fromData(
      Uint8List(errorScreenshotMaxBytes + 1),
      name: 'big.png',
    );
    await tester.tap(find.byKey(const ValueKey('add-screenshot')));
    await tester.pumpAndSettle();
    expect(find.textContaining('over 5 MB'), findsOneWidget);
    expect(find.byKey(const ValueKey('add-screenshot')), findsOneWidget);
  });

  testWidgets('details show progress and the admin reply', (tester) async {
    final resolved = sampleErrorReports(vendor: true)
        .firstWhere((r) => r.status == ErrorReportStatus.resolved);
    await tester.pumpWidget(_app(ErrorReportDetailsPage(report: resolved)));

    expect(find.text('Report ${resolved.id}'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(3));
    expect(find.text(resolved.adminNote!), findsOneWidget);
    expect(find.byKey(const ValueKey('report-screenshot')), findsOneWidget);

    final open = sampleErrorReports(vendor: true)
        .firstWhere((r) => r.status == ErrorReportStatus.open);
    await tester.pumpWidget(_app(ErrorReportDetailsPage(report: open)));
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.textContaining('No reply yet'), findsOneWidget);
  });

  testWidgets('fits a 320 wide screen with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final page in [
      ErrorReportsPage(reports: sampleErrorReports(vendor: false)),
      const ReportProblemPage(id: 'ER-1'),
      ErrorReportDetailsPage(report: sampleErrorReports(vendor: true).last),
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

/// A 1x1 transparent PNG.
const _png = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];
