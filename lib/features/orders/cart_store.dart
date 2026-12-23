import 'dart:math';

import 'package:flutter/foundation.dart';

import '../student/models/customer_discovery_models.dart';
import 'data/cart_repository.dart';
import 'models/cart_models.dart';

/// The customer's carts, one per menu, saved in the database
/// (`carts` / `cart_items` / `cart_item_options`). Keeps the last loaded copy
/// of each cart so screens can rebuild without waiting.
class CartStore extends ChangeNotifier {
  CartStore(this._repository);
  static final CartStore instance = CartStore(CartRepository());

  static const maxQuantity = 99;

  final CartRepository _repository;
  final Map<String, MenuCart> _carts = {};

  MenuCart? cartFor(String menuId) => _carts[menuId];

  /// Loads the saved cart for [window]'s menu from the database.
  Future<MenuCart?> load({
    required VendorProfile vendor,
    required MenuSessionWindow window,
    required String deliveryTimeRange,
  }) async {
    final lines = await _repository.loadLines(
      menuId: window.menuId,
      vendorId: vendor.id,
    );
    if (lines.isEmpty) {
      _carts.remove(window.menuId);
    } else {
      _carts[window.menuId] = MenuCart(
        vendor: vendor,
        window: window,
        deliveryTimeRange: deliveryTimeRange,
      )..lines.addAll(lines);
    }
    notifyListeners();
    return _carts[window.menuId];
  }

  /// Saves the food to the database cart for [window]'s menu, then reloads it.
  /// Throws [CartFailure] with a customer-facing message.
  Future<void> add({
    required VendorProfile vendor,
    required MenuSessionWindow window,
    required String deliveryTimeRange,
    required MenuItem item,
    required List<CartLineOption> options,
    required int quantity,
  }) async {
    await _repository.addItem(
      menuId: window.menuId,
      foodItemId: item.id,
      optionIds: [for (final option in options) option.optionId],
      quantity: quantity,
    );
    // The item is saved; a failed refresh shouldn't report it as not added.
    try {
      await load(
        vendor: vendor,
        window: window,
        deliveryTimeRange: deliveryTimeRange,
      );
    } on CartFailure {
      // The cart bar refreshes the next time the menu loads.
    }
  }

  /// Updates a line's quantity in the database; 0 removes the line.
  Future<void> setQuantity(String menuId, String lineId, int quantity) async {
    final cart = _carts[menuId];
    if (cart == null) return;
    await _repository.setQuantity(lineId, min(quantity, maxQuantity));
    await _reload(cart);
  }

  Future<void> remove(String menuId, String lineId) =>
      setQuantity(menuId, lineId, 0);

  /// Deletes the whole cart for [menuId] from the database.
  Future<void> clear(String menuId) async {
    await _repository.clear(menuId);
    if (_carts.remove(menuId) != null) notifyListeners();
  }

  /// Places a 'pending_payment' order from the cart for [menuId]. The
  /// database deletes the cart, so it is dropped here too. Throws
  /// [CartFailure] with a customer-facing message.
  Future<Map<String, dynamic>> placeOrder({
    required String menuId,
    required String blockNumber,
    String? deliveryNote,
    String? voucherId,
  }) async {
    final order = await _repository.placeOrder(
      menuId: menuId,
      blockNumber: blockNumber,
      deliveryNote: deliveryNote,
      voucherId: voucherId,
    );
    if (_carts.remove(menuId) != null) notifyListeners();
    return order;
  }

  Future<void> _reload(MenuCart cart) => load(
    vendor: cart.vendor,
    window: cart.window,
    deliveryTimeRange: cart.deliveryTimeRange,
  );
}
