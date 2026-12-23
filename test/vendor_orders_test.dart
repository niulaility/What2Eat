import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/vendor/vendor_catalog.dart';
import 'package:what2eat_starter/features/vendor/vendor_dashboard_page.dart';
import 'package:what2eat_starter/features/vendor/vendor_order_preview.dart';
import 'package:what2eat_starter/features/vendor/vendor_order_slips.dart';
import 'package:what2eat_starter/features/vendor/vendor_orders_page.dart';
import 'package:what2eat_starter/features/vendor/vendor_orders_repository.dart';

import 'messaging_repository_test.dart' show jsonResponse, testClient;

final _menu = (id: 'menu-a', session: 'lunch', date: DateTime(2026, 12, 18));

Map<String, dynamic> _row(
  String id,
  int quantity, {
  bool cancelled = false,
  VendorOrderMenu? menu,
}) => {
  'id': id,
  'order_number': 'W2E-$id',
  'menu': {
    'id': (menu ?? _menu).id,
    'meal_session': (menu ?? _menu).session,
    'menu_date': (menu ?? _menu).date.toIso8601String().split('T').first,
  },
  'status': cancelled ? 'cancelled' : 'confirmed',
  'created_at': '2026-12-18T06:00:00Z',
  'confirmed_at': '2026-12-18T06:00:00Z',
  'cancelled_at': cancelled ? '2026-12-18T06:10:00Z' : null,
  'cancellation_reason': cancelled ? 'Customer cancelled' : null,
  'block_number': 'B1',
  'delivery_note': 'Meet at the entrance',
  'total_amount': quantity * 10,
  'order_items': [
    {
      'food_item_id': 'food-a',
      'food_name': 'Rice bowl',
      'quantity': quantity,
      'line_total': quantity * 10,
      'order_item_options': [
        {'group_name': 'Sauce', 'option_name': 'Chilli'},
      ],
    },
  ],
};

class _VendorOrdersFixture extends VendorOrdersRepository {
  final requests = <({String? menuId, bool cancelled, int? limit})>[];

  @override
  Future<List<VendorReceivedOrder>> orders({
    String? menuId,
    bool cancelled = false,
    int? limit,
  }) async {
    requests.add((menuId: menuId, cancelled: cancelled, limit: limit));
    if (menuId == 'menu-b') {
      return cancelled ? [_cancelledOnlyOrder] : [];
    }
    return cancelled
        ? [
            VendorReceivedOrder.fromRow(_row('003', 10, cancelled: true)),
            if (menuId == null) _cancelledOnlyOrder,
          ]
        : [
            VendorReceivedOrder.fromRow(_row('001', 2)),
            VendorReceivedOrder.fromRow(_row('002', 3)),
          ];
  }

  final _cancelledOnlyOrder = VendorReceivedOrder.fromRow(
    _row(
      '004',
      1,
      cancelled: true,
      menu: (id: 'menu-b', session: 'dinner', date: DateTime(2026, 12, 18)),
    ),
  );

  @override
  Future<VendorReceivedOrder> order(String id) async => id == '004'
      ? _cancelledOnlyOrder
      : VendorReceivedOrder.fromRow(_row(id, 10, cancelled: id == '003'));

  @override
  Future<bool> hasUnreadNotifications() async => true;

  @override
  Future<VendorBankDetails?> bankDetails() async => null;

  @override
  void Function() watchNotifications(void Function(String?) onChange) => () {};
}

/// Sends one live "new order" update as soon as a page starts watching.
class _LiveOrdersFixture extends _VendorOrdersFixture {
  @override
  void Function() watchNotifications(void Function(String?) onChange) {
    Future<void>.microtask(() => onChange('new_order'));
    return () {};
  }
}

int pdfPages(Uint8List bytes) =>
    RegExp(r'/Type\s*/Page\b').allMatches(latin1.decode(bytes)).length;

