import 'dart:math';

import 'package:flutter/foundation.dart';

import '../student/models/customer_discovery_models.dart';
import 'models/cart_models.dart';

/// In-memory carts, one per menu. Interface-only for now: nothing is saved
/// to the database, so carts are cleared when the app restarts.
class CartStore extends ChangeNotifier {
  CartStore._();
  static final CartStore instance = CartStore._();

  static const maxQuantity = 99;

  final Map<String, MenuCart> _carts = {};
  int _nextLineId = 0;

  MenuCart? cartFor(String menuId) => _carts[menuId];

  /// Adds a food to the cart for [window]'s menu, creating the cart if needed.
  /// Identical food + options are merged into the existing line.
  void add({
    required VendorProfile vendor,
    required MenuSessionWindow window,
    required String deliveryTimeRange,
    required MenuItem item,
    required List<CartLineOption> options,
    required int quantity,
  }) {
    final cart = _carts.putIfAbsent(
      window.menuId,
      () => MenuCart(
        vendor: vendor,
        window: window,
        deliveryTimeRange: deliveryTimeRange,
      ),
    );
    final line = CartLine(
      id: 'line-${_nextLineId++}',
      item: item,
      options: options,
      quantity: quantity,
    );
    final existing = cart.lines
        .where((l) => l.signature == line.signature)
        .firstOrNull;
    if (existing != null) {
      existing.quantity = min(existing.quantity + quantity, maxQuantity);
    } else {
      cart.lines.add(line);
    }
    notifyListeners();
  }

  void setQuantity(String menuId, String lineId, int quantity) {
    final cart = _carts[menuId];
    final line = cart?.lines.where((l) => l.id == lineId).firstOrNull;
    if (cart == null || line == null) return;
    if (quantity <= 0) {
      cart.lines.remove(line);
    } else {
      line.quantity = min(quantity, maxQuantity);
    }
    if (cart.isEmpty) _carts.remove(menuId);
    notifyListeners();
  }

  void remove(String menuId, String lineId) => setQuantity(menuId, lineId, 0);

  void clear(String menuId) {
    if (_carts.remove(menuId) != null) notifyListeners();
  }
}
