import 'dart:async';

import 'package:flutter/material.dart';

import '../delivery/delivery_tracking_page.dart';
import '../messaging/messaging_pages.dart';
import '../student/theme/what2eat_theme.dart';
import 'data/order_repository.dart';
import 'models/cart_models.dart';
import 'models/order_history_models.dart';
import 'payment_page.dart';
import 'widgets/order_widgets.dart';

export 'models/order_history_models.dart';

/// The customer's orders, newest first, filterable by status.
class OrderHistoryPage extends StatefulWidget {
  const OrderHistoryPage({super.key, this.orders});

  /// Shown instead of loading from the database (for tests).
  final List<OrderHistoryEntry>? orders;

  @override
  State<OrderHistoryPage> createState() => _OrderHistoryPageState();
}

class _OrderHistoryPageState extends State<OrderHistoryPage> {
  final _repository = OrderRepository();
  OrderHistoryStatus? _status;

  /// The customer's orders as last read from the database.
  late List<OrderHistoryEntry>? _orders = widget.orders;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.orders == null) _load();
  }

  /// Reads the signed-in customer's orders from the database.
  Future<void> _load() async {
    if (widget.orders != null) return;
    try {
      final orders = await _repository.loadOrderHistory();
      if (!mounted) return;
      setState(() {
        _orders = orders;
        _error = null;
      });
    } on OrderFailure catch (failure) {
      if (!mounted) return;
      setState(() => _error = failure.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final orders = _orders;
    if (orders == null) {
      return Scaffold(
        backgroundColor: What2EatTheme.creamBackground,
        appBar: _appBar(),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator(
                  color: What2EatTheme.forestGreen,
                )
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: What2EatTheme.mutedText),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () {
                          setState(() => _error = null);
                          _load();
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: What2EatTheme.forestGreen,
                        ),
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
        ),
      );
    }
    final shown = orders
        .where((o) => _status == null || o.status == _status)
        .toList();
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: _appBar(),
      body: RefreshIndicator(
        color: What2EatTheme.forestGreen,
        onRefresh: _load,
        child: ListView(
        key: const ValueKey('order-history'),
        physics: const AlwaysScrollableScrollPhysics(),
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
          for (final order in shown)
            _OrderCard(order: order, onOpen: () => _open(order)),
        ],
      ),
      ),
    );
  }

  /// Orders awaiting payment open the payment page; the others show their
  /// details. The list is read again afterwards (the order may now be paid).
  Future<void> _open(OrderHistoryEntry order) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => order.status == OrderHistoryStatus.awaitingPayment
            ? PaymentPage(order: order.toPlacedOrder())
            : OrderDetailsPage(order: order),
      ),
    );
    if (mounted) unawaited(_load());
  }

  PreferredSizeWidget _appBar() => AppBar(
    backgroundColor: What2EatTheme.creamBackground,
    surfaceTintColor: Colors.transparent,
    title: const Text(
      'My orders',
      style: TextStyle(
        fontWeight: FontWeight.w700,
        color: What2EatTheme.darkGreenText,
      ),
    ),
  );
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
  const _OrderCard({required this.order, required this.onOpen});
  final OrderHistoryEntry order;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    // Expired orders were never placed: the whole card is faded.
    child: Opacity(
      opacity: order.status == OrderHistoryStatus.expired ? 0.5 : 1,
      child: Material(
      key: ValueKey('order-${order.orderNumber}'),
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: What2EatTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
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
                          formatRm(order.orderValueCents),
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
    ),
  );
}

/// Everything about one past or current order.
class OrderDetailsPage extends StatefulWidget {
  const OrderDetailsPage({super.key, required this.order});
  final OrderHistoryEntry order;

  @override
  State<OrderDetailsPage> createState() => _OrderDetailsPageState();
}

class _OrderDetailsPageState extends State<OrderDetailsPage> {
  final _repository = OrderRepository();
  bool _cancelling = false;

  OrderHistoryEntry get order => widget.order;

  /// Confirmed orders can be cancelled until ordering closes.
  bool get _canCancel =>
      order.status == OrderHistoryStatus.confirmed &&
      DateTime.now().isBefore(order.orderClosingAt);

