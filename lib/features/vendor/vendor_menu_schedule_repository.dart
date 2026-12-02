import 'dart:math';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'vendor_catalog.dart';

class VendorMenuScheduleFailure implements Exception {
  const VendorMenuScheduleFailure(this.message);
  final String message;
}

class VendorMenuScheduleRepository {
  VendorMenuScheduleRepository([this.client]);
  final SupabaseClient? client;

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
      return await request(
        db,
        vendor['id'] as String,
      ).timeout(const Duration(seconds: 20));
    } on VendorMenuScheduleFailure {
      rethrow;
    } on PostgrestException catch (error) {
      throw VendorMenuScheduleFailure(switch (error.code) {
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
        .select(
          'id,menu_date,meal_session,order_opening_at,order_closing_at,'
          'delivery_start_time,delivery_end_time,is_published,menu_items(food_item_id,is_available)',
        )
        .eq('vendor_id', vendorId)
        .order('menu_date')
        .order('id');
    return [
      for (final row in rows)
        VendorMenu(
          id: row['id'] as String,
          date: DateTime.parse(row['menu_date'] as String),
          session: VendorMealSession.values.byName(
            row['meal_session'] as String,
          ),
          openingAt: DateTime.parse(row['order_opening_at'] as String)
              .toLocal(),
          closingAt: DateTime.parse(row['order_closing_at'] as String)
              .toLocal(),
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
        ),
    ];
  });

  Future<void> saveDraft(VendorMenu menu, {required bool create}) =>
      _withVendor((db, vendorId) async {
        final schedule = {
          'menu_date': menu.date.toIso8601String().split('T').first,
          'meal_session': menu.session.name,
          'order_opening_at': menu.openingAt.toUtc().toIso8601String(),
          'order_closing_at': menu.closingAt.toUtc().toIso8601String(),
          'delivery_start_time': _time(menu.deliveryStart),
          'delivery_end_time': _time(menu.deliveryEnd),
        };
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
              .select('id');
          if (inserted.isNotEmpty) return;
          // Verify a retry after a lost response without overwriting the row.
          final saved = await db
              .from('menus')
              .select('id')
              .eq('id', menu.id)
              .eq('vendor_id', vendorId)
              .eq('is_published', false)
              .match(schedule)
              .maybeSingle();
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
            .select('id');
        if (updated.isEmpty) {
          throw const VendorMenuScheduleFailure(
            'This draft is no longer available to edit.',
          );
        }
      });

  Future<void> deleteDraft(String menuId) => _withVendor((db, vendorId) async {
    final deleted = await db
        .from('menus')
        .delete()
        .eq('id', menuId)
        .eq('vendor_id', vendorId)
        .eq('is_published', false)
        .select('id');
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
