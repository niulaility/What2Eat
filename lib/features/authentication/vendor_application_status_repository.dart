import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../admin/vendor_application_repository.dart';
import '../profile/user_profile.dart';
import 'university_directory.dart';

/// A signed-in vendor's own application: status, changing a rejected
/// application and resubmitting it.
abstract class VendorSelfRepository {
  /// The signed-in vendor's application, or null if none was submitted.
  Future<VendorApplication?> loadOwnApplication();

  /// A short-lived URL for one of the vendor's own document files.
  Future<String> documentUrl(String path);

  /// Universities a vendor can choose to serve.
  Future<List<UniversityChoice>> loadUniversities();

  /// Uploads [files] and makes them the only files of document [type].
  /// Only allowed while the application is rejected.
  Future<void> replaceDocuments(String type, List<Uint8List> files);

  /// Uploads a new business logo and returns its public URL.
  Future<String> uploadLogo(Uint8List bytes);

  /// Sends a rejected application back for review. A null [logoUrl] keeps
  /// the current logo; null [universityIds] keeps the current universities.
  Future<void> resubmit({
    required String businessName,
    required String description,
    required String contactNumber,
    required String address,
    String? logoUrl,
    List<String>? universityIds,
  });

  /// Emails the vendor a receipt. Returns false instead of throwing.
  Future<bool> sendReceipt();

  Future<void> signOut();
}

class SupabaseVendorSelfRepository implements VendorSelfRepository {
  SupabaseVendorSelfRepository([SupabaseClient? client])
    : _client = client ?? Supabase.instance.client;
  final SupabaseClient _client;

  String get _userId =>
      _client.auth.currentUser?.id ??
      (throw const VendorApplicationFailure(
        'Your session has expired. Sign in again.',
      ));

  String _newPath(String name) =>
      '$_userId/${DateTime.now().microsecondsSinceEpoch}_$name.jpg';

  @override
  Future<VendorApplication?> loadOwnApplication() async {
    try {
      final row = await _client
          .from('vendors')
          .select(SupabaseVendorApplicationRepository.columns)
          .eq('user_id', _userId)
          .order('uploaded_at', referencedTable: 'vendor_documents')
          .maybeSingle()
          .timeout(const Duration(seconds: 20));
      return row == null ? null : VendorApplication.fromRow(row);
    } on VendorApplicationFailure {
      rethrow;
    } on Exception {
      throw const VendorApplicationFailure(
        'Could not load your application. Check your connection and try '
        'again.',
      );
    }
  }

  @override
  Future<String> documentUrl(String path) async {
    try {
      return await _client.storage
          .from('vendor-documents')
          .createSignedUrl(path, 300)
          .timeout(const Duration(seconds: 20));
    } on Exception {
      throw const VendorApplicationFailure('Could not open this document.');
    }
  }

  @override
  Future<List<UniversityChoice>> loadUniversities() async {
    try {
      return await loadActiveUniversities().timeout(
        const Duration(seconds: 20),
      );
    } on Exception {
      throw const VendorApplicationFailure(
        'Could not load universities. Check your connection and try again.',
      );
    }
  }

  @override
  Future<void> replaceDocuments(String type, List<Uint8List> files) async {
    try {
      final paths = <String>[];
      for (var i = 0; i < files.length; i++) {
        final path = _newPath('${type}_resubmit_$i');
        await _client.storage
            .from('vendor-documents')
            .uploadBinary(path, files[i])
            .timeout(const Duration(seconds: 60));
        paths.add(path);
      }
      await _client
          .rpc(
            'replace_vendor_documents',
            params: {'p_document_type': type, 'p_file_paths': paths},
          )
          .timeout(const Duration(seconds: 20));
    } on PostgrestException catch (error) {
      throw VendorApplicationFailure(
        error.code == 'P0002'
            ? 'Your application can no longer be changed. Refresh to see its '
                  'status.'
            : 'Could not replace the document. Please try again.',
      );
    } on Exception {
      throw const VendorApplicationFailure(
        'Could not upload the photo. Check your connection and try again.',
      );
    }
  }

  @override
  Future<String> uploadLogo(Uint8List bytes) async {
    try {
      final path = _newPath('logo_resubmit');
      await _client.storage
          .from('vendor-logos')
          .uploadBinary(path, bytes)
          .timeout(const Duration(seconds: 60));
      return _client.storage.from('vendor-logos').getPublicUrl(path);
    } on Exception {
      throw const VendorApplicationFailure(
        'Could not upload the logo. Check your connection and try again.',
      );
    }
  }

  @override
  Future<void> resubmit({
    required String businessName,
    required String description,
    required String contactNumber,
    required String address,
    String? logoUrl,
    List<String>? universityIds,
  }) async {
    try {
      await _client
          .rpc(
            'resubmit_vendor_application',
            params: {
              'p_business_name': businessName.trim(),
              'p_business_description': description.trim(),
              'p_business_contact_number': contactNumber.trim(),
              'p_business_address': address.trim(),
              'p_logo_url': logoUrl,
              'p_university_ids': universityIds,
            },
          )
          .timeout(const Duration(seconds: 20));
    } on PostgrestException catch (error) {
      throw VendorApplicationFailure(switch (error.code) {
        'P0002' =>
          'This application is no longer rejected. Refresh to see its '
              'status.',
        '22023' =>
          error.message.isEmpty
              ? 'Check your application and try again.'
              : '${error.message}.',
        '23514' =>
          'Check your business details: the name needs at least 2 '
              'characters, the description 20 and the address 10.',
        _ => 'Could not resubmit your application. Please try again.',
      });
    } on Exception {
      throw const VendorApplicationFailure(
        'Could not resubmit your application. Check your connection and try '
        'again.',
      );
    }
  }

  @override
  Future<bool> sendReceipt() async {
    try {
      final response = await _client.functions
          .invoke('vendor-application-received', body: const {})
          .timeout(const Duration(seconds: 20));
      return response.status >= 200 &&
          response.status < 300 &&
          response.data is Map &&
          response.data['sent'] == true;
    } on Exception catch (error) {
      debugPrint('Resubmission receipt email failed: $error');
      return false;
    }
  }

  @override
  Future<void> signOut() => _client.auth.signOut();
}
