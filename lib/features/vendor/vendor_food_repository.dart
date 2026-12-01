import 'dart:async';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'vendor_catalog.dart';

class VendorFoodFailure implements Exception {
  const VendorFoodFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads and changes the signed-in vendor's food catalog.
abstract interface class VendorFoodRepository {
  Future<List<VendorFood>> loadFoods();

  /// Creates [food] when [isNew], otherwise updates its name, price,
  /// description and photo. [newImage] is a newly chosen photo to upload;
  /// otherwise [VendorFood.imageUrl] is kept (null removes the photo).
  /// Category and customizations are not changed. Returns the saved item.
  Future<VendorFood> saveFood(
    VendorFood food, {
    required bool isNew,
    Uint8List? newImage,
  });

  /// Deletes the food item. The database also removes it from menus.
  Future<void> deleteFood(String id);
}

class SupabaseVendorFoodRepository implements VendorFoodRepository {
  SupabaseVendorFoodRepository([SupabaseClient? client])
    : _client = client ?? Supabase.instance.client;
  final SupabaseClient _client;
  String? _vendorId;

  static const _bucket = 'food-images';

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

  String get _userId {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      throw const VendorFoodFailure('Sign in again to manage your food items.');
    }
    return userId;
  }

  Future<String> _currentVendorId() async {
    final cached = _vendorId;
    if (cached != null) return cached;
    final vendor = await _client
        .from('vendors')
        .select('id')
        .eq('user_id', _userId)
        .maybeSingle();
    if (vendor == null) {
      throw const VendorFoodFailure('Your vendor business was not found.');
    }
    return _vendorId = vendor['id'] as String;
  }

  Future<List<VendorFood>> _load() async {
    // Everyone signed in can read food items, so filter by this vendor.
    final rows = await _client
        .from('food_items')
        .select(_columns)
        .eq('vendor_id', await _currentVendorId())
        .order('name')
        .order('id');
    return [for (final row in rows) _food(row)];
  }

  @override
  Future<VendorFood> saveFood(
    VendorFood food, {
    required bool isNew,
    Uint8List? newImage,
  }) async {
    try {
      return await _save(
        food,
        isNew: isNew,
        newImage: newImage,
      ).timeout(const Duration(seconds: 30));
    } on VendorFoodFailure {
      rethrow;
    } on TimeoutException {
      throw const VendorFoodFailure(
        'The server did not respond in time, so the item may or may not have '
        'been saved. Go back to check before trying again.',
      );
    } on PostgrestException catch (error) {
      throw VendorFoodFailure(_writeError(error));
    } on StorageException {
      throw const VendorFoodFailure(
        'Could not upload the photo. Try again or choose another photo.',
      );
    } on Exception {
      throw const VendorFoodFailure(
        'Could not save the food item. Check your connection and try again.',
      );
    }
  }

  Future<VendorFood> _save(
    VendorFood food, {
    required bool isNew,
    Uint8List? newImage,
  }) async {
    final vendorId = await _currentVendorId();
    final imageUrl = newImage != null
        ? await _uploadImage(newImage)
        : food.imageUrl;
    final description = food.description.trim();
    final values = <String, dynamic>{
      'name': food.name,
      'description': description.isEmpty ? null : description,
      'price': food.price,
      'image_url': imageUrl,
    };
    final row = isNew
        ? await _client
              .from('food_items')
              .insert({
                ...values,
                'vendor_id': vendorId,
                'category_id': food.categoryId,
              })
              .select(_columns)
              .single()
        : await _client
              .from('food_items')
              .update(values)
              .eq('id', food.id)
              .eq('vendor_id', vendorId)
              .select(_columns)
              .maybeSingle();
    if (row == null) {
      throw const VendorFoodFailure(
        'This food item no longer exists. Go back to refresh your list.',
      );
    }
    return _food(row);
  }

  /// Uploads a JPEG, PNG or WebP photo and returns its public URL.
  Future<String> _uploadImage(Uint8List bytes) async {
    final (extension, contentType) = _imageType(bytes);
    final path =
        '$_userId/${DateTime.now().microsecondsSinceEpoch}.$extension';
    await _client.storage
        .from(_bucket)
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: contentType),
        );
    return _client.storage.from(_bucket).getPublicUrl(path);
  }

  static (String, String) _imageType(Uint8List bytes) {
    if (bytes.length >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50) {
      return ('png', 'image/png');
    }
    if (bytes.length >= 12 &&
        String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
      return ('webp', 'image/webp');
    }
    return ('jpg', 'image/jpeg');
  }

  @override
  Future<void> deleteFood(String id) async {
    try {
      final deleted = await _client
          .from('food_items')
          .delete()
          .eq('id', id)
          .eq('vendor_id', await _currentVendorId())
          .select('id')
          .timeout(const Duration(seconds: 20));
      if (deleted.isEmpty) {
        throw const VendorFoodFailure(
          'Could not remove this food item. It may already be removed.',
        );
      }
    } on VendorFoodFailure {
      rethrow;
    } on PostgrestException catch (error) {
      throw VendorFoodFailure(_writeError(error));
    } on Exception {
      throw const VendorFoodFailure(
        'Could not remove the food item. Check your connection and try again.',
      );
    }
  }

  static String _writeError(PostgrestException error) => switch (error.code) {
    // Row-level security: only approved, active vendors manage food items.
    '42501' =>
      'Your vendor account cannot change food items right now. Make sure it '
          'is approved and active.',
    '23514' => 'Check the food name and price, then try again.',
    _ => 'Could not save the change. Please try again.',
  };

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
