import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/orders/order_history_page.dart';
import 'package:what2eat_starter/features/student/customer_dashboard_page.dart';
import 'package:what2eat_starter/features/student/data/customer_discovery_repository.dart';
import 'package:what2eat_starter/features/messaging/messaging_models.dart';
import 'package:what2eat_starter/features/messaging/messaging_pages.dart';
import 'package:what2eat_starter/features/vendor/vendor_catalog.dart';
import 'package:what2eat_starter/features/vendor/vendor_dashboard_page.dart';
import 'package:what2eat_starter/shared/widgets/sliding_tab_bar.dart';

import 'support/messaging_fixture.dart';

const tabs = <SlidingTab>[
  (label: 'Home', icon: Icons.home_outlined),
  (label: 'Orders', icon: Icons.inventory_2_outlined),
  (label: 'Settings', icon: Icons.settings_outlined),
];

class _Harness extends StatefulWidget {
  const _Harness();
  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  int selected = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    bottomNavigationBar: SlidingTabBar(
      keyPrefix: 'test',
      selected: selected,
      onSelected: (i) => setState(() => selected = i),
      tabs: tabs,
    ),
  );
}

double highlightLeft(WidgetTester tester) =>
    tester.getTopLeft(find.byKey(const ValueKey('test-tab-highlight'))).dx;

Future<void> pumpBar(WidgetTester tester, {bool reduceMotion = false}) async {
  tester.view.physicalSize = const Size(411, 891);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: child!,
      ),
      home: const _Harness(),
    ),
  );
}

void main() {
  segmentTests();
  vendorMessagesTest();

  testWidgets('The highlight slides to the tapped tab', (tester) async {
    await pumpBar(tester);
    final start = highlightLeft(tester);
    final target = tester
        .getCenter(find.byKey(const ValueKey('test-tab-Settings')))
        .dx;
    await tester.tap(find.byKey(const ValueKey('test-tab-Settings')));
    await tester.pump(); // starts the slide
    await tester.pump(const Duration(milliseconds: 100));
    // Part way: it moves across rather than jumping.
    final middle = highlightLeft(tester);
    expect(middle, greaterThan(start));
    expect(middle, lessThan(target));
    await tester.pumpAndSettle();
    final highlight = find.byKey(const ValueKey('test-tab-highlight'));
    expect(tester.getCenter(highlight).dx, closeTo(target, 1));
    // The selected tab is announced as selected.
    expect(
      tester.getSemantics(find.byKey(const ValueKey('test-tab-Settings'))),
      isSemantics(isSelected: true, isButton: true, label: 'Settings'),
    );
  });

  testWidgets('Reduced motion moves the highlight without animating', (
    tester,
  ) async {
    await pumpBar(tester, reduceMotion: true);
    await tester.tap(find.byKey(const ValueKey('test-tab-Orders')));
    await tester.pump();
    final target = tester
        .getCenter(find.byKey(const ValueKey('test-tab-Orders')))
        .dx;
    final highlight = find.byKey(const ValueKey('test-tab-highlight'));
    expect(tester.getCenter(highlight).dx, closeTo(target, 1));
  });

  testWidgets('Customer tabs keep the bar visible and every tab works', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: CustomerDashboardPage(
          name: 'Ali',
          repository: CustomerDiscoveryRepository(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bar = find.byKey(const ValueKey('customer-navigation'));
    await tester.tap(find.byKey(const ValueKey('customer-tab-Orders')));
    await tester.pumpAndSettle();
    expect(find.byType(OrderHistoryPage), findsOneWidget);
    expect(bar, findsOneWidget);
    // Sections that are not built yet still open and explain why.
    await tester.tap(find.byKey(const ValueKey('customer-tab-Explore')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Explore is coming soon'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('customer-tab-Settings')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Settings are coming soon'), findsOneWidget);
    // Back to Home keeps its content.
    await tester.tap(find.byKey(const ValueKey('customer-tab-Home')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Welcome back'), findsOneWidget);
    expect(bar, findsOneWidget);
  });

  for (final size in [(320.0, 2.0), (411.0, 1.0)]) {
    testWidgets('Bar fits ${size.$1} wide at ${size.$2}x text', (tester) async {
      tester.view.physicalSize = Size(size.$1, 891);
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
          home: CustomerDashboardPage(
            name: 'Ali',
            repository: CustomerDiscoveryRepository(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}

class _SegmentHarness extends StatefulWidget {
  const _SegmentHarness();
  @override
  State<_SegmentHarness> createState() => _SegmentHarnessState();
}

class _SegmentHarnessState extends State<_SegmentHarness> {
  int selected = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: SlidingSegmentedControl(
        selected: selected,
        onSelected: (i) => setState(() => selected = i),
        segments: const [
          (label: 'Payments', icon: Icons.receipt_long_outlined),
          (label: 'Payouts', icon: Icons.account_balance_outlined),
        ],
      ),
    ),
  );
}

void segmentTests() {
  testWidgets('The segmented control slides and fits large text', (
    tester,
  ) async {
    for (final size in [(320.0, 2.0), (411.0, 1.0)]) {
      tester.view.physicalSize = Size(size.$1, 891);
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
          home: const _SegmentHarness(),
        ),
      );
      final thumb = find.descendant(
        of: find.byType(AnimatedPositioned),
        matching: find.byType(DecoratedBox),
      );
      final start = tester.getTopLeft(thumb).dx;
      await tester.tap(find.text('Payouts'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final middle = tester.getTopLeft(thumb).dx;
      await tester.pumpAndSettle();
      final end = tester.getTopLeft(thumb).dx;
      expect(middle, greaterThan(start));
      expect(middle, lessThan(end));
      expect(tester.takeException(), isNull);
    }
  });
}

void vendorMessagesTest() {
  testWidgets('Vendor Messages is a tab and keeps the bar visible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(411, 891);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: VendorDashboardPage(
          name: 'Aina Kitchen',
          catalog: VendorCatalog(),
          messagingRepository: FakeMessagingRepository(role: ChatRole.vendor),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('vendor-tab-Messages')));
    await tester.pumpAndSettle();
    expect(find.byType(MessagesPage), findsOneWidget);
    expect(find.byKey(const ValueKey('vendor-tab-Home')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('vendor-tab-Home')));
    await tester.pumpAndSettle();
    expect(find.byType(MessagesPage), findsNothing);
  });
}
