import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/vendor/vendor_catalog.dart';
import 'package:what2eat_starter/features/vendor/vendor_menu_schedule_repository.dart';

import 'messaging_repository_test.dart' show jsonResponse, testClient;

void main() {
  final draft = VendorMenu(
    id: 'draft',
    date: DateTime(2026, 12, 2),
    session: VendorMealSession.lunch,
    openingAt: DateTime(2026, 12, 2, 8),
    closingAt: DateTime(2026, 12, 2, 11),
    deliveryStart: 720,
    deliveryEnd: 780,
    isPublished: false,
    foodIds: ['retained', 'added'],
    unavailableFoodIds: ['retained'],
  );

  test(
    'syncs draft additions, removals and availability on Supabase',
    () async {
      final links = {'retained': true, 'removed': true};
      final writes = <String>[];
      final client = await testClient((request) async {
        final table = request.url.pathSegments.last;
        final query = request.url.queryParameters;
        switch ((request.method, table)) {
          case ('GET', 'vendors'):
            return jsonResponse([
              {'id': 'vendor'},
            ]);
          case ('GET', 'food_items'):
            expect(query['vendor_id'], 'eq.vendor');
            return jsonResponse([
              {'id': 'retained'},
              {'id': 'added'},
            ]);
          case ('PATCH', 'menus'):
            expect(query['id'], 'eq.draft');
            expect(query['is_published'], 'eq.false');
            return jsonResponse([
              {'id': 'draft'},
            ]);
          case ('GET', 'menu_items'):
            expect(query['menu_id'], 'eq.draft');
            return jsonResponse([
              for (final link in links.entries)
                {'food_item_id': link.key, 'is_available': link.value},
            ]);
          case ('POST', 'menu_items'):
            writes.add('upsert');
            expect(query['on_conflict'], 'menu_id,food_item_id');
            for (final row in jsonDecode(request.body) as List) {
              expect(row['menu_id'], 'draft');
              links[row['food_item_id'] as String] =
                  row['is_available'] as bool;
            }
            return jsonResponse(null, status: 201);
          case ('DELETE', 'menu_items'):
            writes.add('delete');
            expect(query['menu_id'], 'eq.draft');
            expect(query['food_item_id'], 'in.("removed")');
            links.remove('removed');
            return jsonResponse([
              {'food_item_id': 'removed'},
            ]);
          default:
            fail('Unexpected request ${request.method} ${request.url}');
        }
      });
      final repository = VendorMenuScheduleRepository(client);
      await repository.saveDraft(draft, create: false);
      expect(links, {'retained': false, 'added': true});
      expect(writes, ['upsert', 'delete']);

      await repository.saveDraft(draft, create: false);
      expect(writes, ['upsert', 'delete']);
    },
  );
}
