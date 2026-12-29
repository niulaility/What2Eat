import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:what2eat_starter/features/vendor/vendor_catalog.dart';
import 'package:what2eat_starter/features/vendor/vendor_dashboard_page.dart';
import 'package:what2eat_starter/features/vendor/vendor_delivery_page.dart';
import 'package:what2eat_starter/features/vendor/vendor_order_preview.dart';

void main() {
  testWidgets('plans grouped checkpoints and completes them out of sequence', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = File('test/fixtures/profile-test.jpg').readAsBytesSync();
    final route = VendorDeliveryPreview(['N24', ' n24 ', 'M26']);
    await tester.pumpWidget(
      MaterialApp(
        home: VendorDeliveryPage(
          menuLabel: 'Lunch',
          preview: route,
          pickPhoto: (_) async => XFile.fromData(bytes, name: 'evidence.jpg'),
        ),
      ),
    );
    final first = find.byKey(const ValueKey('delivery-stop-N24'));
    final second = find.byKey(const ValueKey('delivery-stop-M26'));
    expect(first, findsOneWidget);
    final orderCount = find.descendant(
      of: first,
      matching: find.text('2 orders'),
    );
    final checkpoint = find.descendant(of: first, matching: find.text('N24'));
    expect(tester.getCenter(orderCount).dy, tester.getCenter(checkpoint).dy);
    expect(
      tester.getCenter(orderCount).dx,
      greaterThan(tester.getCenter(checkpoint).dx),
    );
    expect(
      tester.getTopLeft(orderCount).dx - tester.getTopRight(checkpoint).dx,
      closeTo(8, 1),
    );

    await tester.tap(find.byTooltip('Move M26 up'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(second).dy, lessThan(tester.getTopLeft(first).dy));

    final start = find.widgetWithText(FilledButton, 'Start Delivery');
    final sharing = find.text('Share driver location');
    expect(find.text('Plan your route'), findsOneWidget);
    expect(find.text('Delivery checkpoints'), findsNothing);
    expect(find.textContaining('You can deliver in any order'), findsNothing);
    expect(
      tester.getTopLeft(sharing).dy,
      greaterThan(tester.getBottomLeft(first).dy),
    );
    expect(
      tester.getTopLeft(start).dy,
      greaterThan(tester.getBottomLeft(sharing).dy),
    );
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    await tester.ensureVisible(sharing);
    await tester.tap(sharing);
    await tester.pumpAndSettle();
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.text('Delivery in progress'), findsOneWidget);

    Future<void> completeStop(Finder stop, {String? note}) async {
      final addProof = find.descendant(
        of: stop,
        matching: find.text('Add delivery proof'),
      );
      await tester.ensureVisible(addProof);
      await tester.tap(addProof);
      await tester.pumpAndSettle();
      final takePhoto = find.widgetWithText(OutlinedButton, 'Take photo');
      final choosePhoto = find.widgetWithText(OutlinedButton, 'Choose photo');
      final complete = find.widgetWithText(FilledButton, 'Complete checkpoint');
      expect(
        tester.getSize(takePhoto).width,
        tester.getSize(choosePhoto).width,
      );
      expect(tester.getRect(takePhoto).left, tester.getRect(complete).left);
      expect(tester.getRect(choosePhoto).right, tester.getRect(complete).right);
      expect(tester.widget<FilledButton>(complete).onPressed, isNull);
      await tester.runAsync(() async {
        await tester.tap(find.text('Choose photo'));
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pumpAndSettle();
      if (note != null) {
        await tester.enterText(find.byType(TextField), note);
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(complete);
      await tester.tap(complete);
      await tester.pumpAndSettle();
    }

    await completeStop(first, note: 'Left at the lobby table');
    expect(find.text('1 of 2 checkpoints completed'), findsOneWidget);
    expect(find.text('Left at the lobby table'), findsNothing);
    final photo = find.descendant(of: first, matching: find.byType(Image));
    final tick = find.descendant(
      of: first,
      matching: find.byIcon(Icons.check_circle),
    );
    expect(tester.getSize(photo), const Size(40, 40));
    expect(tester.getCenter(photo).dx, lessThan(tester.getCenter(tick).dx));
    await completeStop(second);
    expect(find.text('Delivery complete'), findsOneWidget);
    expect(find.text('2 of 2 checkpoints completed'), findsOneWidget);
    expect(find.text('Location sharing active in preview'), findsNothing);
  });

  testWidgets(
    'sharing and Start Delivery stay pinned while the route scrolls',
    (tester) async {
      tester.view.physicalSize = const Size(390, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: VendorDeliveryPage(
            menuLabel: 'Lunch',
            preview: VendorDeliveryPreview(
              List.generate(20, (index) => 'N${index + 1}'),
            ),
          ),
        ),
      );
      final route = find.byType(ListView);
      final sharing = find.text('Share driver location');
      final start = find.widgetWithText(FilledButton, 'Start Delivery');
      final sharingPosition = tester.getCenter(sharing);
      final startPosition = tester.getCenter(start);
      final firstStop = find.text('N1');
      final firstPosition = tester.getCenter(firstStop);

      await tester.drag(route, const Offset(0, -280));
      await tester.pumpAndSettle();
      expect(tester.getCenter(firstStop).dy, lessThan(firstPosition.dy));
      expect(tester.getCenter(sharing), sharingPosition);
      expect(tester.getCenter(start), startPosition);

      await tester.drag(route, const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(tester.getCenter(sharing), sharingPosition);
      expect(tester.getCenter(start), startPosition);
      await tester.tap(sharing);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
    },
  );

  testWidgets(
    'Orders footers and preview notification open the same checkpoint draft',
    (tester) async {
      tester.view.physicalSize = const Size(430, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.now();
      final catalog = VendorCatalog()
        ..replaceMenus([
          VendorMenu(
            id: 'preview-lunch',
            date: now,
            session: VendorMealSession.lunch,
            openingAt: now.subtract(const Duration(hours: 2)),
            closingAt: now.subtract(const Duration(hours: 1)),
            deliveryStart: 750,
            deliveryEnd: 780,
            foodIds: const [],
            isPublished: true,
          ),
        ]);
      addTearDown(catalog.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: VendorDashboardPage(
            name: 'Test vendor',
            catalog: catalog,
            ordersRepository: VendorOrderPreview(now: now),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Notifications, unread updates'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Menu ordering closed'));
      await tester.pumpAndSettle();
      expect(find.text('Manage delivery'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Move N28 up'));
      await tester.tap(find.byTooltip('Move N28 up'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('vendor-tab-Menus')));
      await tester.pumpAndSettle();
      final manage = find.byKey(
        const ValueKey('manage-delivery-preview-lunch'),
      );
      expect(manage, findsNothing);
      await tester.tap(find.byKey(const ValueKey('vendor-tab-Orders')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('vendor-menu-orders-preview-lunch')),
      );
      await tester.pumpAndSettle();
      expect(manage, findsOneWidget);
      expect(
        find.ancestor(of: manage, matching: find.byType(ListView)),
        findsNothing,
      );
      final confirmed = find.byKey(const ValueKey('vendor-order-1042'));
      await tester.ensureVisible(confirmed);
      await tester.tap(confirmed);
      await tester.pumpAndSettle();
      expect(find.text('Order details'), findsOneWidget);
      expect(find.text('Manage Delivery'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(manage);
      await tester.pumpAndSettle();
      expect(find.text('Manage delivery'), findsOneWidget);
      final n28 = find.byKey(const ValueKey('delivery-stop-N28'));
      expect(
        find.descendant(of: n28, matching: find.text('1')),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      final cancelled = find.byKey(const ValueKey('vendor-order-1040'));
      await tester.ensureVisible(cancelled);
      await tester.tap(cancelled);
      await tester.pumpAndSettle();
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.text('Manage Delivery'), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('vendor-menu-orders-preview-dinner')),
      );
      await tester.pumpAndSettle();
      final olderMenu = find.byKey(
        const ValueKey('manage-delivery-preview-dinner'),
      );
      expect(olderMenu, findsOneWidget);
      expect(
        find.ancestor(of: olderMenu, matching: find.byType(ListView)),
        findsNothing,
      );
      await tester.tap(olderMenu);
      await tester.pumpAndSettle();
      expect(find.text('Manage delivery'), findsOneWidget);
      expect(
        find.textContaining('Sample orders and simulated sharing'),
        findsOneWidget,
      );
    },
  );
}
