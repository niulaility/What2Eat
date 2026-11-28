import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum ApplicationReviewStatus { pending, approved, rejected }

/// One `vendor_doc_type` entry as shown to administrators, in the same order
/// and with the same required/optional rules as vendor registration.
typedef VendorDocumentType = ({String type, String title, bool optional});

const vendorDocumentTypes = <VendorDocumentType>[
  (type: 'ic_front', title: 'IC Photo — Front', optional: false),
  (type: 'ic_back', title: 'IC Photo — Back', optional: false),
  (type: 'selfie', title: 'Selfie with IC', optional: false),
  (type: 'ssm', title: 'SSM Business Registration Certificate', optional: true),
  (type: 'kkm', title: 'KKM Food Premises Registration', optional: true),
  (type: 'typhoid', title: 'Typhoid Vaccination Evidence', optional: false),
  (type: 'kitchen', title: 'Food Preparation Area Photos', optional: false),
];

enum DocumentReviewStatus { pending, verified, rejected }

class VendorApplicationDocument {
  const VendorApplicationDocument({
    required this.id,
    required this.type,
    required this.path,
    this.status = DocumentReviewStatus.pending,
    this.reviewNote,
  });
  final String id, type;

  /// Object path inside the private `vendor-documents` storage bucket.
  final String path;
  final DocumentReviewStatus status;

  /// Why the document was rejected; null unless [status] is rejected.
  final String? reviewNote;

  VendorApplicationDocument withReview(
    DocumentReviewStatus status, [
    String? note,
  ]) => VendorApplicationDocument(
    id: id,
    type: type,
    path: path,
    status: status,
    reviewNote: status == DocumentReviewStatus.rejected ? note : null,
  );
}

/// Combined status of all files of one document type: rejected if any file
/// is rejected, verified only when every file is verified.
DocumentReviewStatus? combinedDocumentStatus(
  List<VendorApplicationDocument> files,
) {
  if (files.isEmpty) return null;
  if (files.any((f) => f.status == DocumentReviewStatus.rejected)) {
    return DocumentReviewStatus.rejected;
  }
  return files.every((f) => f.status == DocumentReviewStatus.verified)
      ? DocumentReviewStatus.verified
      : DocumentReviewStatus.pending;
}

class VendorApplication {
  const VendorApplication({
    required this.id,
    required this.businessName,
    required this.description,
    required this.businessPhone,
    required this.address,
    required this.status,
    required this.submittedAt,
    required this.owner,
    required this.username,
    required this.email,
    required this.phone,
    this.logoUrl,
    this.rejectionReason,
    this.reviewedAt,
    this.universities = const [],
    this.documents = const [],
  });

  final String id, businessName, description, businessPhone, address;
  final String owner, username, email, phone;
  final String? logoUrl, rejectionReason;
  final ApplicationReviewStatus status;
  final DateTime submittedAt;
  final DateTime? reviewedAt;
  final List<String> universities;
  final List<VendorApplicationDocument> documents;

  /// Short reference shown to admins, e.g. `W2E-V-6E00AA`.
  String get reference =>
      'W2E-V-${id.substring(0, id.length < 6 ? id.length : 6).toUpperCase()}';

  String get statusLabel => switch (status) {
    ApplicationReviewStatus.pending => 'Pending',
    ApplicationReviewStatus.approved => 'Approved',
    ApplicationReviewStatus.rejected => 'Rejected',
  };

  List<VendorApplicationDocument> documentsOf(String type) =>
      documents.where((document) => document.type == type).toList();

  /// Required document types that are missing or not fully verified.
  /// The application can only be approved when this is empty.
  List<String> get unverifiedRequiredDocuments => [
    for (final type in vendorDocumentTypes)
      if (!type.optional &&
          combinedDocumentStatus(documentsOf(type.type)) !=
              DocumentReviewStatus.verified)
        type.title,
  ];

  /// This application with [document] replaced by its updated version.
  VendorApplication withDocument(VendorApplicationDocument document) =>
      VendorApplication(
        id: id,
        businessName: businessName,
        description: description,
        businessPhone: businessPhone,
        address: address,
        status: status,
        submittedAt: submittedAt,
        owner: owner,
        username: username,
        email: email,
        phone: phone,
        logoUrl: logoUrl,
        rejectionReason: rejectionReason,
        reviewedAt: reviewedAt,
        universities: universities,
        documents: [
          for (final d in documents) d.id == document.id ? document : d,
        ],
      );

