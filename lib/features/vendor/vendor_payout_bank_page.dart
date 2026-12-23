import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'vendor_orders_page.dart';
import 'vendor_orders_repository.dart';
import 'vendor_payout_banks.dart';
import 'vendor_ui.dart';

/// Where a vendor adds or changes the bank account that receives their
/// payouts. A saved account is required before creating a menu.
class VendorPayoutBankPage extends StatefulWidget {
  const VendorPayoutBankPage({
    super.key,
    required this.repository,
    this.startEditing = false,
  });
  final VendorOrderDataSource repository;

  /// Opens straight into the form, e.g. when sent here to create a menu.
  final bool startEditing;

  @override
  State<VendorPayoutBankPage> createState() => _VendorPayoutBankPageState();
}

class _VendorPayoutBankPageState extends State<VendorPayoutBankPage> {
  final _form = GlobalKey<FormState>();
  final _holder = TextEditingController();
  final _number = TextEditingController();
  final _confirm = TextEditingController();
  late Future<VendorBankDetails?> _details = _load();
  String? _bankCode;
  VendorAccountType _type = VendorAccountType.individual;
  bool _editing = false;
  bool _saving = false;
  bool _showNumber = false;

  Future<VendorBankDetails?> _load() async {
    final details = await widget.repository.bankDetails();
    if (widget.startEditing && !_editing && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_editing) _edit(details);
      });
    }
    return details;
  }

  @override
  void dispose() {
    _holder.dispose();
    _number.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _edit(VendorBankDetails? details) {
    _bankCode = details == null || vendorPayoutBank(details.bankCode) == null
        ? null
        : details.bankCode;
    _type = VendorAccountType.fromDb(details?.accountType);
    _holder.text = details?.holder ?? '';
    _number.clear();
    _confirm.clear();
    setState(() {
      _editing = true;
      _showNumber = false;
    });
  }

  Future<void> _save(VendorBankDetails? previous) async {
    if (_saving || !_form.currentState!.validate()) return;
    final bank = vendorPayoutBank(_bankCode!)!;
    final details = (
      bank: bank.name,
      bankCode: bank.code,
      accountType: _type.name,
      holder: _holder.text.trim(),
      number: _number.text.isEmpty ? previous!.number : _number.text,
    );
    setState(() => _saving = true);
    try {
      await widget.repository.saveBankDetails(details);
      if (!mounted) return;
      _number.clear();
      _confirm.clear();
      setState(() {
        _details = Future.value(details);
        _editing = false;
      });
      _message('Payout bank account saved.');
    } on VendorOrdersFailure catch (failure) {
      if (mounted) _message(failure.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: VendorOrderScaffold(
      title: 'Payout bank account',
      body: FutureBuilder<VendorBankDetails?>(
        future: _details,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _details = _load()),
                child: const Text('Could not load payout details. Retry'),
              ),
            );
          }
          final details = snapshot.data;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.repository.isPreview)
                const VendorOrderPreviewBanner(
                  message:
                      'Preview · Use sample bank details. Changes last for this session.',
                ),
              Text(
                'Your earnings from each menu are sent to this account '
                'automatically after the menu closes. You need it before '
                'you can create a menu.',
                style: vendorText(14, color: VendorColors.muted),
              ),
              const SizedBox(height: 12),
              VendorPanel(
                child: _editing ? _editor(details) : _summary(details),
              ),
            ],
          );
        },
      ),
    ),
  );

  Widget _summary(VendorBankDetails? details) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const VendorSectionTitle('Bank details'),
      if (details == null)
        Text(
          'Add the bank account that should receive your payouts.',
          style: vendorText(15),
        )
      else ...[
        Text(details.bank, style: vendorText(19, weight: FontWeight.w600)),
        Text(details.holder, style: vendorText(15)),
        Text(
          '${VendorAccountType.fromDb(details.accountType).label} · '
          'ending in ${vendorAccountEnding(details.number)}',
          style: vendorText(14, color: VendorColors.muted),
        ),
      ],
      const SizedBox(height: 16),
      FilledButton(
        key: const ValueKey('edit-payout-account'),
        onPressed: () => _edit(details),
        child: Text(details == null ? 'Add bank account' : 'Edit bank account'),
      ),
    ],
  );

  Widget _editor(VendorBankDetails? details) => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const VendorSectionTitle('Bank details'),
        DropdownButtonFormField<String>(
          key: const ValueKey('payout-bank'),
          initialValue: _bankCode,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Bank'),
          items: [
            for (final bank in vendorPayoutBanks)
              DropdownMenuItem(value: bank.code, child: Text(bank.name)),
          ],
          onChanged: _saving ? null : (code) => setState(() => _bankCode = code),
          validator: (code) => code == null ? 'Choose your bank.' : null,
        ),
        const SizedBox(height: 16),
        Text('Account type', style: vendorText(14, color: VendorColors.muted)),
        const SizedBox(height: 6),
        SegmentedButton<VendorAccountType>(
          segments: [
            for (final type in VendorAccountType.values)
              ButtonSegment(value: type, label: Text(type.label)),
          ],
          selected: {_type},
          showSelectedIcon: false,
          onSelectionChanged: _saving
              ? null
              : (selection) => setState(() => _type = selection.single),
        ),
        const SizedBox(height: 16),
        TextFormField(
          controller: _holder,
          enabled: !_saving,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: _type == VendorAccountType.business
                ? 'Registered business name'
                : 'Account holder name',
            helperText: 'Exactly as it appears on your bank account.',
          ),
          textInputAction: TextInputAction.next,
          validator: (value) {
            final name = value?.trim() ?? '';
            if (name.isEmpty) return 'This field is required.';
            if (name.length > 255) return 'Use 255 characters or fewer.';
            return null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _number,
          enabled: !_saving,
          obscureText: !_showNumber,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(20),
          ],
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: details == null ? 'Account number' : 'New account number',
            helperText: details == null
                ? null
                : 'Leave blank to keep the account ending in '
                      '${vendorAccountEnding(details.number)}.',
            helperMaxLines: 2,
            suffixIcon: IconButton(
              tooltip: _showNumber
                  ? 'Hide account number'
                  : 'Show account number',
              onPressed: _saving
                  ? null
                  : () => setState(() => _showNumber = !_showNumber),
              icon: Icon(
                _showNumber
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
            ),
          ),
          validator: (number) {
            if ((number?.isEmpty ?? true) && details != null) return null;
            return RegExp(r'^[0-9]{6,20}$').hasMatch(number ?? '')
                ? null
                : 'Enter 6 to 20 digits.';
          },
        ),
        if (_number.text.isNotEmpty) ...[
          const SizedBox(height: 12),
          TextFormField(
            controller: _confirm,
            enabled: !_saving,
            obscureText: !_showNumber,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(20),
            ],
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Confirm account number',
            ),
            validator: (value) => value == _number.text
                ? null
                : 'The account numbers do not match.',
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          key: const ValueKey('save-payout-account'),
          onPressed: _saving ? null : () => _save(details),
          child: Text(_saving ? 'Saving…' : 'Save bank details'),
        ),
        TextButton(
          onPressed: _saving
              ? null
              : () {
                  _number.clear();
                  _confirm.clear();
                  setState(() => _editing = false);
                },
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}

