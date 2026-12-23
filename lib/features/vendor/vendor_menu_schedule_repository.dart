import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'vendor_catalog.dart';

class VendorMenuScheduleFailure implements Exception {
  const VendorMenuScheduleFailure(this.message);
  final String message;
}

class VendorMenuScheduleRepository {
  VendorMenuScheduleRepository([this.client]);
  final SupabaseClient? client;
  static const _timeout = Duration(seconds: 20);
  static const _menuColumns =
      'id,menu_date,meal_session,order_opening_at,order_closing_at,'
      'delivery_start_time,delivery_end_time,is_published,'
      'menu_items(food_item_id,is_available)';

  static String newDraftId() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<T> _withVendor<T>(
    Future<T> Function(SupabaseClient, String) request,
  ) async {
    try {
      final db = client ?? Supabase.instance.client;
      final userId = db.auth.currentUser?.id;
      if (userId == null) {
        throw const VendorMenuScheduleFailure('Sign in to manage menus.');
      }
      final vendor = await db
          .from('vendors')
          .select('id')
          .eq('user_id', userId)
          .eq('status', 'approved')
          .eq('is_active', true)
          .maybeSingle()
          .timeout(const Duration(seconds: 20));
      if (vendor == null || db.auth.currentUser?.id != userId) {
        throw const VendorMenuScheduleFailure(
          'An active vendor account is required.',
        );
      }
      return await request(db, vendor['id'] as String);
    } on VendorMenuScheduleFailure {
      rethrow;
    } on PostgrestException catch (error) {
      throw VendorMenuScheduleFailure(switch (error.code) {
        // Rules for published menus (guard_published_menu_update) explain
        // themselves.
        '22023' || 'P0001' => error.message.trim(),
        '23505' => 'A menu already exists for this date and meal session.',
        '23514' => 'Check the ordering and delivery times.',
        '42501' => 'An active vendor account is required.',
        _ => 'Could not access menus. Please try again.',
      });
    } catch (_) {
      throw const VendorMenuScheduleFailure(
        'Could not access menus. Please try again.',
      );
    }
  }

  Future<List<VendorMenu>> loadMenus() => _withVendor((db, vendorId) async {
    final rows = await db
        .from('menus')
        .select(_menuColumns)
        .eq('vendor_id', vendorId)
        .order('menu_date')
        .order('id')
        .timeout(_timeout);
    return rows.map(_menuFromRow).toList();
  });

  static VendorMenu _menuFromRow(Map<String, dynamic> row) => VendorMenu(
    id: row['id'] as String,
    date: DateTime.parse(row['menu_date'] as String),
    session: VendorMealSession.values.byName(row['meal_session'] as String),
    openingAt: DateTime.parse(row['order_opening_at'] as String).toLocal(),
    closingAt: DateTime.parse(row['order_closing_at'] as String).toLocal(),
    deliveryStart: _minutes(row['delivery_start_time'] as String),
    deliveryEnd: _minutes(row['delivery_end_time'] as String),
    isPublished: row['is_published'] == true,
    foodIds: [
      for (final item in row['menu_items'] as List)
        item['food_item_id'] as String,
    ],
    unavailableFoodIds: [
      for (final item in row['menu_items'] as List)
        if (item['is_available'] == false) item['food_item_id'] as String,
    ],
  );

  Future<void> saveDraft(VendorMenu menu, {required bool create}) =>
      _withVendor(
        (db, vendorId) => _saveDraft(db, vendorId, menu, create: create),
      );

  Future<VendorMenu> publishMenu(
    String menuId, {
    VendorMenu? draft,
    bool create = false,
  }) => _withVendor((db, vendorId) async {
    final current = await _readMenu(db, vendorId, menuId);
    if (current?.isPublished == true) {
      if (draft != null && !_matchesDraft(current!, draft)) {
        throw const VendorMenuScheduleFailure(
          'This menu is already published. Reload menus to see the published version.',
        );
      }
      return current!;
    }
    final requested = draft ?? current;
    if (requested == null) {
      throw const VendorMenuScheduleFailure(
        'This draft is no longer available.',
      );
    }
    if (requested.foodIds.isEmpty) {
      throw const VendorMenuScheduleFailure('Select at least one food item.');
    }
    if (draft != null) {
      await _saveDraft(db, vendorId, draft, create: create);
    } else {
      await _validateOwnedFoods(db, vendorId, requested.foodIds.toSet());
    }

    final saved = draft == null
        ? requested
        : await _readMenu(db, vendorId, menuId);
    if (saved == null || !_matchesDraft(saved, requested)) {
      throw const VendorMenuScheduleFailure(
        'The draft changed while saving. Review its food selections and try again.',
      );
    }
    if (saved.isPublished) return saved;

    final published = await db
        .from('menus')
        .update({'is_published': true})
        .eq('id', menuId)
        .eq('vendor_id', vendorId)
        .eq('is_published', false)
        .match(_scheduleValues(saved))
        .select(_menuColumns)
        .maybeSingle()
        .timeout(_timeout);
    if (published != null) return _menuFromRow(published);
    throw const VendorMenuScheduleFailure(
      'This menu changed before publishing. Reload menus and try again.',
    );
  });

