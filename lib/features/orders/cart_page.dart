import 'dart:async';

import 'package:flutter/material.dart';

import '../student/theme/what2eat_theme.dart';
import '../student/widgets/menu_food_image.dart';
import 'cart_store.dart';
import 'checkout_page.dart';
import 'data/cart_repository.dart';
import 'models/cart_models.dart';
import 'widgets/order_widgets.dart';
import 'widgets/quantity_stepper.dart';

/// The customer's cart for one menu.
class CartPage extends StatefulWidget {
  const CartPage({super.key, required this.menuId, this.store});
  final String menuId;
  final CartStore? store;

  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  late final _store = widget.store ?? CartStore.instance;
  Timer? _closing;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    final closesAt = _store.cartFor(widget.menuId)?.window.orderClosingAt;
    if (closesAt != null) {
      final remaining = closesAt.difference(DateTime.now());
      _closing = Timer(
        remaining.isNegative ? Duration.zero : remaining,
        () {
          if (mounted) setState(() {});
        },
      );
    }
  }

  /// Reloads the saved items, quantities and prices from the database.
  Future<void> _refresh() async {
    final cart = _store.cartFor(widget.menuId);
    if (cart == null) return;
    try {
      await _store.load(
        vendor: cart.vendor,
        window: cart.window,
        deliveryTimeRange: cart.deliveryTimeRange,
      );
    } on CartFailure catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(error.message),
          ),
        );
    }
  }

  /// Saves a cart change to the database. Changes run one at a time so
  /// quick taps can't overwrite each other; errors are shown as a message.
  Future<void> _save(Future<void> Function() change) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await change();
    } on CartFailure catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text(error.message),
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _closing?.cancel();
    super.dispose();
  }

  /// Re-reads the cart from the database, then opens checkout with the
  /// latest items and prices. Stops if the menu has closed, the cart is
  /// empty, or an item has sold out.
  Future<void> _checkout(MenuCart cart) async {
    if (_saving) return;
    setState(() => _saving = true);
    MenuCart? latest;
    String? problem;
    try {
      latest = await _store.load(
        vendor: cart.vendor,
        window: cart.window,
        deliveryTimeRange: cart.deliveryTimeRange,
      );
      if (latest == null || latest.lines.isEmpty) {
        problem = 'Your cart is empty.';
      } else if (!latest.window.isOpenAt(DateTime.now())) {
        problem = 'Ordering for this meal session has closed.';
      } else {
        final soldOut = [
          for (final line in latest.lines)
            if (!line.item.isAvailable) line.item.name,
        ];
        if (soldOut.isNotEmpty) {
          problem =
              '${soldOut.join(', ')} ${soldOut.length == 1 ? 'is' : 'are'} '
              'sold out. Remove ${soldOut.length == 1 ? 'it' : 'them'} '
              'to continue.';
        }
      }
    } on CartFailure catch (error) {
      problem = error.message;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    if (problem != null || latest == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(problem ?? 'Your cart is empty.'),
          ),
        );
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CheckoutPage(cart: latest!, store: _store),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _store,
    builder: (context, _) {
      final cart = _store.cartFor(widget.menuId);
      final isOpen = cart?.window.isOpenAt(DateTime.now()) ?? false;
      return Scaffold(
        backgroundColor: What2EatTheme.creamBackground,
        appBar: AppBar(
          backgroundColor: What2EatTheme.creamBackground,
          foregroundColor: What2EatTheme.darkGreenText,
          title: const Text('Your cart'),
          actions: [
            if (cart != null && !cart.isEmpty)
              TextButton(
                onPressed: () => _confirmClear(cart),
                child: const Text('Clear'),
              ),
          ],
        ),
        body: cart == null || cart.isEmpty
            ? _EmptyCart(onBrowse: () => Navigator.of(context).pop())
            : ListView(
                key: const ValueKey('cart-content'),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (!isOpen)
                    const _ClosedBanner(),
                  OrderMenuHeader(
                    vendorName: cart.vendor.businessName,
                    window: cart.window,
                    deliveryTimeRange: cart.deliveryTimeRange,
                  ),
                  OrderSectionCard(
                    title: 'Items',
                    child: Column(
                      children: [
                        for (final line in cart.lines) ...[
                          _CartLineTile(
                            line: line,
                            enabled: isOpen && !_saving,
                            onChanged: (quantity) => _save(
                              () => _store.setQuantity(
                                cart.menuId,
                                line.id,
                                quantity,
                              ),
                            ),
                          ),
                          if (line != cart.lines.last)
                            const Divider(
                              color: What2EatTheme.divider,
                              height: 24,
                            ),
                        ],
                      ],
                    ),
                  ),
                  if (isOpen)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Material(
                        color: What2EatTheme.goldenYellow,
                        borderRadius: BorderRadius.circular(14),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          key: const ValueKey('cart-add-more'),
                          onTap: () => Navigator.of(context).pop(),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(vertical: 14),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.add_rounded,
                                  color: What2EatTheme.darkGreenText,
                                ),
                                SizedBox(width: 8),
                                Text(
                                  'Add more items',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: What2EatTheme.darkGreenText,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  OrderSectionCard(
                    title: 'Order summary',
                    child: Column(
                      children: [
                        _SummaryRow(
                          label: 'Items (${cart.itemCount})',
                          value: formatRm(cart.totalCents),
                        ),
                        const _SummaryRow(label: 'Delivery fee', value: 'Free'),
                        const Divider(color: What2EatTheme.divider, height: 20),
                        _SummaryRow(
                          label: 'Total',
                          value: formatRm(cart.totalCents),
                          bold: true,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
        bottomNavigationBar: cart == null || cart.isEmpty
            ? null
            : OrderBottomAction(
                label: 'Proceed to checkout',
                trailing: formatRm(cart.totalCents),
                note: isOpen
                    ? null
                    : 'Ordering for this meal session has closed.',
                busy: _saving,
                onPressed: isOpen ? () => _checkout(cart) : null,
              ),
      );
    },
  );

  Future<void> _confirmClear(MenuCart cart) async {
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear cart?'),
        content: Text(
          'Remove all items from your ${cart.vendor.businessName} cart?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep items'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: What2EatTheme.forestGreen,
            ),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (clear == true) await _save(() => _store.clear(cart.menuId));
  }
}

class _CartLineTile extends StatelessWidget {
  const _CartLineTile({
    required this.line,
    required this.enabled,
    required this.onChanged,
  });

  final CartLine line;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: ValueKey('cart-line-${line.id}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: MenuFoodImage(item: line.item, size: 60),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                line.item.name,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: What2EatTheme.darkGreenText,
                ),
              ),
              OrderOptionLines(options: line.options),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: What2EatTheme.goldenYellow,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${formatRm(line.unitPriceCents)} each',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: What2EatTheme.darkGreenText,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  QuantityStepper(
                    compact: true,
                    quantity: line.quantity,
                    onDecrease: enabled
                        ? () => onChanged(line.quantity - 1)
                        : null,
                    onIncrease:
                        enabled && line.quantity < CartStore.maxQuantity
                        ? () => onChanged(line.quantity + 1)
                        : null,
                  ),
                  const Spacer(),
                  Text(
                    formatRm(line.lineTotalCents),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: What2EatTheme.darkGreenText,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    this.bold = false,
  });
  final String label, value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: bold ? 17 : 14,
      fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
      color: bold ? What2EatTheme.darkGreenText : What2EatTheme.mutedText,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}

class _ClosedBanner extends StatelessWidget {
  const _ClosedBanner();

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: What2EatTheme.softYellowBadge,
      borderRadius: BorderRadius.circular(14),
    ),
    child: const Row(
      children: [
        Icon(Icons.lock_clock_outlined, color: What2EatTheme.darkGreenText),
        SizedBox(width: 10),
        Expanded(
          child: Text(
            'Ordering for this meal session has closed. These items can no longer be ordered.',
            style: TextStyle(color: What2EatTheme.darkGreenText),
          ),
        ),
      ],
    ),
  );
}

class _EmptyCart extends StatelessWidget {
  const _EmptyCart({required this.onBrowse});
  final VoidCallback onBrowse;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(22),
            decoration: const BoxDecoration(
              color: What2EatTheme.softSurfaceAlt,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.shopping_bag_outlined,
              size: 44,
              color: What2EatTheme.forestGreen,
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Your cart is empty',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: What2EatTheme.darkGreenText,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Add dishes from this menu to start your order.',
            textAlign: TextAlign.center,
            style: TextStyle(color: What2EatTheme.mutedText),
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: onBrowse,
            style: FilledButton.styleFrom(
              backgroundColor: What2EatTheme.forestGreen,
            ),
            child: const Text('Browse menu'),
          ),
        ],
      ),
    ),
  );
}
