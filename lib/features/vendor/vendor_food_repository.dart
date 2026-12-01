import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'vendor_catalog.dart';

class VendorFoodFailure implements Exception {
  const VendorFoodFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads the signed-in vendor's food catalog.
abstract interface class VendorFoodRepository {
  Future<List<VendorFood>> loadFoods();
}

class SupabaseVendorFoodRepository implements VendorFoodRepository {
  SupabaseVendorFoodRepository([SupabaseClient? client])
    : _client = client ?? Supabase.instance.client;
  final SupabaseClient _client;

  static const _columns =
      'id,category_id,name,description,price,image_url,'
      'groups:food_customization_groups(id,name,min_selectable,max_selectable,'
      'display_order,options:food_customization_options(id,name,'
      'additional_price,is_available,display_order))';

  @override
  Future<List<VendorFood>> loadFoods() async {
    try {
      return await _load().timeout(const Duration(seconds: 20));
    } on VendorFoodFailure {
      rethrow;
    } on Exception {
      throw const VendorFoodFailure(
        'Could not load your food items. Check your connection and try again.',
      );
    }
  }

  Future<List<VendorFood>> _load() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      throw const VendorFoodFailure('Sign in again to see your food items.');
    }
    final vendor = await _client
        .from('vendors')
        .select('id')
        .eq('user_id', userId)
        .maybeSingle();
    if (vendor == null) {
      throw const VendorFoodFailure('Your vendor business was not found.');
    }
    // Everyone signed in can read food items, so filter by this vendor.
    final rows = await _client
        .from('food_items')
        .select(_columns)
        .eq('vendor_id', vendor['id'] as String)
        .order('name')
        .order('id');
    return [for (final row in rows) _food(row)];
  }

  static VendorFood _food(Map<String, dynamic> row) => VendorFood(
    id: row['id'] as String,
    name: row['name'] as String,
    description: (row['description'] as String?)?.trim() ?? '',
    price: (row['price'] as num).toDouble(),
    categoryId: row['category_id'] as String?,
    imageUrl: row['image_url'] as String?,
    groups: [
      for (final group in _ordered(row['groups']))
        VendorCustomizationGroup(
          id: group['id'] as String,
          name: group['name'] as String,
          minSelectable: (group['min_selectable'] as num).toInt(),
          maxSelectable: (group['max_selectable'] as num).toInt(),
          options: [
            for (final option in _ordered(group['options']))
              VendorCustomizationOption(
                id: option['id'] as String,
                name: option['name'] as String,
                additionalPrice: (option['additional_price'] as num).toDouble(),
                isAvailable: option['is_available'] == true,
              ),
          ],
        ),
    ],
  );

  static List<Map<String, dynamic>> _ordered(dynamic rows) =>
      (rows as List<dynamic>? ?? [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList()
        ..sort(
          (a, b) => ((a['display_order'] as num?) ?? 0).compareTo(
            (b['display_order'] as num?) ?? 0,
          ),
        );
}