  /// Saves changes to a published menu. Its date and meal session never
  /// change. Before ordering opens, the schedule and food items can change;
  /// while ordering is open, the closing time, the delivery times and item
  /// availability. The database enforces the same rules.
  Future<VendorMenu> savePublishedMenu(VendorMenu menu) =>
      _withVendor((db, vendorId) async {
        final current = await _readMenu(db, vendorId, menu.id);
        if (current == null || !current.isPublished) {
          throw const VendorMenuScheduleFailure(
            'This menu is no longer available. Reload your menus.',
          );
        }
        final now = DateTime.now();
        if (!now.isBefore(current.closingAt)) {
          throw const VendorMenuScheduleFailure(
            'Ordering for this menu has closed, so it can no longer be changed.',
          );
        }
        final active = !now.isBefore(current.openingAt);
        if (menu.foodIds.isEmpty) {
          throw const VendorMenuScheduleFailure(
            'Select at least one food item.',
          );
        }
        // While active, items can't be added or removed.
        final selected = active
            ? current.foodIds.toSet()
            : menu.foodIds.toSet();
        await _validateOwnedFoods(db, vendorId, selected);

        // Date and session never change; the opening time is fixed once
        // ordering has opened.
        final schedule = Map.of(_scheduleValues(menu))
          ..remove('menu_date')
          ..remove('meal_session');
        if (active) schedule.remove('order_opening_at');
        final updated = await db
            .from('menus')
            .update(schedule)
            .eq('id', menu.id)
            .eq('vendor_id', vendorId)
            .eq('is_published', true)
            .select('id')
            .timeout(_timeout);
        if (updated.isEmpty) {
          throw const VendorMenuScheduleFailure(
            'This menu is no longer available. Reload your menus.',
          );
        }
        final unavailable = menu.unavailableFoodIds
            .where(selected.contains)
            .toSet();
        if (active) {
          // Only availability changes. Plain updates: an upsert would be
          // checked against the insert rule, which closes once ordering opens.
          final wasUnavailable = current.unavailableFoodIds.toSet();
          for (final foodId in selected) {
            final soldOut = unavailable.contains(foodId);
            if (soldOut == wasUnavailable.contains(foodId)) continue;
            await db
                .from('menu_items')
                .update({'is_available': !soldOut})
                .eq('menu_id', menu.id)
                .eq('food_item_id', foodId)
                .timeout(_timeout);
          }
        } else {
          await _saveFoodAssignments(
            db,
            menu.copyWith(unavailableFoodIds: unavailable.toList()),
            selected,
          );
        }
        final saved = await _readMenu(db, vendorId, menu.id);
        if (saved == null) {
          throw const VendorMenuScheduleFailure(
            'This menu is no longer available. Reload your menus.',
          );
        }
        return saved;
      });

  /// Ends ordering for an active published menu now. Customers who already
  /// ordered keep their orders.
  Future<VendorMenu> closeOrdersNow(String menuId) =>
      _withVendor((db, vendorId) async {
        final closed = await db
            .from('menus')
            .update({
              'order_closing_at': DateTime.now().toUtc().toIso8601String(),
            })
            .eq('id', menuId)
            .eq('vendor_id', vendorId)
            .eq('is_published', true)
            .select(_menuColumns)
            .maybeSingle()
            .timeout(_timeout);
        if (closed == null) {
          throw const VendorMenuScheduleFailure(
            'This menu is no longer available. Reload your menus.',
          );
        }
        return _menuFromRow(closed);
      });

  Future<VendorMenu?> _readMenu(
    SupabaseClient db,
    String vendorId,
    String menuId,
  ) async {
    final row = await db
        .from('menus')
        .select(_menuColumns)
        .eq('id', menuId)
        .eq('vendor_id', vendorId)
        .maybeSingle()
        .timeout(_timeout);
    return row == null ? null : _menuFromRow(row);
  }

  Future<void> _saveDraft(
    SupabaseClient db,
    String vendorId,
    VendorMenu menu, {
    required bool create,
  }) async {
    final selected = menu.foodIds.toSet();
    await _validateOwnedFoods(db, vendorId, selected);
    await _saveSchedule(db, vendorId, menu, create: create);
    try {
      await _saveFoodAssignments(db, menu, selected);
    } on Exception {
      throw const VendorMenuScheduleFailure(
        'The schedule was saved, but food assignments may be incomplete. Try again.',
      );
    }
  }

