import 'package:flutter/material.dart';

import '../../student/models/customer_discovery_models.dart';

/// One customization choice saved with a cart line.
class CartLineOption {
  const CartLineOption({
    required this.groupId,
    required this.groupTitle,
    required this.optionId,
    required this.optionName,
    required this.priceDelta,
  });

  final String groupId, groupTitle, optionId, optionName;
  final double priceDelta;
}

/// A food with one set of customizations. The same food with different
/// customizations is a separate line.
class CartLine {
  CartLine({
    required this.id,
    required this.item,
    required this.options,
    required this.quantity,
  });

  final String id;
  final MenuItem item;
  final List<CartLineOption> options;
  int quantity;

  int get unitPriceCents =>
      (item.price * 100).round() +
      options.fold(0, (sum, o) => sum + (o.priceDelta * 100).round());
  int get lineTotalCents => unitPriceCents * quantity;
}

/// A customer's cart for exactly one menu (one vendor, date and meal session).
class MenuCart {
  MenuCart({
    required this.vendor,
    required this.window,
    required this.deliveryTimeRange,
  });

  final VendorProfile vendor;
  final MenuSessionWindow window;
  final String deliveryTimeRange;
  final List<CartLine> lines = [];

  String get menuId => window.menuId;
  int get itemCount => lines.fold(0, (sum, l) => sum + l.quantity);
  int get totalCents => lines.fold(0, (sum, l) => sum + l.lineTotalCents);
  bool get isEmpty => lines.isEmpty;
}

/// The payment methods, matching the database's `payment_method` values.
enum PaymentMethodOption {
  onlineBanking('Online banking', Icons.account_balance_outlined, 'online_banking'),
  card('Card', Icons.credit_card_outlined, 'card'),
  ewallet('E-wallet', Icons.account_balance_wallet_outlined, 'ewallet');

  const PaymentMethodOption(this.label, this.icon, this.dbValue);
  final String label;
  final IconData icon;

  /// The value saved in `payments.method`.
  final String dbValue;

  static PaymentMethodOption? fromDb(String? value) {
    for (final method in values) {
      if (method.dbValue == value) return method;
    }
    return null;
  }
}

/// One of the customer's vouchers for a vendor (from a cancelled order).
class CustomerVoucher {
  const CustomerVoucher({
    required this.id,
    required this.balanceCents,
    required this.createdAt,
  });

  /// The `vouchers` row id.
  final String id;

  /// What is left to spend.
  final int balanceCents;
  final DateTime createdAt;
}

/// Checkout details entered by the customer.
class CheckoutDetails {
  const CheckoutDetails({required this.blockNumber, this.deliveryNote});

  final String blockNumber;
  final String? deliveryNote;
}

/// A placed order, as saved in the database by place_order().
class PlacedOrder {
  const PlacedOrder({
    required this.id,
    required this.orderNumber,
    required this.vendorName,
    required this.window,
    required this.deliveryTimeRange,
    required this.lines,
    required this.totalCents,
    required this.details,
    required this.placedAt,
    required this.paymentExpiresAt,
    this.voucherCents = 0,
  });

  /// The `orders` row id.
  final String id;
  final String orderNumber, vendorName, deliveryTimeRange;
  final MenuSessionWindow window;
  final List<CartLine> lines;

  /// `orders.total_amount`: what is paid online, after any voucher.
  final int totalCents;

  /// `orders.voucher_amount`: what a voucher paid.
  final int voucherCents;
  final CheckoutDetails details;
  final DateTime placedAt, paymentExpiresAt;

  int get itemCount => lines.fold(0, (sum, l) => sum + l.quantity);
}

/// A successfully paid order ('confirmed').
class ConfirmedOrder {
  const ConfirmedOrder({
    required this.order,
    required this.paymentMethod,
    required this.paidAt,
  });

  final PlacedOrder order;
  /// Null when a voucher paid the whole order.
  final PaymentMethodOption? paymentMethod;
  final DateTime paidAt;
}

String formatRm(int cents) => 'RM ${(cents / 100).toStringAsFixed(2)}';

String formatClock(DateTime value) =>
    '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

String formatMenuDate(DateTime value) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${value.day} ${months[value.month - 1]} ${value.year}';
}
