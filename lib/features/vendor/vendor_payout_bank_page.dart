import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'vendor_orders_page.dart';
import 'vendor_orders_repository.dart';
import 'vendor_ui.dart';

class VendorPayoutBankPage extends StatefulWidget {
  const VendorPayoutBankPage({super.key, required this.repository});
  final VendorOrderDataSource repository;

  @override
  State<VendorPayoutBankPage> createState() => _VendorPayoutBankPageState();
}

class _VendorPayoutBankPageState extends State<VendorPayoutBankPage> {
  final _form = GlobalKey<FormState>();
  final _bank = TextEditingController();
  final _holder = TextEditingController();
  final _number = TextEditingController();
  late Future<VendorBankDetails?> _details = widget.repository.bankDetails();
  bool _editing = false;
  bool _saving = false;
  bool _showNumber = false;

  @override
  void dispose() {
    _bank.dispose();
    _holder.dispose();
    _number.dispose();
    super.dispose();
  }

  void _edit(VendorBankDetails? details) {
    _bank.text = details?.bank ?? '';
    _holder.text = details?.holder ?? '';
    _number.clear();
    setState(() {
      _editing = true;
      _showNumber = false;
    });
  }

  Future<void> _save(VendorBankDetails? previous) async {
    if (_saving || !_form.currentState!.validate()) return;
    final details = (
      bank: _bank.text.trim(),
      holder: _holder.text.trim(),
      number: _number.text.isEmpty ? previous!.number : _number.text,
    );
    setState(() => _saving = true);
    try {
      await widget.repository.saveBankDetails(details);
      if (!mounted) return;
      _number.clear();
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

  void _message(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  String? _validateName(String? value) =>
      value == null || value.trim().isEmpty ? 'This field is required.' : null;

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
                onPressed: () =>
                    setState(() => _details = widget.repository.bankDetails()),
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
                  message: 'Preview · Use sample bank details. Changes last for this session.',
                ),
              VendorPanel(
                child: _editing
                    ? _editor(details)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const VendorSectionTitle('Bank details'),
                          if (details == null)
                            Text(
                              'Add the bank account that should receive your payouts.',
                              style: vendorText(15),
                            )
                          else ...[
                            Text(
                              details.bank,
                              style: vendorText(19, weight: FontWeight.w600),
                            ),
                            Text(details.holder, style: vendorText(15)),
                            Text(
                              'Account ending in ${details.number.substring(details.number.length - 4)}',
                              style: vendorText(14, color: VendorColors.muted),
                            ),
                          ],
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: () => _edit(details),
                            child: Text(
                              details == null
                                  ? 'Add bank account'
                                  : 'Edit bank account',
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    ),
  );

  Widget _editor(VendorBankDetails? details) => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const VendorSectionTitle('Bank details'),
        TextFormField(
          controller: _bank,
          enabled: !_saving,
          decoration: const InputDecoration(labelText: 'Bank name'),
          textInputAction: TextInputAction.next,
          validator: _validateName,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _holder,
          enabled: !_saving,
          decoration: const InputDecoration(labelText: 'Account holder name'),
          textInputAction: TextInputAction.next,
          validator: _validateName,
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
          decoration: InputDecoration(
            labelText: details == null
                ? 'Account number'
                : 'New account number',
            helperText: details == null
                ? null
                : 'Leave blank to keep the saved number.',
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
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _saving ? null : () => _save(details),
          child: Text(_saving ? 'Saving…' : 'Save bank details'),
        ),
        TextButton(
          onPressed: _saving
              ? null
              : () {
                  _number.clear();
                  setState(() => _editing = false);
                },
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}
