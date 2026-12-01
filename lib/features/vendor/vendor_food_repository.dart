import 'dart:async';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'vendor_catalog.dart';

class VendorFoodFailure implements Exception {
  const VendorFoodFailure(this.message, {this.saved});
  final String message;

  /// Set when the food item itself was saved but a later step failed: the
  /// item as the database now holds it, so a retry updates it instead of
  /// creating it again.
  final VendorFood? saved;
  @override
  String toString() => message;
}

/// Reads and changes the signed-in vendor's food catalog.
abstract interface class VendorFoodRepository {
  Future<List<VendorFood>> loadFoods();

  /// Creates [food] when [previous] is null, otherwise updates its name,
  /// price, description and photo. [newImage] is a newly chosen photo to
  /// upload; otherwise [VendorFood.imageUrl] is kept (null removes the
  /// photo). Customization groups and options are made to match
  /// [VendorFood.groups]: ones missing from it are deleted, ones from
  /// [previous] are updated and the rest are inserted, in list order. The
  /// category is not changed. Returns the item as saved in the database.
  Future<VendorFood> saveFood(
    VendorFood food, {
    required VendorFood? previous,
    Uint8List? newImage,
  });

  /// Deletes the food item. The database also removes it from menus.
  Future<void> deleteFood(String id);

  /// The vendor's food categories in display order.
  Future<List<VendorFoodCategory>> loadCategories();

  /// Adds a category at the end of the list and returns it. Like every
  /// category change, this leaves the display orders numbered 0, 1, 2, …
  Future<VendorFoodCategory> createCategory(String name);

  Future<void> renameCategory(String id, String name);

  /// Saves the order of the categories with [ids], first to last.
  Future<void> reorderCategories(List<String> ids);

