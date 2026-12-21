import 'package:flutter/material.dart';

import '../student/data/customer_discovery_repository.dart';
import '../student/models/customer_discovery_models.dart';
import '../student/theme/what2eat_theme.dart';
import 'models/cart_models.dart';
import 'widgets/order_widgets.dart';

// Interface design for the customer's order history. Statuses and fields
// follow the orders table (W2E-63); the data below is sample data until the
// screen is connected to Supabase.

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

class OrderHistoryEntry {
  const OrderHistoryEntry({
    required this.orderNumber,
    required this.vendorName,
    required this.session,
    required this.menuDate,
    required this.status,
    required this.lines,
    required this.blockNumber,
    required this.placedAt,
    this.deliveryNote,
    this.paymentMethod,
    this.paidAt,
    this.payBy,
    this.cancellationReason,
  });

  final String orderNumber, vendorName, blockNumber;
  final MealSession session;
  final DateTime menuDate, placedAt;
  final OrderHistoryStatus status;
  final List<CartLine> lines;
  final String? deliveryNote, cancellationReason;
  final PaymentMethodOption? paymentMethod;
  final DateTime? paidAt, payBy;

  int get itemCount => lines.fold(0, (sum, l) => sum + l.quantity);
  int get totalCents => lines.fold(0, (sum, l) => sum + l.lineTotalCents);
}

CartLine _line(
  String name,
  double price, {
  int quantity = 1,
  List<String> options = const [],
}) => CartLine(
  id: name,
  item: MenuItem(
    id: name,
    vendorId: 'sample',
    sessionIds: const [],
    name: name,
    description: '',
    price: price,
    category: '',
  ),
  options: [
    for (final option in options)
      CartLineOption(
        groupId: option,
        groupTitle: '',
        optionId: option,
        optionName: option,
        priceDelta: 0,
      ),
  ],
  quantity: quantity,
);

/// Newest first.
final sampleOrderHistory = [
  OrderHistoryEntry(
    orderNumber: 'W2E-104590',
    vendorName: 'Mama Siti Kitchen',
    session: CustomerDiscoveryRepository.lunchSession,
    menuDate: DateTime(2026, 12, 22),
    status: OrderHistoryStatus.awaitingPayment,
    lines: [
      _line('Nasi Lemak Ayam', 8.5, options: ['Extra sambal']),
      _line('Teh O Ais', 2.5),
    ],
    blockNumber: 'KTDI M23',
    placedAt: DateTime(2026, 12, 21, 21, 40),
    payBy: DateTime(2026, 12, 21, 21, 55),
  ),
  OrderHistoryEntry(
    orderNumber: 'W2E-104582',
    vendorName: 'Mama Siti Kitchen',
    session: CustomerDiscoveryRepository.lunchSession,
    menuDate: DateTime(2026, 12, 21),
    status: OrderHistoryStatus.confirmed,
    lines: [
      _line('Nasi Lemak Ayam', 8.5),
      _line('Teh Tarik', 2.0, quantity: 2, options: ['Less sugar']),
    ],
    blockNumber: 'KTDI M23',
    deliveryNote: 'Leave at the guard house.',
    placedAt: DateTime(2026, 12, 21, 9, 10),
    paymentMethod: PaymentMethodOption.onlineBanking,
    paidAt: DateTime(2026, 12, 21, 9, 12),
  ),
  OrderHistoryEntry(
    orderNumber: 'W2E-104561',
    vendorName: 'Dapur Kak Yah',
    session: CustomerDiscoveryRepository.breakfastSession,
    menuDate: DateTime(2026, 12, 21),
    status: OrderHistoryStatus.cancelled,
    lines: [
      _line('Roti Canai', 1.5, quantity: 3, options: ['Dhal']),
    ],
    blockNumber: 'KTDI M23',
    placedAt: DateTime(2026, 12, 20, 20, 5),
    paymentMethod: PaymentMethodOption.ewallet,
    paidAt: DateTime(2026, 12, 20, 20, 6),
    cancellationReason: 'The vendor ran out of stock.',
  ),
  OrderHistoryEntry(
    orderNumber: 'W2E-104540',
    vendorName: 'Laksa Demo House',
    session: CustomerDiscoveryRepository.dinnerSession,
    menuDate: DateTime(2026, 12, 19),
    status: OrderHistoryStatus.expired,
    lines: [_line('Laksa Johor', 9.0)],
    blockNumber: 'KTDI M23',
    placedAt: DateTime(2026, 12, 19, 16, 30),
    payBy: DateTime(2026, 12, 19, 16, 45),
  ),
];

/// The customer's orders, newest first, filterable by status.
class OrderHistoryPage extends StatefulWidget {
  const OrderHistoryPage({super.key, this.orders});

  /// Defaults to sample data until order history is connected.
  final List<OrderHistoryEntry>? orders;

  @override
  State<OrderHistoryPage> createState() => _OrderHistoryPageState();
}

class _OrderHistoryPageState extends State<OrderHistoryPage> {
  OrderHistoryStatus? _status;

