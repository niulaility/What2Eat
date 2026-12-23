import 'package:flutter/material.dart';

import '../student/theme/what2eat_theme.dart';
import 'data/order_repository.dart';
import 'models/cart_models.dart';
import 'widgets/order_widgets.dart';

/// Shown once the payment is confirmed (the order is 'confirmed'). Every
/// detail is read from the database: order number, delivery details, the
/// items bought, the amount paid and the payment's method and time.
class OrderConfirmationPage extends StatefulWidget {
  const OrderConfirmationPage({super.key, required this.placed});

  /// The order that was paid; its vendor and meal session head the page.
  final PlacedOrder placed;

  @override
  State<OrderConfirmationPage> createState() => _OrderConfirmationPageState();
}

class _OrderConfirmationPageState extends State<OrderConfirmationPage> {
  final _orders = OrderRepository();
  ConfirmedOrder? _confirmed;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final confirmed = await _orders.loadConfirmedOrder(widget.placed);
      if (!mounted) return;
      setState(() {
        _confirmed = confirmed;
        _error = null;
      });
    } on OrderFailure catch (failure) {
      if (!mounted) return;
      setState(() => _error = failure.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final confirmed = _confirmed;
    if (confirmed == null) {
      return Scaffold(
        backgroundColor: What2EatTheme.creamBackground,
        appBar: AppBar(
          backgroundColor: What2EatTheme.creamBackground,
          foregroundColor: What2EatTheme.darkGreenText,
          title: const Text('Order confirmed'),
        ),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator(color: What2EatTheme.forestGreen)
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
    return _ConfirmationView(confirmed: confirmed, onRefresh: _load);
  }
}

class _ConfirmationView extends StatelessWidget {
  const _ConfirmationView({required this.confirmed, required this.onRefresh});
  final ConfirmedOrder confirmed;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final order = confirmed.order;
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        foregroundColor: What2EatTheme.darkGreenText,
        automaticallyImplyLeading: false,
        title: const Text('Order confirmed'),
        actions: [
          IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: What2EatTheme.forestGreen,
        onRefresh: onRefresh,
        child: ListView(
        key: const ValueKey('order-confirmation-content'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _SuccessHeader(order: order),
          OrderSectionCard(
            title: 'Delivery',
            child: Column(
              children: [
                _DetailRow(
                  icon: order.window.session.icon,
                  label: 'Meal',
                  value:
                      '${order.window.session.name} · ${formatMenuDate(order.window.menuDate)}',
                ),
                _DetailRow(
                  icon: Icons.delivery_dining_outlined,
                  label: 'Delivery time',
                  value: order.deliveryTimeRange,
                ),
                _DetailRow(
                  icon: Icons.apartment_outlined,
                  label: 'Block number',
                  value: order.details.blockNumber,
                ),
                if (order.details.deliveryNote case final note?)
                  _DetailRow(
                    icon: Icons.notes_outlined,
                    label: 'Description',
                    value: note,
                  ),
              ],
            ),
          ),
          OrderSectionCard(
            title: 'Items',
            child: OrderLinesSummary(
              lines: order.lines,
              totalCents: order.totalCents,
              voucherCents: order.voucherCents,
              totalLabel: 'Total paid',
            ),
          ),
          OrderSectionCard(
            title: 'Payment',
            child: Column(
              children: [
                _DetailRow(
                  icon:
                      confirmed.paymentMethod?.icon ??
                      Icons.confirmation_number_outlined,
                  label: 'Method',
                  // No online payment when a voucher paid the whole order.
                  value: confirmed.paymentMethod?.label ?? 'Voucher',
                ),
                if (order.voucherCents > 0 && confirmed.paymentMethod != null)
                  _DetailRow(
                    icon: Icons.confirmation_number_outlined,
                    label: 'Voucher used',
                    value: formatRm(order.voucherCents),
                  ),
                _DetailRow(
                  icon: Icons.check_circle_outline,
                  label: 'Status',
                  value: 'Paid',
                ),
                _DetailRow(
                  icon: Icons.schedule_outlined,
                  label: 'Paid at',
                  value:
                      '${formatClock(confirmed.paidAt)}, ${formatMenuDate(confirmed.paidAt)}',
                ),
              ],
            ),
          ),
          _CancellationNotice(closingAt: order.window.orderClosingAt),
        ],
      ),
      ),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: What2EatTheme.border)),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('confirmation-home'),
                  onPressed: () => Navigator.of(context)
                      .popUntil((route) => route.isFirst),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: What2EatTheme.forestGreen,
                    side: const BorderSide(color: What2EatTheme.forestGreen),
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('Back to home'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('confirmation-menu'),
                  onPressed: () => Navigator.of(context).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: What2EatTheme.forestGreen,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text('Order more'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SuccessHeader extends StatelessWidget {
  const _SuccessHeader({required this.order});
  final PlacedOrder order;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 20),
    child: Column(
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: const BoxDecoration(
            color: Color(0xFFCDE5C4), // light green
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.check_rounded,
            size: 48,
            color: What2EatTheme.forestGreen,
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Payment successful!',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: What2EatTheme.darkGreenText,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Your order has been confirmed and sent to ${order.vendorName}.',
          textAlign: TextAlign.center,
          style: const TextStyle(height: 1.4, color: What2EatTheme.mutedText),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: What2EatTheme.softSurfaceAlt,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(
            'Order ${order.orderNumber}',
            key: const ValueKey('confirmation-order-number'),
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: What2EatTheme.forestGreen,
            ),
          ),
        ),
      ],
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label, value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: What2EatTheme.subtleText),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: const TextStyle(color: What2EatTheme.mutedText),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              color: What2EatTheme.darkGreenText,
            ),
          ),
        ),
      ],
    ),
  );
}

class _CancellationNotice extends StatelessWidget {
  const _CancellationNotice({required this.closingAt});
  final DateTime closingAt;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: What2EatTheme.softSurfaceAlt,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(
          Icons.info_outline,
          size: 20,
          color: What2EatTheme.forestGreen,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'You can cancel this order until ordering closes at '
            '${formatClock(closingAt)}. Cancelled orders get a voucher for the '
            'same amount to use at this vendor, instead of a refund.',
            style: const TextStyle(
              fontSize: 13,
              height: 1.4,
              color: What2EatTheme.mutedText,
            ),
          ),
        ),
      ],
    ),
  );
}
