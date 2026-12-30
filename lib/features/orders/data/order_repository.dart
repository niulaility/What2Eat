import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../student/models/customer_discovery_models.dart';
import '../../student/data/customer_discovery_repository.dart';
import '../models/cart_models.dart';
import '../models/order_history_models.dart';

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
  /// the menu closed first), the customer was given a voucher instead.
  final bool hasSucceededPayment;

  bool get isConfirmed => status == 'confirmed';

  /// Paid, but too late to confirm the order: a voucher was given.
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
            'id,order_number,status,total_amount,voucher_amount,block_number,'
            'delivery_note,created_at,payment_expires_at,confirmed_at,'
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

      final lines = _linesFrom(row['items']);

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
          voucherCents: _cents(row['voucher_amount']),
        ),
        // No payment when a voucher paid the whole order.
        paymentMethod: PaymentMethodOption.fromDb(
          payment?['method'] as String?,
        ),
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

  /// The signed-in customer's orders, newest first: awaiting payment,
  /// confirmed, cancelled and expired, with their items, delivery details
  /// and payment.
  Future<List<OrderHistoryEntry>> loadOrderHistory() async {
    try {
      final customerId = await _db.rpc<dynamic>('current_customer_id');
      if (customerId is! String) return const [];

      final rows = await _db
          .from('orders')
          .select(
            'id,order_number,vendor_id,menu_id,status,total_amount,'
            'voucher_amount,'
            'block_number,delivery_note,created_at,payment_expires_at,'
            'cancellation_reason,'
            'menu:menus(menu_date,meal_session,order_opening_at,'
            'order_closing_at,delivery_start_time,delivery_end_time,'
            'vendor:vendors(business_name)),'
            'items:order_items(id,food_item_id,food_name,unit_price,quantity,'
            'created_at,options:order_item_options(option_id,group_name,'
            'option_name,additional_price)),'
            'payments(method,status,paid_at,created_at)',
          )
          .eq('customer_id', customerId)
          .order('created_at', ascending: false)
          .timeout(_timeout);

      final now = DateTime.now();
      final orders = <OrderHistoryEntry>[];
      for (final raw in rows) {
        final row = Map<String, dynamic>.from(raw);
        final menu = row['menu'] as Map<String, dynamic>?;
        final session = CustomerDiscoveryRepository
            .sessionsById[menu?['meal_session']];
        if (menu == null || session == null) continue;

        final payments = [
          for (final payment in row['payments'] as List<dynamic>? ?? [])
            Map<String, dynamic>.from(payment as Map),
        ]..sort(
            (a, b) =>
                (b['created_at'] as String).compareTo(a['created_at'] as String),
          );
        final paid = payments.where((p) => p['status'] == 'succeeded');
        final shownPayment = paid.isNotEmpty
            ? paid.first
            : (payments.isEmpty ? null : payments.first);

        DateTime? time(Object? value) =>
            value is String ? DateTime.tryParse(value)?.toLocal() : null;
        String clock(Object? value) => value.toString().substring(0, 5);
        final payBy = time(row['payment_expires_at']);

        // The scheduled job marks unpaid orders expired within a minute;
        // show them as expired as soon as the deadline passes.
        final status = switch (row['status']) {
          'confirmed' => OrderHistoryStatus.confirmed,
          'cancelled' => OrderHistoryStatus.cancelled,
          'expired' => OrderHistoryStatus.expired,
          _ when payBy != null && !now.isBefore(payBy) =>
            OrderHistoryStatus.expired,
          _ => OrderHistoryStatus.awaitingPayment,
        };

        orders.add(
          OrderHistoryEntry(
            id: row['id'] as String,
            orderNumber: row['order_number'] as String,
            vendorId: row['vendor_id'] as String,
            menuId: row['menu_id'] as String,
            orderOpeningAt: time(menu['order_opening_at']) ?? now,
            orderClosingAt: time(menu['order_closing_at']) ?? now,
            vendorName:
                (menu['vendor'] as Map?)?['business_name'] as String? ??
                'Vendor',
            session: session,
            menuDate: DateTime.parse(menu['menu_date'] as String),
            deliveryTimeRange:
                '${clock(menu['delivery_start_time'])} – '
                '${clock(menu['delivery_end_time'])}',
            status: status,
            lines: _linesFrom(row['items']),
            totalCents: ((row['total_amount'] as num) * 100).round(),
            voucherCents: _cents(row['voucher_amount']),
            blockNumber: row['block_number'] as String,
            deliveryNote: row['delivery_note'] as String?,
            placedAt: time(row['created_at']) ?? now,
            payBy: payBy,
            paymentMethod: PaymentMethodOption.fromDb(
              shownPayment?['method'] as String?,
            ),
            paidAt: paid.isEmpty ? null : time(paid.first['paid_at']),
            cancellationReason: row['cancellation_reason'] as String?,
          ),
        );
      }
      return orders;
    } catch (error) {
      debugPrint('OrderRepository: $error');
      throw OrderFailure(
        kDebugMode
            ? 'Could not load your orders. Please try again.\n[$error]'
            : 'Could not load your orders. Please try again.',
      );
    }
  }

  /// The customer's vouchers for [vendorId] that still have a balance,
  /// oldest first (from cancelled orders or late payments).
  Future<List<CustomerVoucher>> loadVouchers(String vendorId) async {
    try {
      final customerId = await _db.rpc<dynamic>('current_customer_id');
      if (customerId is! String) return const [];
      final rows = await _db
          .from('vouchers')
          .select('id,balance,created_at')
          .eq('customer_id', customerId)
          .eq('vendor_id', vendorId)
          .gt('balance', 0)
          .order('created_at')
          .timeout(_timeout);
      return [
        for (final row in rows)
          CustomerVoucher(
            id: row['id'] as String,
            balanceCents: _cents(row['balance']),
            createdAt:
                DateTime.tryParse(row['created_at'] as String? ?? '')
                    ?.toLocal() ??
                DateTime.now(),
          ),
      ];
    } catch (error) {
      debugPrint('OrderRepository: $error');
      throw OrderFailure(
        kDebugMode
            ? 'Could not load your vouchers.\n[$error]'
            : 'Could not load your vouchers.',
      );
    }
  }

  static int _cents(Object? amount) =>
      amount is num ? (amount * 100).round() : 0;

  /// Cancels a confirmed order with `cancel_order()`, while its menu is still
  /// open. The customer gets a voucher for the full amount, usable only at
  /// the same vendor, instead of a refund.
  Future<void> cancelOrder(String orderId) async {
    const fallback = 'Could not cancel this order. Please try again.';
    try {
      await _db
          .rpc<dynamic>('cancel_order', params: {'p_order_id': orderId})
          .timeout(_timeout);
    } on PostgrestException catch (error) {
      debugPrint('OrderRepository: ${error.code} ${error.message}');
      // Messages raised by cancel_order() are written for customers.
      if (const {'P0002', '22023'}.contains(error.code)) {
        throw OrderFailure(error.message.trim());
      }
      throw OrderFailure(
        kDebugMode ? '$fallback\n[${error.code}] ${error.message}' : fallback,
      );
    } catch (error) {
      debugPrint('OrderRepository: $error');
      throw OrderFailure(kDebugMode ? '$fallback\n[$error]' : fallback);
    }
  }

  /// Whether the signed-in customer has a confirmed order from [vendorId]:
  /// only they can review the vendor. False if it can't be checked.
  Future<bool> hasConfirmedOrderFrom(String vendorId) async {
    try {
      final rows = await _db
          .from('orders')
          .select('id')
          .eq('vendor_id', vendorId)
          .eq('status', 'confirmed')
          .limit(1)
          .timeout(_timeout);
      return rows.isNotEmpty;
    } catch (error) {
      debugPrint('OrderRepository: $error');
      return false;
    }
  }

  /// Saved `order_items` (with their `order_item_options`) as lines, in the
  /// order they were bought.
  static List<CartLine> _linesFrom(dynamic rows) {
    final items = [
      for (final item in rows as List<dynamic>? ?? [])
        Map<String, dynamic>.from(item as Map),
    ]..sort(
        (a, b) =>
            (a['created_at'] as String).compareTo(b['created_at'] as String),
      );
    return [
      for (final item in items) _lineFrom(item),
    ];
  }

  static CartLine _lineFrom(Map<String, dynamic> item) {
    final options = [
      for (final option in item['options'] as List<dynamic>? ?? [])
        Map<String, dynamic>.from(option as Map),
    ];
    final optionsTotal = options.fold<double>(
      0,
      (sum, o) => sum + (o['additional_price'] as num).toDouble(),
    );
    return CartLine(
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
    );
  }
}