  factory VendorApplication.fromRow(Map<String, dynamic> row) {
    final owner = Map<String, dynamic>.from(row['owner'] as Map? ?? {});
    String text(Object? value) => value?.toString().trim() ?? '';
    return VendorApplication(
      id: row['id'] as String,
      businessName: text(row['business_name']),
      description: text(row['business_description']),
      businessPhone: text(row['business_contact_number']),
      address: text(row['business_address']),
      logoUrl: (row['logo_url'] as String?)?.trim().isEmpty ?? true
          ? null
          : row['logo_url'] as String,
      status: ApplicationReviewStatus.values.byName(row['status'] as String),
      rejectionReason:
          (row['rejection_reason'] as String?)?.trim().isEmpty ?? true
          ? null
          : (row['rejection_reason'] as String).trim(),
      submittedAt: DateTime.parse(row['submitted_at'] as String).toLocal(),
      reviewedAt: row['reviewed_at'] == null
          ? null
          : DateTime.parse(row['reviewed_at'] as String).toLocal(),
      owner: text(owner['full_name']).isEmpty
          ? text(owner['username'])
          : text(owner['full_name']),
      username: text(owner['username']),
      email: text(owner['email']),
      phone: text(owner['phone_number']),
      universities: [
        for (final link in row['vendor_universities'] as List? ?? const [])
          if ((link as Map)['university'] case {'name': final String name})
            name,
      ]..sort(),
      documents: [
        for (final document in row['vendor_documents'] as List? ?? const [])
          VendorApplicationDocument(
            id: document['id'] as String,
            type: document['document_type'] as String,
            path: document['file_url'] as String,
            status: DocumentReviewStatus.values.byName(
              document['verification_status'] as String? ?? 'pending',
            ),
            reviewNote: document['review_note'] as String?,
          ),
      ],
    );
  }
}

/// `18 Nov 2026 · 9:40 AM` in the device's local time.
String formatApplicationDate(DateTime value) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  final minute = value.minute.toString().padLeft(2, '0');
  // Non-breaking spaces keep the date and the time each on one line.
  const nb = ' ';
  return '${value.day}$nb${months[value.month - 1]}$nb${value.year} · '
      '$hour:$minute$nb${value.hour < 12 ? 'AM' : 'PM'}';
}

