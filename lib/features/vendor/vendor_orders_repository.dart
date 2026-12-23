import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'vendor_catalog.dart';
import 'vendor_ui.dart';

typedef VendorOrderMenu = ({String id, String session, DateTime date});
typedef VendorOrderOption = ({String group, String name});
typedef VendorOrderItem = ({
  String? foodId,
  String name,
  int quantity,
  num total,
  List<VendorOrderOption> options,
});
/// The vendor's payout account. [bankCode] is Xendit's payout channel code
/// (e.g. MY_MAYBANK) and
/// [accountType] is `individual` or `business`.
typedef VendorBankDetails = ({
  String bank,
  String bankCode,
  String accountType,
  String holder,
  String number,
});
typedef VendorNotice = ({
  String id,
  String type,
  String title,
  String body,
  String? referenceId,
  DateTime time,
  bool unread,
});

class VendorReceivedOrder {
  const VendorReceivedOrder({
    required this.id,
    required this.number,
    required this.menu,
    required this.placedAt,
    required this.block,
    required this.total,
    required this.items,
    this.customerName = 'Customer',
    this.voucherAmount = 0,
    this.cancelled = false,
    this.cancelledAt,
    this.cancellationReason,
    this.note,
  });

  VendorReceivedOrder.fromRow(Map<String, dynamic> row)
    : id = row['id'] as String,
      number = row['order_number'] as String,
      menu = _menuFromRow(row['menu'] as Map<String, dynamic>),
      cancelled = row['status'] == 'cancelled',
      placedAt = DateTime.parse(
        (row['confirmed_at'] ?? row['created_at']) as String,
      ).toLocal(),
      cancelledAt = DateTime.tryParse(row['cancelled_at'] as String? ?? '')
          ?.toLocal(),
      cancellationReason = row['cancellation_reason'] as String?,
      customerName = _customerName(row['customer_name'] as String?),
      block = row['block_number'] as String,
      note = row['delivery_note'] as String?,
      // The full order value: what the customer paid online plus any voucher.
      // Vendors are paid out this amount.
      total = (row['total_amount'] as num) + (row['voucher_amount'] as num? ?? 0),
      voucherAmount = row['voucher_amount'] as num? ?? 0,
      items = [
        for (final item in row['order_items'] as List)
          (
            foodId: item['food_item_id'] as String?,
            name: item['food_name'] as String,
            quantity: item['quantity'] as int,
            total: item['line_total'] as num,
            options: [
              for (final option in item['order_item_options'] as List)
                (
                  group: option['group_name'] as String,
                  name: option['option_name'] as String,
                ),
            ],
          ),
      ];

  final String id, number, block;

  /// Who placed the order, saved with it when it was placed.
  final String customerName;
  final VendorOrderMenu menu;
  final bool cancelled;
  final DateTime placedAt;
  final DateTime? cancelledAt;
  final String? note, cancellationReason;
  final num total;

  /// The part of [total] the customer paid with a voucher.
  final num voucherAmount;
  final List<VendorOrderItem> items;
}

String _customerName(String? name) {
  final trimmed = name?.trim() ?? '';
  return trimmed.isEmpty ? 'Customer' : trimmed;
}

VendorOrderMenu _menuFromRow(Map<String, dynamic> row) => (
  id: row['id'] as String,
  session: row['meal_session'] as String,
  date: DateTime.parse(row['menu_date'] as String),
);

String vendorOrderMenuLabel(VendorOrderMenu menu) {
  final session = VendorMealSession.values.byName(menu.session).label;
  return '$session · ${vendorDate(menu.date)}';
}

class VendorOrdersFailure implements Exception {
  const VendorOrdersFailure(this.message);
  final String message;
}

abstract interface class VendorOrderDataSource {
  bool get isPreview;
  Future<List<VendorReceivedOrder>> orders({
    String? menuId,
    bool cancelled = false,
    int? limit,
  });
  Future<VendorReceivedOrder> order(String id);
  Future<VendorBankDetails?> bankDetails();
  Future<void> saveBankDetails(VendorBankDetails details);
  Future<List<VendorNotice>> notifications();
  Future<bool> hasUnreadNotifications();
  Future<void> markRead(String noticeId);
  void Function() watchNotifications(void Function(String? type) onChange);
}

class VendorOrdersRepository implements VendorOrderDataSource {
  VendorOrdersRepository([this.client]);

  final SupabaseClient? client;
  @override
  bool get isPreview => false;
  SupabaseClient get _db => client ?? Supabase.instance.client;
  static const _timeout = Duration(seconds: 15);
  static const _menuColumns = 'id,meal_session,menu_date';
  static const _orderColumns =
      'id,order_number,status,customer_name,total_amount,voucher_amount,'
      'block_number,'
      'delivery_note,'
      'created_at,confirmed_at,cancelled_at,cancellation_reason,'
      'menu:menus!inner($_menuColumns),order_items(food_item_id,food_name,quantity,'
      'line_total,order_item_options(group_name,option_name))';
  static const _noticeTypes = [
    'new_order',
    'order_cancelled',
    'payout_processing',
    'payout_completed',
  ];

