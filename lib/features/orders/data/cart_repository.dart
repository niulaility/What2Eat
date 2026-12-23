import 'package:flutter/foundation.dart';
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

  static const maxQuantity = 99;

  /// Adds [quantity] of a food (with its selected options) to the cart for
  /// [menuId], after checking it against the current menu. Writes straight
  /// into `carts`, `cart_items` and `cart_item_options`. The same food with
  /// the same options is merged into the existing line.
  Future<void> addItem({
    required String menuId,
    required String foodItemId,
    required List<String> optionIds,
    required int quantity,
  }) => _guard('Could not add this item to your cart. Please try again.', () async {
    final options = optionIds.toSet().toList()..sort();

    // 1. Check against the current menu.
    final menuItemId = await _checkMenu(
      menuId: menuId,
      foodItemId: foodItemId,
      optionIds: options,
    );

    // 2. The customer's cart for this menu (created if needed).
    final cartId = await _cartId(menuId);

    // 3. Same food + same options already in the cart: add to its quantity.
    final lines = await _db
        .from('cart_items')
        .select('id,quantity,options:cart_item_options(option_id)')
        .eq('cart_id', cartId)
        .eq('menu_item_id', menuItemId);
    for (final line in _rows(lines)) {
      final lineOptions = [
        for (final o in _rows(line['options'])) o['option_id'] as String,
      ]..sort();
      if (_sameOptions(lineOptions, options)) {
        final current = (line['quantity'] as num).toInt();
        await _db
            .from('cart_items')
            .update({'quantity': (current + quantity).clamp(1, maxQuantity)})
            .eq('id', line['id'] as String);
        return;
      }
    }

    // 4. Otherwise save a new line with its options.
    final line = await _db
        .from('cart_items')
        .insert({
          'cart_id': cartId,
          'menu_item_id': menuItemId,
          'quantity': quantity.clamp(1, maxQuantity),
        })
        .select('id')
        .single();
    final lineId = line['id'] as String;
    if (options.isEmpty) return;
    try {
      await _db.from('cart_item_options').insert([
        for (final optionId in options)
          {'cart_item_id': lineId, 'option_id': optionId},
      ]);
    } catch (_) {
      // Don't leave a line without its options.
      await _db.from('cart_items').delete().eq('id', lineId);
      rethrow;
    }
  });

  /// Checks the menu is published and open, its vendor is active, the food is
  /// on the menu and not sold out, and the options belong to the food and are
  /// available. Returns the `menu_items` id.
  Future<String> _checkMenu({
    required String menuId,
    required String foodItemId,
    required List<String> optionIds,
  }) async {
    final menu = await _db
        .from('menus')
        .select(
          'id,order_opening_at,order_closing_at,'
          'vendor:vendors!inner(status,is_active)',
        )
        .eq('id', menuId)
        .eq('is_published', true)
        .maybeSingle();
    final vendor = menu?['vendor'] as Map?;
    if (menu == null ||
        vendor?['status'] != 'approved' ||
        vendor?['is_active'] != true) {
      throw const CartFailure('This menu is no longer available.');
    }
    final now = DateTime.now();
    final opensAt = DateTime.parse(menu['order_opening_at'] as String);
    final closesAt = DateTime.parse(menu['order_closing_at'] as String);
    if (now.isBefore(opensAt) || !now.isBefore(closesAt)) {
      throw const CartFailure('This menu is not open for orders.');
    }

    final item = await _db
        .from('menu_items')
        .select('id,is_available,food:food_items(name)')
        .eq('menu_id', menuId)
        .eq('food_item_id', foodItemId)
        .maybeSingle();
    final food = item?['food'] as Map?;
    if (item == null || food == null) {
      throw const CartFailure('This food item is no longer on this menu.');
    }
    // Availability is set per menu on menu_items.
    if (item['is_available'] != true) {
      throw CartFailure('${food['name']} is sold out.');
    }

    if (optionIds.isNotEmpty) {
      final rows = await _db
          .from('food_customization_options')
          .select('id,is_available,group:food_customization_groups!inner(food_item_id)')
          .inFilter('id', optionIds)
          .eq('group.food_item_id', foodItemId);
      final found = _rows(rows);
      if (found.length != optionIds.length) {
        throw CartFailure(
          'A selected option no longer belongs to ${food['name']}.',
        );
      }
      if (found.any((o) => o['is_available'] != true)) {
        throw CartFailure(
          'A selected option for ${food['name']} is no longer available.',
        );
      }
    }
    return item['id'] as String;
  }

  /// The customer's cart id for [menuId], creating the cart if needed.
  Future<String> _cartId(String menuId) async {
    final existing = await _db
        .from('carts')
        .select('id')
        .eq('menu_id', menuId)
        .maybeSingle();
    if (existing != null) return existing['id'] as String;

    final customerId = await _db.rpc<dynamic>('current_customer_id');
    if (customerId is! String) {
      throw const CartFailure('Only customers can add items to a cart.');
    }
    try {
      final cart = await _db
          .from('carts')
          .insert({'customer_id': customerId, 'menu_id': menuId})
          .select('id')
          .single();
      return cart['id'] as String;
    } on PostgrestException catch (error) {
      // Created at the same moment by another tap: use that cart.
      if (error.code != '23505') rethrow;
      final cart = await _db
          .from('carts')
          .select('id')
          .eq('menu_id', menuId)
          .single();
      return cart['id'] as String;
    }
  }

  static bool _sameOptions(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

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
          'food:food_items(id,name,description,price,image_url)),'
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
                menuItem['is_available'] == true,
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

  /// Checks out the customer's cart for [menuId] with `place_order()`: the
  /// database re-checks the menu, prices and choices, saves a
  /// 'pending_payment' order with the delivery details and deletes the cart.
  /// Returns the order row.
  Future<Map<String, dynamic>> placeOrder({
    required String menuId,
    required String blockNumber,
    String? deliveryNote,
    String? voucherId,
  }) => _guard('Could not place your order. Please try again.', () async {
    final cart = await _db
        .from('carts')
        .select('id')
        .eq('menu_id', menuId)
        .maybeSingle();
    if (cart == null) throw const CartFailure('Your cart is empty.');

    final order = await _db.rpc<dynamic>(
      'place_order',
      params: {
        'p_cart_id': cart['id'],
        'p_block_number': blockNumber,
        'p_delivery_note': deliveryNote,
        'p_voucher_id': voucherId,
      },
    );
    if (order is! Map) {
      throw const CartFailure('Could not place your order. Please try again.');
    }
    return Map<String, dynamic>.from(order);
  });

  Future<T> _guard<T>(String fallback, Future<T> Function() request) async {
    try {
      return await request().timeout(_timeout);
    } on CartFailure {
      rethrow;
    } on PostgrestException catch (error) {
      debugPrint(
        'CartRepository: ${error.code} ${error.message} '
        '${error.details ?? ''} ${error.hint ?? ''}',
      );
      // Messages raised by the database checks are written for customers.
      if (const {'P0001', 'P0002', '22023', '23514'}.contains(error.code)) {
        throw CartFailure(error.message.trim());
      }
      // Debug builds show the real error to help fix it.
      throw CartFailure(
        kDebugMode ? '$fallback\n[${error.code}] ${error.message}' : fallback,
      );
    } on Exception catch (error) {
      debugPrint('CartRepository: $error');
      throw CartFailure(kDebugMode ? '$fallback\n[$error]' : fallback);
    } catch (error) {
      // Not an Exception (e.g. a type error while reading a row).
      debugPrint('CartRepository: $error');
      throw CartFailure(kDebugMode ? '$fallback\n[$error]' : fallback);
    }
  }

  static List<Map<String, dynamic>> _rows(dynamic value) =>
      (value as List<dynamic>? ?? [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();

  static int _order(dynamic row) =>
      ((row as Map?)?['display_order'] as num?)?.toInt() ?? 0;
}