void main() {
  testWidgets('preview opens the preparation summary and sample order slips', (
    tester,
  ) async {
    final preview = VendorOrderPreview(now: _menu.date);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VendorOrdersPage(repository: preview)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('vendor-menu-orders-preview-lunch')),
    );
    await tester.pumpAndSettle();

    final slipButton = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('vendor-order-slips')),
    );
    expect(slipButton.onPressed, isNotNull);
    expect(find.text('W2E-1042'), findsOneWidget);
    await tester.tap(find.text('Preparation summary'));
    await tester.pumpAndSettle();
    expect(find.text('2 confirmed orders'), findsOneWidget);
    expect(find.text('Preview · Sample vendor data'), findsOneWidget);
  });

  test(
    'vendor preview works without Supabase and keeps demo changes in memory',
    () async {
      final sample = VendorOrderPreview(now: _menu.date);
      final menu = (await sample.orders()).first.menu;
      final confirmed = await sample.orders(menuId: menu.id);
      expect(confirmed, hasLength(2));
      expect(
        (await sample.orders(
          menuId: menu.id,
          cancelled: true,
        )).single.cancelled,
        true,
      );
      expect(confirmed.every((order) => order.menu.id == menu.id), true);
      final notices = await sample.notifications();
      expect(
        notices.map((notice) => notice.type),
        unorderedEquals([
          'new_order',
          'order_cancelled',
          'payout_processing',
          'payout_completed',
        ]),
      );
      for (final notice in notices) {
        await sample.markRead(notice.id);
      }
      expect(await sample.hasUnreadNotifications(), false);
      const bank = (
        bank: 'Example Bank',
        bankCode: 'MY_MAYBANK',
        accountType: 'individual',
        holder: 'Demo Vendor',
        number: '000111222',
      );
      await sample.saveBankDetails(bank);
      expect(await sample.bankDetails(), bank);
      expect(await VendorOrderPreview().bankDetails(), isNot(bank));
    },
  );

  test(
    'kitchen report adds quantities per add-on and only prints confirmed slips',
    () async {
      final orders = [
        VendorReceivedOrder.fromRow(_row('001', 2)),
        VendorReceivedOrder.fromRow(_row('002', 3)),
        VendorReceivedOrder.fromRow(_row('003', 10, cancelled: true)),
      ];
      final totals = vendorPreparationTotals(orders);
      final bowl = totals[(id: 'food-a', name: 'Rice bowl')]!;
      expect(bowl.quantity, 5);
      expect(bowl.options, {(group: 'Sauce', name: 'Chilli'): 5});
      // The cancelled order is left out of every layout.
      expect(vendorSlipOrders(orders).map((o) => o.number), [
        'W2E-001',
        'W2E-002',
      ]);
      final receipts = await buildVendorOrderSlips(orders);
      expect(latin1.decode(receipts), startsWith('%PDF-'));
      // One receipt per order, one A4 sheet per order, or both on one sheet.
      expect(pdfPages(receipts), 2);
      expect(
        pdfPages(
          await buildVendorOrderSlips(
            orders,
            layout: VendorSlipLayout.onePerPage,
          ),
        ),
        2,
      );
      expect(
        pdfPages(
          await buildVendorOrderSlips(orders, layout: VendorSlipLayout.compact),
        ),
        1,
      );
    },
  );

  testWidgets('Order slips opens every confirmed slip to view and download', (
    tester,
  ) async {
    final preview = VendorOrderPreview(now: _menu.date);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VendorOrdersPage(repository: preview)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('vendor-menu-orders-preview-lunch')),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('vendor-order-slips'));
    expect(
      find.descendant(of: button, matching: find.text('Order slips (2)')),
      findsOneWidget,
    );
    await tester.tap(button);
    // Building the PDF and the preview run outside the test clock.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final page = tester.widget<VendorOrderSlipsPage>(
      find.byType(VendorOrderSlipsPage),
    );
    expect(page.orders, hasLength(2));
    expect(page.preview, isTrue);
    expect(find.text('Order slips (2)'), findsWidgets);
    expect(find.text('Download PDF'), findsOneWidget);
    // Receipt is the default; the other layouts can be chosen.
    expect(find.textContaining('80 mm receipt printer'), findsOneWidget);
    await tester.tap(find.text('Compact'));
    await tester.pump();
    expect(find.textContaining('Cut along the dashed lines'), findsOneWidget);
    await tester.tap(find.text('Full page'));
    await tester.pump();
    expect(find.textContaining('One order per A4 sheet'), findsOneWidget);
  });

  testWidgets('a live new order refreshes the list without an error', (
    tester,
  ) async {
    final repository = _LiveOrdersFixture();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VendorOrdersPage(repository: repository, menu: _menu),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Loaded once on open and again for the live update.
    expect(repository.requests.where((r) => !r.cancelled), hasLength(2));
    expect(find.text('W2E-001'), findsOneWidget);
  });

  for (final size in [(320.0, 2.0), (411.0, 1.0)]) {
    testWidgets('slips page fits ${size.$1} wide at ${size.$2}x text', (
      tester,
    ) async {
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
          home: VendorOrderSlipsPage(
            orders: [VendorReceivedOrder.fromRow(_row('001', 2))],
            menu: _menu,
          ),
        ),
      );
      await tester.pump();
      for (final label in ['Compact', 'Full page', 'Receipt']) {
        await tester.tap(find.text(label));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('one order can be printed on its own from its details', (
    tester,
  ) async {
    final repository = _VendorOrdersFixture();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VendorOrdersPage(repository: repository, menu: _menu),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('W2E-002'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('print-order-slip')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final page = tester.widget<VendorOrderSlipsPage>(
      find.byType(VendorOrderSlipsPage),
    );
    expect(page.orders.single.number, 'W2E-002');
    expect(find.text('Slip W2E-002'), findsOneWidget);
    // Back on the list, a cancelled order has nothing to print.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator
      ..pop()
      ..pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('W2E-003'));
    await tester.pumpAndSettle();
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.byKey(const ValueKey('print-order-slip')), findsNothing);
  });

  testWidgets('the slips page remembers the last layout', (tester) async {
    Widget slips() => MaterialApp(
      home: VendorOrderSlipsPage(
        orders: [VendorReceivedOrder.fromRow(_row('001', 1))],
        menu: _menu,
      ),
    );
    await tester.pumpWidget(slips());
    await tester.pump();
    await tester.tap(find.text('Full page'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(slips());
    await tester.pump();
    expect(find.textContaining('On one A4 sheet'), findsOneWidget);
    // Leave the default for other tests.
    await tester.tap(find.text('Receipt'));
    await tester.pump();
  });

  test('slips are sorted by delivery block and fill several pages', () async {
    VendorReceivedOrder order(String id, String block) =>
        VendorReceivedOrder.fromRow({..._row(id, 1), 'block_number': block});
    final sorted = vendorSlipOrders([
      order('003', 'M2'),
      order('001', 'b1'),
      order('002', 'M2'),
    ]);
    expect(sorted.map((o) => o.number), ['W2E-001', 'W2E-002', 'W2E-003']);
    final many = [
      for (var i = 0; i < 40; i++) order('$i'.padLeft(3, '0'), 'B1'),
    ];
    final pages = pdfPages(
      await buildVendorOrderSlips(many, layout: VendorSlipLayout.compact),
    );
    // Several slips per sheet: far fewer pages than orders.
    expect(pages, greaterThan(1));
    expect(pages, lessThan(20));
    expect(
      vendorSlipsFileName(_menu),
      'what2eat-order-slips-2026-12-18-lunch-receipts.pdf',
    );
    expect(
      vendorSlipsFileName(
        _menu,
        preview: true,
        layout: VendorSlipLayout.compact,
      ),
      'what2eat-sample-order-slips-2026-12-18-lunch-a4-compact.pdf',
    );
  });

  test('very long orders and unusual characters still produce slips', () async {
    final long = VendorReceivedOrder.fromRow({
      ..._row('001', 1),
      'delivery_note': 'Tolong letak di pintu 🙏 谢谢',
      'order_items': [
        for (var i = 0; i < 70; i++)
          {
            'food_item_id': 'food-$i',
            'food_name': 'Nasi lemak $i',
            'quantity': 1,
            'line_total': 5,
            'order_item_options': [
              {'group_name': 'Sambal', 'option_name': 'Pedas'},
            ],
          },
      ],
    });
    // A receipt just grows longer; A4 layouts continue on the next sheet.
    for (final layout in VendorSlipLayout.values) {
      final pdf = await buildVendorOrderSlips([long], layout: layout);
      expect(latin1.decode(pdf), startsWith('%PDF-'));
      expect(
        pdfPages(pdf),
        layout == VendorSlipLayout.receipt ? 1 : greaterThan(1),
      );
    }
    // A menu without confirmed orders still gives a valid document.
    expect(
      latin1.decode(await buildVendorOrderSlips(const [])),
      startsWith('%PDF-'),
    );
  });

  test(
    'requests scope orders and bank writes to the signed-in vendor',
    () async {
      final client = await testClient((request) async {
        final query = request.url.queryParameters;
        switch ((request.method, request.url.pathSegments.last)) {
          case ('GET', 'vendors'):
            return jsonResponse([
              {'id': 'vendor-a'},
            ]);
          case ('GET', 'orders'):
            expect(query['vendor_id'], 'eq.vendor-a');
            expect(query['menu_id'], 'eq.menu-a');
            expect(query['status'], 'eq.cancelled');
            return jsonResponse([_row('003', 10, cancelled: true)]);
          case ('POST', 'vendor_bank_accounts'):
            expect(query['on_conflict'], 'vendor_id');
            expect(jsonDecode(request.body), {
              'vendor_id': 'vendor-a',
              'bank_name': 'Test Bank',
              'account_holder_name': 'Test Account',
              'account_number': '000123456',
            });
            return jsonResponse(null, status: 201);
          default:
            fail('Unexpected request ${request.method} ${request.url}');
        }
      });
      final repository = VendorOrdersRepository(client);
      final result = await repository.orders(menuId: _menu.id, cancelled: true);
      expect(result.single.items.single.options.single.name, 'Chilli');
      expect(result.single.cancelled, true);
      await repository.saveBankDetails((
        bank: 'Test Bank',
        bankCode: 'MY_MAYBANK',
        accountType: 'individual',
        holder: 'Test Account',
        number: '000123456',
      ));
    },
  );

  test('loads vendor notices and updates only the read timestamp', () async {
    final client = await testClient((request) async {
      final query = request.url.queryParameters;
      switch ((request.method, request.url.pathSegments.last)) {
        case ('GET', 'vendors'):
          return jsonResponse([
            {'id': 'vendor-a'},
          ]);
        case ('GET', 'notifications'):
          expect(query['recipient_id'], startsWith('eq.'));
          expect(query['type'], contains('new_order'));
          expect(query['type'], contains('order_cancelled'));
          expect(query['type'], contains('payout_processing'));
          expect(query['type'], contains('payout_completed'));
          return jsonResponse([
            {
              'id': 'notice-a',
              'type': 'payout_completed',
              'title': 'Payout completed',
              'body': 'Your payout was transferred.',
              'reference_id': 'payout-a',
              'created_at': '2026-12-18T06:00:00Z',
              'read_at': null,
            },
          ]);
        case ('PATCH', 'notifications'):
          expect(query['recipient_id'], startsWith('eq.'));
          expect(query['id'], 'eq.notice-a');
          expect(query['read_at'], 'is.null');
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          expect(payload.keys, ['read_at']);
          expect(DateTime.parse(payload['read_at'] as String).isUtc, true);
          return jsonResponse(null, status: 200);
        default:
          fail('Unexpected request ${request.method} ${request.url}');
      }
    });
    final repository = VendorOrdersRepository(client);
    final notice = (await repository.notifications()).single;
    expect(notice.type, 'payout_completed');
    expect(notice.unread, true);
    await repository.markRead(notice.id);
  });

  testWidgets(
    'avatar opens Settings and the Orders tab holds the vendor order flow',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _VendorOrdersFixture();
      final catalog = VendorCatalog();
      addTearDown(catalog.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VendorDashboardPage(
            name: 'Aina Kitchen',
            catalog: catalog,
            ordersRepository: repository,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Latest received orders'), findsOneWidget);
      final latestOrder = find.byKey(const ValueKey('vendor-home-order-001'));
      Finder inLatestOrder(Finder child) =>
          find.descendant(of: latestOrder, matching: child);
      final orderNumber = inLatestOrder(find.text('W2E-001'));
      final total = inLatestOrder(find.text('RM 20.00'));
      final meal = inLatestOrder(find.text('Lunch · 18 Dec 2026'));
      final received = inLatestOrder(find.textContaining('Received '));
      expect(tester.getTopLeft(total).dy, tester.getTopLeft(orderNumber).dy);
      expect(
        tester.getTopLeft(total).dx,
        greaterThan(tester.getTopLeft(orderNumber).dx),
      );
      expect(
        tester.getTopLeft(meal).dy,
        greaterThan(tester.getTopLeft(orderNumber).dy),
      );
      expect(
        tester.getTopLeft(received).dy,
        greaterThan(tester.getTopLeft(meal).dy),
      );
      expect(repository.requests.first.limit, 3);
      await tester.ensureVisible(latestOrder);
      await tester.tap(latestOrder);
      await tester.pumpAndSettle();
      expect(find.text('Order details'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('vendor-tab-Settings')), findsNothing);
      await tester.tap(find.byTooltip('Account options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Payout bank account'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      final ordersTab = find.byKey(const ValueKey('vendor-tab-Orders'));
      await tester.tap(ordersTab);
      await tester.pumpAndSettle();
      expect(find.text('Lunch · 18 Dec 2026'), findsOneWidget);
      expect(find.text('Total orders · 2 · 1 cancelled'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('vendor-menu-orders-menu-b')));
      await tester.pumpAndSettle();
      expect(find.text('No confirmed orders'), findsOneWidget);
      expect(find.text('W2E-004'), findsOneWidget);
      await tester.tap(find.text('Preparation summary'));
      await tester.pumpAndSettle();
      expect(find.text('No confirmed food items to prepare'), findsOneWidget);
      expect(find.textContaining('Rice bowl'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('All menus'), findsNothing);
      expect(find.text('Confirmed'), findsNothing);
      expect(find.text('Cancelled'), findsNothing);
      expect(find.text('W2E-001'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('vendor-menu-orders-menu-a')));
      await tester.pumpAndSettle();
      expect(find.text('W2E-001'), findsOneWidget);
      expect(find.text('W2E-002'), findsOneWidget);
      expect(
        repository.requests,
        containsAll([
          (menuId: 'menu-a', cancelled: false, limit: null),
          (menuId: 'menu-a', cancelled: true, limit: null),
        ]),
      );
      expect(find.text('Cancelled orders · 1'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Cancelled orders · 1')).dy,
        greaterThan(tester.getTopLeft(find.text('W2E-002')).dy),
      );
      await tester.tap(find.text('Preparation summary'));
      await tester.pumpAndSettle();
      expect(find.text('2 confirmed orders'), findsOneWidget);
      expect(find.text('5 × Rice bowl'), findsOneWidget);
      expect(find.text('5 × Sauce · Chilli'), findsOneWidget);
      expect(repository.requests.last, (
        menuId: 'menu-a',
        cancelled: false,
        limit: null,
      ));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('W2E-003'));
      await tester.pumpAndSettle();
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Customer cancelled'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('W2E-001'));
      await tester.pumpAndSettle();
      expect(find.text('Delivery block B1'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('vendor-tab-Menus')));
      await tester.pumpAndSettle();
      final viewOrders = find.text('View orders').first;
      await tester.ensureVisible(viewOrders);
      await tester.tap(viewOrders);
      await tester.pumpAndSettle();
      expect(ordersTab, findsNothing);
      expect(find.text('Preparation summary'), findsOneWidget);
      expect(repository.requests.last.menuId, isNotNull);
    },
  );
}