  Future<void> _validateOwnedFoods(
    SupabaseClient db,
    String vendorId,
    Set<String> selected,
  ) async {
    if (selected.isEmpty) return;
    final ownedFoods = await db
        .from('food_items')
        .select('id')
        .eq('vendor_id', vendorId)
        .inFilter('id', selected.toList())
        .timeout(_timeout);
    if (ownedFoods.length != selected.length) {
      throw const VendorMenuScheduleFailure(
        'Some selected foods are no longer in your catalog.',
      );
    }
  }

  static bool _matchesDraft(VendorMenu saved, VendorMenu requested) =>
      mapEquals(_scheduleValues(saved), _scheduleValues(requested)) &&
      setEquals(saved.foodIds.toSet(), requested.foodIds.toSet()) &&
      setEquals(
        saved.unavailableFoodIds.toSet(),
        requested.unavailableFoodIds.toSet(),
      );

  static Map<String, String> _scheduleValues(VendorMenu menu) => {
    'menu_date': menu.date.toIso8601String().split('T').first,
    'meal_session': menu.session.name,
    'order_opening_at': menu.openingAt.toUtc().toIso8601String(),
    'order_closing_at': menu.closingAt.toUtc().toIso8601String(),
    'delivery_start_time': _time(menu.deliveryStart),
    'delivery_end_time': _time(menu.deliveryEnd),
  };

  Future<void> _saveSchedule(
    SupabaseClient db,
    String vendorId,
    VendorMenu menu, {
    required bool create,
  }) async {
    final schedule = _scheduleValues(menu);
    if (create) {
      final inserted = await db
          .from('menus')
          .upsert(
            {
              ...schedule,
              'id': menu.id,
              'vendor_id': vendorId,
              'is_published': false,
            },
            onConflict: 'id',
            ignoreDuplicates: true,
          )
          .select('id')
          .timeout(_timeout);
      if (inserted.isNotEmpty) return;
      // Verify a retry after a lost response without overwriting the row.
      final saved = await db
          .from('menus')
          .select('id')
          .eq('id', menu.id)
          .eq('vendor_id', vendorId)
          .eq('is_published', false)
          .match(schedule)
          .maybeSingle()
          .timeout(_timeout);
      if (saved != null) return;
      throw const VendorMenuScheduleFailure(
        'This draft already exists. Reload menus before editing it.',
      );
    }
    final updated = await db
        .from('menus')
        .update(schedule)
        .eq('id', menu.id)
        .eq('vendor_id', vendorId)
        .eq('is_published', false)
        .select('id')
        .timeout(_timeout);
    if (updated.isEmpty) {
      throw const VendorMenuScheduleFailure(
        'This draft is no longer available to edit.',
      );
    }
  }

  Future<void> _saveFoodAssignments(
    SupabaseClient db,
    VendorMenu menu,
    Set<String> selected,
  ) async {
    final rows = await db
        .from('menu_items')
        .select('food_item_id,is_available')
        .eq('menu_id', menu.id)
        .timeout(_timeout);
    final existing = {
      for (final row in rows)
        row['food_item_id'] as String: row['is_available'] as bool,
    };
    final unavailable = menu.unavailableFoodIds.toSet();
    final updates = [
      for (final foodId in selected)
        if (existing[foodId] != !unavailable.contains(foodId))
          {
            'menu_id': menu.id,
            'food_item_id': foodId,
            'is_available': !unavailable.contains(foodId),
          },
    ];
    if (updates.isNotEmpty) {
      await db
          .from('menu_items')
          .upsert(updates, onConflict: 'menu_id,food_item_id')
          .timeout(_timeout);
    }
    final removed = existing.keys.toSet().difference(selected);
    if (removed.isEmpty) return;
    final deleted = await db
        .from('menu_items')
        .delete()
        .eq('menu_id', menu.id)
        .inFilter('food_item_id', removed.toList())
        .select('food_item_id')
        .timeout(_timeout);
    if (deleted.length != removed.length) {
      throw const VendorMenuScheduleFailure(
        'Food assignments changed. Retry saving.',
      );
    }
  }

  Future<void> deleteDraft(String menuId) => _withVendor((db, vendorId) async {
    final deleted = await db
        .from('menus')
        .delete()
        .eq('id', menuId)
        .eq('vendor_id', vendorId)
        .eq('is_published', false)
        .select('id')
        .timeout(_timeout);
    if (deleted.isEmpty) {
      throw const VendorMenuScheduleFailure(
        'This draft could not be deleted. Refresh your menu list.',
      );
    }
  });

  static int _minutes(String time) =>
      int.parse(time.substring(0, 2)) * 60 + int.parse(time.substring(3, 5));

  static String _time(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
      '${(minutes % 60).toString().padLeft(2, '0')}:00';
}
