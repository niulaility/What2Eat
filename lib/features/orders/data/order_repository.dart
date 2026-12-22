import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../student/models/customer_discovery_models.dart';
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
    this.lastPaymentStatus,
    this.hasSucceededPayment = false,
  });

  /// `orders.status`: pending_payment, confirmed, cancelled or expired.
  final String status;
  final int totalCents;
  final DateTime paymentExpiresAt, orderClosingAt;

  /// The method of the customer's latest payment attempt, if any.
  final PaymentMethodOption? lastMethod;

  /// `payments.status` of the latest attempt: pending, succeeded or failed.
  final String? lastPaymentStatus;

  /// A payment went through. If the order isn't confirmed (it expired, or
  /// the menu closed first), the money is being refunded.
  final bool hasSucceededPayment;

  bool get isConfirmed => status == 'confirmed';

  /// Paid, but too late to confirm the order: refund in progress.
  bool get isRefunding => hasSucceededPayment && !isConfirmed;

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

/// A Xendit payment page created for one payment attempt.
class PaymentLink {
  const PaymentLink({
    required this.paymentId,
    required this.url,
    required this.method,
    this.expiresAt,
  });

  /// The `payments` row id.
  final String paymentId;
  final Uri url;
  final PaymentMethodOption method;
  final DateTime? expiresAt;

  bool isUsableAt(DateTime now) => expiresAt == null || now.isBefore(expiresAt!);
}

/// Reads the customer's orders and payments. Row-level security limits every
/// query to the signed-in customer's own orders.
class OrderRepository {
  OrderRepository({this.client});

  final SupabaseClient? client;

  SupabaseClient get _db => client ?? Supabase.instance.client;

  static const _timeout = Duration(seconds: 20);

  /// Starts paying [orderId] with [method]: the `xendit-create-payment`
  /// function saves a pending payment (`start_payment()`) and creates a
  /// Xendit payment page showing only that method's channels.
  Future<PaymentLink> startPayment({
    required String orderId,
    required PaymentMethodOption method,
  }) async {
    const fallback = 'Could not open the payment page. Please try again.';
    Object? data;
    try {
      final response = await _db.functions
          .invoke(
            'xendit-create-payment',
            body: {'order_id': orderId, 'method': method.dbValue},
          )
          .timeout(_timeout);
      data = response.data;
    } on FunctionException catch (error) {
      debugPrint('OrderRepository: ${error.status} ${error.details}');
      // The function's errors (order expired, menu closed...) are written
      // for customers.
      final details = error.details;
      throw OrderFailure(
        details is Map && details['error'] is String
            ? details['error'] as String
            : fallback,
      );
    } catch (error) {
      debugPrint('OrderRepository: $error');
      throw OrderFailure(kDebugMode ? '$fallback\n[$error]' : fallback);
    }

    final body = data is Map ? data : const <String, dynamic>{};
    final url = Uri.tryParse('${body['payment_link_url']}');
    final paymentId = body['payment_id'];
    if (url == null || !url.isScheme('https') || paymentId is! String) {
      throw const OrderFailure(fallback);
    }
    return PaymentLink(
      paymentId: paymentId,
      url: url,
      method: method,
      expiresAt: DateTime.tryParse('${body['expires_at']}')?.toLocal(),
    );
  }

  /// The order's status, total, payment deadline and latest payment method.
  Future<OrderPaymentState> loadPaymentState(String orderId) async {
    try {
      final row = await _db
          .from('orders')
          .select(
            'status,total_amount,payment_expires_at,'
            'menu:menus(order_closing_at),'
            'payments(method,status,created_at)',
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
        lastPaymentStatus:
            payments.isEmpty ? null : payments.first['status'] as String?,
        hasSucceededPayment: payments.any((p) => p['status'] == 'succeeded'),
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

  /// The paid order as saved in the database: order number, delivery
  /// details, the items and options that were bought, the amount paid, and
  /// the successful payment's method and time. [placed] provides the vendor
  /// and meal session shown at the top.
  Future<ConfirmedOrder> loadConfirmedOrder(PlacedOrder placed) async {
    try {
      final row = await _db
          .from('orders')
          .select(
            'id,order_number,status,total_amount,block_number,delivery_note,'
            'created_at,payment_expires_at,confirmed_at,'
            'items:order_items(id,food_item_id,food_name,unit_price,quantity,'
            'created_at,options:order_item_options(option_id,group_name,'
            'option_name,additional_price)),'
            'payments(method,status,paid_at)',
          )
          .eq('id', placed.id)
          .maybeSingle()
          .timeout(_timeout);
      if (row == null) throw const OrderFailure('Order not found.');
      if (row['status'] != 'confirmed') {
        throw const OrderFailure('This order has not been confirmed yet.');
      }

      final paid = [
        for (final payment in row['payments'] as List<dynamic>? ?? [])
          if ((payment as Map)['status'] == 'succeeded')
            Map<String, dynamic>.from(payment),
      ];
      final payment = paid.isEmpty ? null : paid.first;

      final items = [
        for (final item in row['items'] as List<dynamic>? ?? [])
          Map<String, dynamic>.from(item as Map),
      ]..sort(
          (a, b) =>
              (a['created_at'] as String).compareTo(b['created_at'] as String),
        );
      final lines = <CartLine>[];
      for (final item in items) {
        final options = [
          for (final option in item['options'] as List<dynamic>? ?? [])
            Map<String, dynamic>.from(option as Map),
        ];
        final optionsTotal = options.fold<double>(
          0,
          (sum, o) => sum + (o['additional_price'] as num).toDouble(),
        );
        lines.add(
          CartLine(
            id: item['id'] as String,
            quantity: (item['quantity'] as num).toInt(),
            item: MenuItem(
              id: item['food_item_id'] as String? ?? '',
              vendorId: '',
              sessionIds: const [],
              name: item['food_name'] as String,
              description: '',
              // unit_price already includes the options' prices.
              price: (item['unit_price'] as num).toDouble() - optionsTotal,
              category: '',
            ),
            options: [
              for (final option in options)
                CartLineOption(
                  groupId: '',
                  groupTitle: option['group_name'] as String? ?? '',
                  optionId: option['option_id'] as String? ?? '',
                  optionName: option['option_name'] as String,
                  priceDelta: (option['additional_price'] as num).toDouble(),
                ),
            ],
          ),
        );
      }

      DateTime? time(Object? value) =>
          value is String ? DateTime.tryParse(value)?.toLocal() : null;
      final confirmedAt = time(row['confirmed_at']) ?? DateTime.now();
      return ConfirmedOrder(
        order: PlacedOrder(
          id: row['id'] as String,
          orderNumber: row['order_number'] as String,
          vendorName: placed.vendorName,
          window: placed.window,
          deliveryTimeRange: placed.deliveryTimeRange,
          lines: lines,
          totalCents: ((row['total_amount'] as num) * 100).round(),
          details: CheckoutDetails(
            blockNumber: row['block_number'] as String,
            deliveryNote: row['delivery_note'] as String?,
          ),
          placedAt: time(row['created_at']) ?? placed.placedAt,
          paymentExpiresAt:
              time(row['payment_expires_at']) ?? placed.paymentExpiresAt,
        ),
        paymentMethod:
            PaymentMethodOption.fromDb(payment?['method'] as String?) ??
            PaymentMethodOption.onlineBanking,
        paidAt: time(payment?['paid_at']) ?? confirmedAt,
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
