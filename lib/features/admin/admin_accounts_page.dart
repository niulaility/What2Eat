import 'package:flutter/material.dart';

import '../reviews/admin_vendor_reviews.dart';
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
    this.repository,
  });
  final Future<List<RegisteredAccount>> accounts;

  /// Reloads the accounts (also used after a suspension change).
  final VoidCallback onRetry;
  final AdminAccountsRepository? repository;
  @override
  State<AdminAccountsPage> createState() => _AdminAccountsPageState();
}

/// Which vendors the Vendors list shows.
enum _VendorFilter { all, pending, active }

class _AdminAccountsPageState extends State<AdminAccountsPage> {
  AccountRole _role = AccountRole.student;
  _VendorFilter _vendorFilter = _VendorFilter.all;
  String _query = '';

  bool _matchesVendorFilter(RegisteredAccount account) =>
      switch (_vendorFilter) {
        _VendorFilter.all => true,
        _VendorFilter.pending => account.isPendingVendor,
        _VendorFilter.active => account.isActiveVendor,
      };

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
    final vendors = all.where((a) => a.role == AccountRole.vendor).toList();
    final shown = all
        .where(
          (a) =>
              a.role == _role &&
              (_role != AccountRole.vendor || _matchesVendorFilter(a)) &&
              a.searchText.contains(query),
        )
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
        // Vendors: all of them, those waiting for review, or active ones.
        if (_role == AccountRole.vendor) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (filter, label, count) in [
                (_VendorFilter.all, 'All', vendors.length),
                (
                  _VendorFilter.pending,
                  'Pending',
                  vendors.where((a) => a.isPendingVendor).length,
                ),
                (
                  _VendorFilter.active,
                  'Active',
                  vendors.where((a) => a.isActiveVendor).length,
                ),
              ])
                ChoiceChip(
                  key: ValueKey('vendor-filter-${filter.name}'),
                  label: Text('$label ($count)'),
                  selected: _vendorFilter == filter,
                  selectedColor: const Color(0xFFFFD85C),
                  onSelected: (_) => setState(() => _vendorFilter = filter),
                ),
            ],
          ),
        ],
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
                  ? switch ((_role, _vendorFilter)) {
                      (AccountRole.student, _) => 'No student accounts yet.',
                      (_, _VendorFilter.pending) => 'No pending vendors.',
                      (_, _VendorFilter.active) => 'No active vendors.',
                      _ => 'No vendor accounts yet.',
                    }
                  : 'No accounts match your search.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final account in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: AdminAccountCard(
              account: account,
              onTap: () => openAccountDetails(
                context,
                account,
                widget.repository,
                widget.onRetry,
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

/// Opens [account]'s details. When a suspension change is saved, shows its
/// confirmation and calls [onChanged] so the lists refresh.
Future<void> openAccountDetails(
  BuildContext context,
  RegisteredAccount account,
  AdminAccountsRepository? repository,
  VoidCallback onChanged,
) async {
  final message = await Navigator.of(context).push<String>(
    MaterialPageRoute(
      builder: (_) =>
          AccountDetailsPage(account: account, repository: repository),
    ),
  );
  if (message == null || !context.mounted) return;
  onChanged();
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Details of one registered account, with suspend / reactivate when a
/// [repository] is given. Pops with a confirmation message once changed.
class AccountDetailsPage extends StatelessWidget {
  const AccountDetailsPage({super.key, required this.account, this.repository});
  final RegisteredAccount account;
  final AdminAccountsRepository? repository;

  Future<void> _change(BuildContext context, bool suspend) async {
    final message = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AccountSuspensionDialog(
        suspend: suspend,
        account: account,
        repository: repository!,
      ),
    );
    if (message != null && context.mounted) {
      Navigator.of(context).pop(message);
    }
  }

  /// Asks for the reason, then sends the vendor a warning (preview: not
  /// sent yet). Stays on the page.
  Future<void> _sendWarning(BuildContext context) async {
    final message = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _VendorWarningDialog(account: account),
    );
    if (message == null || !context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final vendor = account.role == AccountRole.vendor;
    return Scaffold(
      bottomNavigationBar: repository == null
          ? null
          : Material(
              color: _cream,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Active vendors can be warned before being suspended.
                      if (account.isActiveVendor) ...[
                        FilledButton.icon(
                          key: const ValueKey('send-warning'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                            backgroundColor: const Color(0xFFFFD85C),
                            foregroundColor: _ink,
                          ),
                          onPressed: () => _sendWarning(context),
                          icon: const Icon(Icons.warning_amber_rounded),
                          label: const Text(
                            'Send warning',
                            style: TextStyle(fontSize: 16),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      account.isActive
                      ? FilledButton.icon(
                          key: const ValueKey('suspend-account'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                            backgroundColor: _red,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => _change(context, true),
                          icon: const Icon(Icons.block),
                          label: const Text(
                            'Suspend account',
                            style: TextStyle(fontSize: 16),
                          ),
                        )
                      : FilledButton.icon(
                          key: const ValueKey('reactivate-account'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                          ),
                          onPressed: () => _change(context, false),
                          icon: const Icon(Icons.play_circle_outline),
                          label: const Text(
                            'Reactivate account',
                            style: TextStyle(fontSize: 16),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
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
                  if (!account.isActive) ...[
                    const SizedBox(height: 8),
                    Text(
                      [
                        if (account.suspendedAt != null)
                          'Suspended ${formatApplicationDate(account.suspendedAt!)}',
                        if ((account.suspensionReason ?? '').isNotEmpty)
                          'Reason: ${account.suspensionReason}',
                      ].join('\n'),
                      key: const ValueKey('account-suspension-reason'),
                      style: const TextStyle(color: _red),
                    ),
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
                  // Active vendors: their ratings and reviews.
                  if (account.isActiveVendor) ...[
                    const Divider(height: 28, color: _line),
                    const Text(
                      'Ratings & reviews',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 10),
                    AdminVendorReviews(vendorKey: account.id),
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

const _red = Color(0xFFAC3530);

/// Suspends (reason required) or reactivates an account. Pops with the
/// confirmation message once saved.
class _AccountSuspensionDialog extends StatefulWidget {
  const _AccountSuspensionDialog({
    required this.suspend,
    required this.account,
    required this.repository,
  });
  final bool suspend;
  final RegisteredAccount account;
  final AdminAccountsRepository repository;
  @override
  State<_AccountSuspensionDialog> createState() =>
      _AccountSuspensionDialogState();
}

class _AccountSuspensionDialogState extends State<_AccountSuspensionDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.setSuspended(
        widget.account.id,
        suspended: widget.suspend,
        reason: _reason.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        widget.suspend
            ? '${widget.account.name} was suspended.'
            : '${widget.account.name} was reactivated.',
      );
    } on VendorApplicationFailure catch (failure) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = failure.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final vendor = widget.account.role == AccountRole.vendor;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(
          widget.suspend ? 'Suspend account?' : 'Reactivate account?',
        ),
        scrollable: true,
        content: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.account.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(widget.account.email),
              const SizedBox(height: 12),
              Text(
                widget.suspend
                    ? 'They will not be able to sign in or send messages'
                          '${vendor ? ', and their business will be hidden from students' : ''}. '
                          'They see this reason when they try to sign in.'
                    : 'They will be able to sign in and use What2Eat again.',
              ),
              if (widget.suspend) ...[
                const SizedBox(height: 16),
                TextFormField(
                  key: const ValueKey('account-suspension-field'),
                  controller: _reason,
                  enabled: !_saving,
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 300,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  decoration: const InputDecoration(
                    labelText: 'Reason for suspension',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                    errorMaxLines: 3,
                  ),
                  validator: (value) => (value ?? '').trim().isEmpty
                      ? 'Enter a reason for the user.'
                      : null,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  key: const ValueKey('account-suspension-error'),
                  style: const TextStyle(color: _red),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm-account-suspension'),
            onPressed: _saving ? null : _submit,
            style: widget.suspend
                ? FilledButton.styleFrom(backgroundColor: _red)
                : null,
            child: _saving
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(widget.suspend ? 'Suspend' : 'Reactivate'),
          ),
        ],
      ),
    );
  }
}

/// Asks for the reason of a warning to an active vendor. The reason is
/// emailed to the vendor (preview: nothing is sent yet). Pops with the
/// confirmation message.
class _VendorWarningDialog extends StatefulWidget {
  const _VendorWarningDialog({required this.account});
  final RegisteredAccount account;
  @override
  State<_VendorWarningDialog> createState() => _VendorWarningDialogState();
}

class _VendorWarningDialogState extends State<_VendorWarningDialog> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    Navigator.of(context).pop(
      'Preview · Warning to ${widget.account.businessName ?? widget.account.name} '
      'was not sent yet.',
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Send warning?'),
    scrollable: true,
    content: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.account.businessName ?? widget.account.name,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          Text(widget.account.email),
          const SizedBox(height: 12),
          const Text(
            'The vendor will receive this warning and its reason by email. '
            'Repeated or serious issues may lead to suspension.',
          ),
          const SizedBox(height: 16),
          TextFormField(
            key: const ValueKey('vendor-warning-field'),
            controller: _reason,
            minLines: 3,
            maxLines: 6,
            maxLength: 1000,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            decoration: const InputDecoration(
              labelText: 'Reason for warning',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
              errorMaxLines: 3,
            ),
            validator: (value) => (value ?? '').trim().length < 10
                ? 'Enter a reason of at least 10 characters.'
                : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('confirm-vendor-warning'),
        onPressed: _submit,
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFFFFD85C),
          foregroundColor: _ink,
        ),
        child: const Text('Send warning'),
      ),
    ],
  );
}
