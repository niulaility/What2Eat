import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/cart_models.dart';

class OrderFailure implements Exception {
  const OrderFailure(this.message);
  final String message;
}

/// What the payment page needs to know about an order, as saved in the
/// database.
class OrderPaymentState {
  const OrderPaymentState({
    required this.status,
    required this.totalCents,
    required this.paymentExpiresAt,
    required this.orderClosingAt,
    this.lastMethod,
  });

  /// `orders.status`: pending_payment, confirmed, cancelled or expired.
  final String status;
  final int totalCents;
  final DateTime paymentExpiresAt, orderClosingAt;

  /// The method of the customer's latest payment attempt, if any.
  final PaymentMethodOption? lastMethod;

  bool get isPendingPayment => status == 'pending_payment';

  /// Time left to pay: until the payment deadline or the menu closes,
  /// whichever comes first.
  Duration timeLeftAt(DateTime now) {
    final deadline = paymentExpiresAt.isBefore(orderClosingAt)
        ? paymentExpiresAt
        : orderClosingAt;
    final remaining = deadline.difference(now);
    return !isPendingPayment || remaining.isNegative ? Duration.zero : remaining;
  }
}

/// Reads the customer's orders and payments. Row-level security limits every
/// query to the signed-in customer's own orders.
class OrderRepository {
  OrderRepository({this.client});

  final SupabaseClient? client;

  SupabaseClient get _db => client ?? Supabase.instance.client;

  static const _timeout = Duration(seconds: 20);

  /// The order's status, total, payment deadline and latest payment method.
  Future<OrderPaymentState> loadPaymentState(String orderId) async {
    try {
      final row = await _db
          .from('orders')
          .select(
            'status,total_amount,payment_expires_at,'
            'menu:menus(order_closing_at),'
            'payments(method,created_at)',
          )
          .eq('id', orderId)
          .maybeSingle()
          .timeout(_timeout);
      if (row == null) throw const OrderFailure('Order not found.');

      final payments = [
        for (final payment in row['payments'] as List<dynamic>? ?? [])
          Map<String, dynamic>.from(payment as Map),
      ]..sort(
          (a, b) =>
              (b['created_at'] as String).compareTo(a['created_at'] as String),
        );
      final menu = row['menu'] as Map<String, dynamic>?;
      return OrderPaymentState(
        status: row['status'] as String,
        totalCents: ((row['total_amount'] as num) * 100).round(),
        paymentExpiresAt:
            DateTime.parse(row['payment_expires_at'] as String).toLocal(),
        orderClosingAt: DateTime.parse(
          menu?['order_closing_at'] as String? ??
              row['payment_expires_at'] as String,
        ).toLocal(),
        lastMethod: payments.isEmpty
            ? null
            : PaymentMethodOption.fromDb(payments.first['method'] as String?),
      );
    } on OrderFailure {
      rethrow;
    } catch (error) {
      debugPrint('OrderRepository: $error');
      throw OrderFailure(
        kDebugMode
            ? 'Could not load your order. Please try again.\n[$error]'
            : 'Could not load your order. Please try again.',
      );
    }
  }
}
