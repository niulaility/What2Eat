import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'vendor_application_repository.dart';

enum AccountRole { student, vendor }

/// One registered student or vendor account, as seen by administrators.
class RegisteredAccount {
  const RegisteredAccount({
    required this.id,
    required this.role,
    required this.name,
    required this.username,
    required this.email,
    required this.phone,
    required this.joinedAt,
    this.isActive = true,
    this.suspensionReason,
    this.avatarUrl,
    this.university,
    this.businessName,
    this.applicationStatus,
    this.vendorActive = false,
  });

  final String id, name, username, email, phone;
  final AccountRole role;
  final DateTime joinedAt;

  /// False when the account itself has been suspended.
  final bool isActive;
  final String? suspensionReason, avatarUrl;

  /// Student's university, if one was chosen.
  final String? university;

  /// Vendor's business, if a vendor application exists.
  final String? businessName;
  final ApplicationReviewStatus? applicationStatus;
  final bool vendorActive;

  /// Short status shown on the account card.
  String get statusLabel {
    if (!isActive) return 'Suspended';
    if (role == AccountRole.student) return 'Active';
    return switch (applicationStatus) {
      null => 'No application',
      ApplicationReviewStatus.pending => 'Application pending',
      ApplicationReviewStatus.rejected => 'Application rejected',
      ApplicationReviewStatus.approved =>
        vendorActive ? 'Active' : 'Vendor suspended',
    };
  }

  /// Text matched by the account search.
  String get searchText =>
      '$name $username $email ${businessName ?? ''}'.toLowerCase();

  factory RegisteredAccount.fromRow(Map<String, dynamic> row) {
    String text(Object? value) => value?.toString().trim() ?? '';
    Map<String, dynamic>? first(Object? value) => switch (value) {
      final List list when list.isNotEmpty => Map<String, dynamic>.from(
        list.first as Map,
      ),
      final Map map => Map<String, dynamic>.from(map),
      _ => null,
    };
    final customer = first(row['customers']);
    final vendor = first(row['vendors']);
    final university = first(customer?['university']);
    final name = text(row['full_name']);
    return RegisteredAccount(
      id: row['id'] as String,
      role: row['role'] == 'vendor' ? AccountRole.vendor : AccountRole.student,
      name: name.isEmpty ? text(row['username']) : name,
      username: text(row['username']),
      email: text(row['email']),
      phone: text(row['phone_number']),
      joinedAt: DateTime.parse(row['created_at'] as String).toLocal(),
      isActive: row['is_active'] != false,
      suspensionReason: (row['suspension_reason'] as String?)?.trim(),
      avatarUrl: (row['avatar_url'] as String?)?.trim().isEmpty ?? true
          ? null
          : row['avatar_url'] as String,
      university: university?['name'] as String?,
      businessName: vendor == null ? null : text(vendor['business_name']),
      applicationStatus: switch (vendor?['status']) {
        final String status => ApplicationReviewStatus.values.byName(status),
        _ => null,
      },
      vendorActive: vendor?['is_active'] == true,
    );
  }
}

abstract class AdminAccountsRepository {
  /// Every student and vendor account, newest first.
  Future<List<RegisteredAccount>> loadAccounts();
}

class SupabaseAdminAccountsRepository implements AdminAccountsRepository {
  SupabaseAdminAccountsRepository([SupabaseClient? client])
    : _client = client ?? Supabase.instance.client;
  final SupabaseClient _client;

  static const _columns =
      'id,role,username,full_name,email,phone_number,avatar_url,created_at,'
      'is_active,suspension_reason,'
      'customers(university:universities(name)),'
      'vendors(business_name,status,is_active)';

  @override
  Future<List<RegisteredAccount>> loadAccounts() async {
    try {
      final rows = await _client
          .from('profiles')
          .select(_columns)
          .inFilter('role', ['student', 'vendor'])
          .order('created_at', ascending: false)
          .timeout(const Duration(seconds: 20));
      return [
        for (final row in rows)
          RegisteredAccount.fromRow(Map<String, dynamic>.from(row)),
      ];
    } on Exception {
      throw const VendorApplicationFailure(
        'Could not load accounts. Check your connection and try again.',
      );
    }
  }
}
