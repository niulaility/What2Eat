import 'vendor_orders_repository.dart';

class VendorOrderPreview implements VendorOrderDataSource {
  VendorOrderPreview({DateTime? now}) {
    final time = now ?? DateTime.now();
    final today = DateTime(time.year, time.month, time.day);
    final lunch = (id: 'preview-lunch', session: 'lunch', date: today);
    final dinner = (
      id: 'preview-dinner',
      session: 'dinner',
      date: DateTime(time.year, time.month, time.day - 1),
    );
    _orders = [
      _sampleOrder(
        '1042',
        lunch,
        time.subtract(const Duration(minutes: 12)),
        'F12',
        [_riceBowl(2)],
        note: 'Meet at the lobby.',
      ),
      _sampleOrder(
        '1041',
        lunch,
        time.subtract(const Duration(minutes: 25)),
        'G08',
        [
          _riceBowl(1),
          (
            foodId: 'tea',
            name: 'Iced Teh Tarik',
            quantity: 2,
            total: 7,
            options: [],
          ),
        ],
      ),
      _sampleOrder(
        '1040',
        lunch,
        time.subtract(const Duration(minutes: 40)),
        'K03',
        [_riceBowl(3)],
        cancelledAt: time.subtract(const Duration(minutes: 9)),
      ),
      _sampleOrder(
        '1034',
        dinner,
        time.subtract(const Duration(days: 1)),
        'F07',
        [
          (
            foodId: 'noodles',
            name: 'Mee Goreng Mamak',
            quantity: 2,
            total: 23,
            options: [],
          ),
        ],
      ),
    ];
    _notices = [
      _notice(
        'sample-cancelled',
        'order_cancelled',
        'Order cancelled',
        'Order W2E-1040 for the sample lunch menu was cancelled.',
        time.subtract(const Duration(minutes: 9)),
        referenceId: '1040',
      ),
      _notice(
        'sample-new-order',
        'new_order',
        'New order received',
        'Order W2E-1042 was confirmed for the sample lunch menu.',
        time.subtract(const Duration(minutes: 12)),
        referenceId: '1042',
      ),
      _notice(
        'sample-processing',
        'payout_processing',
        'Payout processing',
        'The sample dinner menu closed and its payout of RM 23.00 is being processed.',
        time.subtract(const Duration(hours: 13)),
      ),
      _notice(
        'sample-completed',
        'payout_completed',
        'Payout completed',
        'The sample payout of RM 48.50 was marked as completed.',
        time.subtract(const Duration(days: 2)),
      ),
    ];
  }

  late final List<VendorReceivedOrder> _orders;
  late final List<VendorNotice> _notices;
  final _read = <String>{};
  final _listeners = <void Function(String?)>{};
  VendorBankDetails _bank = (
    bank: 'Maybank',
    bankCode: 'MY_MAYBANK',
    accountType: 'business',
    holder: 'Sample Kitchen',
    number: '0000123456',
  );

  @override
  bool get isPreview => true;

  @override
  Future<List<VendorReceivedOrder>> orders({
    String? menuId,
    bool cancelled = false,
    int? limit,
  }) async {
    final matches = _orders.where(
      (order) =>
          order.cancelled == cancelled &&
          (menuId == null || order.menu.id == menuId),
    );
    return (limit == null ? matches : matches.take(limit)).toList();
  }

  @override
  Future<VendorReceivedOrder> order(String id) async => _orders.firstWhere(
    (order) => order.id == id,
    orElse: () =>
        throw const VendorOrdersFailure('This sample order is unavailable.'),
  );

  @override
  Future<VendorBankDetails?> bankDetails() async => _bank;

  @override
  Future<void> saveBankDetails(VendorBankDetails details) async {
    _bank = details;
  }

  @override
  Future<List<VendorNotice>> notifications() async => [
    for (final notice in _notices)
      (
        id: notice.id,
        type: notice.type,
        title: notice.title,
        body: notice.body,
        referenceId: notice.referenceId,
        time: notice.time,
        unread: !_read.contains(notice.id),
      ),
  ];

  @override
  Future<bool> hasUnreadNotifications() async =>
      _notices.any((notice) => !_read.contains(notice.id));

  @override
  Future<void> markRead(String noticeId) async {
    if (!_read.add(noticeId)) return;
    for (final listener in _listeners.toList()) {
      listener(null);
    }
  }

  @override
  void Function() watchNotifications(void Function(String? type) onChange) {
    _listeners.add(onChange);
    return () => _listeners.remove(onChange);
  }

  static VendorOrderItem _riceBowl(int quantity) => (
    foodId: 'chicken-rice',
    name: 'Teriyaki chicken rice',
    quantity: quantity,
    total: quantity * 13.5,
    options: [(group: 'Sauce', name: 'Extra teriyaki')],
  );

  static VendorReceivedOrder _sampleOrder(
    String id,
    VendorOrderMenu menu,
    DateTime time,
    String block,
    List<VendorOrderItem> items, {
    String? note,
    DateTime? cancelledAt,
  }) => VendorReceivedOrder(
    id: id,
    number: 'W2E-$id',
    menu: menu,
    placedAt: time,
    block: block,
    note: note,
    items: items,
    total: items.fold<num>(0, (sum, item) => sum + item.total),
    cancelled: cancelledAt != null,
    cancelledAt: cancelledAt,
    cancellationReason: cancelledAt == null ? null : 'Customer cancelled.',
  );

  static VendorNotice _notice(
    String id,
    String type,
    String title,
    String body,
    DateTime time, {
    String? referenceId,
  }) => (
    id: id,
    type: type,
    title: title,
    body: body,
    referenceId: referenceId,
    time: time,
    unread: true,
  );
}