  /// Deletes the category and renumbers the rest. The database makes its
  /// food items uncategorized.
  Future<void> deleteCategory(String id);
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
        .order('name', ascending: true)
        .order('id', ascending: true);
    return [for (final row in rows) _food(row)];
  }

  @override
  Future<VendorFood> saveFood(
    VendorFood food, {
    required VendorFood? previous,
    Uint8List? newImage,
  }) async {
    try {
      return await _save(
        food,
        previous: previous,
        newImage: newImage,
      ).timeout(const Duration(seconds: 45));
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
    required VendorFood? previous,
    Uint8List? newImage,
  }) async {
    final isNew = previous == null;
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
    final foodId = row['id'] as String;
    try {
      await _syncGroups(foodId, food.groups, previous?.groups ?? const []);
    } on Exception {
      VendorFood? saved;
      try {
        saved = await _readFood(foodId);
      } on Exception {
        saved = null;
      }
      throw VendorFoodFailure(
        'The food item was saved, but not all customizations were. Check '
        'them and save again.',
        saved: saved ?? _food(row),
      );
    }
    // Read back what the database now holds, customizations included.
    return _readFood(foodId);
  }

  Future<VendorFood> _readFood(String id) async => _food(
    await _client.from('food_items').select(_columns).eq('id', id).single(),
  );

  /// Makes the food's customization groups and options match [groups].
  /// Ids found in [previous] are database rows; other ids are new.
  Future<void> _syncGroups(
    String foodId,
    List<VendorCustomizationGroup> groups,
    List<VendorCustomizationGroup> previous,
  ) async {
    final previousById = {for (final group in previous) group.id: group};
    final keptIds = {
      for (final group in groups)
        if (previousById.containsKey(group.id)) group.id,
    };
    // Deleting a group also deletes its options.
    final removed = [
      for (final id in previousById.keys)
        if (!keptIds.contains(id)) id,
    ];
    if (removed.isNotEmpty) {
      _expectRows(
        await _client
            .from('food_customization_groups')
            .delete()
            .eq('food_item_id', foodId)
            .inFilter('id', removed)
            .select('id'),
        removed.length,
      );
    }
    for (final (index, group) in groups.indexed) {
      final values = {
        'name': group.name,
        'min_selectable': group.minSelectable,
        'max_selectable': group.maxSelectable,
        'is_required': group.isRequired,
        'display_order': index,
      };
      final old = previousById[group.id];
      final String groupId;
      if (old == null) {
        final inserted = await _client
            .from('food_customization_groups')
            .insert({...values, 'food_item_id': foodId})
            .select('id')
            .single();
        groupId = inserted['id'] as String;
      } else {
        groupId = group.id;
        _expectRows(
          await _client
              .from('food_customization_groups')
              .update(values)
              .eq('id', groupId)
              .eq('food_item_id', foodId)
              .select('id'),
          1,
        );
      }
      await _syncOptions(groupId, group.options, old?.options ?? const []);
    }
  }

  Future<void> _syncOptions(
    String groupId,
    List<VendorCustomizationOption> options,
    List<VendorCustomizationOption> previous,
  ) async {
    final previousIds = {for (final option in previous) option.id};
    final keptIds = {
      for (final option in options)
        if (previousIds.contains(option.id)) option.id,
    };
    final removed = [
      for (final id in previousIds)
        if (!keptIds.contains(id)) id,
    ];
    if (removed.isNotEmpty) {
      _expectRows(
        await _client
            .from('food_customization_options')
            .delete()
            .eq('group_id', groupId)
            .inFilter('id', removed)
            .select('id'),
        removed.length,
      );
    }
    final inserts = <Map<String, dynamic>>[];
    for (final (index, option) in options.indexed) {
      final values = {
        'name': option.name,
        'additional_price': option.additionalPrice,
        'is_available': option.isAvailable,
        'display_order': index,
      };
      if (previousIds.contains(option.id)) {
        _expectRows(
          await _client
              .from('food_customization_options')
              .update(values)
              .eq('id', option.id)
              .eq('group_id', groupId)
              .select('id'),
          1,
        );
      } else {
        inserts.add({...values, 'group_id': groupId});
      }
    }
    if (inserts.isNotEmpty) {
      _expectRows(
        await _client
            .from('food_customization_options')
            .insert(inserts)
            .select('id'),
        inserts.length,
      );
    }
  }

  /// Supabase reports no error when an update or delete matches no rows
  /// (for example when row-level security blocks it), so check the count.
  static void _expectRows(List<dynamic> rows, int expected) {
    if (rows.length != expected) throw const _CustomizationNotSaved();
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

  @override
  Future<List<VendorFoodCategory>> loadCategories() => _categoryCall(
    () async {
      final rows = await _client
          .from('food_categories')
          .select('id,name')
          .eq('vendor_id', await _currentVendorId())
          // Supabase sorts newest-first (descending) unless told otherwise.
          .order('display_order', ascending: true)
          .order('name', ascending: true);
      return [
        for (final row in rows)
          VendorFoodCategory(row['id'] as String, row['name'] as String),
      ];
    },
    'Could not load your categories. Check your connection and try again.',
  );

  @override
  Future<VendorFoodCategory> createCategory(String name) =>
      _categoryCall(() async {
        final vendorId = await _currentVendorId();
        final current = await _categoryOrders(vendorId);
        final row = await _client
            .from('food_categories')
            .insert({
              'vendor_id': vendorId,
              'name': name,
              'display_order': current.length,
            })
            .select('id,name')
            .single();
        final category = VendorFoodCategory(
          row['id'] as String,
          row['name'] as String,
        );
        // Close any gaps left by earlier changes; the new one stays last.
        await _renumberCategories(vendorId, current, [
          ...current.keys,
          category.id,
        ]);
        return category;
      }, 'Could not add the category. Please try again.');

  @override
  Future<void> renameCategory(String id, String name) =>
      _categoryCall(() async {
        final vendorId = await _currentVendorId();
        _expectCategoryRows(
          await _client
              .from('food_categories')
              .update({'name': name})
              .eq('id', id)
              .eq('vendor_id', vendorId)
              .select('id'),
          1,
        );
        final current = await _categoryOrders(vendorId);
        await _renumberCategories(vendorId, current, current.keys.toList());
      }, 'Could not rename the category. Please try again.');

  @override
  Future<void> reorderCategories(List<String> ids) =>
      _categoryCall(() async {
        final vendorId = await _currentVendorId();
        await _renumberCategories(
          vendorId,
          await _categoryOrders(vendorId),
          ids,
        );
      }, 'Could not save the new category order. Please try again.');

  @override
  Future<void> deleteCategory(String id) => _categoryCall(() async {
    final vendorId = await _currentVendorId();
    _expectCategoryRows(
      await _client
          .from('food_categories')
          .delete()
          .eq('id', id)
          .eq('vendor_id', vendorId)
          .select('id'),
      1,
    );
    // Move the categories after it up so the order has no gap.
    final current = await _categoryOrders(vendorId);
    await _renumberCategories(vendorId, current, current.keys.toList());
  }, 'Could not delete the category. Please try again.');

  /// The vendor's category ids mapped to their display order, in the same
  /// order [loadCategories] shows them.
  Future<Map<String, int>> _categoryOrders(String vendorId) async {
    final rows = await _client
        .from('food_categories')
        .select('id,display_order')
        .eq('vendor_id', vendorId)
        .order('display_order', ascending: true)
        .order('name', ascending: true);
    return {
      for (final row in rows)
        row['id'] as String: (row['display_order'] as num).toInt(),
    };
  }

  /// Sets each category in [ids] to its position in the list, 0 first.
  /// Only rows whose order in [current] differs are written.
  Future<void> _renumberCategories(
    String vendorId,
    Map<String, int> current,
    List<String> ids,
  ) async {
    for (final (index, id) in ids.indexed) {
      if (current[id] == index) continue;
      _expectCategoryRows(
        await _client
            .from('food_categories')
            .update({'display_order': index})
            .eq('id', id)
            .eq('vendor_id', vendorId)
            .select('id'),
        1,
      );
    }
  }

  /// Runs a category request, turning failures into [VendorFoodFailure].
  Future<T> _categoryCall<T>(
    Future<T> Function() request,
    String fallback,
  ) async {
    try {
      return await request().timeout(const Duration(seconds: 20));
    } on VendorFoodFailure {
      rethrow;
    } on PostgrestException catch (error) {
      throw VendorFoodFailure(switch (error.code) {
        '23505' => 'This category already exists.',
        '42501' =>
          'Your vendor account cannot change categories right now. Make sure '
              'it is approved and active.',
        _ => fallback,
      });
    } on _CategoryNotSaved {
      throw VendorFoodFailure(
        '$fallback It may have been changed or removed elsewhere.',
      );
    } on Exception {
      throw VendorFoodFailure(fallback);
    }
  }

  static void _expectCategoryRows(List<dynamic> rows, int expected) {
    if (rows.length != expected) throw const _CategoryNotSaved();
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

/// A customization write changed fewer rows than expected.
class _CustomizationNotSaved implements Exception {
  const _CustomizationNotSaved();
}

/// A category update or delete changed fewer rows than expected.
class _CategoryNotSaved implements Exception {
  const _CategoryNotSaved();
}