/// The last four digits of an account number, for showing it safely.
String vendorAccountEnding(String number) =>
    number.length <= 4 ? number : number.substring(number.length - 4);

/// The vendor-profile section showing whether a payout account is saved,
/// with a button to add or change it.
class VendorPayoutAccountSection extends StatefulWidget {
  const VendorPayoutAccountSection({super.key, required this.repository});
  final VendorOrderDataSource repository;

  @override
  State<VendorPayoutAccountSection> createState() =>
      _VendorPayoutAccountSectionState();
}

class _VendorPayoutAccountSectionState
    extends State<VendorPayoutAccountSection> {
  late Future<VendorBankDetails?> _details = widget.repository.bankDetails();

  Future<void> _open() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VendorPayoutBankPage(repository: widget.repository),
      ),
    );
    if (mounted) {
      setState(() => _details = widget.repository.bankDetails());
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<VendorBankDetails?>(
    future: _details,
    builder: (context, snapshot) {
      final theme = Theme.of(context);
      final details = snapshot.data;
      final loading = snapshot.connectionState != ConnectionState.done;
      final String subtitle;
      if (loading) {
        subtitle = 'Loading…';
      } else if (snapshot.hasError) {
        subtitle = 'Could not load payout details. Tap to retry.';
      } else if (details == null) {
        subtitle = 'Not added · Required before you can create a menu';
      } else {
        subtitle =
            '${details.bank} · ending in ${vendorAccountEnding(details.number)}';
      }
      return ListTile(
          key: const ValueKey('vendor-payout-section'),
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            details == null && !loading
                ? Icons.warning_amber_rounded
                : Icons.account_balance_outlined,
            color: details == null && !loading
                ? theme.colorScheme.error
                : theme.colorScheme.primary,
          ),
          title: const Text('Payout bank account'),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: loading
              ? null
              : snapshot.hasError
              ? () => setState(
                  () => _details = widget.repository.bankDetails(),
                )
              : _open,
      );
    },
  );
}
