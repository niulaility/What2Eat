import 'package:supabase_flutter/supabase_flutter.dart';

import '../../student/models/customer_discovery_models.dart';
import '../models/cart_models.dart';

class CartFailure implements Exception {
  const CartFailure(this.message);
  final String message;
}

/// Reads and writes the customer's carts (`carts`, `cart_items`,
/// `cart_item_options`). Row-level security limits every query to the
/// signed-in customer's own carts.
class CartRepository {
  CartRepository({this.client});

  final SupabaseClient? client;

  SupabaseClient get _db => client ?? Supabase.instance.client;

  static const _timeout = Duration(seconds: 20);

  /// Adds [quantity] of a food (with its selected options) to the cart for
  /// [menuId]. Identical food + options are merged by the database.
  Future<void> addItem({
    required String menuId,
    required String foodItemId,
    required List<String> optionIds,
    required int quantity,
  }) => _guard('Could not add this item to your cart. Please try again.', () async {
    await _db.rpc<dynamic>(
      'add_to_cart',
      params: {
        'p_menu_id': menuId,
        'p_food_item_id': foodItemId,
        'p_option_ids': optionIds,
        'p_quantity': quantity,
      },
    );
  });

  /// The lines in the customer's cart for [menuId], oldest first.
  /// Empty when the customer has no cart for this menu.
  Future<List<CartLine>> loadLines({
    required String menuId,
    required String vendorId,
  }) => _guard('Could not load your cart. Please try again.', () async {
    final cart = await _db
        .from('carts')
        .select(
          'id,items:cart_items(id,quantity,created_at,'
          'menu_item:menu_items(id,is_available,'
          'food:food_items(id,name,description,price,image_url,is_available)),'
          'options:cart_item_options(option:food_customization_options('
          'id,name,additional_price,display_order,'
          'group:food_customization_groups(id,name,display_order))))',
        )
        .eq('menu_id', menuId)
        .maybeSingle();
    if (cart == null) return <CartLine>[];

    final items = _rows(cart['items'])
      ..sort(
        (a, b) => (a['created_at'] as String).compareTo(b['created_at'] as String),
      );
    final lines = <CartLine>[];
    for (final row in items) {
      final menuItem = row['menu_item'] as Map<String, dynamic>?;
      final food = menuItem?['food'] as Map<String, dynamic>?;
      if (menuItem == null || food == null) continue;

      final options = [
        for (final entry in _rows(row['options']))
          if (entry['option'] case final Map<dynamic, dynamic> option)
            Map<String, dynamic>.from(option),
      ]..sort((a, b) {
          final groupOrder = _order(a['group']).compareTo(_order(b['group']));
          return groupOrder != 0
              ? groupOrder
              : _order(a).compareTo(_order(b));
        });

      lines.add(
        CartLine(
          id: row['id'] as String,
          quantity: (row['quantity'] as num).toInt(),
          item: MenuItem(
            id: food['id'] as String,
            vendorId: vendorId,
            sessionIds: const [],
            name: food['name'] as String,
            description: food['description'] as String? ?? '',
            price: (food['price'] as num).toDouble(),
            imageUrl: food['image_url'] as String?,
            category: '',
            isAvailable:
                menuItem['is_available'] == true && food['is_available'] == true,
            customizationGroups: const [],
          ),
          options: [
            for (final option in options)
              CartLineOption(
                groupId: (option['group'] as Map?)?['id'] as String? ?? '',
                groupTitle: (option['group'] as Map?)?['name'] as String? ?? '',
                optionId: option['id'] as String,
                optionName: option['name'] as String,
                priceDelta: (option['additional_price'] as num).toDouble(),
              ),
          ],
        ),
      );
    }
    return lines;
  });

  /// Sets a line's quantity; 0 or less removes the line.
  Future<void> setQuantity(String lineId, int quantity) => _guard(
    'Could not update your cart. Please try again.',
    () async {
      if (quantity <= 0) {
        await _db.from('cart_items').delete().eq('id', lineId);
      } else {
        await _db
            .from('cart_items')
            .update({'quantity': quantity})
            .eq('id', lineId);
      }
    },
  );

  /// Deletes the whole cart for [menuId] (its items are deleted with it).
  Future<void> clear(String menuId) => _guard(
    'Could not clear your cart. Please try again.',
    () async {
      await _db.from('carts').delete().eq('menu_id', menuId);
    },
  );

  Future<T> _guard<T>(String fallback, Future<T> Function() request) async {
    try {
      return await request().timeout(_timeout);
    } on PostgrestException catch (error) {
      // Messages raised by add_to_cart are written for customers.
      final message = error.message.trim();
      throw CartFailure(
        error.code == 'P0001' ||
                error.code == 'P0002' ||
                error.code == '22023' ||
                error.code == '42501'
            ? message
            : fallback,
      );
    } on Exception {
      throw CartFailure(fallback);
    }
  }

  static List<Map<String, dynamic>> _rows(dynamic value) =>
      (value as List<dynamic>? ?? [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();

  static int _order(dynamic row) =>
      ((row as Map?)?['display_order'] as num?)?.toInt() ?? 0;
}
