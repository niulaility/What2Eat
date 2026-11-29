import 'dart:typed_data';

import 'package:what2eat_starter/features/admin/admin_accounts_repository.dart';
import 'package:what2eat_starter/features/admin/admin_universities_repository.dart';
import 'package:what2eat_starter/features/admin/vendor_application_repository.dart';
import 'package:what2eat_starter/features/authentication/vendor_application_status_repository.dart';
import 'package:what2eat_starter/features/profile/user_profile.dart';

VendorApplication sampleApplication(
  String id, {
  String business = 'Sample Kitchen',
  ApplicationReviewStatus status = ApplicationReviewStatus.pending,
  int day = 18,
  String? rejectionReason,
  List<VendorApplicationDocument> documents = const [],
  bool? isActive,
  String? suspensionReason,
  List<VendorStatusEvent> history = const [],
}) => VendorApplication(
  id: id,
  businessName: business,
  description: 'Freshly prepared rice bowls and light meals for students.',
  businessPhone: '+60 11-0000 0101',
  address: '12, Jalan Contoh, 81300 Johor Bahru, Johor',
  status: status,
  submittedAt: DateTime(2026, 11, day, 9, 40),
  owner: 'Owner $id',
  username: 'owner_$id',
  email: '$id@example.test',
  phone: '+60 12-000 0101',
  rejectionReason: rejectionReason,
  universities: const ['Universiti Teknologi Malaysia'],
  universityIds: const ['uni-utm'],
  documents: documents,
  isActive: isActive ?? status == ApplicationReviewStatus.approved,
  suspensionReason: suspensionReason,
  history: history,
);

/// One verified file for every required document type.
final verifiedRequiredDocuments = <VendorApplicationDocument>[
  for (final type in ['ic_front', 'ic_back', 'selfie', 'typhoid', 'kitchen'])
    VendorApplicationDocument(
      id: 'v-$type',
      type: type,
      path: 'u/$type.jpg',
      status: DocumentReviewStatus.verified,
    ),
];

final sampleApplications = [
  sampleApplication(
    'app-001',
    business: 'Fresh Campus Kitchen',
    day: 18,
    documents: const [
      VendorApplicationDocument(id: 'd1', type: 'ic_front', path: 'u/ic.jpg'),
      VendorApplicationDocument(id: 'd2', type: 'kitchen', path: 'u/k0.jpg'),
      VendorApplicationDocument(id: 'd3', type: 'kitchen', path: 'u/k1.jpg'),
    ],
  ),
  sampleApplication('app-002', business: 'Daily Bento House', day: 19),
  sampleApplication('app-003', business: 'Little Wrap Kitchen', day: 20),
  sampleApplication(
    'app-004',
    business: 'Campus Bento',
    status: ApplicationReviewStatus.approved,
    day: 14,
  ),
  sampleApplication(
    'app-006',
    business: 'Wrap & Go',
    status: ApplicationReviewStatus.rejected,
    day: 12,
    rejectionReason: 'The business registration document was not readable.',
  ),
];

class FakeVendorApplicationRepository implements VendorApplicationRepository {
  FakeVendorApplicationRepository([List<VendorApplication>? applications])
    : applications = applications ?? sampleApplications;
  List<VendorApplication> applications;
  Object? failure;
  int loads = 0;
  final requestedPaths = <String>[];

  @override
  Future<List<VendorApplication>> loadApplications() async {
    loads++;
    if (failure != null) throw failure!;
    return applications;
  }

  @override
  Future<String> documentUrl(String path) async {
    requestedPaths.add(path);
    // Never fetched by the test image provider; errors render the retry state.
    throw const VendorApplicationFailure('Could not open this document.');
  }

  /// Thrown by [reviewApplication] when set.
  VendorApplicationFailure? reviewFailure;
  bool emailSent = true;
  final reviews = <({String id, bool approve, String? reason})>[];
  final notices = <String>[];

  @override
  Future<void> reviewApplication(
    String applicationId, {
    required bool approve,
    String? rejectionReason,
  }) async {
    if (reviewFailure != null) throw reviewFailure!;
    reviews.add((id: applicationId, approve: approve, reason: rejectionReason));
    applications = [
      for (final a in applications)
        a.id != applicationId
            ? a
            : sampleApplication(
                a.id,
                business: a.businessName,
                status: approve
                    ? ApplicationReviewStatus.approved
                    : ApplicationReviewStatus.rejected,
                rejectionReason: rejectionReason,
                documents: a.documents,
              ),
    ];
  }

