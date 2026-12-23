import 'package:flutter/material.dart';

import '../student/data/customer_menu_repository.dart';
import '../student/theme/what2eat_theme.dart';
import 'cart_store.dart';
import 'data/cart_repository.dart';
import 'data/order_repository.dart';
import 'models/cart_models.dart';
import 'order_confirmation_page.dart';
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

  /// The customer's vouchers for this vendor, and the one chosen (if any).
  List<CustomerVoucher> _vouchers = const [];
  String? _voucherId;
  String? _voucherError;

  CustomerVoucher? get _voucher {
    for (final voucher in _vouchers) {
      if (voucher.id == _voucherId) return voucher;
    }
    return null;
  }

  /// The smallest online payment the gateway accepts (RM 1.00).
  static const _minPayCents = 100;

  /// What the chosen voucher pays: up to the order total, but never leaving
  /// less than RM 1.00 to pay online (same rule as place_order()).
  int get _voucherCents {
    final voucher = _voucher;
    if (voucher == null) return 0;
    final total = _cart.totalCents;
    var cents = voucher.balanceCents < total ? voucher.balanceCents : total;
    final left = total - cents;
    if (left > 0 && left < _minPayCents && total >= _minPayCents) {
      cents = total - _minPayCents;
    }
    return cents;
  }

  /// The voucher pays less than it could, to keep the RM 1.00 minimum.
  bool get _voucherReduced {
    final voucher = _voucher;
    if (voucher == null) return false;
    final full = voucher.balanceCents < _cart.totalCents
        ? voucher.balanceCents
        : _cart.totalCents;
    return _voucherCents < full;
  }

  /// What is left to pay online.
  int get _payCents => _cart.totalCents - _voucherCents;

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
      await _fetchVouchers();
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

  /// The customer's vouchers for this vendor. A failure only hides the
  /// vouchers; the order can still be placed without one.
  Future<void> _fetchVouchers() async {
    try {
      final vouchers = await OrderRepository().loadVouchers(
        widget.cart.vendor.id,
      );
      if (!mounted) return;
      setState(() {
        _vouchers = vouchers;
        _voucherError = null;
        // Drop a chosen voucher that is no longer available.
        if (_voucher == null) _voucherId = null;
      });
    } on OrderFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _vouchers = const [];
        _voucherId = null;
        _voucherError = failure.message;
      });
    }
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
        voucherId: _voucherId,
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
      voucherCents: ((row['voucher_amount'] as num? ?? 0) * 100).round(),
      details: CheckoutDetails(blockNumber: blockNumber, deliveryNote: note),
      placedAt: placedAt,
      paymentExpiresAt:
          DateTime.tryParse(
            row['payment_expires_at'] as String? ?? '',
          )?.toLocal() ??
          placedAt.add(_paymentWindow),
    );

    // Fully paid by the voucher: confirmed already, nothing to pay online.
    await Navigator.of(context).pushAndRemoveUntil<void>(
      MaterialPageRoute(
        builder: (_) => row['status'] == 'confirmed'
            ? OrderConfirmationPage(placed: order)
            : PaymentPage(order: order),
      ),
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
              title: 'Voucher',
              child: _VoucherPicker(
                vouchers: _vouchers,
                selectedId: _voucherId,
                error: _voucherError,
                note: _voucherReduced
                    ? 'The minimum online payment is RM 1.00, so this '
                          'voucher pays ${formatRm(_voucherCents)}. The rest '
                          'stays on the voucher.'
                    : null,
                enabled: !_placing && !_loading,
                onChanged: (id) => setState(() => _voucherId = id),
              ),
            ),
            OrderSectionCard(
              title: 'Order summary',
              child: OrderLinesSummary(
                lines: cart.lines,
                totalCents: _payCents,
                voucherCents: _voucherCents,
                totalLabel: _voucherCents > 0 ? 'To pay' : 'Total',
              ),
            ),
            const _PaymentNotice(),
          ],
        ),
        ),
      ),
      bottomNavigationBar: OrderBottomAction(
        label: 'Place order',
        trailing: formatRm(_payCents),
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

/// Choose one of the customer's vouchers for this vendor, or none.
class _VoucherPicker extends StatelessWidget {
  const _VoucherPicker({
    required this.vouchers,
    required this.selectedId,
    required this.enabled,
    required this.onChanged,
    this.error,
    this.note,
  });

  final List<CustomerVoucher> vouchers;
  final String? selectedId;
  final bool enabled;
  final ValueChanged<String?> onChanged;
  final String? error;

  /// Shown under the choices (e.g. the RM 1.00 minimum).
  final String? note;

  @override
  Widget build(BuildContext context) {
    if (vouchers.isEmpty) {
      return Row(
        children: [
          const Icon(
            Icons.confirmation_number_outlined,
            size: 20,
            color: What2EatTheme.subtleText,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              error ?? 'You have no vouchers for this vendor.',
              style: const TextStyle(color: What2EatTheme.mutedText),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String?>(
          key: ValueKey('voucher-picker-$selectedId'),
          initialValue: selectedId,
          isExpanded: true,
          onChanged: enabled ? onChanged : null,
          icon: const Icon(
            Icons.keyboard_arrow_down,
            color: What2EatTheme.forestGreen,
          ),
          decoration: InputDecoration(
            prefixIcon: const Icon(
              Icons.confirmation_number_outlined,
              color: What2EatTheme.subtleText,
            ),
            filled: true,
            fillColor: What2EatTheme.creamBackground,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 14,
            ),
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
              borderSide: const BorderSide(
                color: What2EatTheme.forestGreen,
                width: 1.5,
              ),
            ),
          ),
          items: [
            const DropdownMenuItem<String?>(
              value: null,
              child: Text("Don't use a voucher"),
            ),
            for (final voucher in vouchers)
              DropdownMenuItem<String?>(
                value: voucher.id,
                child: Text('${formatRm(voucher.balanceCents)} voucher'),
              ),
          ],
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              note!,
              style: const TextStyle(
                fontSize: 13,
                height: 1.4,
                color: What2EatTheme.mutedText,
              ),
            ),
          ),
      ],
    );
  }
}