  /// Once ordering has closed, confirmed orders can be tracked instead.
  bool get _canTrack =>
      order.status == OrderHistoryStatus.confirmed &&
      !DateTime.now().isBefore(order.orderClosingAt);

  /// Asks the customer to confirm, then cancels with cancel_order(). The
  /// customer gets a voucher for the same vendor instead of a refund.
  Future<void> _cancel() async {
    if (_cancelling) return;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancel this order?'),
        content: Text(
          'You will not receive a refund. Instead, you will get a '
          '${formatRm(order.orderValueCents)} voucher to use on your next order '
          'from ${order.vendorName} only.',
          style: const TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            key: const ValueKey('cancel-order-keep'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep order'),
          ),
          FilledButton(
            key: const ValueKey('cancel-order-proceed'),
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFA3342D),
            ),
            child: const Text('Proceed'),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;

    setState(() => _cancelling = true);
    try {
      await _repository.cancelOrder(order.id);
    } on OrderFailure catch (failure) {
      if (!mounted) return;
      setState(() => _cancelling = false);
      _showMessage(failure.message);
      return;
    }
    if (!mounted) return;
    _showMessage(
      'Order cancelled. A ${formatRm(order.orderValueCents)} voucher for '
      '${order.vendorName} has been added to your account.',
    );
    // Back to My orders, which reloads the list.
    Navigator.of(context).pop();
  }

  void _showMessage(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(message)),
    );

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
            '(${order.deliveryTimeRange}).',
      OrderHistoryStatus.cancelled =>
        order.cancellationReason ??
            'This order was cancelled. A ${formatRm(order.orderValueCents)} '
                'voucher for ${order.vendorName} was given instead of a '
                'refund.',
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
                _Detail('Delivery time', order.deliveryTimeRange),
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
              voucherCents: order.voucherCents,
              totalLabel: order.voucherCents > 0 ? 'Paid online' : 'Total',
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
                  _Detail('Method', order.paymentMethod!.label)
                else if (order.voucherCents > 0 &&
                    order.status != OrderHistoryStatus.awaitingPayment)
                  const _Detail('Method', 'Voucher'),
                if (order.voucherCents > 0)
                  _Detail('Voucher used', formatRm(order.voucherCents)),
                _Detail(
                  'Paid',
                  order.paidAt == null
                      ? (order.voucherCents > 0 &&
                                order.totalCents == 0 &&
                                order.status !=
                                    OrderHistoryStatus.awaitingPayment &&
                                order.status != OrderHistoryStatus.expired
                            ? 'Paid by voucher'
                            : 'Not paid')
                      : '${formatMenuDate(order.paidAt!)}, '
                            '${formatClock(order.paidAt!)}',
                ),
              ],
            ),
          ),
        ],
      ),
      // Always at the bottom: message the vendor about this order. Above it,
      // a confirmed order shows Cancel order while ordering is open, then
      // Track delivery once it has closed (never both).
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: What2EatTheme.border)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_canCancel) ...[
                // Same style as Message vendor, in red.
                FilledButton.icon(
                  key: const ValueKey('cancel-order'),
                  onPressed: _cancelling ? null : _cancel,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFA3342D),
                    foregroundColor: What2EatTheme.creamBackground,
                    disabledBackgroundColor: const Color(0xFFA3342D),
                    disabledForegroundColor: What2EatTheme.creamBackground,
                    minimumSize: const Size(0, 48),
                  ),
                  icon: _cancelling
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: What2EatTheme.creamBackground,
                          ),
                        )
                      : const Icon(Icons.cancel_outlined),
                  label: Text(
                    'Cancel order (before '
                    '${formatClock(order.orderClosingAt)}, '
                    '${formatMenuDate(order.orderClosingAt)})',
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (_canTrack) ...[
                FilledButton.icon(
                  key: const ValueKey('track-delivery'),
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => DeliveryTrackingPage(order: order),
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: What2EatTheme.goldenYellow,
                    foregroundColor: What2EatTheme.darkGreenText,
                    minimumSize: const Size(0, 48),
                  ),
                  icon: const Icon(Icons.delivery_dining_rounded),
                  label: const Text('Track delivery'),
                ),
                const SizedBox(height: 10),
              ],
              MessageVendorButton(
                vendorId: order.vendorId,
                vendorName: order.vendorName,
              ),
            ],
          ),
        ),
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
