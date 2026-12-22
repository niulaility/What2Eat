import 'dart:math';

import 'package:flutter/material.dart';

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
  static const _paymentWindow = Duration(minutes: 15);

  final _formKey = GlobalKey<FormState>();
  final _block = TextEditingController();
  final _note = TextEditingController();
  bool _placing = false;

  @override
  void dispose() {
    _block.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _placeOrder() async {
    FocusScope.of(context).unfocus();
    if (!_formKey.currentState!.validate()) return;
    final cart = widget.cart;
    if (!cart.window.isOpenAt(DateTime.now())) {
      _showMessage('Ordering for this meal session has closed.');
      return;
    }

    setState(() => _placing = true);
    // Interface only: stands in for the place_order() call.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;

    final now = DateTime.now();
    final order = PlacedOrder(
      orderNumber:
          'W2E-${Random().nextInt(1000000).toString().padLeft(6, '0')}',
      vendorName: cart.vendor.businessName,
      window: cart.window,
      deliveryTimeRange: cart.deliveryTimeRange,
      lines: List.of(cart.lines),
      totalCents: cart.totalCents,
      details: CheckoutDetails(
        blockNumber: _block.text.trim(),
        deliveryNote: _note.text.trim().isEmpty ? null : _note.text.trim(),
      ),
      placedAt: now,
      paymentExpiresAt: now.add(_paymentWindow),
    );
    // Placing the order empties this menu's cart.
    try {
      await widget.store.clear(cart.menuId);
    } on CartFailure catch (error) {
      if (!mounted) return;
      setState(() => _placing = false);
      _showMessage(error.message);
      return;
    }
    if (!mounted) return;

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
    final cart = widget.cart;
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        foregroundColor: What2EatTheme.darkGreenText,
        title: const Text('Checkout'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          key: const ValueKey('checkout-content'),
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
      bottomNavigationBar: OrderBottomAction(
        label: 'Place order',
        trailing: formatRm(cart.totalCents),
        busy: _placing,
        onPressed: _placeOrder,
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