  @override
  Future<bool> sendReviewNotice(String applicationId) async {
    notices.add(applicationId);
    return emailSent;
  }

  /// Thrown by [setDocumentStatus] when set.
  VendorApplicationFailure? documentFailure;

  /// When set, [setDocumentStatus] waits for it before finishing.
  Future<void>? documentGate;
  final documentReviews =
      <({String id, DocumentReviewStatus status, String? note})>[];

  @override
  Future<void> setDocumentStatus(
    String documentId,
    DocumentReviewStatus status, {
    String? note,
  }) async {
    if (documentGate != null) await documentGate;
    if (documentFailure != null) throw documentFailure!;
    documentReviews.add((id: documentId, status: status, note: note));
  }

  /// Thrown by [setSuspended] when set.
  VendorApplicationFailure? suspensionFailure;
  final suspensions = <({String id, bool suspended, String? reason})>[];

  @override
  Future<void> setSuspended(
    String applicationId, {
    required bool suspended,
    String? reason,
  }) async {
    if (suspensionFailure != null) throw suspensionFailure!;
    suspensions.add((id: applicationId, suspended: suspended, reason: reason));
    applications = [
      for (final a in applications)
        a.id != applicationId
            ? a
            : sampleApplication(
                a.id,
                business: a.businessName,
                status: a.status,
                isActive: !suspended,
                suspensionReason: suspended ? reason : null,
                documents: a.documents,
              ),
    ];
  }
}

/// Universities offered in the vendor tests.
const sampleUniversityChoices = [
  UniversityChoice('uni-utm', 'Universiti Teknologi Malaysia', 'UTM'),
  UniversityChoice('uni-um', 'Universiti Malaya', 'UM'),
];

/// A vendor's own application, for the vendor status and resubmit screens.
class FakeVendorSelfRepository implements VendorSelfRepository {
  FakeVendorSelfRepository(this.application);
  VendorApplication? application;
  Object? loadFailure, replaceFailure, resubmitFailure;
  bool receiptSent = true;
  int loads = 0, signOuts = 0;

  /// Document types replaced, with how many files each.
  final replaced = <String, int>{};
  int logoUploads = 0;
  final resubmissions =
      <
        ({
          String name,
          String description,
          String contact,
          String address,
          String? logoUrl,
          List<String>? universityIds,
        })
      >[];

  @override
  Future<VendorApplication?> loadOwnApplication() async {
    loads++;
    if (loadFailure != null) throw loadFailure!;
    return application;
  }

  @override
  Future<String> documentUrl(String path) async =>
      throw const VendorApplicationFailure('Could not open this document.');

  @override
  Future<List<UniversityChoice>> loadUniversities() async =>
      sampleUniversityChoices;

  @override
  Future<void> replaceDocuments(String type, List<Uint8List> files) async {
    if (replaceFailure != null) throw replaceFailure!;
    replaced[type] = files.length;
  }

  @override
  Future<String> uploadLogo(Uint8List bytes) async {
    logoUploads++;
    return 'https://example.test/vendor-logos/new-logo.jpg';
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
    if (resubmitFailure != null) throw resubmitFailure!;
    resubmissions.add((
      name: businessName,
      description: description,
      contact: contactNumber,
      address: address,
      logoUrl: logoUrl,
      universityIds: universityIds,
    ));
    application = sampleApplication(
      application!.id,
      business: businessName,
      history: [
        ...application!.history,
        VendorStatusEvent(event: 'resubmitted', at: DateTime(2026, 11, 29)),
      ],
    );
  }

  @override
  Future<bool> sendReceipt() async => receiptSent;

  @override
  Future<void> signOut() async => signOuts++;
}

RegisteredAccount sampleAccount(
  String id, {
  AccountRole role = AccountRole.student,
  String name = 'Sample User',
  int day = 20,
  bool isActive = true,
  String? university = 'Universiti Teknologi Malaysia',
  String? businessName,
  ApplicationReviewStatus? applicationStatus,
  bool vendorActive = false,
}) => RegisteredAccount(
  id: id,
  role: role,
  name: name,
  username: 'user_$id',
  email: '$id@example.test',
  phone: '0123456789',
  joinedAt: DateTime(2026, 11, day, 10),
  isActive: isActive,
  university: role == AccountRole.student ? university : null,
  businessName: businessName,
  applicationStatus: applicationStatus,
  vendorActive: vendorActive,
);