  Future<T> _withVendor<T>(
    String failure,
    Future<T> Function(SupabaseClient db, String user, String vendor) run,
  ) async {
    try {
      final db = _db;
      final user = db.auth.currentUser?.id;
      if (user == null) throw const VendorOrdersFailure('Sign in to continue.');
      final vendor = await db
          .from('vendors')
          .select('id')
          .eq('user_id', user)
          .eq('status', 'approved')
          .eq('is_active', true)
          .maybeSingle()
          .timeout(_timeout);
      if (vendor == null || db.auth.currentUser?.id != user) {
        throw const VendorOrdersFailure(
          'An active vendor account is required.',
        );
      }
      final result = await run(db, user, vendor['id'] as String);
      if (db.auth.currentUser?.id != user) {
        throw const VendorOrdersFailure(
          'Your account changed. Open this screen again.',
        );
      }
      return result;
    } on VendorOrdersFailure {
      rethrow;
    } on Exception {
      throw VendorOrdersFailure(failure);
    }
  }

  @override
  Future<List<VendorReceivedOrder>> orders({
    String? menuId,
    bool cancelled = false,
    int? limit,
  }) => _withVendor('Could not load orders. Try again.', (db, _, vendor) async {
    final results = <VendorReceivedOrder>[];
    final pageSize = limit ?? 100;
    for (var offset = 0; ; offset += pageSize) {
      var filter = db
          .from('orders')
          .select(_orderColumns)
          .eq('vendor_id', vendor)
          .eq('status', cancelled ? 'cancelled' : 'confirmed');
      if (menuId != null) filter = filter.eq('menu_id', menuId);
      final rows = await filter
          .order(cancelled ? 'cancelled_at' : 'confirmed_at', ascending: false)
          .order('id')
          .range(offset, offset + pageSize - 1)
          .timeout(_timeout);
      results.addAll(rows.map(VendorReceivedOrder.fromRow));
      if (limit != null || rows.length < pageSize) return results;
    }
  });

  @override
  Future<VendorReceivedOrder> order(String id) => _withVendor(
    'Could not load this order. Try again.',
    (db, _, vendor) async {
      final row = await db
          .from('orders')
          .select(_orderColumns)
          .eq('vendor_id', vendor)
          .eq('id', id)
          .inFilter('status', ['confirmed', 'cancelled'])
          .maybeSingle()
          .timeout(_timeout);
      if (row == null) {
        throw const VendorOrdersFailure('This order is unavailable.');
      }
      return VendorReceivedOrder.fromRow(row);
    },
  );

  @override
  Future<VendorBankDetails?> bankDetails() => _withVendor(
    'Could not load payout details. Try again.',
    (db, _, vendor) async {
      final row = await db
          .from('vendor_bank_accounts')
          .select(
            'bank_name,bank_code,account_type,account_holder_name,'
            'account_number',
          )
          .eq('vendor_id', vendor)
          .maybeSingle()
          .timeout(_timeout);
      return row == null
          ? null
          : (
              bank: row['bank_name'] as String,
              bankCode: row['bank_code'] as String,
              accountType: row['account_type'] as String,
              holder: row['account_holder_name'] as String,
              number: row['account_number'] as String,
            );
    },
  );

  @override
  Future<void> saveBankDetails(VendorBankDetails details) => _withVendor(
    'Could not save payout details. Try again.',
    (db, _, vendor) async {
      await db
          .from('vendor_bank_accounts')
          .upsert({
            'vendor_id': vendor,
            'bank_name': details.bank,
            'bank_code': details.bankCode,
            'account_type': details.accountType,
            'account_holder_name': details.holder,
            'account_number': details.number,
          }, onConflict: 'vendor_id')
          .timeout(_timeout);
    },
  );

  @override
  Future<List<VendorNotice>> notifications() => _withVendor(
    'Could not load notifications. Try again.',
    (db, user, _) async {
      final rows = await db
          .from('notifications')
          .select('id,type,title,body,reference_id,read_at,created_at')
          .eq('recipient_id', user)
          .inFilter('type', _noticeTypes)
          .order('created_at')
          .order('id')
          .limit(100)
          .timeout(_timeout);
      return [
        for (final row in rows)
          (
            id: row['id'] as String,
            type: row['type'] as String,
            title: row['title'] as String,
            body: row['body'] as String,
            referenceId: row['reference_id'] as String?,
            time: DateTime.parse(row['created_at'] as String).toLocal(),
            unread: row['read_at'] == null,
          ),
      ];
    },
  );

  @override
  Future<bool> hasUnreadNotifications() =>
      _withVendor('Could not check notifications.', (db, user, _) async {
        final rows = await db
            .from('notifications')
            .select('id')
            .eq('recipient_id', user)
            .inFilter('type', _noticeTypes)
            .isFilter('read_at', null)
            .limit(1)
            .timeout(_timeout);
        return rows.isNotEmpty;
      });

  @override
  Future<void> markRead(String noticeId) => _withVendor(
    'Could not mark this notification as read. Try again.',
    (db, user, _) async {
      await db
          .from('notifications')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('recipient_id', user)
          .eq('id', noticeId)
          .inFilter('type', _noticeTypes)
          .isFilter('read_at', null)
          .timeout(_timeout);
    },
  );

  /// The notification table is the vendor's realtime signal for order changes.
  @override
  void Function() watchNotifications(void Function(String? type) onChange) {
    SupabaseClient db;
    try {
      db = _db;
    } on AssertionError {
      return () {};
    }
    final user = db.auth.currentUser?.id;
    if (user == null) return () {};
    final channel = db
        .channel('vendor-alerts-${identityHashCode(onChange)}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_id',
            value: user,
          ),
          callback: (change) {
            final type = change.newRecord['type'] as String?;
            if (_noticeTypes.contains(type)) onChange(type);
          },
        )
        .subscribe((status, _) {
          if (status == RealtimeSubscribeStatus.subscribed) onChange(null);
        });
    return () => unawaited(db.removeChannel(channel));
  }
}