  @override
  Widget build(BuildContext context) {
    final orders = widget.orders ?? sampleOrderHistory;
    final shown = orders
        .where((o) => _status == null || o.status == _status)
        .toList();
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'My orders',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: What2EatTheme.darkGreenText,
          ),
        ),
      ),
      body: ListView(
        key: const ValueKey('order-history'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: [
                for (final status in [null, ...OrderHistoryStatus.values])
                  ChoiceChip(
                    key: ValueKey('orders-filter-${status?.name ?? 'all'}'),
                    label: Text(
                      status == null
                          ? 'All (${orders.length})'
                          : '${status.label} '
                                '(${orders.where((o) => o.status == status).length})',
                    ),
                    selected: _status == status,
                    selectedColor: What2EatTheme.goldenYellow,
                    onSelected: (_) => setState(() => _status = status),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Column(
                children: [
                  const Icon(
                    Icons.receipt_long_outlined,
                    size: 44,
                    color: What2EatTheme.mutedText,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    orders.isEmpty
                        ? 'No orders yet. Your orders will appear here.'
                        : 'No ${_status!.label.toLowerCase()} orders.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      color: What2EatTheme.mutedText,
                    ),
                  ),
                ],
              ),
            ),
          for (final order in shown) _OrderCard(order: order),
          const SizedBox(height: 8),
          const Text(
            'Sample orders · Your real orders will appear here once '
            'ordering is connected.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: What2EatTheme.subtleText,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge(this.status);
  final OrderHistoryStatus status;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: status.colors.background,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      status.label,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: status.colors.foreground,
      ),
    ),
  );
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order});
  final OrderHistoryEntry order;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Material(
      key: ValueKey('order-${order.orderNumber}'),
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: What2EatTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => OrderDetailsPage(order: order)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: What2EatTheme.softSurfaceAlt,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  order.session.icon,
                  size: 22,
                  color: What2EatTheme.forestGreen,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      order.vendorName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: What2EatTheme.darkGreenText,
                      ),
                    ),
                    Text(
                      '${order.session.name} · ${formatMenuDate(order.menuDate)}',
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: What2EatTheme.mutedText,
                      ),
                    ),
                    Text(
                      '${order.orderNumber} · ${order.itemCount} '
                      '${order.itemCount == 1 ? 'item' : 'items'}',
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: What2EatTheme.mutedText,
                      ),
                    ),
                    if (order.status == OrderHistoryStatus.awaitingPayment &&
                        order.payBy != null)
                      Text(
                        'Pay by ${formatClock(order.payBy!)}',
                        style: const TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF765D12),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          formatRm(order.totalCents),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: What2EatTheme.darkGreenText,
                          ),
                        ),
                        _StatusBadge(order.status),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: What2EatTheme.forestGreen),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Everything about one past or current order.
class OrderDetailsPage extends StatelessWidget {
  const OrderDetailsPage({super.key, required this.order});
  final OrderHistoryEntry order;

  @override
  Widget build(BuildContext context) {
    final status = order.status;
    final message = switch (status) {
      OrderHistoryStatus.awaitingPayment =>
        order.payBy == null
            ? 'Complete payment to confirm this order.'
            : 'Complete payment by ${formatClock(order.payBy!)} or the '
                  'order expires.',
      OrderHistoryStatus.confirmed =>
        'Paid. The vendor is preparing your order for '
            '${order.session.name.toLowerCase()} '
            '(${order.session.timeRange}).',
      OrderHistoryStatus.cancelled =>
        order.cancellationReason ?? 'This order was cancelled.',
      OrderHistoryStatus.expired =>
        'Payment was not completed in time, so this order was not placed.',
    };
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        surfaceTintColor: Colors.transparent,
        title: Text(
          'Order ${order.orderNumber}',
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: What2EatTheme.darkGreenText,
          ),
        ),
      ),
      body: ListView(
        key: const ValueKey('order-details'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          OrderSectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _StatusBadge(status),
                const SizedBox(height: 10),
                Text(
                  message,
                  key: const ValueKey('order-status-message'),
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.45,
                    color: What2EatTheme.darkGreenText,
                  ),
                ),
              ],
            ),
          ),
          OrderSectionCard(
            title: 'Delivery',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Detail('Vendor', order.vendorName),
                _Detail(
                  'Menu',
                  '${order.session.name} · ${formatMenuDate(order.menuDate)}',
                ),
                _Detail('Delivery time', order.session.timeRange),
                _Detail('Deliver to', order.blockNumber),
                if (order.deliveryNote != null)
                  _Detail('Note', order.deliveryNote!),
              ],
            ),
          ),
          OrderSectionCard(
            title: 'Items',
            child: OrderLinesSummary(
              lines: order.lines,
              totalCents: order.totalCents,
            ),
          ),
          OrderSectionCard(
            title: 'Payment',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Detail(
                  'Placed',
                  '${formatMenuDate(order.placedAt)}, '
                      '${formatClock(order.placedAt)}',
                ),
                if (order.paymentMethod != null)
                  _Detail('Method', order.paymentMethod!.label),
                _Detail(
                  'Paid',
                  order.paidAt == null
                      ? 'Not paid'
                      : '${formatMenuDate(order.paidAt!)}, '
                            '${formatClock(order.paidAt!)}',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13, color: What2EatTheme.mutedText),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: const TextStyle(
            fontSize: 15,
            height: 1.4,
            color: What2EatTheme.darkGreenText,
          ),
        ),
      ],
    ),
  );
}
