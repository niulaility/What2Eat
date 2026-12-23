import 'package:flutter/material.dart';

import '../../student/models/customer_discovery_models.dart';
import '../../student/theme/what2eat_theme.dart';
import 'cart_models.dart';

/// Customer-facing name and colours of each order status.
enum OrderHistoryStatus {
  awaitingPayment('Awaiting payment'),
  confirmed('Confirmed'),
  cancelled('Cancelled'),
  expired('Expired');

  const OrderHistoryStatus(this.label);
  final String label;

  ({Color background, Color foreground}) get colors => switch (this) {
    awaitingPayment => (
      background: const Color(0xFFFFF0C0),
      foreground: const Color(0xFF765D12),
    ),
    confirmed => (
      background: What2EatTheme.softSurfaceAlt,
      foreground: What2EatTheme.forestGreen,
    ),
    cancelled => (
      background: const Color(0xFFFCEAE7),
      foreground: const Color(0xFFA3342D),
    ),
    expired => (
      background: const Color(0xFFF1F1EF),
      foreground: What2EatTheme.mutedText,
    ),
  };
}

/// One of the customer's orders, as saved in the database.
class OrderHistoryEntry {
  const OrderHistoryEntry({
    required this.id,
    required this.orderNumber,
    required this.vendorId,
    required this.vendorName,
    required this.menuId,
    required this.orderOpeningAt,
    required this.orderClosingAt,
    required this.session,
    required this.menuDate,
    required this.status,
    required this.lines,
    required this.totalCents,
    this.voucherCents = 0,
    required this.deliveryTimeRange,
    required this.blockNumber,
    required this.placedAt,
    this.deliveryNote,
    this.paymentMethod,
    this.paidAt,
    this.payBy,
    this.cancellationReason,
  });

  /// The `orders` row id.
  final String id;

  /// `vendors.id` (for messaging the vendor) and `menus.id`.
  final String vendorId, menuId;

  /// The menu's ordering window.
  final DateTime orderOpeningAt, orderClosingAt;
  final String orderNumber, vendorName, blockNumber, deliveryTimeRange;
  final MealSession session;
  final DateTime menuDate, placedAt;
  final OrderHistoryStatus status;
  final List<CartLine> lines;
  final String? deliveryNote, cancellationReason;
  final PaymentMethodOption? paymentMethod;
  final DateTime? paidAt, payBy;

  /// `orders.total_amount`, in cents: what was paid online.
  final int totalCents;

  /// `orders.voucher_amount`, in cents: what a voucher paid.
  final int voucherCents;

  /// The full order value.
  int get orderValueCents => totalCents + voucherCents;

  int get itemCount => lines.fold(0, (sum, l) => sum + l.quantity);

  /// For reopening the payment page of an order awaiting payment.
  PlacedOrder toPlacedOrder() => PlacedOrder(
    id: id,
    orderNumber: orderNumber,
    vendorName: vendorName,
    window: MenuSessionWindow(
      menuId: menuId,
      session: session,
      menuDate: menuDate,
      orderOpeningAt: orderOpeningAt,
      orderClosingAt: orderClosingAt,
    ),
    deliveryTimeRange: deliveryTimeRange,
    lines: lines,
    totalCents: totalCents,
    voucherCents: voucherCents,
    details: CheckoutDetails(
      blockNumber: blockNumber,
      deliveryNote: deliveryNote,
    ),
    placedAt: placedAt,
    paymentExpiresAt: payBy ?? placedAt,
  );
}
