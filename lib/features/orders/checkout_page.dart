import 'package:flutter/material.dart';

import '../student/data/customer_menu_repository.dart';
import '../student/theme/what2eat_theme.dart';
import 'cart_store.dart';
import 'data/cart_repository.dart';
import 'models/cart_models.dart';
import 'order_navigation.dart';
import 'payment_page.dart';
import 'widgets/order_widgets.dart';

/// Delivery details for one cart, then places a 'pending_payment' order.
class CheckoutPage extends StatefulWidget {
  const CheckoutPage({super.key, required this.cart, required this.store});
  final MenuCart cart;
  final CartStore store;

  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  static const _noteLimit = 300;
  // Fallback only: the database sets payment_expires_at.
  static const _paymentWindow = Duration(minutes: 15);

  final _formKey = GlobalKey<FormState>();
  final _block = TextEditingController();
  final _note = TextEditingController();
  bool _placing = false;

  /// The cart and menu as last read from the database.
  late MenuCart _cart = widget.cart;
  bool _loading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  /// Pull to refresh: reads everything from the database again.
  Future<void> _load() {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    return _fetch();
  }

  /// Reads the menu's times and the saved cart (items, quantities, prices)
  /// from the database, so the page shows what will be ordered.
  Future<void> _fetch() async {
    String? error;
    MenuCart? cart;
    try {
      final menu = await CustomerMenuRepository().loadMenu(
        vendorId: widget.cart.vendor.id,
        menuId: widget.cart.menuId,
      );
      cart = await widget.store.load(
        vendor: widget.cart.vendor,
        window: menu.window,
        deliveryTimeRange: menu.deliveryTimeRange,
      );
      if (cart == null || cart.isEmpty) error = 'Your cart is empty.';
    } on MenuBrowseFailure catch (failure) {
      error = failure.message;
    } on CartFailure catch (failure) {
      error = failure.message;
    }
    if (!mounted) return;
    setState(() {
      if (cart != null && !cart.isEmpty) _cart = cart;
      _loading = false;
      _loadError = error;
    });
    if (error != null) _showMessage(error);
  }

  @override
  void dispose() {
    _block.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _placeOrder() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;
    if (_loading || _loadError != null) return;
    final cart = _cart;
    if (!cart.window.isOpenAt(DateTime.now())) {
      _showMessage('Ordering for this meal session has closed.');
      return;
    }

    setState(() => _placing = true);
    final blockNumber = _block.text.trim();
    final note = _note.text.trim().isEmpty ? null : _note.text.trim();
    // Copied before the store drops the cart.
    final lines = List.of(cart.lines);

    // Saves a 'pending_payment' order with the delivery details, and deletes
    // the cart, in the database.
    final Map<String, dynamic> row;
    try {
      row = await widget.store.placeOrder(
        menuId: cart.menuId,
        blockNumber: blockNumber,
        deliveryNote: note,
      );
    } on CartFailure catch (error) {
      if (!mounted) return;
      setState(() => _placing = false);
      _showMessage(error.message);
      return;
    }
    if (!mounted) return;

    final placedAt =
        DateTime.tryParse(row['created_at'] as String? ?? '')?.toLocal() ??
        DateTime.now();
    final order = PlacedOrder(
      id: row['id'] as String,
      orderNumber: row['order_number'] as String,
      vendorName: cart.vendor.businessName,
      window: cart.window,
      deliveryTimeRange: cart.deliveryTimeRange,
      lines: lines,
      // Prices are recalculated by the database.
      totalCents: ((row['total_amount'] as num) * 100).round(),
      details: CheckoutDetails(blockNumber: blockNumber, deliveryNote: note),
      placedAt: placedAt,
      paymentExpiresAt:
          DateTime.tryParse(
            row['payment_expires_at'] as String? ?? '',
          )?.toLocal() ??
          placedAt.add(_paymentWindow),
    );

    await Navigator.of(context).pushAndRemoveUntil<void>(
      MaterialPageRoute(builder: (_) => PaymentPage(order: order)),
      isOrderMenuRoute,
    );
  }

  void _showMessage(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(behavior: SnackBarBehavior.floating, content: Text(message)),
    );

  @override
  Widget build(BuildContext context) {
    final cart = _cart;
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        foregroundColor: What2EatTheme.darkGreenText,
        title: const Text('Checkout'),
      ),
      body: Form(
        key: _formKey,
        child: RefreshIndicator(
          color: What2EatTheme.forestGreen,
          onRefresh: _load,
          child: ListView(
          key: const ValueKey('checkout-content'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            OrderMenuHeader(
              vendorName: cart.vendor.businessName,
              window: cart.window,
              deliveryTimeRange: cart.deliveryTimeRange,
            ),
            OrderSectionCard(
              title: 'Delivery details',
              child: Column(
                children: [
                  TextFormField(
                    key: const ValueKey('checkout-block-number'),
                    controller: _block,
                    enabled: !_placing,
                    textInputAction: TextInputAction.next,
                    textCapitalization: TextCapitalization.characters,
                    maxLength: 50,
                    decoration: _decoration(
                      label: 'Block number',
                      hint: 'e.g. Block M23',
                      icon: Icons.apartment_outlined,
                    ).copyWith(counterText: ''),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Enter your block number'
                        : null,
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    key: const ValueKey('checkout-delivery-note'),
                    controller: _note,
                    enabled: !_placing,
                    minLines: 2,
                    maxLines: 4,
                    maxLength: _noteLimit,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: _decoration(
                      label: 'Description (optional)',
                      hint: 'e.g. Room 2-15, leave at the lobby',
                      icon: Icons.notes_outlined,
                    ),
                  ),
                ],
              ),
            ),
            OrderSectionCard(
              title: 'Order summary',
              child: OrderLinesSummary(
                lines: cart.lines,
                totalCents: cart.totalCents,
              ),
            ),
            const _PaymentNotice(),
          ],
        ),
        ),
      ),
      bottomNavigationBar: OrderBottomAction(
        label: 'Place order',
        trailing: formatRm(cart.totalCents),
        note: _loadError,
        busy: _placing || _loading,
        onPressed: _loadError == null ? _placeOrder : null,
      ),
    );
  }

  InputDecoration _decoration({
    required String label,
    required String hint,
    required IconData icon,
  }) => InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: Icon(icon, color: What2EatTheme.subtleText),
    filled: true,
    fillColor: What2EatTheme.creamBackground,
    alignLabelWithHint: true,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: What2EatTheme.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: What2EatTheme.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: What2EatTheme.forestGreen, width: 1.5),
    ),
  );
}

class _PaymentNotice extends StatelessWidget {
  const _PaymentNotice();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: What2EatTheme.softSurfaceAlt,
      borderRadius: BorderRadius.circular(14),
    ),
    child: const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 20, color: What2EatTheme.forestGreen),
        SizedBox(width: 10),
        Expanded(
          child: Text(
            'You will choose a payment method next. Your order is only sent '
            'to the vendor once payment is successful, and must be paid '
            'within 15 minutes.',
            style: TextStyle(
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