/// Newest first, as the repository returns them.
final sampleAccounts = [
  sampleAccount(
    'v-pending',
    role: AccountRole.vendor,
    name: 'Hana Vendor',
    day: 28,
    businessName: 'Laksa House',
    applicationStatus: ApplicationReviewStatus.pending,
  ),
  sampleAccount('s-sarah', name: 'Sarah Lim', day: 23),
  sampleAccount(
    'v-active',
    role: AccountRole.vendor,
    name: 'Siti Aminah',
    day: 21,
    businessName: 'Mama Siti Kitchen',
    applicationStatus: ApplicationReviewStatus.approved,
    vendorActive: true,
  ),
  sampleAccount('s-ryan', name: 'Ryan Lee', day: 19, university: null),
];

class FakeAdminAccountsRepository implements AdminAccountsRepository {
  FakeAdminAccountsRepository([List<RegisteredAccount>? accounts])
    : accounts = accounts ?? sampleAccounts;
  List<RegisteredAccount> accounts;
  Object? failure;
  int loads = 0;

  @override
  Future<List<RegisteredAccount>> loadAccounts() async {
    loads++;
    if (failure != null) throw failure!;
    return accounts;
  }

  /// Thrown by [setSuspended] when set.
  VendorApplicationFailure? suspensionFailure;
  final suspensions = <({String id, bool suspended, String? reason})>[];

  @override
  Future<void> setSuspended(
    String userId, {
    required bool suspended,
    String? reason,
  }) async {
    if (suspensionFailure != null) throw suspensionFailure!;
    suspensions.add((id: userId, suspended: suspended, reason: reason));
    accounts = [
      for (final a in accounts)
        a.id != userId
            ? a
            : sampleAccount(
                a.id,
                role: a.role,
                name: a.name,
                isActive: !suspended,
                businessName: a.businessName,
                applicationStatus: a.applicationStatus,
                vendorActive: a.vendorActive,
              ),
    ];
  }
}

final sampleUniversities = [
  const ManagedUniversity(
    id: 'u-utm',
    code: 'utm',
    name: 'Universiti Teknologi Malaysia',
    state: 'Johor',
    students: 2,
    vendors: 3,
  ),
  const ManagedUniversity(
    id: 'u-usm',
    code: 'usm',
    name: 'Universiti Sains Malaysia',
    state: 'Penang',
  ),
  const ManagedUniversity(
    id: 'u-old',
    code: 'old',
    name: 'Old Campus College',
    isActive: false,
  ),
  const ManagedUniversity(
    id: 'u-other',
    code: 'other',
    name: 'Other university',
    vendors: 1,
  ),
];

class FakeAdminUniversitiesRepository implements AdminUniversitiesRepository {
  FakeAdminUniversitiesRepository([List<ManagedUniversity>? universities])
    : universities = universities ?? sampleUniversities;
  List<ManagedUniversity> universities;
  Object? failure, saveFailure;
  final added = <UniversityDraft>[];
  final updated = <(String, UniversityDraft)>[];
  final toggled = <(String, bool)>[];
  final deleted = <String>[];

  @override
  Future<List<ManagedUniversity>> loadUniversities() async {
    if (failure != null) throw failure!;
    return universities;
  }

  @override
  Future<void> addUniversity(UniversityDraft draft) async {
    if (saveFailure != null) throw saveFailure!;
    added.add(draft);
    universities = [
      ...universities,
      ManagedUniversity(
        id: 'u-${draft.code}',
        code: draft.code,
        name: draft.name,
        state: draft.state,
      ),
    ];
  }

  @override
  Future<void> updateUniversity(String id, UniversityDraft draft) async {
    if (saveFailure != null) throw saveFailure!;
    updated.add((id, draft));
  }

  @override
  Future<void> setActive(String id, {required bool active}) async {
    toggled.add((id, active));
    universities = [
      for (final u in universities)
        u.id != id
            ? u
            : ManagedUniversity(
                id: u.id,
                code: u.code,
                name: u.name,
                state: u.state,
                isActive: active,
                students: u.students,
                vendors: u.vendors,
              ),
    ];
  }

  @override
  Future<void> deleteUniversity(String id) async {
    deleted.add(id);
    universities = [
      for (final u in universities)
        if (u.id != id) u,
    ];
  }
}
