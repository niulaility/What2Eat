import 'dart:async';

import 'package:flutter/material.dart';

import '../orders/cart_page.dart';
import '../orders/cart_store.dart';
import '../orders/data/cart_repository.dart';
import '../orders/models/cart_models.dart';
import '../orders/order_navigation.dart';
import 'data/customer_menu_repository.dart';
import 'models/customer_discovery_models.dart';
import 'theme/what2eat_theme.dart';
import 'widgets/menu_food_image.dart';
import 'widgets/customer_food_details_sheet.dart';

class VendorSessionMenuPage extends StatefulWidget {
  const VendorSessionMenuPage({
    super.key,
    required this.vendor,
    required this.menu,
    this.repository,
  });

  /// Route name, so checkout can return here after payment.
  static const routeName = orderMenuRouteName;

  final VendorProfile vendor;
  final MenuSessionWindow menu;
  final CustomerMenuRepository? repository;

  @override
  State<VendorSessionMenuPage> createState() => _VendorSessionMenuPageState();
}

class _VendorSessionMenuPageState extends State<VendorSessionMenuPage>
    with WidgetsBindingObserver {
  late final _repository = widget.repository ?? CustomerMenuRepository();
  final _carts = CartStore.instance;
  CustomerMenu? _menu;
  String? _category, _error;
  bool _loading = true;
  bool _foodOpen = false;
  Timer? _closing;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _closing?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    if (_foodOpen) Navigator.of(context).pop();
    final request = ++_request;
    _closing?.cancel();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final menu = await _repository.loadMenu(
        vendorId: widget.vendor.id,
        menuId: widget.menu.menuId,
      );
      if (!mounted || request != _request) return;
      if (!menu.window.isOpenAt(DateTime.now())) {
        throw const MenuBrowseFailure('This meal session is not open.');
      }
      setState(() {
        _menu = menu;
        if (!menu.items.any((item) => item.category == _category)) {
          _category = null;
        }
        _loading = false;
      });
      final remaining = menu.window.orderClosingAt.difference(DateTime.now());
      _closing = Timer(
        remaining.isNegative ? Duration.zero : remaining,
        _expire,
      );
      unawaited(_loadCart(menu));
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _menu = null;
        _loading = false;
        _error = error is MenuBrowseFailure
            ? error.message
            : 'Could not load this menu. Please try again.';
      });
    }
  }

  void _expire() {
    if (!mounted) return;
    if (_foodOpen) Navigator.of(context).pop();
    setState(() {
      _menu = null;
      _error = 'Ordering for this meal session has closed.';
    });
  }

  Future<void> _openFood(MenuItem item) async {
    if (_foodOpen) return;
    if (_menu?.window.isOpenAt(DateTime.now()) != true) {
      _expire();
      return;
    }
    _foodOpen = true;
    final selection = await showModalBottomSheet<FoodCartSelection>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: What2EatTheme.creamBackground,
      builder: (_) => CustomerFoodDetailsSheet(
        vendorId: widget.vendor.id,
        menuId: widget.menu.menuId,
        foodId: item.id,
        repository: _repository,
        onAddToCart: _saveToCart,
      ),
    );
    _foodOpen = false;
    if (selection == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            '${selection.quantity} × ${selection.item.name} added to cart',
          ),
          action: SnackBarAction(label: 'View cart', onPressed: _openCart),
        ),
      );
  }

  /// Saves the selection to the customer's cart in the database.
  /// Throws [CartFailure] so the food sheet can show the message.
  Future<void> _saveToCart(FoodCartSelection selection) async {
    final menu = _menu;
    if (menu == null || !menu.window.isOpenAt(DateTime.now())) {
      throw const CartFailure('Ordering for this meal session has closed.');
    }
    await _carts.add(
      vendor: widget.vendor,
      window: menu.window,
      deliveryTimeRange: menu.deliveryTimeRange,
      item: selection.item,
      options: selection.options,
      quantity: selection.quantity,
    );
  }

  /// Loads this menu's saved cart so the cart bar shows it.
  Future<void> _loadCart(CustomerMenu menu) async {
    try {
      await _carts.load(
        vendor: widget.vendor,
        window: menu.window,
        deliveryTimeRange: menu.deliveryTimeRange,
      );
    } on CartFailure {
      // The menu still works; the cart bar just stays hidden.
    }
  }

  Future<void> _openCart() async {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => CartPage(menuId: widget.menu.menuId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final menu = _menu;
    final categories =
        menu?.items.map((item) => item.category).toSet() ?? <String>{};
    final items =
        menu?.items
            .where((item) => _category == null || item.category == _category)
            .toList() ??
        <MenuItem>[];
    return Scaffold(
      backgroundColor: What2EatTheme.creamBackground,
      appBar: AppBar(
        backgroundColor: What2EatTheme.creamBackground,
        foregroundColor: What2EatTheme.darkGreenText,
        title: Text(
          '${widget.menu.session.name} Menu',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh menu',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
          ListenableBuilder(
            listenable: _carts,
            builder: (context, _) {
              final count = _carts.cartFor(widget.menu.menuId)?.itemCount ?? 0;
              return IconButton(
                key: const ValueKey('menu-cart-button'),
                tooltip: 'View cart',
                onPressed: _openCart,
                icon: Badge(
                  isLabelVisible: count > 0,
                  label: Text('$count'),
                  backgroundColor: What2EatTheme.goldenYellow,
                  textColor: What2EatTheme.darkGreenText,
                  child: const Icon(Icons.shopping_bag_outlined),
                ),
              );
            },
          ),
        ],
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: _carts,
        builder: (context, _) {
          final cart = _carts.cartFor(widget.menu.menuId);
          if (cart == null || cart.isEmpty || _menu == null) {
            return const SizedBox.shrink();
          }
          return _CartBar(cart: cart, onTap: _openCart);
        },
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: _load,
                        child: const Text('Try again'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                key: const ValueKey('digital-menu'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                children: [
                  Text(
                    widget.vendor.businessName,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      color: What2EatTheme.darkGreenText,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${menu!.window.menuDate.day}/${menu.window.menuDate.month}/${menu.window.menuDate.year}',
                    style: const TextStyle(
                      color: What2EatTheme.mutedText,
                      height: 1.5,
                    ),
                  ),
                  Text(
                    'Ordering closes ${_time(menu.window.orderClosingAt)}',
                    style: const TextStyle(
                      color: What2EatTheme.mutedText,
                      height: 1.5,
                    ),
                  ),
                  Text(
                    'Estimated delivery ${menu.deliveryTimeRange}',
                    style: const TextStyle(
                      color: What2EatTheme.mutedText,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (categories.isNotEmpty) ...[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _filter('All', null),
                          for (final category in categories)
                            _filter(category, category),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Text(
                        'No dishes published for this meal session yet.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  for (final item in items)
                    _FoodItemCard(item: item, onTap: () => _openFood(item)),
                ],
              ),
            ),
    );
  }

  String _time(DateTime value) =>
      '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
  Widget _filter(String label, String? value) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: FilterChip(
      selected: _category == value,
      onSelected: (_) => setState(() => _category = value),
      label: Text(label),
      selectedColor: What2EatTheme.softSurface,
      backgroundColor: Colors.white,
      checkmarkColor: What2EatTheme.forestGreen,
      labelStyle: const TextStyle(color: What2EatTheme.darkGreenText),
      side: const BorderSide(color: What2EatTheme.border),
      shape: const StadiumBorder(),
    ),
  );
}

class _CartBar extends StatelessWidget {
  const _CartBar({required this.cart, required this.onTap});
  final MenuCart cart;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Material(
        color: What2EatTheme.forestGreen,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('menu-cart-bar'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: What2EatTheme.goldenYellow,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '${cart.itemCount}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: What2EatTheme.darkGreenText,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'View cart',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
                Text(
                  formatRm(cart.totalCents),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _FoodItemCard extends StatelessWidget {
  const _FoodItemCard({required this.item, required this.onTap});
  final MenuItem item;
  final VoidCallback onTap;
  static const _greyscale = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Opacity(
      // Sold out items are greyed out and can't be opened.
      opacity: item.isAvailable ? 1 : .55,
      child: Material(
      color: item.isAvailable ? Colors.white : What2EatTheme.softSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: What2EatTheme.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('menu-food-${item.id}'),
        onTap: item.isAvailable ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: item.isAvailable
                    ? MenuFoodImage(item: item, size: 72)
                    : ColorFiltered(
                        colorFilter: _greyscale,
                        child: MenuFoodImage(item: item, size: 72),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: What2EatTheme.darkGreenText,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: item.isAvailable
                                ? What2EatTheme.goldenYellow
                                : What2EatTheme.border,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            'RM ${item.price.toStringAsFixed(2)}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: What2EatTheme.darkGreenText,
                            ),
                          ),
                        ),
                        if (!item.isAvailable)
                          const Text(
                            'Sold out',
                            style: TextStyle(color: What2EatTheme.mutedText),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    ),
  );
}
