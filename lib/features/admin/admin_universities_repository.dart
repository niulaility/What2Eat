import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'vendor_application_repository.dart';

/// One supported university, as administrators manage it.
class ManagedUniversity {
  const ManagedUniversity({
    required this.id,
    required this.code,
    required this.name,
    this.state,
    this.isActive = true,
    this.students = 0,
    this.vendors = 0,
  });

  final String id, code, name;
  final String? state;

  /// Off universities are hidden from registration and campus pickers.
  final bool isActive;
  final int students, vendors;

  /// The built-in "Other university" option, which always stays on.
  bool get isOther => code == 'other';

  /// Used by anyone, so it can be turned off but not deleted.
  bool get inUse => students > 0 || vendors > 0;
}

/// Name, short code and state entered by an administrator.
typedef UniversityDraft = ({String name, String code, String? state});

abstract class AdminUniversitiesRepository {
  /// Every university, on and off, with usage counts.
  Future<List<ManagedUniversity>> loadUniversities();

  Future<void> addUniversity(UniversityDraft draft);

  /// Changes the name, code and state. The code of "Other university" is
  /// fixed.
  Future<void> updateUniversity(String id, UniversityDraft draft);

  /// Turns a university on or off for registration and campus pickers.
  Future<void> setActive(String id, {required bool active});

  /// Deletes a university nobody uses.
  Future<void> deleteUniversity(String id);
}

class SupabaseAdminUniversitiesRepository
    implements AdminUniversitiesRepository {
  SupabaseAdminUniversitiesRepository([SupabaseClient? client])
    : _client = client ?? Supabase.instance.client;
  final SupabaseClient _client;

  Future<T> _guard<T>(Future<T> Function() action, String fallback) async {
    try {
      return await action().timeout(const Duration(seconds: 20));
    } on PostgrestException catch (error) {
      throw VendorApplicationFailure(switch (error.code) {
        // Unique name or code.
        '23505' =>
          (error.message.contains('code')
              ? 'Another university already uses this short code.'
              : 'This university is already in the list.'),
        '23503' =>
          'This university is used by students or vendors. Turn it off '
              'instead.',
        '22023' => error.message.isEmpty ? fallback : '${error.message}.',
        '42501' => 'Only administrators can manage universities.',
        _ => fallback,
      });
    } on Exception {
      throw VendorApplicationFailure(
        '$fallback Check your connection and try again.',
      );
    }
  }

  Map<String, dynamic> _row(UniversityDraft draft) => {
    'name': draft.name.trim(),
    'code': draft.code.trim().toLowerCase(),
    'state': (draft.state ?? '').trim().isEmpty ? null : draft.state!.trim(),
  };

  @override
  Future<List<ManagedUniversity>> loadUniversities() => _guard(() async {
    // RLS returns off universities to administrators only.
    final rows = await _client
        .from('universities')
        .select('id,code,name,state,is_active')
        .order('name');
    final usage = await _client.rpc('university_usage');
    final counts = {
      for (final u in usage as List)
        (u as Map)['university_id'] as String: (
          students: (u['students'] as num).toInt(),
          vendors: (u['vendors'] as num).toInt(),
        ),
    };
    return [
      for (final row in rows)
        ManagedUniversity(
          id: row['id'] as String,
          code: row['code'] as String,
          name: row['name'] as String,
          state: row['state'] as String?,
          isActive: row['is_active'] == true,
          students: counts[row['id']]?.students ?? 0,
          vendors: counts[row['id']]?.vendors ?? 0,
        ),
    ];
  }, 'Could not load universities.');

  @override
  Future<void> addUniversity(UniversityDraft draft) => _guard(
    () => _client.from('universities').insert(_row(draft)),
    'Could not add the university.',
  );

  @override
  Future<void> updateUniversity(String id, UniversityDraft draft) => _guard(
    () => _client.from('universities').update(_row(draft)).eq('id', id),
    'Could not save the university.',
  );

  @override
  Future<void> setActive(String id, {required bool active}) => _guard(
    () =>
        _client.from('universities').update({'is_active': active}).eq('id', id),
    'Could not update the university.',
  );

  @override
  Future<void> deleteUniversity(String id) => _guard(
    () => _client.from('universities').delete().eq('id', id),
    'Could not delete the university.',
  );
}
