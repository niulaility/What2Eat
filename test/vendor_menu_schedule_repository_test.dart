import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:what2eat_starter/features/vendor/vendor_catalog.dart';
import 'package:what2eat_starter/features/vendor/vendor_menu_schedule_repository.dart';

import 'messaging_repository_test.dart'
    show jsonResponse, singleOrList, testClient;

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

  test(
    'publishes after assignments save and recognizes a lost reply',
    () async {
      var exists = false;
      var published = false;
      var failFoodSave = true;
      final foodRows = <Map<String, dynamic>>[];
      final writes = <String>[];
      Map<String, dynamic> menuRow() => {
        'id': draft.id,
        'menu_date': '2026-12-02',
        'meal_session': draft.session.name,
        'order_opening_at': draft.openingAt.toUtc().toIso8601String(),
        'order_closing_at': draft.closingAt.toUtc().toIso8601String(),
        'delivery_start_time': '12:00:00',
        'delivery_end_time': '13:00:00',
        'is_published': published,
        'menu_items': foodRows,
      };
      final client = await testClient((request) async {
        final table = request.url.pathSegments.last;
        final query = request.url.queryParameters;
        switch ((request.method, table)) {
          case ('GET', 'vendors'):
            return jsonResponse([
              {'id': 'vendor'},
            ]);
          case ('GET', 'food_items'):
            return jsonResponse([
              {'id': 'retained'},
              {'id': 'added'},
            ]);
          case ('GET', 'menus'):
            expect(query['id'], 'eq.draft');
            expect(query['vendor_id'], 'eq.vendor');
            return jsonResponse(exists ? singleOrList(request, menuRow()) : []);
          case ('POST', 'menus'):
            expect(jsonDecode(request.body)['is_published'], false);
            if (exists) return jsonResponse([]);
            exists = true;
            writes.add('draft');
            return jsonResponse([
              {'id': draft.id},
            ]);
          case ('GET', 'menu_items'):
            return jsonResponse(foodRows);
          case ('POST', 'menu_items'):
            expect(published, false);
            if (failFoodSave) {
              failFoodSave = false;
              return jsonResponse({'message': 'Food save failed'}, status: 400);
            }
            foodRows.addAll((jsonDecode(request.body) as List).cast());
            writes.add('foods');
            return jsonResponse(null, status: 201);
          case ('PATCH', 'menus'):
            expect(query['vendor_id'], 'eq.vendor');
            expect(query['is_published'], 'eq.false');
            expect(jsonDecode(request.body), {'is_published': true});
            expect(foodRows, hasLength(2));
            published = true;
            writes.add('publish');
            return jsonResponse({'message': 'Reply lost'}, status: 400);
          default:
            fail('Unexpected request ${request.method} ${request.url}');
        }
      });
      final repository = VendorMenuScheduleRepository(client);
      Future<VendorMenu> publish() =>
          repository.publishMenu(draft.id, draft: draft, create: true);

      await expectLater(
        publish(),
        throwsA(
          isA<VendorMenuScheduleFailure>().having(
            (failure) => failure.message,
            'message',
            contains('food assignments'),
          ),
        ),
      );
      expect(writes, ['draft']);
      expect(published, false);
      await expectLater(publish(), throwsA(isA<VendorMenuScheduleFailure>()));
      expect(writes, ['draft', 'foods', 'publish']);
      final saved = await publish();
      expect(saved.isPublished, true);
      expect(saved.foodIds, unorderedEquals(draft.foodIds));
      expect(saved.unavailableFoodIds, draft.unavailableFoodIds);
      expect(writes, ['draft', 'foods', 'publish']);
    },
  );
}
