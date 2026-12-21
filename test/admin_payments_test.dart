import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/admin/admin_payments_page.dart';

/// The payments tab as the dashboard shows it: inside a scrolling page.
Future<void> openPayments(
  WidgetTester tester, {
  Widget child = const AdminPaymentsPage(),
  double width = 411,
  double scale = 1,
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
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Payments show totals, filter by status and search', (
    tester,
  ) async {
    await openPayments(tester);
    expect(find.text('RM 23.70'), findsOneWidget); // collected: 12.50 + 11.20
    expect(find.text('4 records'), findsOneWidget);
    await tapVisible(
      tester,
      find.byKey(const ValueKey('payments-filter-failed')),
    );
    expect(find.text('1 record'), findsOneWidget);
    expect(find.byKey(const ValueKey('payment-p3')), findsOneWidget);
    expect(find.byKey(const ValueKey('payment-p1')), findsNothing);
    await tapVisible(tester, find.byKey(const ValueKey('payments-filter-all')));
    await tester.enterText(
      find.byKey(const ValueKey('payments-search')),
      'dapur',
    );
    await tester.pumpAndSettle();
    expect(find.text('2 records'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('payments-search')),
      'nothing here',
    );
    await tester.pumpAndSettle();
    expect(find.text('No records match your filters.'), findsOneWidget);
  });

  testWidgets('A failed payment shows its reason in the details', (
    tester,
  ) async {
    await openPayments(tester);
    await tapVisible(tester, find.byKey(const ValueKey('payment-p3')));
    expect(find.byKey(const ValueKey('record-details')), findsOneWidget);
    expect(find.text('Card declined by the bank.'), findsOneWidget);
  });

  testWidgets('Home panel shows payment totals and opens the tab', (
    tester,
  ) async {
    var opened = 0;
    await openPayments(
      tester,
      child: PaymentsOverviewPanel(onOpen: () => opened++),
    );
    expect(find.text('RM 23.70'), findsOneWidget);
    expect(find.text('RM 8.90'), findsOneWidget); // pending
    await tester.tap(find.byKey(const ValueKey('open-payments')));
    expect(opened, 1);
  });

  for (final size in [(320.0, 2.0), (360.0, 1.5), (900.0, 1.0)]) {
    testWidgets('Fits ${size.$1} wide at ${size.$2}x text', (tester) async {
      await openPayments(tester, width: size.$1, scale: size.$2);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await openPayments(
        tester,
        child: PaymentsOverviewPanel(onOpen: () {}),
        width: size.$1,
        scale: size.$2,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
