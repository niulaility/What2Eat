import 'package:flutter/material.dart';

import 'admin_accounts_repository.dart';
import 'vendor_application_repository.dart';

const _ink = Color(0xFF253729);
const _green = Color(0xFF344B35);
const _muted = Color(0xFF596451);
const _line = Color(0xFFCBD2BE);
const _cream = Color(0xFFFFFCF5);

/// `29 Nov 2026`.
String formatJoinedDate(DateTime value) =>
    formatApplicationDate(value).split(' · ').first;

/// Shows a spinner, an error with retry, or [builder] with the accounts.
class AccountsLoader extends StatelessWidget {
  const AccountsLoader({
    super.key,
    required this.accounts,
    required this.onRetry,
    required this.builder,
  });
  final Future<List<RegisteredAccount>> accounts;
  final VoidCallback onRetry;
  final Widget Function(List<RegisteredAccount> accounts) builder;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<RegisteredAccount>>(
    future: accounts,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Padding(
          key: const ValueKey('accounts-error'),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            children: [
              const Icon(Icons.cloud_off_outlined, color: _green, size: 36),
              const SizedBox(height: 8),
              Text(
                snapshot.error is VendorApplicationFailure
                    ? snapshot.error.toString()
                    : 'Could not load accounts.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, color: _muted),
              ),
              TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        );
      }
      if (!snapshot.hasData) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      return builder(snapshot.data!);
    },
  );
}

class AdminAccountsPage extends StatefulWidget {
  const AdminAccountsPage({
    super.key,
    required this.accounts,
    required this.onRetry,
  });
  final Future<List<RegisteredAccount>> accounts;
  final VoidCallback onRetry;
  @override
  State<AdminAccountsPage> createState() => _AdminAccountsPageState();
}

class _AdminAccountsPageState extends State<AdminAccountsPage> {
  AccountRole _role = AccountRole.student;
  String _query = '';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Registered accounts',
        style: TextStyle(
          fontSize: 25,
          fontWeight: FontWeight.w600,
          color: _ink,
        ),
      ),
      const SizedBox(height: 20),
      AccountsLoader(
        accounts: widget.accounts,
        onRetry: widget.onRetry,
        builder: _list,
      ),
    ],
  );

  Widget _list(List<RegisteredAccount> all) {
    final query = _query.trim().toLowerCase();
    final shown = all
        .where((a) => a.role == _role && a.searchText.contains(query))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            for (final (role, label) in const [
              (AccountRole.student, 'Students'),
              (AccountRole.vendor, 'Vendors'),
            ])
              ChoiceChip(
                key: ValueKey('accounts-filter-${role.name}'),
                label: Text(
                  '$label (${all.where((a) => a.role == role).length})',
                ),
                selected: _role == role,
                selectedColor: const Color(0xFFFFD85C),
                onSelected: (_) => setState(() => _role = role),
              ),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('account-search'),
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            hintText: _role == AccountRole.vendor
                ? 'Search name, business, username or email'
                : 'Search name, username or email',
            prefixIcon: const Icon(Icons.search),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
            filled: true,
            fillColor: Colors.white,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '${shown.length} ${shown.length == 1 ? 'account' : 'accounts'}',
          style: const TextStyle(fontSize: 14, color: _muted),
        ),
        const SizedBox(height: 12),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              query.isEmpty
                  ? 'No ${_role == AccountRole.vendor ? 'vendor' : 'student'} accounts yet.'
                  : 'No accounts match your search.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final account in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: AdminAccountCard(
              account: account,
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => AccountDetailsPage(account: account),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge(this.account);
  final RegisteredAccount account;
  @override
  Widget build(BuildContext context) {
    final label = account.statusLabel;
    return Container(
      key: ValueKey('account-status-${account.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: switch (label) {
          'Active' => const Color(0xFFEEF1E4),
          'Application pending' => const Color(0xFFFFF0C0),
          'No application' => const Color(0xFFF1F1EF),
          _ => const Color(0xFFFCEAE7),
        },
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(label, style: const TextStyle(fontSize: 13, color: _green)),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar(this.account, {this.radius = 20});
  final RegisteredAccount account;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      account.role == AccountRole.vendor
          ? Icons.storefront_outlined
          : Icons.person_outline,
      size: radius,
    );
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFFEEF1E4),
      foregroundColor: _green,
      child: account.avatarUrl == null
          ? icon
          : ClipOval(
              child: Image.network(
                account.avatarUrl!,
                width: radius * 2,
                height: radius * 2,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => icon,
              ),
            ),
    );
  }
}

