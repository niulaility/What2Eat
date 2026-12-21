import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/orders/order_history_page.dart';
import 'package:what2eat_starter/features/student/customer_dashboard_page.dart';
import 'package:what2eat_starter/features/student/data/customer_discovery_repository.dart';

Future<void> openHistory(
  WidgetTester tester, {
  Widget home = const OrderHistoryPage(),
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
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

/// Scrolls the lazily built list until [finder] exists, then taps it.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Orders list newest first and filter by status', (tester) async {
    await openHistory(tester);
    expect(find.text('All (4)'), findsOneWidget);
    // Totals come from the order lines: 8.50 + 2.00 x 2.
    expect(find.text('RM 12.50'), findsOneWidget);
    expect(find.text('Pay by 21:55'), findsOneWidget);
    await tapVisible(
      tester,
      find.byKey(const ValueKey('orders-filter-cancelled')),
    );
    expect(find.byKey(const ValueKey('order-W2E-104561')), findsOneWidget);
    expect(find.byKey(const ValueKey('order-W2E-104582')), findsNothing);
  });

  testWidgets('Order details explain the status and list the items', (
    tester,
  ) async {
    await openHistory(tester);
    await tapVisible(tester, find.byKey(const ValueKey('order-W2E-104582')));
    expect(find.text('Order W2E-104582'), findsOneWidget);
    expect(
      find.textContaining('The vendor is preparing your order'),
      findsOneWidget,
    );
    expect(find.text('Leave at the guard house.'), findsOneWidget);
    expect(find.text('Teh Tarik'), findsOneWidget);
    expect(find.text('• Less sugar'), findsOneWidget);
    expect(find.text('Online banking'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('order-W2E-104561')));
    expect(find.text('The vendor ran out of stock.'), findsOneWidget);
  });

  testWidgets('Expired and unpaid orders say they were not paid', (
    tester,
  ) async {
    await openHistory(tester);
    await tapVisible(tester, find.byKey(const ValueKey('order-W2E-104540')));
    expect(find.textContaining('not completed in time'), findsOneWidget);
    expect(find.text('Not paid'), findsOneWidget);
  });

  testWidgets('No orders shows an empty message', (tester) async {
    await openHistory(tester, home: const OrderHistoryPage(orders: []));
    expect(
      find.text('No orders yet. Your orders will appear here.'),
      findsOneWidget,
    );
  });

  testWidgets('The customer Orders tab opens order history', (tester) async {
    await openHistory(
      tester,
      home: CustomerDashboardPage(
        name: 'Ali',
        repository: CustomerDiscoveryRepository(),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('customer-tab-Orders')));
    await tester.pumpAndSettle();
    expect(find.byType(OrderHistoryPage), findsOneWidget);
  });

  for (final size in [(320.0, 2.0), (360.0, 1.5), (900.0, 1.0)]) {
    testWidgets('Fits ${size.$1} wide at ${size.$2}x text', (tester) async {
      await openHistory(tester, width: size.$1, scale: size.$2);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const ValueKey('order-W2E-104582')));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