class VendorApplicationFailure implements Exception {
  const VendorApplicationFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract class VendorApplicationRepository {
  /// Every vendor application, newest submission first.
  Future<List<VendorApplication>> loadApplications();

  /// A short-lived URL for a file in the private `vendor-documents` bucket.
  Future<String> documentUrl(String path);

  /// Approves or rejects a pending application. A [rejectionReason] is
  /// required when rejecting. Approval activates the vendor account.
  Future<void> reviewApplication(
    String applicationId, {
    required bool approve,
    String? rejectionReason,
  });

  /// Emails the applicant the saved decision. Returns false instead of
  /// throwing: the decision is already saved when this runs.
  Future<bool> sendReviewNotice(String applicationId);

  /// Marks one document file as verified, rejected (with a [note]) or back
  /// to pending. Only allowed while its application is pending.
  Future<void> setDocumentStatus(
    String documentId,
    DocumentReviewStatus status, {
    String? note,
  });
}

class SupabaseVendorApplicationRepository
    implements VendorApplicationRepository {
  SupabaseVendorApplicationRepository([SupabaseClient? client])
    : _client = client ?? Supabase.instance.client;
  final SupabaseClient _client;
  final _signedUrls = <String, ({String url, DateTime reuseUntil})>{};

  static const _columns =
      'id,business_name,business_description,business_contact_number,'
      'business_address,logo_url,status,rejection_reason,submitted_at,'
      'reviewed_at,'
      'owner:profiles(full_name,username,email,phone_number),'
      'vendor_universities(university:universities(name)),'
      'vendor_documents(id,document_type,file_url,verification_status,'
      'review_note,uploaded_at)';

  @override
  Future<List<VendorApplication>> loadApplications() async {
    try {
      // RLS returns every application only to administrators.
      final rows = await _client
          .from('vendors')
          .select(_columns)
          .order('submitted_at', ascending: false)
          .order('uploaded_at', referencedTable: 'vendor_documents')
          .timeout(const Duration(seconds: 20));
      return [
        for (final row in rows)
          VendorApplication.fromRow(Map<String, dynamic>.from(row)),
      ];
    } on Exception catch (error) {
      throw VendorApplicationFailure(
        error is PostgrestException && error.code == '42501'
            ? 'Only administrators can view vendor applications.'
            : 'Could not load vendor applications. Check your connection and try again.',
      );
    }
  }

  @override
  Future<String> documentUrl(String path) async {
    // Reusing the same URL lets Flutter's image cache show a reopened
    // document instantly instead of downloading it again.
    final cached = _signedUrls[path];
    if (cached != null && DateTime.now().isBefore(cached.reuseUntil)) {
      return cached.url;
    }
    try {
      final url = await _client.storage
          .from('vendor-documents')
          .createSignedUrl(path, 300)
          .timeout(const Duration(seconds: 20));
      // Valid for 5 minutes; stop reusing it a minute early.
      _signedUrls[path] = (
        url: url,
        reuseUntil: DateTime.now().add(const Duration(minutes: 4)),
      );
      return url;
    } on Exception {
      throw const VendorApplicationFailure('Could not open this document.');
    }
  }

  @override
  Future<void> reviewApplication(
    String applicationId, {
    required bool approve,
    String? rejectionReason,
  }) async {
    try {
      // The RPC is admin-only and only changes applications still pending.
      await _client
          .rpc(
            'review_vendor_application',
            params: {
              'p_vendor_id': applicationId,
              'p_decision': approve ? 'approved' : 'rejected',
              'p_rejection_reason': approve ? null : rejectionReason?.trim(),
            },
          )
          .timeout(const Duration(seconds: 20));
    } on PostgrestException catch (error) {
      throw VendorApplicationFailure(switch (error.code) {
        'P0002' =>
          'This application was already reviewed. Refresh to see its status.',
        '42501' => 'Only administrators can review vendor applications.',
        '22023' => 'Enter a reason for the applicant.',
        _ => 'Could not save the decision. Please try again.',
      });
    } on TimeoutException {
      // The request may still have reached the server; retrying blindly
      // would report "already reviewed" and skip the applicant's email.
      throw const VendorApplicationFailure(
        'The server did not respond in time, so the decision may or may not '
        'have been saved. Go back and refresh to check its status.',
      );
    } on Exception {
      throw const VendorApplicationFailure(
        'Could not save the decision. Check your connection and try again.',
      );
    }
  }

  @override
  Future<bool> sendReviewNotice(String applicationId) async {
    try {
      final response = await _client.functions
          .invoke(
            'vendor-review-notification',
            body: {'vendor_id': applicationId},
          )
          .timeout(const Duration(seconds: 20));
      return response.status >= 200 &&
          response.status < 300 &&
          response.data is Map &&
          response.data['sent'] == true;
    } on Exception catch (error) {
      debugPrint('Vendor review email failed: $error');
      return false;
    }
  }

  @override
  Future<void> setDocumentStatus(
    String documentId,
    DocumentReviewStatus status, {
    String? note,
  }) async {
    try {
      // Admin-only; refuses documents of already-reviewed applications.
      await _client
          .rpc(
            'set_vendor_document_verification',
            params: {
              'p_document_id': documentId,
              'p_status': status.name,
              'p_note': note?.trim(),
            },
          )
          .timeout(const Duration(seconds: 20));
    } on PostgrestException catch (error) {
      throw VendorApplicationFailure(switch (error.code) {
        'P0002' =>
          'This application was already reviewed, so its documents can no '
              'longer change.',
        '42501' => 'Only administrators can verify documents.',
        '22023' => 'Enter a note of up to 300 characters for the applicant.',
        _ => 'Could not update the document. Please try again.',
      });
    } on Exception {
      throw const VendorApplicationFailure(
        'Could not update the document. Check your connection and try again.',
      );
    }
  }
}