class AdminAccountCard extends StatelessWidget {
  const AdminAccountCard({
    super.key,
    required this.account,
    this.compact = false,
    this.onTap,
  });
  final RegisteredAccount account;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final role = account.role == AccountRole.vendor ? 'Vendor' : 'Student';
    return Material(
      key: ValueKey('account-${account.id}'),
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: _line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Avatar(account),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          account.name,
                          style: const TextStyle(
                            fontSize: 18,
                            height: 1.35,
                            fontWeight: FontWeight.w600,
                            color: _ink,
                          ),
                        ),
                        if (account.businessName != null)
                          Text(
                            account.businessName!,
                            style: const TextStyle(fontSize: 14, color: _ink),
                          ),
                        const SizedBox(height: 4),
                        Text(
                          '$role · Joined ${formatJoinedDate(account.joinedAt)}',
                          style: const TextStyle(
                            fontSize: 13,
                            height: 1.4,
                            color: _muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onTap != null && compact)
                    const Icon(Icons.chevron_right, color: _green),
                ],
              ),
              if (!compact) ...[
                const SizedBox(height: 12),
                Text(account.email, style: const TextStyle(fontSize: 15)),
                Text(
                  '@${account.username}',
                  style: const TextStyle(fontSize: 14, color: _muted),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _StatusBadge(account),
                    const Spacer(),
                    if (onTap != null)
                      const Icon(Icons.chevron_right, color: _green),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Read-only details of one registered account.
class AccountDetailsPage extends StatelessWidget {
  const AccountDetailsPage({super.key, required this.account});
  final RegisteredAccount account;

  @override
  Widget build(BuildContext context) {
    final vendor = account.role == AccountRole.vendor;
    return Scaffold(
      backgroundColor: _cream,
      appBar: AppBar(
        backgroundColor: _cream,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'Account details',
          style: TextStyle(fontWeight: FontWeight.w600, color: _ink),
        ),
      ),
      body: SingleChildScrollView(
        key: const ValueKey('account-details-scroll'),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 850),
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _line),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      _Avatar(account, radius: 32),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          account.name,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: _ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _StatusBadge(account),
                  ),
                  if (!account.isActive &&
                      (account.suspensionReason ?? '').isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('Reason: ${account.suspensionReason}'),
                  ],
                  const SizedBox(height: 20),
                  _Field('Role', vendor ? 'Vendor' : 'Student'),
                  _Field('Username', '@${account.username}'),
                  _Field('Email address', account.email),
                  _Field('Phone number', account.phone),
                  _Field('Joined', formatApplicationDate(account.joinedAt)),
                  if (!vendor)
                    _Field('University', account.university ?? 'Not chosen'),
                  if (vendor) ...[
                    _Field(
                      'Business',
                      account.businessName ?? 'No application',
                    ),
                    if (account.applicationStatus != null)
                      _Field(
                        'Vendor application',
                        switch (account.applicationStatus!) {
                          ApplicationReviewStatus.pending => 'Pending review',
                          ApplicationReviewStatus.rejected => 'Rejected',
                          ApplicationReviewStatus.approved =>
                            account.vendorActive ? 'Approved' : 'Suspended',
                        },
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: const TextStyle(fontSize: 13, color: _green)),
        const SizedBox(height: 4),
        SelectableText(
          value.isEmpty ? '—' : value,
          style: const TextStyle(fontSize: 16, height: 1.4, color: _ink),
        ),
      ],
    ),
  );
}
